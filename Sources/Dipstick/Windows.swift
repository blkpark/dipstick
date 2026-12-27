import AppKit
import WebKit

/// The app has no menu bar, so its windows answer the usual keys themselves.
class AppWindow: NSWindow {
    var onReload: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
            // Asked this way a Korean keyboard answers "w" too, not "ㅈ".
            switch event.characters(byApplyingModifiers: .command) {
            case "w": performClose(nil); return true
            case "r": if let onReload { onReload(); return true }
            case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { performClose(nil) }
}

/// The dashboard: the CLI's self-contained page in a window of the app. It is
/// written anew with every reading while open, and dropped when closed.
final class Dashboard: NSObject, NSWindowDelegate {
    private var window: AppWindow?
    private var page: WKWebView?
    private var busy = false, stale = false
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("dipstick-dashboard.html")
    var isOpen: Bool { window != nil }

    func open(title: String, reload: @escaping () -> Void) {
        if window == nil {
            let w = AppWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 420, height: 360)
            w.delegate = self
            w.center()
            w.setFrameAutosaveName("dipstick-dashboard")
            let setup = WKWebViewConfiguration()
            setup.defaultWebpagePreferences.allowsContentJavaScript = false      // the page has none
            setup.websiteDataStore = .nonPersistent()
            let v = WKWebView(frame: .zero, configuration: setup)
            v.underPageBackgroundColor = .windowBackgroundColor
            w.contentView = v
            (window, page) = (w, v)
        }
        window?.title = title
        window?.onReload = reload
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        update()
    }

    func update(title: String? = nil) {
        guard isOpen else { return }
        if let title { window?.title = title }
        if busy { stale = true; return }
        busy = true
        let file = file
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let made = CLI.run(["--html", file.path]) != nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                if self.stale { self.stale = false; return self.update() }
                guard let page = self.page else { return }
                if !made {
                    page.loadHTMLString("<body style='font:14px -apple-system;padding:40px;color:gray'>dipstick --html failed</body>", baseURL: nil)
                } else if page.url?.lastPathComponent == file.lastPathComponent {
                    page.reload()                 // keeps the place in the page
                } else {
                    page.loadFileURL(file, allowingReadAccessTo: file)
                }
            }
        }
    }

    func windowWillClose(_ note: Notification) {
        window?.contentView = nil
        (window, page) = (nil, nil)
        try? FileManager.default.removeItem(at: file)
    }
}
