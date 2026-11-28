import Foundation

// After Run: is the agent working, done, or waiting on the user, and what did it answer?
//
// Each harness is asked through its own records first, because they are exact:
//   Claude Code  <configDir>/sessions/<pid>.json (busy · idle · waiting, and why), then the
//                thread's transcript for the final answer.
//   Codex        the thread a running Codex holds (thread-writer-locks/<id>.lock), then that
//                thread's rollout: task_started · task_complete(last_agent_message) · turn_aborted.
//   Pi and forks the session transcript in <agent dir>/sessions: the last assistant message and
//                its stop reason.
// Everyone else falls back to herdr's status. Only the final answer is ever read, never
// thinking or tool output, and nothing is stored.

public struct AgentReading: Sendable, Equatable {
    public enum State: String, Sendable { case idle, working, waiting, unknown }
    public var state: State
    public var waitingFor: String?
    /// The last final answer in the thread, and an id that changes when a new one lands.
    public var reply: String?
    public var replyID: String?
    /// True when the state came from the harness itself, not from reading the screen.
    public var exact: Bool

    public init(state: State, waitingFor: String? = nil, reply: String? = nil, replyID: String? = nil, exact: Bool = false) {
        self.state = state; self.waitingFor = waitingFor; self.reply = reply; self.replyID = replyID; self.exact = exact
    }

    /// The first meaningful line of the reply, for a one-line summary.
    public var summary: String? {
        guard let r = reply else { return nil }
        let lines = r.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") && !$0.allSatisfy { "-=*#|".contains($0) } }
        guard var first = lines.first else { return nil }
        while first.hasPrefix("#") || first.hasPrefix("*") || first.hasPrefix("-") { first = String(first.dropFirst()).trimmingCharacters(in: .whitespaces) }
        first = first.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        return first.count > 220 ? String(first.prefix(219)) + "…" : first
    }
}

public enum Replies {
    /// What the agent is doing now and its latest answer. Safe off the main thread; reads only file tails.
    public static func observe(_ agent: LiveAgent) -> AgentReading {
        var o: AgentReading
        switch agent.family {
        case "claude": o = claude(agent)
        case "codex": o = codex(agent)
        case "pi": o = pi(agent)
        default: o = AgentReading(state: .unknown)
        }
        // herdr knows when an approval is on screen for every harness: it may veto "idle".
        if agent.host == .herdr, let live = Herdr.status(agent.address) {
            switch live {
            case .blocked: if o.state != .waiting { o.state = .waiting; o.waitingFor = o.waitingFor ?? "an approval" }
            case .working where !o.exact: o.state = .working
            case .idle, .done: if o.state == .unknown { o.state = .idle }
            default: break
            }
        }
        return o
    }

    // MARK: Claude Code

    static func claude(_ a: LiveAgent) -> AgentReading {
        guard let s = Sessions.claude(pids: a.pids, configDir: a.configDir) else { return AgentReading(state: .unknown) }
        var o = AgentReading(state: s.state, waitingFor: s.waitingFor, exact: true)
        let root = (s.configDir as NSString).appendingPathComponent("projects")
        var file = "\(root)/\(Models.slug(s.cwd))/\(s.id).jsonl"
        if !FileManager.default.fileExists(atPath: file) {
            // The folder is named after the cwd the session started in; look it up by id.
            file = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? [])
                .map { "\(root)/\($0)/\(s.id).jsonl" }.first { FileManager.default.fileExists(atPath: $0) } ?? ""
        }
        guard !file.isEmpty else { return o }   // no message yet: a fresh thread
        // One record per content block; the answer is the text of the last message that ended its turn.
        var lastEnded: (id: String, text: [String])?
        var current: (id: String, text: [String], ended: Bool)?
        for rec in Tail.records(file) {
            guard rec["type"] as? String == "assistant", rec["isSidechain"] as? Bool != true,
                  let m = rec["message"] as? [String: Any], let id = m["id"] as? String else { continue }
            if current?.id != id { current = (id, [], false) }
            for c in (m["content"] as? [[String: Any]]) ?? [] where c["type"] as? String == "text" {
                if let t = c["text"] as? String { current!.text.append(t) }
            }
            if m["stop_reason"] as? String == "end_turn" { current!.ended = true }
            if current!.ended, !current!.text.isEmpty { lastEnded = (id, current!.text) }
        }
        if let l = lastEnded { o.reply = l.text.joined(separator: "\n\n"); o.replyID = l.id }
        return o
    }

    // MARK: Codex

    static func codex(_ a: LiveAgent) -> AgentReading {
        let home = a.configDir ?? "\(Agents.home)/.codex"
        guard let thread = Sessions.codexThread(pids: a.pids, home: home),
              let file = Sessions.codexRollout(thread: thread, home: home) else { return AgentReading(state: .unknown) }
        var o = AgentReading(state: .idle, exact: true)
        var open = false
        for rec in Tail.records(file) {
            guard rec["type"] as? String == "event_msg", let p = rec["payload"] as? [String: Any] else { continue }
            switch p["type"] as? String {
            case "task_started": open = true
            case "task_complete":
                open = false
                if let m = p["last_agent_message"] as? String, !m.isEmpty { o.reply = m; o.replyID = p["turn_id"] as? String ?? String(m.hashValue) }
            case "turn_aborted": open = false
            default: break
            }
        }
        o.state = open ? .working : .idle
        return o
    }

    // MARK: Pi and its forks

    static func pi(_ a: LiveAgent) -> AgentReading {
        let dir = a.configDir ?? (a.harness == "pi" ? "\(Agents.home)/.pi/agent" : "\(Agents.home)/.\(a.harness)/agent")
        let folder = "\(dir)/sessions/--" + a.cwd.dropFirst().replacingOccurrences(of: "/", with: "-") + "--"
        guard let file = Models.newest(in: folder, ext: "jsonl") else { return AgentReading(state: .unknown) }
        var o = AgentReading(state: .unknown)
        var lastRole: String?, lastStop: String?
        for rec in Tail.records(file) {
            guard rec["type"] as? String == "message", let m = rec["message"] as? [String: Any] else { continue }
            lastRole = m["role"] as? String
            lastStop = m["stopReason"] as? String
            if lastRole == "assistant", let stop = lastStop, stop != "toolUse" {
                let text = ((m["content"] as? [[String: Any]]) ?? []).filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
                if !text.isEmpty { o.reply = text.joined(separator: "\n\n"); o.replyID = rec["id"] as? String ?? String(o.reply!.hashValue) }
            }
        }
        if lastRole == "assistant", let stop = lastStop, stop != "toolUse" { o.state = .idle } else if lastRole != nil { o.state = .working }
        return o
    }
}

// MARK: - Session records

public enum Sessions {
    public struct Claude { public var id: String; public var cwd: String; public var state: AgentReading.State; public var waitingFor: String?; public var configDir: String }

    /// Claude Code writes `<configDir>/sessions/<pid>.json` for every live session.
    public static func claude(pids: [Int32], configDir: String?) -> Claude? {
        // The agent's own config dir first, then every Claude config dir this Mac uses (wrappers like
        // claude-work keep theirs elsewhere), so a session is found even when its environment can't be read.
        var dirs: [String] = []
        for d in [configDir, ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"]].compactMap({ $0 }) + Launchers.all().filter({ $0.family == "claude" }).compactMap(\.configDir) + ["\(Agents.home)/.claude"]
        where !dirs.contains(Agents.normalize(d)) { dirs.append(Agents.normalize(d)) }
        for dir in dirs {
            for pid in pids {
                let path = "\(dir)/sessions/\(pid).json"
                guard let d = FileManager.default.contents(atPath: path),
                      let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                      let id = o["sessionId"] as? String else { continue }
                let state: AgentReading.State
                switch o["status"] as? String {
                case "busy": state = .working
                case "idle": state = .idle
                case "waiting": state = .waiting
                default: state = .unknown
                }
                return Claude(id: id, cwd: o["cwd"] as? String ?? "", state: state, waitingFor: o["waitingFor"] as? String, configDir: dir)
            }
        }
        return nil
    }

    /// Exact status for agents whose harness keeps a live registry (fills tmux and Terminal agents too).
    static func refine(_ a: inout LiveAgent) {
        guard a.family == "claude", let s = claude(pids: a.pids, configDir: a.configDir) else { return }
        switch s.state {
        case .working: a.status = .working
        case .waiting: a.status = .blocked; a.waitingFor = s.waitingFor
        case .idle: if a.status != .done { a.status = .idle }
        case .unknown: break
        }
    }

    /// A running Codex keeps `thread-writer-locks/<thread>.lock` open.
    static func codexThread(pids: [Int32], home: String) -> String? {
        guard !pids.isEmpty else { return nil }
        let r = Shell.run("/usr/sbin/lsof", ["-Fn", "-p", pids.map(String.init).joined(separator: ",")], timeout: 3)
        for line in r.out.split(separator: "\n") where line.hasPrefix("n") && line.contains("thread-writer-locks/") && line.hasSuffix(".lock") {
            return String((line as NSString).lastPathComponent.dropLast(5))
        }
        return nil
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var rollouts: [String: String] = [:]

    static func codexRollout(thread: String, home: String) -> String? {
        lock.lock(); if let p = rollouts[thread] { lock.unlock(); return p }; lock.unlock()
        // Newest days first: a live thread is almost always recent.
        let root = "\(home)/sessions"
        let fm = FileManager.default
        for y in ((try? fm.contentsOfDirectory(atPath: root)) ?? []).sorted(by: >) {
            for m in ((try? fm.contentsOfDirectory(atPath: "\(root)/\(y)")) ?? []).sorted(by: >) {
                for d in ((try? fm.contentsOfDirectory(atPath: "\(root)/\(y)/\(m)")) ?? []).sorted(by: >) {
                    let dir = "\(root)/\(y)/\(m)/\(d)"
                    if let f = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).first(where: { $0.contains(thread) && $0.hasSuffix(".jsonl") }) {
                        let path = "\(dir)/\(f)"
                        lock.lock(); rollouts[thread] = path; lock.unlock()
                        return path
                    }
                }
            }
        }
        return nil
    }
}

// MARK: - Reading the end of a JSONL file

enum Tail {
    /// Parsed records from the last `bytes` of a JSONL file; a torn first or last line is skipped.
    static func records(_ path: String, bytes: Int = 400_000) -> [[String: Any]] {
        guard let h = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let start = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        try? h.seek(toOffset: start)
        guard let data = try? h.readToEnd() else { return [] }
        var out: [[String: Any]] = []
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        if start > 0, !lines.isEmpty { lines.removeFirst() }
        for line in lines {
            if let o = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] { out.append(o) }
        }
        return out
    }
}

// MARK: - Waiting for the right moment

public enum Readiness {
    /// Whether a new message can go in now without interrupting a turn or answering a dialog.
    /// `nil` means the harness gives no signal, so waiting can't help: send.
    public static func ready(_ r: AgentReading, fallback: LiveAgent.Status) -> Bool? {
        switch r.state {
        case .idle: return true
        case .working, .waiting: return false
        case .unknown:
            switch fallback {
            case .working, .blocked: return false
            case .idle, .done: return true
            case .unknown: return nil
            }
        }
    }

    /// Blocks until the agent has been ready for two readings in a row (about `interval` apart).
    /// Returns false on timeout or when `cancelled()` turns true.
    public static func wait(for agent: LiveAgent, interval: TimeInterval = 1.0, timeout: TimeInterval = 7200,
                            cancelled: () -> Bool = { false }, onReading: (AgentReading) -> Void = { _ in }) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var streak = 0
        while Date() < deadline, !cancelled() {
            let r = Replies.observe(agent)
            onReading(r)
            switch ready(r, fallback: agent.status) {
            case .some(true): streak += 1; if streak >= 2 { return true }
            case .some(false): streak = 0
            case .none: return true
            }
            Thread.sleep(forTimeInterval: interval)
        }
        return false
    }

    /// Blocks until a reply newer than `baseline` lands, the agent stops to ask something, or time runs out.
    public static func reply(from agent: LiveAgent, after baseline: String?, interval: TimeInterval = 1.5,
                             timeout: TimeInterval = 3600, cancelled: () -> Bool = { false }) -> AgentReading? {
        let deadline = Date().addingTimeInterval(timeout)
        var sawWork = false
        while Date() < deadline, !cancelled() {
            let r = Replies.observe(agent)
            if r.state == .working { sawWork = true }
            if r.state == .waiting && sawWork { return r }
            if r.state != .working, let id = r.replyID, id != baseline { return r }
            Thread.sleep(forTimeInterval: interval)
        }
        return nil
    }
}
