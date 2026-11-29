import Cocoa
import ApplicationServices

/// Polls the Claude desktop app's accessibility tree. Sidebar session buttons carry status
/// suffixes ("… Running", "… Awaiting input", "… Unread response"), which is how chats and
/// Cowork sessions are tracked. Only button labels are read, never message text.
final class ClaudeAppWatcher {
    static let bundleID = "com.anthropic.claudefordesktop"

    private let queue = DispatchQueue(label: "shion.ax", qos: .utility)
    private let report: (DesktopSnapshot) -> Void
    private var timer: DispatchSourceTimer?
    private var pid: pid_t = 0
    private var root: AXUIElement?
    /// Sidebar buttons by session title, from the latest scan (used to open a session).
    private var buttons: [String: AXUIElement] = [:]
    private var nodes = 0

    /// Trailing tags the sidebar appends to titles. Status words are listed first.
    private static let statusSuffixes: [(String, DesktopItem.Status)] = [
        (" Running", .running),
        (" Awaiting input", .awaiting),
        (" Unread response", .unread),
        (" Failed", .failed),
        (" Error", .failed),
    ]
    private static let tagSuffixes = [
        " Includes an artifact", " Artifact", " One-time", " Hourly", " Daily", " Weekly", " Monthly",
    ]

    init(report: @escaping (DesktopSnapshot) -> Void) {
        self.report = report
    }

    func start() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1.5, leeway: .milliseconds(300))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    /// Brings Claude forward and opens the sidebar session with this title.
    func open(title: String) {
        queue.async { [weak self] in
            guard let self else { return }
            DispatchQueue.main.sync { Self.activateClaude() }
            if let b = self.buttons[title] {
                AXUIElementPerformAction(b, kAXPressAction as CFString)
            }
        }
    }

    static func activateClaude() {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?
            .activate(options: [.activateAllWindows])
    }

    // MARK: Scanning

    private var lastDebug = ""
    private var lastStop = false
    private func debug(_ msg: @autoclosure () -> String) {
        guard DebugLog.enabled else { return }
        let msg = msg()
        guard msg != lastDebug else { return }
        lastDebug = msg
        DebugLog.write(msg)
    }

    private func tick() {
        if !AXIsProcessTrusted() { debug("AX not trusted") }
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first,
              !app.isTerminated else {
            root = nil
            report(DesktopSnapshot(items: nil, stopVisible: false, currentTitle: nil))
            return
        }
        if app.processIdentifier != pid || root == nil {
            pid = app.processIdentifier
            let r = AXUIElementCreateApplication(pid)
            // Electron only builds its web accessibility tree when asked to.
            AXUIElementSetAttributeValue(r, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            root = r
            return  // give Chromium a moment to build the tree
        }

        // Claude's AXWindows is often empty; fall back to the main / focused window.
        var windows = (Self.attr(root!, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        var via = "windows"
        if windows.isEmpty {
            for a in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
                if let w = Self.attr(root!, a), CFGetTypeID(w) == AXUIElementGetTypeID() {
                    windows = [w as! AXUIElement]; via = a; break
                }
            }
        }
        guard !windows.isEmpty else {
            // Often transient (window switching, Spaces): skip this scan rather than forget state.
            debug("Claude has no AX windows")
            return
        }

        var labels: [(String, AXUIElement)] = []
        nodes = 0
        for w in windows { collectButtons(w, depth: 0, into: &labels) }

        var items: [DesktopItem] = []
        var map: [String: AXUIElement] = [:]
        var stop = false
        var current: String?
        for (label, el) in labels {
            if label.hasPrefix("Stop response") { stop = true; continue }
            // In-progress tool steps look like "Adapting the design for mobile running".
            if label.hasSuffix(" running") { stop = true; continue }
            if label.hasSuffix(", rename session") {
                current = String(label.dropLast(", rename session".count))
                continue
            }
            let (title, status) = Self.parse(label)
            guard !title.isEmpty else { continue }
            items.append(DesktopItem(title: title, status: status))
            if map[title] == nil { map[title] = el }
        }
        buttons = map
        if DebugLog.enabled {
            // Dump all labels when a reply stops, or on request (touch ~/.shion/dump-request).
            let dump = (Paths.dir as NSString).appendingPathComponent("dump-request")
            let stopped = lastStop && !stop
            if stopped || FileManager.default.fileExists(atPath: dump) {
                try? FileManager.default.removeItem(atPath: dump)
                debug("DUMP " + labels.map { String($0.0.prefix(70)) }.joined(separator: " ¦ "))
            }
            let tracked = items.filter { $0.status != .none }.map { "\($0.status)" }
            debug("via=\(via) windows=\(windows.count) nodes=\(nodes) buttons=\(labels.count) stop=\(stop) current=\(current != nil) statuses=\(tracked.sorted())")
        }
        lastStop = stop
        report(DesktopSnapshot(items: items, stopVisible: stop, currentTitle: current))
    }

    private func collectButtons(_ e: AXUIElement, depth: Int, into out: inout [(String, AXUIElement)]) {
        nodes += 1
        guard depth < 80, nodes < 30_000 else { return }
        if (Self.attr(e, kAXRoleAttribute) as? String) == kAXButtonRole as String {
            let title = Self.attr(e, kAXTitleAttribute) as? String ?? ""
            let label = title.isEmpty ? (Self.attr(e, kAXDescriptionAttribute) as? String ?? "") : title
            if !label.isEmpty { out.append((label, e)) }
        }
        for c in (Self.attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
            collectButtons(c, depth: depth + 1, into: &out)
        }
    }

    /// "Foo Weekly Unread response" → ("Foo", .unread); "Bar Awaiting input Includes an artifact" → ("Bar", .awaiting)
    static func parse(_ label: String) -> (String, DesktopItem.Status) {
        var s = label.trimmingCharacters(in: .whitespaces)
        var status = DesktopItem.Status.none
        var changed = true
        while changed {
            changed = false
            for (suffix, st) in statusSuffixes where s.hasSuffix(suffix) {
                if status == .none { status = st }
                s.removeLast(suffix.count)
                changed = true
            }
            for suffix in tagSuffixes where s.hasSuffix(suffix) {
                s.removeLast(suffix.count)
                changed = true
            }
        }
        if s.hasPrefix("(ARCHIVED)") { s.removeFirst("(ARCHIVED)".count) }
        return (s.trimmingCharacters(in: .whitespaces), status)
    }

    private static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
}
