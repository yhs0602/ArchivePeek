import Foundation

/// ZIP 중앙 디렉터리만 읽는다. 파일 크기와 무관하게 빠르고, 항목별 압축 크기·방식까지 얻는다.
enum ZipDirectory {
    private struct Bytes {
        let d: [UInt8]
        func u16(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        func u64(_ o: Int) -> Int? { Int(exactly: UInt64(u32(o)) | UInt64(u32(o + 4)) << 32) }
    }

    static func read(_ url: URL, into info: inout ArchiveInfo) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        func load(_ offset: Int, _ count: Int) -> Bytes? {
            guard offset >= 0, count >= 0, (try? fh.seek(toOffset: UInt64(offset))) != nil,
                  let d = try? fh.read(upToCount: count), d.count == count else { return nil }
            return Bytes(d: [UInt8](d))
        }

        let fileSize = Int(info.fileSize)
        guard fileSize >= 22 else { return false }
        let tailStart = max(0, fileSize - 65_557)
        guard let tail = load(tailStart, fileSize - tailStart) else { return false }

        // 끝에서부터 EOCD를 찾는다. 주석 길이까지 맞아야 진짜로 본다.
        var eocd = -1
        for o in stride(from: tail.d.count - 22, through: 0, by: -1)
        where tail.d[o] == 0x50 && tail.u32(o) == 0x0605_4B50 && o + 22 + tail.u16(o + 20) <= tail.d.count {
            eocd = o
            break
        }
        guard eocd >= 0 else { return false }

        var directorySize = tail.u32(eocd + 12)
        var directoryEnd = tailStart + eocd
        let commentLength = tail.u16(eocd + 20)
        let comment = Data(tail.d[(eocd + 22)..<(eocd + 22 + commentLength)])

        if let locator = load(directoryEnd - 20, 20), locator.u32(0) == 0x0706_4B50,
           let offset = locator.u64(8), offset < fileSize {
            // 앞에 다른 데이터가 붙은 파일이면 기록된 위치가 어긋나므로 바로 앞도 확인한다
            for candidate in [offset, directoryEnd - 20 - 56] {
                if let r = load(candidate, 56), r.u32(0) == 0x0606_4B50, let size = r.u64(40) {
                    directorySize = size
                    directoryEnd = candidate
                    break
                }
            }
        }
        // 기록된 시작 위치 대신 끝에서 역산한다. crx·자동풀림 exe나 4GB 넘는 비표준 ZIP에서도 맞는다.
        guard directorySize <= 512 << 20, let cd = load(directoryEnd - directorySize, directorySize) else { return false }

        var entries: [Entry] = [], rawNames: [Data] = [], unicodeNames: [Int: String] = [:]
        var methodCounts: [String: Int] = [:]
        var o = 0
        let calendar = Calendar(identifier: .gregorian)
        while o + 46 <= cd.d.count, cd.u32(o) == 0x0201_4B50 {
            let nameLength = cd.u16(o + 28), extraLength = cd.u16(o + 30), noteLength = cd.u16(o + 32)
            let nameStart = o + 46, extraStart = nameStart + nameLength, end = extraStart + extraLength
            guard end + noteLength <= cd.d.count else { break }
            let flags = cd.u16(o + 8)
            var method = cd.u16(o + 10)
            var packed = cd.u32(o + 20), size = cd.u32(o + 24)
            let attributes = cd.u32(o + 38), host = cd.d[o + 5]
            let raw = Data(cd.d[nameStart..<extraStart])
            var entry = Entry(path: "")
            entry.modified = dosDate(cd.u16(o + 14), cd.u16(o + 12), calendar)

            var x = extraStart
            while x + 4 <= end {
                let id = cd.u16(x), length = cd.u16(x + 2), body = x + 4
                guard body + length <= end else { break }
                switch id {
                case 0x0001:
                    var p = body
                    func next() -> Int? {
                        guard p + 8 <= body + length else { return nil }
                        defer { p += 8 }
                        return cd.u64(p)
                    }
                    if size == 0xFFFF_FFFF { size = next() ?? size }
                    if packed == 0xFFFF_FFFF { packed = next() ?? packed }
                case 0x5455 where length >= 5 && cd.d[body] & 1 != 0:
                    entry.modified = Date(timeIntervalSince1970: TimeInterval(Int32(truncatingIfNeeded: cd.u32(body + 1))))
                case 0x7075 where length > 5:
                    unicodeNames[entries.count] = String(bytes: cd.d[(body + 5)..<(body + length)], encoding: .utf8)
                case 0x9901 where length >= 7:
                    method = cd.u16(body + 5)
                default: break
                }
                x = body + length
            }

            let unixType = host == 3 || host == 19 ? (attributes >> 16) & 0xF000 : 0
            entry.isDirectory = raw.last == UInt8(ascii: "/") || (raw.last == UInt8(ascii: "\\") && size == 0)
                || unixType == 0x4000 || (host == 0 && attributes & 0x10 != 0 && size == 0)
            if unixType == 0xA000 { entry.linkTarget = "" }
            entry.size = Int64(size)
            entry.packed = Int64(packed)
            entry.encrypted = flags & 1 != 0
            if !entry.isDirectory {
                let name = methodName(method)
                entry.method = name
                methodCounts[name, default: 0] += 1
            }
            entries.append(entry)
            rawNames.append(raw)
            o = end + noteLength
        }
        guard !entries.isEmpty || directorySize == 0 else { return false }

        let decoded = NameDecoder.decode(rawNames)
        for i in entries.indices {
            entries[i].path = unicodeNames[i]?.precomposedStringWithCanonicalMapping ?? decoded.names[i]
        }
        info.entries = entries
        info.format = "ZIP"
        info.nameEncoding = decoded.encoding
        info.methods = methodCounts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
        if !comment.isEmpty {
            let text = NameDecoder.decode([comment]).names[0].trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
            info.comment = text.isEmpty ? nil : text
        }
        if o < directorySize { info.warning = "목록 일부가 손상되어 읽은 데까지만 표시" }
        return true
    }

    private static func dosDate(_ date: Int, _ time: Int, _ calendar: Calendar) -> Date? {
        guard date > 0x21 else { return nil } // 0 또는 1980-01-01은 '날짜 없음'
        return calendar.date(from: DateComponents(year: 1980 + (date >> 9), month: (date >> 5) & 15, day: date & 31,
                                                  hour: time >> 11, minute: (time >> 5) & 63, second: (time & 31) * 2))
    }

    private static func methodName(_ m: Int) -> String {
        switch m {
        case 0: "무압축"
        case 8: "Deflate"
        case 9: "Deflate64"
        case 12: "BZip2"
        case 14: "LZMA"
        case 20, 93: "Zstandard"
        case 95: "XZ"
        case 98: "PPMd"
        case 99: "AES"
        default: "방식 #\(m)"
        }
    }
}
