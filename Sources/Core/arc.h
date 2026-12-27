// 시스템 libarchive는 헤더가 SDK에 없어서 필요한 것만 직접 선언한다.
#ifndef ARC_H
#define ARC_H
#include <stdint.h>
#include <stddef.h>
#include <sys/types.h>
#include <time.h>

struct archive;
struct archive_entry;

int archive_read_next_header(struct archive *, struct archive_entry **);
ssize_t archive_read_data(struct archive *, void *, size_t);
int archive_read_free(struct archive *);
int archive_read_has_encrypted_entries(struct archive *);
int archive_filter_count(struct archive *);
const char *archive_filter_name(struct archive *, int);
const char *archive_format_name(struct archive *);
const char *archive_error_string(struct archive *);

const char *archive_entry_pathname(struct archive_entry *);
const char *archive_entry_pathname_utf8(struct archive_entry *);
const char *archive_entry_symlink(struct archive_entry *);
const char *archive_entry_hardlink(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);
int archive_entry_size_is_set(struct archive_entry *);
time_t archive_entry_mtime(struct archive_entry *);
int archive_entry_mtime_is_set(struct archive_entry *);
mode_t archive_entry_filetype(struct archive_entry *);
int archive_entry_is_encrypted(struct archive_entry *);

#define ARC_EOF 1
#define ARC_OK 0
#define ARC_WARN (-20)

typedef struct arc_stream arc_stream;

/// 파일을 연다. raw=1이면 단일 압축 스트림(.gz, .zst …)으로 취급한다.
/// budget초를 넘기면 읽기가 중단되고 arc_timed_out()이 1이 된다.
struct archive *arc_open(const char *path, double budget, int raw, arc_stream **out);
void arc_close(struct archive *, arc_stream *);
int arc_timed_out(const arc_stream *);
int64_t arc_consumed(const arc_stream *);
/// "zstd", "lz4" 또는 NULL
const char *arc_decoder_name(const arc_stream *);
#endif
