import Foundation

struct Entry {
    var path: String
    var isDirectory = false
    var linkTarget: String?
    var size: Int64 = 0
    var packed: Int64?
    var modified: Date?
    var encrypted = false
    var method: String?
}

struct ArchiveInfo {
    var url: URL
    var fileSize: Int64 = 0
    var format = ""
    var methods: [String] = []
    var entries: [Entry] = []
    var comment: String?
    var nameEncoding: String?
    var headerEncrypted = false
    /// 시간 제한에 걸려 일부만 읽었을 때, 압축파일 기준 진행률(0...1)
    var partialFraction: Double?
    var warning: String?
    /// 단일 압축 파일(.gz 등)의 앞부분 텍스트
    var textPreview: String?
    var isSingleStream = false
}

enum ArchiveError: LocalizedError {
    case unreadable(String)
    var errorDescription: String? {
        switch self { case .unreadable(let why): return why }
    }
}

enum ArchiveReader {
    static let maxEntries = 300_000

    static func read(_ url: URL, budget: Double = 3) throws -> ArchiveInfo {
        setlocale(LC_CTYPE, "UTF-8") // libarchive의 UTF-16 → UTF-8 이름 변환에 필요
        var info = ArchiveInfo(url: url)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        info.fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard info.fileSize > 0 else { throw ArchiveError.unreadable("빈 파일입니다 (0바이트)") }

        if ZipDirectory.read(url, into: &info) { return info }
        if readWithLibarchive(url, budget: budget, into: &info) { return info }
        if readSingleStream(url, budget: budget, into: &info) { return info }
        if info.headerEncrypted { return info }
        throw ArchiveError.unreadable(info.warning.map { "압축파일을 읽을 수 없습니다: \($0)" }
            ?? "지원하지 않는 형식이거나 손상된 파일입니다")
    }

    private static func readWithLibarchive(_ url: URL, budget: Double, into info: inout ArchiveInfo) -> Bool {
        var stream: OpaquePointer?
        guard let a = arc_open(url.path, budget, 0, &stream), let stream else {
            arc_close(nil, stream)
            return false
        }
        defer { arc_close(a, stream) }

        var entries: [Entry] = []
        var rawNames: [Data] = []
        var warning: String?
        var limited = false
        loop: while true {
            var e: OpaquePointer?
            let r = archive_read_next_header(a, &e)
            if r == ARC_EOF { break }
            guard r == ARC_OK || r == ARC_WARN, let e else {
                warning = archive_error_string(a).map { String(cString: $0) } ?? "알 수 없는 오류"
                break
            }
            let name: Data
            if let p = archive_entry_pathname(e) ?? archive_entry_pathname_utf8(e) {
                name = Data(bytes: p, count: strlen(p))
            } else {
                name = Data("(이름을 읽을 수 없음)".utf8)
            }
            var entry = Entry(path: "")
            entry.isDirectory = archive_entry_filetype(e) == S_IFDIR || name.last == UInt8(ascii: "/")
            if let link = archive_entry_symlink(e) ?? archive_entry_hardlink(e) {
                entry.linkTarget = String(cString: link)
            }
            if !entry.isDirectory, archive_entry_size_is_set(e) != 0 { entry.size = max(0, archive_entry_size(e)) }
            if archive_entry_mtime_is_set(e) != 0 {
                let t = archive_entry_mtime(e)
                if t > 0 { entry.modified = Date(timeIntervalSince1970: TimeInterval(t)) }
            }
            entry.encrypted = archive_entry_is_encrypted(e) != 0
            entries.append(entry)
            rawNames.append(name)
            if entries.count >= maxEntries { limited = true; break loop }
        }

        if entries.isEmpty {
            info.headerEncrypted = archive_read_has_encrypted_entries(a) == 1
                || warning?.localizedCaseInsensitiveContains("encrypt") == true
            info.format = formatName(a)
            info.warning = warning
            if info.headerEncrypted { info.warning = nil }
            // 빈 아카이브(항목 0개, 오류 없음)도 유효하다
            return warning == nil && !info.format.isEmpty
        }

        let decoded = NameDecoder.decode(rawNames)
        info.nameEncoding = decoded.encoding
        for i in entries.indices { entries[i].path = decoded.names[i] }
        info.entries = entries
        info.format = formatName(a)
        info.methods = filterNames(a, stream)
        if arc_timed_out(stream) != 0 || limited {
            info.partialFraction = min(1, Double(arc_consumed(stream)) / Double(info.fileSize))
        } else {
            info.warning = warning.map { "중간에 읽기가 끊김: \($0)" }
        }
        return true
    }

    private static func readSingleStream(_ url: URL, budget: Double, into info: inout ArchiveInfo) -> Bool {
        var stream: OpaquePointer?
        guard let a = arc_open(url.path, budget, 1, &stream), let stream else {
            arc_close(nil, stream)
            return false
        }
        defer { arc_close(a, stream) }
        var e: OpaquePointer?
        guard archive_read_next_header(a, &e) == ARC_OK, let e else { return false }
        let filters = filterNames(a, stream)
        guard !filters.isEmpty else { return false } // 압축이 아닌 일반 파일

        var name = archive_entry_pathname(e).map { String(cString: $0) } ?? "data"
        if name == "data" { name = url.deletingPathExtension().lastPathComponent }
        var entry = Entry(path: name)
        if archive_entry_mtime_is_set(e) != 0, archive_entry_mtime(e) > 0 {
            entry.modified = Date(timeIntervalSince1970: TimeInterval(archive_entry_mtime(e)))
        }

        info.warning = nil // 앞선 아카이브 판독 시도의 오류는 무시
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        var head = Data()
        while true {
            let n = archive_read_data(a, &buffer, buffer.count)
            if n < 0 {
                if arc_timed_out(stream) == 0 {
                    info.warning = "중간에 읽기가 끊김: " + (archive_error_string(a).map { String(cString: $0) } ?? "")
                }
                break
            }
            if n == 0 { break }
            entry.size += Int64(n)
            if head.count < 65_536 { head.append(contentsOf: buffer[0..<min(n, 65_536 - head.count)]) }
        }
        if arc_timed_out(stream) != 0 {
            info.partialFraction = min(1, Double(arc_consumed(stream)) / Double(info.fileSize))
        }
        entry.packed = info.fileSize
        info.entries = [entry]
        info.methods = []
        info.format = filters.joined(separator: " + ")
        info.isSingleStream = true
        info.headerEncrypted = false
        info.textPreview = text(from: head)
        return true
    }

    private static func text(from data: Data) -> String? {
        guard !data.isEmpty, !data.contains(0) else { return nil }
        // 64KB 경계에서 잘린 멀티바이트 문자를 감안해 끝을 최대 3바이트 줄여 본다
        for drop in 0...min(3, data.count - 1) {
            if let s = String(data: data.dropLast(drop), encoding: .utf8) { return s }
        }
        return String(data: data, encoding: NameDecoder.cp949)
    }

    private static func filterNames(_ a: OpaquePointer, _ stream: OpaquePointer) -> [String] {
        var names = (0..<max(0, archive_filter_count(a))).compactMap { archive_filter_name(a, $0).map { String(cString: $0) } }
        names.append(contentsOf: arc_decoder_name(stream).map { [String(cString: $0)] } ?? [])
        let pretty = ["gzip": "Gzip", "bzip2": "Bzip2", "xz": "XZ", "lzma": "LZMA", "lzip": "Lzip",
                      "compress (.Z)": "Compress (.Z)", "zstd": "Zstandard", "lz4": "LZ4", "rpm": "RPM"]
        return names.filter { $0 != "none" }.map { pretty[$0] ?? $0 }
    }

    private static func formatName(_ a: OpaquePointer) -> String {
        guard let raw = archive_format_name(a).map({ String(cString: $0) }) else { return "" }
        let l = raw.lowercased()
        for (key, name) in [("7-zip", "7-Zip"), ("rar5", "RAR5"), ("rar", "RAR"), ("tar", "TAR"), ("pax", "TAR"),
                            ("ustar", "TAR"), ("cpio", "CPIO"), ("iso9660", "ISO 9660"), ("cab", "CAB"),
                            ("lha", "LHA"), ("lh", "LHA"), ("xar", "XAR"), ("zip", "ZIP"), ("warc", "WARC"),
                            ("ar", "AR")] where l.contains(key) { return name }
        return raw
    }
}

/// UTF-8이 아닌 파일명(주로 한국/일본/중국 윈도우에서 만든 압축파일)을 판별해 디코딩한다.
enum NameDecoder {
    static func encoding(_ cf: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(cf.rawValue)))
    }
    static let cp949 = encoding(.dosKorean)

    static func decode(_ raw: [Data]) -> (names: [String], encoding: String?) {
        var names = [String?](repeating: nil, count: raw.count)
        var legacy: [Int] = []
        for i in raw.indices {
            names[i] = String(data: raw[i], encoding: .utf8)
            if names[i] == nil { legacy.append(i) }
        }
        var label: String?
        if !legacy.isEmpty {
            let (enc, name) = detect(legacy.map { raw[$0] })
            label = name
            for i in legacy {
                names[i] = enc.flatMap { String(data: raw[i], encoding: $0) } ?? String(decoding: raw[i], as: UTF8.self)
            }
        }
        // macOS에서 만든 이름은 자모가 분리(NFD)돼 있으므로 합친다
        return (names.map { ($0 ?? "").precomposedStringWithCanonicalMapping }, label)
    }

    private static func detect(_ samples: [Data]) -> (String.Encoding?, String?) {
        let joined = Data(samples.prefix(2000).joined(separator: [0x0A]))
        func share(_ enc: String.Encoding, _ good: (UInt32) -> Bool) -> Double {
            guard let s = String(data: joined, encoding: enc) else { return 0 }
            let wide = s.unicodeScalars.filter { $0.value > 0x7F }
            return wide.isEmpty ? 0 : Double(wide.filter { good($0.value) }.count) / Double(wide.count)
        }
        if share(cp949, { (0xAC00...0xD7A3).contains($0) }) >= 0.85 { return (cp949, "한국어(CP949)") }
        let sjis = encoding(.dosJapanese)
        // 가나가 섞여 있고, 반각 가타카나(오판 신호)가 아니어야 일본어
        if share(sjis, { (0x3040...0x30FF).contains($0) }) >= 0.15,
           share(sjis, { (0xFF61...0xFF9F).contains($0) }) < 0.1 { return (sjis, "일본어(Shift-JIS)") }
        for (enc, label) in [(encoding(.GB_18030_2000), "중국어(GB18030)"), (encoding(.big5), "중국어(Big5)"),
                             (sjis, "일본어(Shift-JIS)"), (cp949, "한국어(CP949)")]
        where share(enc, { (0x4E00...0x9FFF).contains($0) || (0x3000...0x30FF).contains($0)
            || (0xAC00...0xD7A3).contains($0) || (0xFF00...0xFF60).contains($0) }) >= 0.85 {
            return (enc, label)
        }
        return (encoding(.dosLatin1), "서유럽어(CP850)")
    }
}
