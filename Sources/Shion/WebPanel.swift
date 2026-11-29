import Cocoa
import WebKit

/// Borderless floating panel used for Shion's bubbles, input cards and session list.
final class OverlayPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false  // the design draws its own hard pixel shadows
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
    }
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// A transparent web view rendering Resources/ui/ui.html (the Claude Design components).
/// `render` sends a state dictionary; the page answers with its size and with clicks.
final class WebPanel: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let panel = OverlayPanel()
    private let web: WKWebView
    private var ready = false
    private var pendingJSON: String?
    private var lastJSON: String?
    private(set) var contentSize: NSSize = .zero
    private(set) var isVisible = false
    /// True once the page has reported the size of the latest render.
    private(set) var isSized = false

    /// Called with the content size after each render.
    var onSize: ((NSSize) -> Void)?
    /// Called with (action, sessionID) for clicks: "open", "dismiss".
    var onAction: ((String, String?) -> Void)?

    init(interactive: Bool) {
        let config = WKWebViewConfiguration()
        let controller = WKUserContentController()
        config.userContentController = controller
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 10, height: 10), configuration: config)
        super.init()
        controller.add(self, name: "shion")
        web.setValue(false, forKey: "drawsBackground")
        web.underPageBackgroundColor = .clear
        web.navigationDelegate = self
        web.autoresizingMask = [.width, .height]
        panel.contentView = web
        // Bubbles are informational: let clicks fall through to whatever is underneath.
        panel.ignoresMouseEvents = !interactive

        if let dir = Bundle.main.resourceURL?.appendingPathComponent("ui") {
            web.loadFileURL(dir.appendingPathComponent("ui.html"), allowingReadAccessTo: dir)
        }
    }

    func render(_ state: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return }
        if json == lastJSON && isVisible { return }  // avoid replaying the pop-in animation
        lastJSON = json
        isVisible = true
        isSized = false
        if ready { web.evaluateJavaScript("render(\(json))") } else { pendingJSON = json }
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        lastJSON = nil
        panel.orderOut(nil)
    }

    func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            ready = true
            if let json = pendingJSON {
                pendingJSON = nil
                web.evaluateJavaScript("render(\(json))")
            }
        case "size":
            let w = (body["w"] as? NSNumber)?.doubleValue ?? 0
            let h = (body["h"] as? NSNumber)?.doubleValue ?? 0
            contentSize = NSSize(width: w, height: h)
            isSized = true
            if isVisible { onSize?(contentSize) }
        default:
            onAction?(type, body["id"] as? String)
        }
    }
}
