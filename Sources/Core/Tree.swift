import Foundation

enum Kind: Int, CaseIterable {
    case image, video, audio, document, code, binary, archive, other

    var label: String {
        ["이미지", "동영상", "오디오", "문서", "코드·텍스트", "앱·바이너리", "압축파일", "기타"][rawValue]
    }

    private static let table: [String: Kind] = {
        let groups: [(Kind, String)] = [
            (.image, "jpg jpeg png gif webp heic heif avif bmp tif tiff svg ico icns psd ai raw cr2 cr3 nef arw dng tga dds exr hdr xcf car"),
            (.video, "mp4 mov mkv avi wmv webm m4v flv mpg mpeg ts m2ts 3gp ogv"),
            (.audio, "mp3 wav flac aac m4a ogg opus wma aiff aif caf mid midi"),
            (.document, "pdf doc docx xls xlsx ppt pptx hwp hwpx pages numbers key odt ods odp rtf epub mobi ttf otf woff woff2 ttc"),
            (.code, "txt md markdown log csv tsv json jsonl xml yml yaml toml ini cfg conf plist strings html htm css scss less js mjs cjs jsx tsx vue svelte swift m mm c h cc cpp hpp cs java kt kts gradle py pyi ipynb rb go rs php pl lua r sql sh bash zsh ps1 bat cmd tex srt vtt smi ass lock map properties gitignore dockerfile make cmake glsl metal wgsl proto smali"),
            (.binary, "exe msi dll so dylib a o lib sys bin dat class dex wasm app dmg iso img pyc node jnilib pdb onnx pt pth safetensors gguf db sqlite pck pak arsc"),
            (.archive, "zip rar 7z tar gz tgz bz2 xz zst lz4 lzma alz egg cab jar war apk ipa whl aar deb rpm pkg cbz cbr"),
        ]
        var t: [String: Kind] = [:]
        for (kind, list) in groups { for e in list.split(separator: " ") { t[String(e)] = kind } }
        return t
    }()

    static func of(_ name: String) -> Kind { table[(name as NSString).pathExtension.lowercased()] ?? .other }
}

final class Node {
    let name: String
    var entry: Entry?
    var isDirectory: Bool
    var childMap: [String: Node] = [:]
    var children: [Node] = []
    var size: Int64 = 0
    var packed: Int64?
    var modified: Date?
    var fileCount = 0
    var encrypted = false

    init(_ name: String, isDirectory: Bool) {
        self.name = name
        self.isDirectory = isDirectory
    }

    func aggregate() {
        children = Array(childMap.values)
        childMap = [:]
        if children.isEmpty, !isDirectory {
            size = entry?.size ?? 0
            packed = entry?.packed
            modified = entry?.modified
            encrypted = entry?.encrypted ?? false
            fileCount = 1
            return
        }
        isDirectory = true
        for c in children {
            c.aggregate()
            size += c.size
            if let p = c.packed { packed = (packed ?? 0) + p }
            if let m = c.modified { modified = max(modified ?? m, m) }
            fileCount += c.fileCount
            encrypted = encrypted || c.encrypted
        }
        if modified == nil { modified = entry?.modified }
    }

    func sort(by less: (Node, Node) -> Bool) {
        children.sort(by: less)
        for c in children where c.isDirectory { c.sort(by: less) }
    }
}

struct Note: Identifiable {
    enum Level { case info, warning }
    let id = UUID()
    var icon: String
    var text: String
    var level = Level.info
}

/// 화면에 필요한 값을 한 번에 계산해 둔다.
struct Summary {
    let info: ArchiveInfo
    let root = Node("", isDirectory: true)
    var totalSize: Int64 = 0
    var files = 0
    var folders = 0
    var newest: Date?
    var kinds: [(kind: Kind, size: Int64, count: Int)] = []
    var notes: [Note] = []
    var hasPacked = false

    init(_ info: ArchiveInfo) {
        self.info = info
        var macJunk = 0, unsafePaths = 0, encryptedFiles = 0
        var bySize = [Int64](repeating: 0, count: Kind.allCases.count)
        var byCount = [Int](repeating: 0, count: Kind.allCases.count)

        for var e in info.entries {
            if !e.path.contains("/"), e.path.contains("\\") { e.path = e.path.replacingOccurrences(of: "\\", with: "/") }
            let parts = e.path.split(separator: "/").filter { $0 != "." }.map(String.init)
            if e.path.hasPrefix("/") || parts.contains("..") { unsafePaths += 1 }
            guard let last = parts.last else { continue }
            if parts[0] == "__MACOSX" || last == ".DS_Store" || last.hasPrefix("._") { macJunk += 1; continue }

            var node = root
            for (i, part) in parts.enumerated() {
                let leaf = i == parts.count - 1
                if let next = node.childMap[part] {
                    node = next
                } else {
                    let next = Node(part, isDirectory: !leaf || e.isDirectory)
                    node.childMap[part] = next
                    node = next
                }
            }
            // tar에 같은 경로가 여러 번 있으면 마지막 것이 실제로 풀린다
            node.entry = e
        }
        root.aggregate()
        root.sort { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }

        var stack = root.children
        while let n = stack.popLast() {
            if n.isDirectory { folders += 1; stack.append(contentsOf: n.children); continue }
            files += 1
            if n.encrypted { encryptedFiles += 1 }
            let k = Kind.of(n.name).rawValue
            bySize[k] += n.size
            byCount[k] += 1
        }
        totalSize = root.size
        newest = root.modified
        hasPacked = root.packed != nil && !info.isSingleStream
        kinds = Kind.allCases.compactMap { byCount[$0.rawValue] > 0 ? ($0, bySize[$0.rawValue], byCount[$0.rawValue]) : nil }

        if let f = info.partialFraction {
            notes.append(Note(icon: "hourglass", text: "큰 파일이라 앞 \(Int(f * 100))%까지만 읽음", level: .warning))
        }
        if let w = info.warning { notes.append(Note(icon: "exclamationmark.triangle.fill", text: w, level: .warning)) }
        if info.headerEncrypted {
            notes.append(Note(icon: "lock.fill", text: "파일 목록까지 암호화됨 — 암호 없이는 볼 수 없음", level: .warning))
        } else if encryptedFiles > 0 {
            notes.append(Note(icon: "lock.fill", text: encryptedFiles == files ? "암호 필요" : "\(encryptedFiles)개 파일에 암호 필요", level: .warning))
        }
        if unsafePaths > 0 {
            notes.append(Note(icon: "exclamationmark.shield.fill", text: "폴더 밖으로 풀리는 위험 경로 \(unsafePaths)개", level: .warning))
        }
        if totalSize > 1 << 30, info.fileSize > 0, totalSize / info.fileSize > 200 {
            notes.append(Note(icon: "exclamationmark.triangle.fill", text: "압축률이 비정상적으로 높음 (압축 폭탄 주의)", level: .warning))
        }
        if !info.isSingleStream, info.partialFraction == nil, !root.children.isEmpty {
            if root.children.count == 1 {
                let only = root.children[0]
                notes.append(Note(icon: only.isDirectory ? "folder" : "doc", text: only.isDirectory ? "폴더 하나로 묶여 있음" : "파일 하나만 들어 있음"))
            } else {
                notes.append(Note(icon: "square.grid.2x2", text: "최상위 항목 \(root.children.count)개 (묶는 폴더 없음)"))
            }
        }
        if let e = info.nameEncoding { notes.append(Note(icon: "character.bubble", text: "파일명 인코딩: \(e)")) }
        if macJunk > 0 { notes.append(Note(icon: "eye.slash", text: "macOS 부가 파일 \(macJunk)개 숨김")) }
    }
}

enum Format {
    static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    static func count(_ n: Int) -> String { n.formatted(.number.locale(Locale(identifier: "ko_KR"))) }
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "yyyy. M. d. HH:mm"
        return f
    }()
    static func date(_ d: Date?) -> String { d.map(dateFormatter.string) ?? "—" }
    /// 원본 대비 줄어든 비율
    static func saved(_ packed: Int64?, _ size: Int64) -> String {
        guard let packed, size > 0 else { return "—" }
        return "\(max(0, Int(((1 - Double(packed) / Double(size)) * 100).rounded())))%"
    }
}
