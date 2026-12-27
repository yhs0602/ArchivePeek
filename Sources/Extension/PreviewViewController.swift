import AppKit
import QuickLookUI

@objc(PreviewViewController)
final class PreviewViewController: NSViewController, QLPreviewingController {
    private let content = ArchivePreviewController()

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 780, height: 620))
        addChild(content)
        content.view.frame = view.bounds
        content.view.autoresizingMask = [.width, .height]
        view.addSubview(content.view)
        preferredContentSize = NSSize(width: 780, height: 620)
    }

    func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let scoped = url.startAccessingSecurityScopedResource()
            let result = Result { Summary(try ArchiveReader.read(url)) }
            if scoped { url.stopAccessingSecurityScopedResource() }
            DispatchQueue.main.async {
                switch result {
                case .success(let summary):
                    self.content.show(summary)
                    handler(nil)
                case .failure(let error):
                    handler(error)
                }
            }
        }
    }
}
