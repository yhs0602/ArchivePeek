import AppKit
import SwiftUI
import UniformTypeIdentifiers

// 개발용: ArchivePeek --dump 파일 / --snapshot 파일 출력.png [dark] [너비] [sort]
func dump(_ path: String) {
    let start = Date()
    do {
        let s = Summary(try ArchiveReader.read(URL(fileURLWithPath: path)))
        let i = s.info
        print("\(i.url.lastPathComponent): \(i.format) \(i.methods) 파일 \(s.files) 폴더 \(s.folders) \(i.fileSize) → \(s.totalSize) [\(Int(Date().timeIntervalSince(start) * 1000))ms]")
        for n in s.notes { print("   • \(n.text)") }
        if let c = i.comment { print("   주석: \(c)") }
        if let t = i.textPreview { print("   텍스트: \(t.prefix(60).replacingOccurrences(of: "\n", with: "⏎"))") }
        for e in i.entries.prefix(4) { print("     \(e.path) \(e.size) \(e.packed.map(String.init) ?? "-") \(Format.date(e.modified)) \(e.method ?? "")") }
    } catch { print("\((path as NSString).lastPathComponent): 오류 — \(error.localizedDescription)") }
}

func findOutline(_ v: NSView) -> NSOutlineView? {
    (v as? NSOutlineView) ?? v.subviews.lazy.compactMap(findOutline).first
}

func snapshot(_ args: [String]) throws {
    let c = ArchivePreviewController()
    let width = args.compactMap(Double.init).first ?? 780
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: args.contains("dark") ? .darkAqua : .aqua)
    w.contentView = c.view
    w.setContentSize(NSSize(width: width, height: 620))
    c.show(Summary(try ArchiveReader.read(URL(fileURLWithPath: args[0]))))
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    if args.contains("sort"), let outline = findOutline(c.view) { // 폴더 하나를 접고 크기 내림차순으로 정렬
        outline.collapseItem(outline.item(atRow: 1))
        outline.sortDescriptors = [NSSortDescriptor(key: "size", ascending: false)]
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }
    let frameView = c.view.superview!
    let rep = frameView.bitmapImageRepForCachingDisplay(in: c.view.frame)!
    frameView.cacheDisplay(in: c.view.frame, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[1]))
}

struct GuideView: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "archivebox.fill").font(.system(size: 44)).foregroundStyle(.tint)
            Text("ArchivePeek").font(.title2.bold())
            Text("Finder에서 압축파일을 고르고 스페이스바를 누르면\n내용물이 바로 보입니다. 이 앱은 꺼도 됩니다.")
                .multilineTextAlignment(.center)
            Text("안 보이면 아래 설정에서 ArchivePeek을 켜 주세요.")
                .font(.callout).foregroundStyle(.secondary)
            Button("Quick Look 확장 설정 열기") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences?extensionPointIdentifier=com.apple.quicklook.preview")!)
            }
        }
        .padding(36).frame(width: 420)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    func applicationDidFinishLaunching(_ n: Notification) {
        let w = NSWindow(contentViewController: NSHostingController(rootView: GuideView()))
        w.title = "ArchivePeek"
        w.styleMask = [.titled, .closable]
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
        NSApp.activate()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--dump" {
    args.dropFirst().forEach(dump)
    exit(0) // NSApplication은 화면 서버에 연결하므로 그 전에 끝낸다 (SSH·샌드박스에서도 동작)
}
let app = NSApplication.shared
if args.first == "--snapshot", args.count >= 3 {
    app.setActivationPolicy(.prohibited)
    try snapshot(Array(args.dropFirst()))
} else {
    app.setActivationPolicy(.regular)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
