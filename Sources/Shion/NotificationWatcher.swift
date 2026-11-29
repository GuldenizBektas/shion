import Cocoa
import ApplicationServices

/// Reads macOS notification banners through Accessibility. Claude posts a banner when a reply
/// finishes or needs input while its window is in the background, which is exactly when its own
/// UI updates lag. Only banners posted by the Claude app are used.
final class NotificationWatcher {
    static let ncBundle = "com.apple.notificationcenterui"

    private let queue = DispatchQueue(label: "shion.nc", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var seen = Set<String>()
    var onBanner: ((_ texts: [String]) -> Void)?

    func start() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 0.7, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    private func tick() {
        guard AXIsProcessTrusted(),
              let nc = NSRunningApplication.runningApplications(withBundleIdentifier: Self.ncBundle).first else { return }
        let root = AXUIElementCreateApplication(nc.processIdentifier)
        let windows = (Self.attr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        var current = Set<String>()
        for w in windows {
            var texts: [String] = []
            var nodes = 0
            collect(w, 0, &texts, &nodes)
            guard texts.contains(where: { $0.hasPrefix("Claude, ") }) else { continue }
            let key = texts.joined(separator: "|")
            current.insert(key)
            if !seen.contains(key) { onBanner?(texts) }
        }
        seen = current
    }

    private func collect(_ e: AXUIElement, _ depth: Int, _ out: inout [String], _ nodes: inout Int) {
        nodes += 1
        guard depth < 20, nodes < 400 else { return }
        for a in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
            if let s = Self.attr(e, a) as? String, !s.isEmpty, !out.contains(s) { out.append(s) }
        }
        for c in (Self.attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { collect(c, depth + 1, &out, &nodes) }
    }

    private static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
}
