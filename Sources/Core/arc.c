#include "arc.h"
#include <errno.h>
#include <fcntl.h>
#include <lz4frame.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <zstd.h>

typedef ssize_t read_cb(struct archive *, void *, const void **);
typedef int64_t seek_cb(struct archive *, void *, int64_t, int);
typedef int64_t skip_cb(struct archive *, void *, int64_t);

struct archive *archive_read_new(void);
int archive_read_open1(struct archive *);
int archive_read_set_callback_data(struct archive *, void *);
int archive_read_set_read_callback(struct archive *, read_cb *);
int archive_read_set_seek_callback(struct archive *, seek_cb *);
int archive_read_set_skip_callback(struct archive *, skip_cb *);
void archive_set_error(struct archive *, int, const char *, ...);
#define DECL(x) int archive_read_support_##x(struct archive *);
#define FILTERS(X) X(filter_gzip) X(filter_bzip2) X(filter_xz) X(filter_lzma) \
    X(filter_lzip) X(filter_compress) X(filter_rpm)
#define FORMATS(X) X(format_zip) X(format_7zip) X(format_rar) X(format_rar5) \
    X(format_tar) X(format_cpio) X(format_ar) X(format_cab) X(format_lha) \
    X(format_iso9660) X(format_xar) X(format_warc)
FILTERS(DECL) FORMATS(DECL) DECL(format_raw)

enum { DEC_NONE, DEC_ZSTD, DEC_LZ4 };
#define IN_SIZE (256 * 1024)
#define OUT_SIZE (1024 * 1024)

struct arc_stream {
    int fd, decoder, timed_out;
    uint64_t deadline;
    int64_t consumed;
    uint8_t *in, *out;
    size_t in_pos, in_len;
    ZSTD_DCtx *zstd;
    LZ4F_dctx *lz4;
};

static ssize_t fill(arc_stream *s, struct archive *a) {
    if (clock_gettime_nsec_np(CLOCK_MONOTONIC) > s->deadline) {
        s->timed_out = 1;
        archive_set_error(a, ETIMEDOUT, "time budget exceeded");
        return -1;
    }
    ssize_t n;
    do n = read(s->fd, s->in, IN_SIZE); while (n < 0 && errno == EINTR);
    if (n < 0) archive_set_error(a, errno, "read failed");
    else s->consumed += n;
    return n;
}

static ssize_t on_read(struct archive *a, void *ctx, const void **buf) {
    arc_stream *s = ctx;
    if (s->decoder == DEC_NONE) {
        *buf = s->in;
        return fill(s, a);
    }
    for (;;) {
        int eof = 0;
        if (s->in_pos == s->in_len) {
            ssize_t n = fill(s, a);
            if (n < 0) return -1;
            eof = n == 0;
            s->in_pos = 0;
            s->in_len = (size_t)n;
        }
        size_t produced;
        if (s->decoder == DEC_ZSTD) {
            ZSTD_inBuffer in = {s->in, s->in_len, s->in_pos};
            ZSTD_outBuffer out = {s->out, OUT_SIZE, 0};
            size_t r = ZSTD_decompressStream(s->zstd, &out, &in);
            if (ZSTD_isError(r)) {
                archive_set_error(a, EINVAL, "zstd: %s", ZSTD_getErrorName(r));
                return -1;
            }
            s->in_pos = in.pos;
            produced = out.pos;
        } else {
            size_t out_len = OUT_SIZE, in_len = s->in_len - s->in_pos;
            size_t r = LZ4F_decompress(s->lz4, s->out, &out_len, s->in + s->in_pos, &in_len, NULL);
            if (LZ4F_isError(r)) {
                archive_set_error(a, EINVAL, "lz4: %s", LZ4F_getErrorName(r));
                return -1;
            }
            s->in_pos += in_len;
            produced = out_len;
        }
        if (produced > 0 || eof) {
            *buf = s->out;
            return (ssize_t)produced;
        }
    }
}

static int64_t on_seek(struct archive *a, void *ctx, int64_t off, int whence) {
    (void)a;
    off_t r = lseek(((arc_stream *)ctx)->fd, off, whence);
    return r < 0 ? -30 : r;
}

static int64_t on_skip(struct archive *a, void *ctx, int64_t want) {
    (void)a;
    arc_stream *s = ctx;
    off_t cur = lseek(s->fd, 0, SEEK_CUR), end = lseek(s->fd, 0, SEEK_END);
    if (cur < 0 || end < 0) return 0;
    if (want > end - cur) want = end - cur;
    lseek(s->fd, cur + want, SEEK_SET);
    s->consumed += want;
    return want;
}

struct archive *arc_open(const char *path, double budget, int raw, arc_stream **out) {
    arc_stream *s = calloc(1, sizeof *s);
    *out = s;
    s->fd = open(path, O_RDONLY | O_CLOEXEC);
    if (s->fd < 0) return NULL;
    s->deadline = clock_gettime_nsec_np(CLOCK_MONOTONIC) + (uint64_t)(budget * 1e9);
    s->in = malloc(IN_SIZE);

    uint8_t m[4] = {0};
    pread(s->fd, m, 4, 0);
    if (!memcmp(m, "\x28\xb5\x2f\xfd", 4)) {
        s->decoder = DEC_ZSTD;
        s->zstd = ZSTD_createDCtx();
        ZSTD_DCtx_setParameter(s->zstd, ZSTD_d_windowLogMax, 27);
    } else if (!memcmp(m, "\x04\x22\x4d\x18", 4)) {
        s->decoder = DEC_LZ4;
        LZ4F_createDecompressionContext(&s->lz4, LZ4F_VERSION);
    }
    if (s->decoder) s->out = malloc(OUT_SIZE);

    struct archive *a = archive_read_new();
#define ENABLE(x) archive_read_support_##x(a);
    FILTERS(ENABLE)
    if (raw) archive_read_support_format_raw(a);
    else { FORMATS(ENABLE) }
    archive_read_set_callback_data(a, s);
    archive_read_set_read_callback(a, on_read);
    if (!s->decoder) {
        archive_read_set_seek_callback(a, on_seek);
        archive_read_set_skip_callback(a, on_skip);
    }
    archive_read_open1(a); // 실패는 다음 next_header에서 드러난다
    return a;
}

void arc_close(struct archive *a, arc_stream *s) {
    if (a) archive_read_free(a);
    if (!s) return;
    if (s->fd >= 0) close(s->fd);
    if (s->zstd) ZSTD_freeDCtx(s->zstd);
    if (s->lz4) LZ4F_freeDecompressionContext(s->lz4);
    free(s->in);
    free(s->out);
    free(s);
}

int arc_timed_out(const arc_stream *s) { return s->timed_out; }
int64_t arc_consumed(const arc_stream *s) { return s->consumed; }
const char *arc_decoder_name(const arc_stream *s) {
    return s->decoder == DEC_ZSTD ? "zstd" : s->decoder == DEC_LZ4 ? "lz4" : NULL;
}
