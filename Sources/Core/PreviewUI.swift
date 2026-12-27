import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 상단 요약

private extension Kind {
    var color: Color {
        func rgb(_ v: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        }
        let pairs: [(Int, Int)] = [(0x257DE0, 0x338CED), (0xF47230, 0xE76624), (0x00B894, 0x00A888), (0xF2A600, 0xD28E05),
                                   (0xEE7FAC, 0xE24D8B), (0x008A17, 0x0AAC23), (0x6A4CE2, 0x9887EF), (0x9A9A9A, 0x7C7C7C)]
        let (light, dark) = pairs[rawValue]
        return Color(nsColor: NSColor(name: nil) {
            rgb($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        var points: [CGPoint] = []
        for s in subviews {
            let size = s.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + row))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? 10_000, subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (s, p) in zip(subviews, arrange(bounds.width, subviews).points) {
            s.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y),
                    proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

private struct HeaderView: View {
    let summary: Summary
    private var info: ArchiveInfo { summary.info }

    private var subtitle: String {
        var parts = [info.format]
        if !info.methods.isEmpty { parts.append(info.methods.prefix(3).joined(separator: ", ")) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var stats: [(String, String)] {
        let more = info.partialFraction == nil ? "" : "+"
        var s = [("압축 크기", Format.bytes(info.fileSize))]
        guard !info.headerEncrypted || summary.files > 0 else { return s }
        s.append(("풀었을 때", Format.bytes(summary.totalSize) + more))
        if info.partialFraction == nil, summary.totalSize > 0 {
            s.append(("절약", Format.saved(info.fileSize, summary.totalSize)))
        }
        if !info.isSingleStream {
            s.append(("파일", Format.count(summary.files) + more))
            s.append(("폴더", Format.count(summary.folders) + more))
        }
        if summary.newest != nil { s.append(("최근 수정", Format.date(summary.newest))) }
        return s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: info.url.pathExtension) ?? .archive))
                    .resizable().frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(info.url.lastPathComponent.precomposedStringWithCanonicalMapping)
                        .font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            FlowLayout(spacing: 22) {
                ForEach(stats, id: \.0) { label, value in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(label).font(.caption).foregroundStyle(.secondary)
                        Text(value).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if summary.kinds.count > 1, summary.totalSize > 0 { composition }
            if !summary.notes.isEmpty {
                FlowLayout {
                    ForEach(summary.notes) { note in
                        Label {
                            Text(note.text).lineLimit(2)
                        } icon: {
                            Image(systemName: note.icon).foregroundStyle(note.level == .warning ? Color.orange : .secondary)
                        }
                        .font(.caption)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(note.level == .warning ? AnyShapeStyle(Color.orange.opacity(0.15)) : AnyShapeStyle(.quaternary.opacity(0.6)),
                                    in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
            if let comment = info.comment {
                Text(comment).font(.caption).foregroundStyle(.secondary).lineLimit(3).help(comment)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var composition: some View {
        let shown = summary.kinds.filter { $0.size > 0 }
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let usable = geo.size.width - CGFloat(max(0, shown.count - 1)) * 2
                HStack(spacing: 2) {
                    ForEach(shown, id: \.kind) { k in
                        k.kind.color
                            .frame(width: max(1, usable * CGFloat(k.size) / CGFloat(summary.totalSize)))
                            .help("\(k.kind.label) · \(Format.count(k.count))개 · \(Format.bytes(k.size))")
                    }
                }
                .frame(width: geo.size.width, alignment: .leading)
                .clipShape(Capsule())
            }
            .frame(height: 8)
            FlowLayout(spacing: 12) {
                ForEach(shown, id: \.kind) { k in
                    HStack(spacing: 4) {
                        Circle().fill(k.kind.color).frame(width: 7, height: 7)
                        Text("\(k.kind.label) \(Format.count(k.count))개").font(.caption)
                        Text(Format.bytes(k.size)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - 전체 화면

final class ArchivePreviewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private let outline = NSOutlineView()
    private var summary: Summary?
    private var icons: [String: NSImage] = [:]
    private var header: NSHostingController<HeaderView>?
    private var headerHeight: NSLayoutConstraint?

    private enum Column: String, CaseIterable {
        case name, size, packed, saved, modified
        var title: String {
            switch self {
            case .name: "이름"
            case .size: "크기"
            case .packed: "압축 후"
            case .saved: "절약"
            case .modified: "수정일"
            }
        }
        var width: CGFloat {
            switch self {
            case .name: 280
            case .size, .packed: 84
            case .saved: 54
            case .modified: 130
            }
        }
    }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 780, height: 620))
    }

    func show(_ summary: Summary) {
        self.summary = summary
        view.subviews.forEach { $0.removeFromSuperview() }

        let headerController = NSHostingController(rootView: HeaderView(summary: summary))
        headerController.safeAreaRegions = [] // 제목 막대 여백은 아래 제약이 처리한다
        headerController.sizingOptions = [] // 높이는 viewWillLayout에서 너비에 맞춰 정한다
        let header = headerController.view
        self.header = headerController
        let height = header.heightAnchor.constraint(equalToConstant: 150)
        headerHeight = height
        let separator = NSBox()
        separator.boxType = .separator

        let body: NSView
        if let text = summary.info.textPreview {
            body = textView(text)
        } else if summary.root.children.isEmpty {
            let empty = NSHostingView(rootView: ContentUnavailableView(
                summary.info.headerEncrypted ? "목록이 암호화되어 있습니다" : "비어 있는 압축파일입니다",
                systemImage: summary.info.headerEncrypted ? "lock.fill" : "archivebox"))
            empty.sizingOptions = []
            body = empty
        } else {
            body = listView(summary)
        }
        // Quick Look 패널은 반투명이라 배경을 직접 깔아야 글자가 또렷하다
        let background = NSBox()
        background.boxType = .custom
        background.borderWidth = 0
        background.fillColor = .textBackgroundColor
        for v in [background, header, separator, body] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        NSLayoutConstraint.activate([
            height,
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            separator.topAnchor.constraint(equalTo: header.bottomAnchor),
            body.topAnchor.constraint(equalTo: separator.bottomAnchor),
            body.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            background.topAnchor.constraint(equalTo: view.topAnchor),
            background.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ] + [background, header, separator, body].flatMap {
            [$0.leadingAnchor.constraint(equalTo: view.leadingAnchor), $0.trailingAnchor.constraint(equalTo: view.trailingAnchor)]
        })
    }

    override func viewWillLayout() {
        super.viewWillLayout()
        guard let header, view.bounds.width > 0 else { return }
        let fitting = header.sizeThatFits(in: CGSize(width: view.bounds.width, height: 10_000)).height
        headerHeight?.constant = min(ceil(fitting), view.bounds.height * 0.6)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if let visible = outline.enclosingScrollView?.contentSize.width, visible != fittedWidth {
            fittedWidth = visible
            outline.sizeToFit()
        }
    }
    private var fittedWidth: CGFloat = 0

    private func textView(_ text: String) -> NSView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.isEditable = false
        tv.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        tv.textContainerInset = NSSize(width: 10, height: 10)
        tv.string = text
        return scroll
    }

    private func listView(_ summary: Summary) -> NSView {
        for c in Column.allCases where summary.hasPacked || (c != .packed && c != .saved) {
            let col = NSTableColumn(identifier: .init(c.rawValue))
            col.title = c.title
            col.width = c.width
            col.minWidth = c == .name ? 160 : 44
            col.resizingMask = c == .name ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            col.sortDescriptorPrototype = NSSortDescriptor(key: c.rawValue, ascending: c == .name)
            if c != .name { col.headerCell.alignment = .right }
            outline.addTableColumn(col)
            if c == .name { outline.outlineTableColumn = col }
        }
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outline.usesAlternatingRowBackgroundColors = true
        outline.rowHeight = 22
        outline.style = .fullWidth
        outline.dataSource = self
        outline.delegate = self
        outline.allowsMultipleSelection = true
        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        outline.reloadData()
        expandInitially(summary.root)
        return scroll
    }

    /// 화면이 너무 길어지지 않는 선에서 위 단계부터 펼친다.
    private func expandInitially(_ root: Node) {
        var level = root.children, visible = level.count
        while !level.isEmpty {
            let next = level.filter(\.isDirectory)
            let added = next.reduce(0) { $0 + $1.children.count }
            guard added > 0, visible + added <= 40 || (level.count == 1 && added <= 2000) else { return }
            next.forEach { outline.expandItem($0) }
            visible += added
            level = next.flatMap(\.children)
        }
    }

    // MARK: 데이터

    func outlineView(_ v: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        ((item as? Node) ?? summary?.root)?.children.count ?? 0
    }
    func outlineView(_ v: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? Node) ?? summary!.root).children[index]
    }
    func outlineView(_ v: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? Node)?.children.isEmpty == false
    }

    func outlineView(_ v: NSOutlineView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        guard let d = v.sortDescriptors.first, let key = Column(rawValue: d.key ?? "") else { return }
        func ratio(_ n: Node) -> Double { n.size > 0 ? 1 - Double(n.packed ?? n.size) / Double(n.size) : -.infinity }
        func order(_ a: Node, _ b: Node) -> ComparisonResult {
            func cmp<T: Comparable>(_ x: T, _ y: T) -> ComparisonResult { x < y ? .orderedAscending : x > y ? .orderedDescending : .orderedSame }
            switch key {
            case .name: return a.name.localizedStandardCompare(b.name)
            case .size: return cmp(a.size, b.size)
            case .packed: return cmp(a.packed ?? 0, b.packed ?? 0)
            case .saved: return cmp(ratio(a), ratio(b))
            case .modified: return cmp(a.modified ?? .distantPast, b.modified ?? .distantPast)
            }
        }
        summary?.root.sort { a, b in
            if key == .name, a.isDirectory != b.isDirectory { return a.isDirectory }
            let r = order(a, b)
            return d.ascending ? r == .orderedAscending : r == .orderedDescending
        }
        v.reloadData()
    }

    // MARK: 셀

    func outlineView(_ v: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        guard let n = item as? Node, let column, let key = Column(rawValue: column.identifier.rawValue) else { return nil }
        let cell = v.makeView(withIdentifier: column.identifier, owner: nil) as? NSTableCellView ?? makeCell(key)
        let label = cell.textField!
        switch key {
        case .name:
            var name = n.name
            if n.isDirectory { name += "  (\(Format.count(n.fileCount)))" }
            if let link = n.entry?.linkTarget, !n.isDirectory { name += link.isEmpty ? "  ↪" : "  → \(link)" }
            if n.encrypted, !n.isDirectory { name += "  🔒" }
            label.stringValue = name
            cell.toolTip = n.entry?.path ?? n.name
            cell.imageView?.image = icon(n)
        case .size: label.stringValue = Format.bytes(n.size)
        case .packed:
            label.stringValue = n.packed.map(Format.bytes) ?? "—"
            cell.toolTip = n.entry?.method
        case .saved: label.stringValue = Format.saved(n.packed, n.size)
        case .modified: label.stringValue = Format.date(n.modified)
        }
        return cell
    }

    private func icon(_ n: Node) -> NSImage {
        let ext = (n.name as NSString).pathExtension.lowercased()
        let key = n.isDirectory && ext != "app" ? "/" : ext
        if let i = icons[key] { return i }
        let type: UTType = key == "/" ? .folder : (UTType(filenameExtension: ext) ?? .data)
        let image = NSWorkspace.shared.icon(for: type)
        icons[key] = image
        return image
    }

    private func makeCell(_ key: Column) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = .init(key.rawValue)
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = key == .name ? .byTruncatingMiddle : .byClipping
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.addSubview(label)
        cell.textField = label
        var constraints = [label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                           label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2)]
        if key == .name {
            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(image)
            cell.imageView = image
            constraints += [image.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                            image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                            image.widthAnchor.constraint(equalToConstant: 16), image.heightAnchor.constraint(equalToConstant: 16),
                            label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 5)]
        } else {
            label.alignment = .right
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            label.textColor = .secondaryLabelColor
            constraints.append(label.leadingAnchor.constraint(equalTo: cell.leadingAnchor))
        }
        NSLayoutConstraint.activate(constraints)
        return cell
    }
}
