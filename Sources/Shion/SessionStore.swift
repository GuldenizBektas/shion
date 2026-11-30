import Foundation

enum SessionSource { case code, desktop }

enum SessionState: Int {
    case idle, working, needsInput, done, error
}

struct Session: Identifiable {
    let id: String
    let source: SessionSource
    var title: String
    var state: SessionState
    var updated: Date
    /// Claude Code only: TERM_PROGRAM of the terminal the session runs in.
    var terminal: String?
    var cwd: String?
    /// Set once the user has seen the alert, or dismissed the input card.
    var acknowledged: Bool
    /// What the session is asking for while it needs input (question text, permission request…).
    var detail: String? = nil
    /// Permission requests: a label such as "Bash izni:" and the command / path being asked about.
    var permissionLabel: String? = nil
    var command: String? = nil
    /// Desktop only: last time the session was visible in Claude's sidebar or open chat.
    var lastSeen = Date()
}

/// One sidebar entry read from the Claude desktop app.
struct DesktopItem {
    enum Status { case none, running, awaiting, unread, failed }
    let title: String
    let status: Status
}

struct DesktopSnapshot {
    /// nil when Claude isn't running, has no window, or Accessibility isn't granted.
    let items: [DesktopItem]?
    /// The "Stop response" button is visible in the open conversation.
    let stopVisible: Bool
    /// Title of the open conversation (from its "…, rename session" button), if any.
    let currentTitle: String?
}

/// Single source of truth for every tracked session. Main thread only.
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [String: Session] = [:]

    /// Fired on transitions worth telling the user about (done, error, needs input).
    var onAlert: ((SessionState, Session) -> Void)?
    var onChange: (() -> Void)?

    private var desktopPrimed = false
    /// Session whose "Stop response" button was visible on the previous scan.
    private var lastStopID: String?
    /// Consecutive scans without the Stop button for `lastStopID`.
    private var stopMissing = 0
    /// When the Stop button of `lastStopID` was last seen.
    private var stopLastSeen = Date.distantPast
    /// Sessions whose sidebar entry has said "Running" since they last finished. Only for those
    /// does a later "Unread" label mean the reply finished: Design and some Cowork sessions keep
    /// an old "Unread" label the whole time they work.
    private var sawRunning = Set<String>()
    /// Sessions a notification banner already finished while Claude's window still shows
    /// a stale "running" UI (background windows update late). Ignored until the UI catches up.
    private var staleRunning = Set<String>()
    private static let currentChatID = "desk:__current"

    var sorted: [Session] {
        sessions.values.sorted { a, b in
            let pa = Self.priority(a.state), pb = Self.priority(b.state)
            return pa != pb ? pa > pb : a.updated > b.updated
        }
    }

    var anyWorking: Bool { sessions.values.contains { $0.state == .working } }
    var hasUnackedNeedsInput: Bool { sessions.values.contains { $0.state == .needsInput && !$0.acknowledged } }

    private static func priority(_ s: SessionState) -> Int {
        switch s {
        case .needsInput: return 4
        case .error: return 3
        case .working: return 2
        case .done: return 1
        case .idle: return 0
        }
    }

    /// Opening the list clears done/error alerts; input cards stay until dismissed or answered.
    func acknowledgeAlerts() {
        for (id, s) in sessions where s.state != .needsInput { sessions[id]?.acknowledged = true }
        changed()
    }

    /// Marks a finished session as seen without notifying (no refresh needed for the list).
    func markSeen(_ id: String) {
        guard let s = sessions[id], s.state == .done || s.state == .error else { return }
        sessions[id]?.acknowledged = true
    }

    func dismiss(_ id: String) {
        sessions[id]?.acknowledged = true
        changed()
    }

    /// Finished (done / error) sessions the user hasn't looked at yet, newest first.
    var unseenFinished: [Session] {
        sessions.values.filter { ($0.state == .done || $0.state == .error) && !$0.acknowledged }
            .sorted { $0.updated > $1.updated }
    }

    var working: [Session] {
        sessions.values.filter { $0.state == .working }.sorted { $0.updated > $1.updated }
    }

    var pendingInput: [Session] {
        sorted.filter { $0.state == .needsInput && !$0.acknowledged }
    }

    // MARK: Claude Code hooks

    func ingestHook(_ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let p = obj["payload"] as? [String: Any],
              let event = p["hook_event_name"] as? String,
              let sid = p["session_id"] as? String else { return }

        let id = "code:" + sid
        let cwd = p["cwd"] as? String
        if sessions[id] == nil {
            if event == "SessionEnd" { return }
            let title = cwd.map { ($0 as NSString).lastPathComponent } ?? "Claude Code"
            sessions[id] = Session(id: id, source: .code, title: title, state: .idle, updated: Date(),
                                   terminal: obj["term"] as? String, cwd: cwd, acknowledged: true)
        }

        switch event {
        case "SessionEnd":
            sessions[id] = nil
            changed()
        case "UserPromptSubmit", "PostToolUse", "PostToolUseFailure", "PreCompact":
            set(id, .working)
        case "PreToolUse":
            // AskUserQuestion means Claude is waiting on the user, not working.
            if (p["tool_name"] as? String) == "AskUserQuestion" {
                sessions[id]?.permissionLabel = nil
                sessions[id]?.command = nil
                set(id, .needsInput, detail: Self.describeQuestions(p))
            } else {
                set(id, .working)
            }
        case "PermissionRequest":
            let perm = Self.describePermission(p)
            sessions[id]?.permissionLabel = perm.label
            sessions[id]?.command = perm.command
            set(id, .needsInput, detail: perm.question ?? "Devam etmek için iznin gerekiyor.")
        case "Notification":
            let type = p["notification_type"] as? String ?? ""
            let message = p["message"] as? String ?? ""
            if type == "permission_prompt" || type == "elicitation_dialog"
                || (type.isEmpty && message.lowercased().contains("permission")) {
                set(id, .needsInput, detail: sessions[id]?.detail ?? message)
            }
        case "Stop":
            lastCodeDone = Date()
            set(id, .done)
        case "StopFailure":
            set(id, .error)
        default:
            changed()
        }
    }

    // MARK: Claude desktop app (chat + Cowork)

    func ingestDesktop(_ snap: DesktopSnapshot) {
        guard let items = snap.items else {
            // Claude closed or unreadable: anything we thought was running can't finish visibly.
            var dirty = false
            for (id, s) in sessions where s.source == .desktop && s.state == .working {
                sessions[id]?.state = .idle
                dirty = true
            }
            if dirty { changed() }
            return
        }

        // In the background Claude exposes no web content at all: we're blind, so change nothing.
        // (Notification banners still report finishes meanwhile.)
        if items.isEmpty && snap.currentTitle == nil && !snap.stopVisible { return }

        let firstScan = !desktopPrimed
        desktopPrimed = true
        let curID = snap.currentTitle.map { "desk:" + $0 } ?? Self.currentChatID
        var sidebarStatus: [String: DesktopItem.Status] = [:]

        let now = Date()
        for item in items {
            let id = "desk:" + item.title
            sidebarStatus[id] = item.status
            sessions[id]?.lastSeen = now
            let existing = sessions[id]
            switch item.status {
            case .running:
                if staleRunning.contains(id) { continue }
                sawRunning.insert(id)
                ensureDesktop(id, item.title)
                set(id, .working)
            case .awaiting:
                ensureDesktop(id, item.title)
                // Stale "Awaiting input" items present at launch shouldn't pop Shion out.
                set(id, .needsInput, alert: !firstScan, detail: "Senden yanıt bekliyor")
            case .failed:
                ensureDesktop(id, item.title)
                set(id, .error, alert: !firstScan)
            case .unread, .none:
                // The open chat's sidebar label can lag behind its Stop button.
                if snap.stopVisible && id == curID { continue }
                guard let s = existing else { continue }
                let finished = sawRunning.remove(id) != nil
                if (s.state == .working && finished) || (s.state == .needsInput && item.status == .unread) {
                    set(id, .done)
                } else if s.state == .needsInput {
                    set(id, .idle)
                }
            }
        }

        // Open conversation via its Stop button: works even with the sidebar hidden.
        // No title on screen (full-screen preview, design canvas…) means we can't see: change nothing.
        if snap.currentTitle == nil && !snap.stopVisible { pruneDesktop(); return }

        // A stale session is cleared once the UI no longer shows it running.
        for id in staleRunning where sidebarStatus[id] != .running && !(snap.stopVisible && id == curID) {
            staleRunning.remove(id)
        }

        if snap.stopVisible && staleRunning.contains(curID) {
            // Still the old UI state from before the banner: ignore.
        } else if snap.stopVisible {
            stopMissing = 0
            stopLastSeen = now
            if let prev = lastStopID, prev != curID, prev == Self.currentChatID {
                sessions[prev] = nil  // untitled placeholder that has since been named
                changed()
            }
            ensureDesktop(curID, snap.currentTitle ?? "Yeni sohbet")
            sessions[curID]?.lastSeen = now
            set(curID, .working)
            lastStopID = curID
        } else if let prev = lastStopID {
            if sidebarStatus[prev] != nil {
                lastStopID = nil  // the visible sidebar already decides this session's state
            } else if prev == curID {
                // The Stop button flickers during tool steps; require it gone for a few scans.
                stopMissing += 1
                if stopMissing >= 3 && now.timeIntervalSince(stopLastSeen) > 8 {
                    // A session waiting on the user stays that way; Claude asking a question also ends its turn.
                    if sessions[prev]?.state == .working { set(prev, .done) }
                    lastStopID = nil
                }
            } else {
                // Switched to another chat mid-reply with the sidebar hidden: we can't see it finish.
                if sessions[prev]?.state == .working { set(prev, .idle, alert: false) }
                if prev == Self.currentChatID { sessions[prev] = nil; changed() }
                lastStopID = nil
            }
        }


        expireUnseenWorking(now: now)
        pruneDesktop()
        logWorking()
    }

    /// A "Running" sidebar entry can vanish without ever showing a finished state (a new chat
    /// getting its real title, the list scrolling, a project group collapsing). Without this,
    /// such sessions would look busy forever.
    private func expireUnseenWorking(now: Date) {
        for s in sessions.values where s.source == .desktop && s.state == .working
            && s.id != lastStopID && now.timeIntervalSince(s.lastSeen) > 15 {
            set(s.id, .idle, alert: false)
        }
    }

    private var lastWorkingLog = ""
    /// Diagnostics: which sessions Shion currently believes are working.
    private func logWorking() {
        guard DebugLog.enabled else { return }
        let w = sessions.values.filter { $0.state == .working }.map { "\($0.id)" }.sorted().joined(separator: ", ")
        guard w != lastWorkingLog else { return }
        lastWorkingLog = w
        DebugLog.write("STORE working=[\(w)]")
    }

    private static func describeQuestions(_ p: [String: Any]) -> String? {
        let input = p["tool_input"] as? [String: Any] ?? [:]
        let qs = (input["questions"] as? [[String: Any]] ?? []).compactMap { $0["question"] as? String }
        return qs.isEmpty ? nil : qs.joined(separator: "\n")
    }

    private static func describePermission(_ p: [String: Any]) -> (question: String?, label: String, command: String?) {
        let tool = p["tool_name"] as? String ?? "Araç"
        let input = p["tool_input"] as? [String: Any] ?? [:]
        let question = (input["description"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        for key in ["command", "file_path", "url", "pattern", "path", "prompt"] {
            if let v = input[key] as? String, !v.isEmpty {
                return (question, "\(tool) izni:", String(v.prefix(400)))
            }
        }
        return (question, "\(tool) izni", nil)
    }

    // MARK: Claude notification banners

    /// texts: the banner's accessibility strings, e.g. ["Claude, <title>, <body>", "<title>", "<body>"].
    func ingestBanner(_ texts: [String]) {
        guard let i = texts.firstIndex(where: { $0.hasPrefix("Claude, ") }) else { return }
        let combined = texts[i]
        let title = texts.count > i + 1 ? texts[i + 1] : ""
        let body = texts.count > i + 2 ? texts[i + 2] : ""
        logBanner(title, body)

        // Which session: the longest known desktop title the banner mentions, else the banner title,
        // else the only desktop session that is currently working.
        let desktop = sessions.values.filter { $0.source == .desktop && $0.id != Self.currentChatID }
        let id: String
        if let match = desktop.filter({ combined.contains($0.title) }).max(by: { $0.title.count < $1.title.count }) {
            id = match.id
        } else if Date().timeIntervalSince(lastCodeDone) < 10 {
            return  // most likely the banner for the Claude Code session that just finished
        } else if !title.isEmpty && title != "Claude" {
            id = "desk:" + title
            ensureDesktop(id, title)
        } else if let only = sessions.values.filter({ $0.source == .desktop && $0.state == .working }).first {
            id = only.id
        } else {
            id = "desk:Claude"
            ensureDesktop(id, "Claude")
        }

        // Claude ends every finished reply with "Claude is waiting for your input": that means done,
        // your turn. Only explicit permission requests count as needing input.
        let text = body.lowercased()
        let wantsInput = ["needs your input", "permission", "approve", "allow", "izin", "onay"].contains { text.contains($0) }
        if sessions[id]?.state == .working || id == lastStopID { staleRunning.insert(id) }
        sessions[id]?.lastSeen = Date()
        sawRunning.remove(id)
        if id == lastStopID { lastStopID = nil }
        // A guess from the window may already have marked it done (and been seen): Claude's own
        // banner is authoritative, so announce it unless that guess was just announced.
        if let s = sessions[id], s.state == .done, s.acknowledged || Date().timeIntervalSince(s.updated) > 10 {
            sessions[id]?.state = .idle
        }
        fromBanner = true
        defer { fromBanner = false }
        if wantsInput {
            set(id, .needsInput, detail: body.isEmpty ? "Senden yanıt bekliyor" : body)
        } else {
            set(id, .done)
        }
    }

    private func logBanner(_ title: String, _ body: String) {
        DebugLog.write("BANNER title=\(title.prefix(60)) body=\(body.prefix(80))")
    }

    private func ensureDesktop(_ id: String, _ title: String) {
        if sessions[id] == nil {
            sessions[id] = Session(id: id, source: .desktop, title: title, state: .idle, updated: Date(),
                                   terminal: nil, cwd: nil, acknowledged: true)
        }
    }

    /// Finished desktop sessions drop off the list after an hour.
    private func pruneDesktop() {
        let cutoff = Date().addingTimeInterval(-3600)
        let stale = sessions.values.filter {
            $0.source == .desktop && ($0.state == .done || $0.state == .idle) && $0.updated < cutoff
        }
        guard !stale.isEmpty else { return }
        for s in stale { sessions[s.id] = nil }
        changed()
    }

    // MARK: State changes

    /// Set while handling a notification banner: Claude itself said the reply finished.
    private var fromBanner = false
    /// When a Claude Code session last finished (its Code-tab banner would otherwise count twice).
    private var lastCodeDone = Date.distantPast

    private func set(_ id: String, _ state: SessionState, alert: Bool = true, detail: String? = nil) {
        guard var s = sessions[id] else { return }
        if state == .needsInput, let detail, detail != s.detail {
            s.detail = detail
            sessions[id] = s
            if s.state == state { changed(); return }
        }
        guard s.state != state else { return }
        if state != .needsInput {
            s.detail = nil
            s.permissionLabel = nil
            s.command = nil
        }
        let old = s.state
        s.state = state
        s.updated = Date()
        // A "done" only counts if something was actually in progress.
        let meaningful = state != .done || old == .working || old == .needsInput || fromBanner
        let shouldAlert = alert && meaningful && (state == .done || state == .error || state == .needsInput)
        s.acknowledged = !shouldAlert
        sessions[id] = s
        changed()
        if shouldAlert { onAlert?(state, s) }
    }

    private func changed() { onChange?() }
}
