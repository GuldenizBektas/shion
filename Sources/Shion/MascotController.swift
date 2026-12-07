import Cocoa
import WebKit

/// Docked to a screen edge (hides there), or placed freely anywhere.
enum Edge: String { case left, right, free }

/// Persisted user preferences.
enum Prefs {
    private static let d = UserDefaults.standard

    static var edge: Edge {
        get { Edge(rawValue: d.string(forKey: "edge") ?? "") ?? .right }
        set { d.set(newValue.rawValue, forKey: "edge") }
    }
    /// 0 = bottom of the usable screen area, 1 = top.
    static var yFraction: CGFloat {
        get { d.object(forKey: "yFraction") as? CGFloat ?? 0.25 }
        set { d.set(newValue, forKey: "yFraction") }
    }
    /// Window origin when `edge == .free`.
    static var freeOrigin: NSPoint {
        get { NSPoint(x: d.double(forKey: "freeX"), y: d.double(forKey: "freeY")) }
        set { d.set(newValue.x, forKey: "freeX"); d.set(newValue.y, forKey: "freeY") }
    }
    static var screenName: String? {
        get { d.string(forKey: "screenName") }
        set { d.set(newValue, forKey: "screenName") }
    }
    static var size: CGFloat {
        get { d.object(forKey: "size") as? CGFloat ?? 120 }
        set { d.set(newValue, forKey: "size") }
    }
    static var sound: Bool {
        get { d.object(forKey: "sound") as? Bool ?? true }
        set { d.set(newValue, forKey: "sound") }
    }
}

/// Borderless, non-activating, always-on-top panel that may sit partly off-screen.
final class MascotPanel: NSPanel {
    init(size: CGFloat) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: size, height: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isMovable = false
    }
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Transparent layer above the web view that turns mouse input into click / drag / hover.
final class InputView: NSView {
    var onClick: (() -> Void)?
    var onDragStart: (() -> Void)?
    var onDrag: ((NSPoint) -> Void)?
    var onDragEnd: (() -> Void)?
    var onHover: ((Bool) -> Void)?

    private var downAt: NSPoint?
    private var dragging = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    override func mouseDown(with event: NSEvent) {
        downAt = NSEvent.mouseLocation
        dragging = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = downAt else { return }
        let p = NSEvent.mouseLocation
        if !dragging, hypot(p.x - start.x, p.y - start.y) > 4 {
            dragging = true
            onDragStart?()
        }
        if dragging {
            onDrag?(NSPoint(x: p.x - start.x, y: p.y - start.y))
            downAt = p
        }
    }
    override func mouseUp(with event: NSEvent) {
        if dragging { onDragEnd?() } else { onClick?() }
        downAt = nil
        dragging = false
    }
}

/// Small pixel-art ✕ shown on hover; hides Shion until Claude has something to say.
final class CloseBadge: NSView {
    var onClick: (() -> Void)?
    private var pressed = false

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let u: CGFloat = 2  // one "pixel"
        let ink = NSColor(srgbRed: 0x16/255, green: 0x0E/255, blue: 0x24/255, alpha: 1)
        let fill = pressed ? NSColor(srgbRed: 0x5A/255, green: 0x2B/255, blue: 0xB0/255, alpha: 1)
                           : NSColor(srgbRed: 0x7B/255, green: 0x3F/255, blue: 0xE4/255, alpha: 1)
        // 9×9 sprite: stepped-corner box with a white X.
        let n = 9
        func px(_ x: Int, _ y: Int, _ c: NSColor) {
            c.setFill()
            NSRect(x: CGFloat(x) * u, y: CGFloat(y) * u, width: u, height: u).fill()
        }
        for y in 0..<n { for x in 0..<n {
            let corner = (x == 0 || x == n - 1) && (y == 0 || y == n - 1)
            if corner { continue }
            let edge = x == 0 || y == 0 || x == n - 1 || y == n - 1
            px(x, y, edge ? ink : fill)
        } }
        for i in 2...6 { px(i, i, .white); px(n - 1 - i, i, .white) }
    }

    override func mouseDown(with event: NSEvent) { pressed = true; needsDisplay = true }
    override func mouseUp(with event: NSEvent) {
        pressed = false
        needsDisplay = true
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }
}

final class MascotController: NSObject {
    private let store: SessionStore
    private let openSession: (Session) -> Void
    private var panel: MascotPanel!
    private var web: WKWebView!
    private var input: InputView!
    /// Bubbles (done / error / thinking): click-through.
    private let infoPanel = WebPanel(interactive: false)
    /// Input cards or the session list: clickable.
    private let actionPanel = WebPanel(interactive: true)
    private var listShown = false
    private var outsideClickMonitor: Any?

    private var hovering = false
    private var dragging = false
    private let closeBadge = CloseBadge(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
    /// Hidden with the ✕ button; comes back when Claude has news.
    private(set) var hiddenByUser = false
    /// Sessions already working when Shion was hidden (they don't bring it back by working).
    private var workingWhenHidden = Set<String>()
    var onVisibilityChange: (() -> Void)?
    private var alert: SessionState?
    private var alertToken = 0
    /// Sessions that finished during the current wave; the only ones the "Bitti!" bubble names.
    private var burst: [String] = []
    private var shownSVG = ""
    private var shownOut: Bool?

    /// Share of the window pushed off-screen while hiding at the edge.
    private let hiddenOffset: CGFloat = 0.24

    init(store: SessionStore, openSession: @escaping (Session) -> Void) {
        self.store = store
        self.openSession = openSession
        super.init()
        buildWindow()
        infoPanel.onSize = { [weak self] _ in self?.layoutOverlays() }
        actionPanel.onSize = { [weak self] _ in self?.layoutOverlays() }
        actionPanel.onAction = { [weak self] action, id in self?.handleAction(action, id) }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // Re-assert the windows on every Space switch so Shion also shows over full-screen apps.
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
                                                          name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
                                                          name: NSWorkspace.screensDidWakeNotification, object: nil)
        // Space notifications aren't always delivered (sleep, full-screen transitions): check regularly too.
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self, !self.hiddenByUser, !self.panel.isOnActiveSpace || !self.panel.isVisible else { return }
            DebugLog.write("MASCOT re-front (onActiveSpace=\(self.panel.isOnActiveSpace) visible=\(self.panel.isVisible))")
            self.spaceChanged()
        }
        // mouseExited gets lost when the window slides out from under the cursor (or on Space
        // switches), leaving Shion stuck in her hover pose. Verify against the real cursor.
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self, self.hovering, !self.dragging else { return }
            if !NSMouseInRect(NSEvent.mouseLocation, self.panel.frame, false) {
                self.hovering = false
                self.refresh()
            }
        }
    }

    @objc private func spaceChanged() {
        guard !hiddenByUser else { return }
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.orderFrontRegardless()
        for p in [infoPanel, actionPanel] where p.isVisible { p.panel.orderFrontRegardless() }
    }

    // MARK: Setup

    private func buildWindow() {
        let size = Prefs.size
        panel = MascotPanel(size: size)

        let config = WKWebViewConfiguration()
        config.suppressesIncrementalRendering = true
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: size, height: size), configuration: config)
        web.setValue(false, forKey: "drawsBackground")
        web.underPageBackgroundColor = .clear
        web.autoresizingMask = [.width, .height]

        input = InputView(frame: web.frame)
        input.autoresizingMask = [.width, .height]
        input.onClick = { [weak self] in self?.toggleList() }
        input.onHover = { [weak self] in self?.hovering = $0; self?.refresh() }
        input.onDragStart = { [weak self] in
            self?.hideList()
            self?.dragging = true
            self?.refresh()
        }
        input.onDrag = { [weak self] d in
            guard let p = self?.panel else { return }
            p.setFrameOrigin(NSPoint(x: p.frame.minX + d.x, y: p.frame.minY + d.y))
        }
        input.onDragEnd = { [weak self] in self?.dropped() }

        let container = NSView(frame: web.frame)
        container.addSubview(web)
        container.addSubview(input)
        closeBadge.isHidden = true
        closeBadge.onClick = { [weak self] in self?.hideMascot() }
        container.addSubview(closeBadge)
        panel.contentView = container

        if let dir = Bundle.main.resourceURL?.appendingPathComponent("states") {
            web.loadFileURL(dir.appendingPathComponent("index.html"), allowingReadAccessTo: dir)
        }
        position(out: false, animated: false)
        panel.orderFrontRegardless()
    }

    // MARK: State → visuals

    func handleAlert(_ state: SessionState, _ session: Session) {
        alertToken += 1
        let token = alertToken
        alert = state
        if hiddenByUser { showMascot() }
        if state == .done || state == .error, !burst.contains(session.id) { burst.append(session.id) }
        if Prefs.sound {
            let name: String
            switch state {
            case .needsInput: name = "Ping"
            case .error: name = "Basso"
            default: name = "Glass"
            }
            NSSound(named: NSSound.Name(name))?.play()
        }
        refresh()
        // Done / error wave for a while, then Shion hides again.
        if state != .needsInput {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, self.alertToken == token else { return }
                self.alert = nil
                // The bubble told the user about these; don't repeat them later.
                for id in self.burst { self.store.markSeen(id) }
                self.burst.removeAll()
                self.refresh()
            }
        }
    }

    func refresh() {
        if hiddenByUser {
            // A session that started after hiding means Claude is in use again.
            if store.working.contains(where: { !workingWhenHidden.contains($0.id) }) {
                showMascot()
            } else {
                infoPanel.hide()
                actionPanel.hide()
                return
            }
        }
        updateCloseBadge()
        var svg: String
        let out: Bool
        if dragging {
            svg = "idle"; out = true
        } else if listShown {
            svg = "idle"; out = true
        } else if store.hasUnackedNeedsInput {
            svg = "needs-input"; out = true
        } else if let a = alert {
            svg = a == .error ? "error" : a == .needsInput ? "needs-input" : "done"; out = true
        } else if store.anyWorking {
            // Keep the busy animation even under the cursor; hovering just slides it out a bit.
            svg = "working"; out = hovering
        } else if hovering {
            // Nothing running: she says hi.
            svg = "done"; out = true
        } else {
            svg = "peek"; out = false
        }

        if Prefs.edge == .free && svg == "peek" { svg = "idle" }

        if svg != shownSVG {
            shownSVG = svg
            web.evaluateJavaScript("show('\(svg)')")
        }
        if !dragging, out != shownOut {
            shownOut = out
            position(out: out, animated: true)
        }
        updateOverlays()
    }

    // MARK: Overlays (Claude Design components)

    private func updateOverlays() {
        if dragging {
            infoPanel.hide()
            actionPanel.hide()
            return
        }
        let tail = panelsOnLeft ? "right" : "left"

        if listShown {
            actionPanel.render(["tail": tail, "list": listState()])
        } else if !store.pendingInput.isEmpty {
            actionPanel.render(["tail": tail, "cards": store.pendingInput.map(cardState)])
        } else {
            actionPanel.hide()
        }

        var info: [String: Any] = ["tail": tail]
        if !listShown {
            // Name exactly the sessions that just finished, while Shion is waving.
            let finished = burst.compactMap { store.sessions[$0] }.filter { $0.state == .done || $0.state == .error }
            if !finished.isEmpty, alert == .done || alert == .error {
                let isError = alert == .error
                let matching = finished.filter { isError ? $0.state == .error : $0.state == .done }
                info["bubble"] = ["error": isError, "sessions": (matching.isEmpty ? finished : matching).map(nameState)]
            }
            if hovering, !store.working.isEmpty {
                info["thought"] = ["sessions": store.working.map(nameState)]
            }
        }
        if info.count > 1 { infoPanel.render(info) } else { infoPanel.hide() }
        layoutOverlays()
    }

    /// Panels sit on the screen-facing side of Shion: action panel at the bottom, bubbles above it.
    private func layoutOverlays() {
        let m = frame(out: shownOut ?? false)
        let scr = screen.frame
        let pad: CGFloat = 28   // transparent margin inside ui.html around the components
        let gap: CGFloat = 2
        let left = panelsOnLeft

        func place(_ p: WebPanel, contentBottom: CGFloat) -> NSRect? {
            let s = p.contentSize
            guard p.isVisible, p.isSized, s.width > 0 else { return nil }
            var x = left ? m.minX - gap - s.width + pad : m.maxX + gap - pad
            x = min(max(x, scr.minX - pad), scr.maxX - s.width + pad)
            let y = min(contentBottom - pad, screen.visibleFrame.maxY - s.height + pad)
            let r = NSRect(x: x, y: y, width: s.width, height: s.height)
            p.panel.setFrame(r, display: true)
            p.panel.orderFrontRegardless()
            return r
        }

        var bottom = m.minY
        if let r = place(actionPanel, contentBottom: bottom) { bottom = r.maxY - pad + 6 }
        _ = place(infoPanel, contentBottom: bottom)
    }

    private var panelsOnLeft: Bool {
        switch Prefs.edge {
        case .right: return true
        case .left: return false
        case .free:
            let m = frame(out: true)
            return m.minX - 340 >= screen.frame.minX
        }
    }

    private func handleAction(_ action: String, _ id: String?) {
        guard let id, let s = store.sessions[id] else { return }
        switch action {
        case "open":
            if listShown { hideList() } else { store.dismiss(id) }  // going there = handling it
            openSession(s)
        case "dismiss":
            store.dismiss(id)
        default:
            break
        }
    }

    // MARK: Component state

    private func sourceTag(_ s: Session) -> String { s.source == .code ? "CODE" : "CLAUDE" }

    private func nameState(_ s: Session) -> [String: Any] {
        ["src": sourceTag(s), "title": s.title]
    }

    private func cardState(_ s: Session) -> [String: Any] {
        var c: [String: Any] = ["id": s.id, "src": sourceTag(s), "title": s.title,
                                "question": s.detail ?? "Senden yanıt bekliyor"]
        if let l = s.permissionLabel { c["label"] = l }
        if let cmd = s.command { c["command"] = cmd }
        return c
    }

    private func listState() -> [String: Any] {
        let all = store.sorted
        func rows(_ states: [SessionState]) -> [[String: Any]] {
            all.filter { states.contains($0.state) }.map { s in
                ["id": s.id, "src": sourceTag(s), "title": s.title, "time": Self.relative(s.updated), "icon": Self.icon(s.state)]
            }
        }
        return ["groups": [
            ["key": "waiting", "label": "Senden bekliyor", "rows": rows([.needsInput])],
            ["key": "working", "label": "Çalışıyor", "rows": rows([.working])],
            ["key": "done", "label": "Bitti", "rows": rows([.done, .error])],
            ["key": "idle", "label": "Boşta", "rows": rows([.idle])],
        ]]
    }

    private static func icon(_ s: SessionState) -> String {
        switch s {
        case .needsInput: return "waiting"
        case .working: return "working"
        case .done: return "done"
        case .error: return "error"
        case .idle: return "idle"
        }
    }

    private static func relative(_ d: Date) -> String {
        let sec = Int(-d.timeIntervalSinceNow)
        if sec < 60 { return "şimdi" }
        if sec < 3600 { return "\(sec / 60) dk önce" }
        if sec < 86400 { return "\(sec / 3600) sa önce" }
        return "\(sec / 86400) gün önce"
    }

    // MARK: Geometry

    private var screen: NSScreen {
        NSScreen.screens.first { $0.localizedName == Prefs.screenName } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func frame(out: Bool) -> NSRect {
        let size = Prefs.size
        if Prefs.edge == .free {
            let f = screen.frame
            let o = Prefs.freeOrigin
            return NSRect(x: min(max(o.x, f.minX), f.maxX - size),
                          y: min(max(o.y, f.minY), screen.visibleFrame.maxY - size),
                          width: size, height: size)
        }
        let shift = out ? 0 : size * hiddenOffset
        let x = Prefs.edge == .right ? screen.frame.maxX - size + shift : screen.frame.minX - shift
        let range = Self.yRange(screen, size)
        let y = range.lowerBound + max(0, min(1, Prefs.yFraction)) * (range.upperBound - range.lowerBound)
        return NSRect(x: x, y: y, width: size, height: size)
    }

    /// From the very bottom of the screen (over the Dock) up to just under the menu bar.
    private static func yRange(_ screen: NSScreen, _ size: CGFloat) -> ClosedRange<CGFloat> {
        let lo = screen.frame.minY
        return lo...max(lo, screen.visibleFrame.maxY - size)
    }

    private func position(out: Bool, animated: Bool) {
        web.evaluateJavaScript("side('\(Prefs.edge.rawValue)')")
        let target = frame(out: out)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(target, display: true)
            }
        } else {
            panel.setFrame(target, display: true)
        }
    }

    /// Dropped within `edgeSnap` of (or past) a side edge → dock there; anywhere else → stay put.
    private func dropped() {
        let f = panel.frame
        let center = NSPoint(x: f.midX, y: f.midY)
        let scr = NSScreen.screens.first { NSMouseInRect(center, $0.frame, false) } ?? screen
        Prefs.screenName = scr.localizedName
        let edgeSnap: CGFloat = 30

        if f.minX - scr.frame.minX < edgeSnap || scr.frame.maxX - f.maxX < edgeSnap {
            Prefs.edge = center.x < scr.frame.midX ? .left : .right
            let range = Self.yRange(scr, Prefs.size)
            // Close to the bottom: sit flush in the corner (the designs are cut at the bottom too).
            let y = f.minY - range.lowerBound < 40 ? range.lowerBound : f.minY
            Prefs.yFraction = (y - range.lowerBound) / max(1, range.upperBound - range.lowerBound)
        } else {
            Prefs.edge = .free
            // Near the bottom: rest exactly on it.
            Prefs.freeOrigin = NSPoint(x: f.minX, y: f.minY - scr.frame.minY < 20 ? scr.frame.minY : f.minY)
        }
        dragging = false
        shownOut = nil
        // Exit events get lost while the window moves under the cursor; re-check after it settles.
        hovering = false
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, !self.dragging else { return }
            self.hovering = NSMouseInRect(NSEvent.mouseLocation, self.panel.frame, false)
            self.refresh()
        }
    }

    func resetPosition() {
        Prefs.edge = .right
        Prefs.yFraction = 0.25
        Prefs.screenName = nil
        shownOut = nil
        refresh()
    }

    func setSize(_ size: CGFloat) {
        Prefs.size = size
        position(out: shownOut ?? false, animated: false)
    }

    @objc private func screensChanged() {
        position(out: shownOut ?? false, animated: false)
    }

    // MARK: Hiding

    func hideMascot() {
        hideList()
        hiddenByUser = true
        workingWhenHidden = Set(store.working.map(\.id))
        hovering = false
        panel.orderOut(nil)
        infoPanel.hide()
        actionPanel.hide()
        onVisibilityChange?()
    }

    func showMascot() {
        guard hiddenByUser else { return }
        hiddenByUser = false
        workingWhenHidden.removeAll()
        shownOut = nil
        panel.orderFrontRegardless()
        onVisibilityChange?()
        refresh()
    }

    /// ✕ near Shion's head while hovering, on the screen-facing side.
    private func updateCloseBadge() {
        let show = hovering && !dragging && !listShown
        closeBadge.isHidden = !show
        guard show else { return }
        let size = Prefs.size
        let b = closeBadge.frame.size
        let fromEdge = size * 0.40
        let x = Prefs.edge == .left ? size - fromEdge - b.width / 2 : fromEdge - b.width / 2
        closeBadge.setFrameOrigin(NSPoint(x: x, y: size - b.height - 4))
    }

    // MARK: Session list

    private func toggleList() {
        if listShown { hideList(); return }
        alert = nil
        burst.removeAll()
        store.acknowledgeAlerts()
        listShown = true
        refresh()  // slides Shion out and renders the list beside it
        // Any click in another app closes the list.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.hideList()
        }
    }

    private func hideList() {
        guard listShown else { return }
        listShown = false
        if let m = outsideClickMonitor { NSEvent.removeMonitor(m) }
        outsideClickMonitor = nil
        refresh()
    }
}
