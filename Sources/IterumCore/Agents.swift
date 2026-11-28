import Foundation

// Run: hand a finished prompt to a coding agent that is already running, in its own thread,
// without leaving Iterum. Iterum types into the agent's terminal exactly as the user would
// (bracketed paste + Enter), so the agent receives it as the user's own message, in whatever
// harness, model and context that thread already has.
//
// Where agents live, best first:
//   herdr   — `herdr agent list` knows every agent, its status and thread; `herdr agent prompt`
//             submits safely (bracketed paste, refuses while an approval dialog is open).
//   tmux    — panes found by tty; text goes in with `paste-buffer -p`, then Enter.
//   Terminal.app / iTerm2 — the tab is found by tty over Apple Events.
//   any other terminal — Iterum copies and brings that window forward (⌘V ↩).
//
// Harnesses are recognized by what is actually running, including the user's own wrappers:
// shell aliases (`claude-work='CLAUDE_CONFIG_DIR=~/.claude-work claude'`) and launcher scripts
// (`~/.local/bin/pi-dev` → `node ~/.x/pi-dev.mjs`) are read once and matched against each
// process's arguments and config directory. Only a short allow-list of environment keys is
// ever read from another process (config dirs and model names), and none is stored.

public struct LiveAgent: Identifiable, Hashable, Codable, Sendable {
    public enum Host: String, Codable, Sendable { case herdr, tmux, terminal, iterm, other }
    public enum Status: String, Codable, Sendable { case idle, working, blocked, done, unknown }

    public var id: String          // stable while the agent lives: "herdr:w1:p2", "tmux:%3", "tty:/dev/ttys008"
    public var host: Host
    public var address: String     // herdr pane id, tmux pane id, or tty path
    public var harness: String     // what the user calls it: claude, claude-work, myclaude, codex, pi-dev…
    public var family: String      // the agent underneath: claude, codex, pi, opencode…
    public var model: String?
    public var title: String?      // the thread's title, when the harness sets one
    public var cwd: String
    public var status: Status
    public var place: String       // "herdr · my apps", "tmux · main:1.0", "Terminal", "Ghostty"
    public var app: String?        // the terminal app that shows it (for bringing it forward)
    public var activity: Int = 0   // higher = more recently active (herdr's state sequence)
    public var pids: [Int32] = []  // the agent's processes (for its session records)
    public var configDir: String?  // CLAUDE_CONFIG_DIR, CODEX_HOME, PI/PIK_CODING_AGENT_DIR in effect
    public var waitingFor: String? // what a blocked agent waits on, when the harness says

    public init(id: String, host: Host, address: String, harness: String, family: String, model: String?, title: String?,
                cwd: String, status: Status, place: String, app: String?, activity: Int = 0, pids: [Int32] = [],
                configDir: String? = nil, waitingFor: String? = nil) {
        self.id = id; self.host = host; self.address = address; self.harness = harness; self.family = family
        self.model = model; self.title = title; self.cwd = cwd; self.status = status; self.place = place; self.app = app
        self.activity = activity; self.pids = pids; self.configDir = configDir; self.waitingFor = waitingFor
    }

    public var folder: String { cwd == NSHomeDirectory() ? "~" : (cwd as NSString).lastPathComponent }
    /// Iterum can submit by itself; otherwise it copies and brings the window forward.
    public var canSubmit: Bool { host != .other }
    public var isBusy: Bool { status == .working }
}

/// A command the user types to start an agent: a real binary or their own wrapper.
public struct Launcher: Identifiable, Hashable, Codable, Sendable {
    public var name: String        // claude, claude-work, pi-dev…
    public var family: String
    public var configDir: String?  // CLAUDE_CONFIG_DIR / CODEX_HOME / PI_CODING_AGENT_DIR it sets
    public var script: String?     // the script a wrapper runs (matched in argv)
    public var id: String { name }
}

public enum AgentError: LocalizedError, Equatable {
    case gone, blocked(String), failed(String), notFound(String)
    public var errorDescription: String? {
        switch self {
        case .gone: "That agent is no longer running."
        case .blocked(let w): "\(w) is waiting for an approval. Answer it first, then run again."
        case .failed(let m): m
        case .notFound(let n): "No agent matches “\(n)”. Try: iterum agents"
        }
    }
}

public enum Agents {

    // MARK: Families

    /// Executable name → agent family. Names follow herdr's agent kinds where they overlap.
    static let families: [String: String] = [
        "claude": "claude", "codex": "codex", "pi": "pi", "gemini": "gemini", "opencode": "opencode",
        "cursor-agent": "cursor", "amp": "amp", "kimi": "kimi", "command-code": "command-code",
        "cmd": "command-code", "droid": "droid", "goose": "goose", "aider": "aider", "qwen": "qwen",
        "copilot": "copilot", "crush": "crush", "kiro": "kiro", "kiro-cli": "kiro", "kilo": "kilo",
        "grok": "grok", "cline": "cline", "devin": "devin", "omp": "omp", "hermes": "hermes",
        "letta": "letta", "qodercli": "qoder", "agy": "agy", "mastracode": "mastracode",
    ]
    /// Package paths that give away a node/bun-hosted agent.
    static let scriptHints: [(String, String)] = [
        ("claude-code", "claude"), ("@openai/codex", "codex"), ("pi-coding-agent", "pi"),
        ("opencode", "opencode"), ("gemini-cli", "gemini"), ("command-code", "command-code"),
    ]
    static let configKeys = ["CLAUDE_CONFIG_DIR", "CODEX_HOME", "PI_CODING_AGENT_DIR", "PIK_CODING_AGENT_DIR"]
    static let envAllowList = Set(configKeys + ["ANTHROPIC_MODEL", "OPENAI_MODEL"])

    /// How each family takes a first message on the command line (for new threads).
    static func firstMessageArgs(_ family: String) -> [String] {
        switch family {
        case "gemini", "qwen": ["-i"]
        case "opencode": ["--prompt"]
        default: []
        }
    }

    static var home: String { NSHomeDirectory() }

    // MARK: Discovery

    public struct Snapshot: Sendable {
        public var agents: [LiveAgent] = []
        public var launchers: [Launcher] = []
        public var herdr = false, tmux = false
    }

    /// Everything running now. Safe to call off the main thread; takes ~50 ms with herdr.
    public static func discover() -> Snapshot {
        var snap = Snapshot()
        let only = ProcessInfo.processInfo.environment["ITERUM_DISCOVER"]
        // Recording demos: only the standard harness names, not this Mac's own wrappers.
        let launchers = only == nil ? Launchers.all() : Launchers.all().filter { $0.name == $0.family }
        snap.launchers = launchers
        let table = ProcessTable.read()
        var seenPIDs = Set<Int32>()

        // ITERUM_DISCOVER=tmux limits the search to tmux (recording demos with stand-in agents).
        if only == nil, let h = Herdr.agents(table: table, launchers: launchers) {
            snap.herdr = true
            snap.agents += h.agents
            seenPIDs.formUnion(h.pids)
        }
        if let t = Tmux.agents(table: table, launchers: launchers) {
            snap.tmux = true
            snap.agents += t.agents
            seenPIDs.formUnion(t.pids)
        }
        if only == nil { snap.agents += Terminals.agents(table: table, launchers: launchers, skip: seenPIDs) }
        return snap
    }

    // MARK: Identification

    struct Proc { var pid: Int32; var ppid: Int32; var tty: String; var argv: [String]; var env: [String: String] }

    /// Which harness is this process group, and on which model.
    static func identify(_ procs: [Proc], cwd: String, launchers: [Launcher], hint: String? = nil, sessionID: String? = nil, skipModel: Bool = false)
        -> (harness: String, family: String, model: String?, configDir: String?)? {
        var harness: String?, family: String?, configDir: String?
        // 1. The user's own wrappers, by script path, then by config directory.
        for l in launchers {
            if let s = l.script, procs.contains(where: { $0.argv.contains { normalize($0) == s } }) {
                harness = l.name; family = l.family; configDir = l.configDir; break
            }
        }
        if harness == nil {
            for l in launchers where l.configDir != nil {
                if procs.contains(where: { p in configKeys.contains { p.env[$0].map(normalize) == l.configDir } }) {
                    harness = l.name; family = l.family; configDir = l.configDir; break
                }
            }
        }
        // 2. A known agent binary or package.
        if family == nil {
            for p in procs {
                let exe = ((p.argv.first ?? "") as NSString).lastPathComponent
                if let f = families[exe] { family = f; break }
                if ["node", "bun", "deno"].contains(exe) || exe.hasPrefix("node") {
                    for arg in p.argv.dropFirst() {
                        if let f = scriptHints.first(where: { arg.contains($0.0) })?.1 { family = f; break }
                    }
                    if family != nil { break }
                }
            }
        }
        if family == nil, let hint, let f = families[hint] { family = f }
        guard let family else { return nil }
        // 3. An unnamed custom config dir still names the harness: ~/.claude-work → claude-work.
        if configDir == nil {
            for p in procs { for k in configKeys { if let d = p.env[k] { configDir = normalize(d) } } }
        }
        if harness == nil {
            if let d = configDir, ![".claude", ".codex", ".pi"].contains((d as NSString).lastPathComponent) {
                harness = String((d as NSString).lastPathComponent.drop(while: { $0 == "." }))
            } else {
                harness = family
            }
        }
        // A Pi fork keeps its state in ~/.<name>/agent (pi-dev → ~/.pi-dev/agent).
        if configDir == nil, family == "pi", let h = harness, h != "pi",
           FileManager.default.fileExists(atPath: "\(home)/.\(h)/agent") { configDir = "\(home)/.\(h)/agent" }
        if skipModel { return (harness!, family, nil, configDir) }
        let session = family == "claude" ? Sessions.claude(pids: procs.map(\.pid), configDir: configDir) : nil
        let model = modelFromArgs(procs) ?? Models.fromSession(family: family, configDir: configDir, cwd: session?.cwd ?? cwd, sessionID: session?.id ?? sessionID)
        return (harness!, family, model.map(shortModel), configDir)
    }

    static func normalize(_ path: String) -> String {
        var p = path.replacingOccurrences(of: "$HOME", with: home).replacingOccurrences(of: "${HOME}", with: home)
        if p.hasPrefix("~") { p = home + p.dropFirst() }
        p = p.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    static func modelFromArgs(_ procs: [Proc]) -> String? {
        for p in procs {
            let a = p.argv
            for (i, arg) in a.enumerated() {
                if (arg == "--model" || arg == "-m"), i + 1 < a.count { return a[i + 1] }
                if arg.hasPrefix("--model=") { return String(arg.dropFirst(8)) }
                if arg == "--settings", i + 1 < a.count, let m = jsonModel(a[i + 1]) { return m }
            }
            if let m = p.env["ANTHROPIC_MODEL"] ?? p.env["OPENAI_MODEL"], !m.isEmpty { return m }
        }
        return nil
    }

    static func jsonModel(_ s: String) -> String? {
        guard s.hasPrefix("{"), let d = s.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return o["model"] as? String
    }

    /// "z-ai/glm-5.3-flash:reasoning-effort/high" → "glm-5.3-flash"; "claude-opus-5-5" stays.
    static func shortModel(_ m: String) -> String {
        var s = m
        if let c = s.firstIndex(of: ":") { s = String(s[..<c]) }
        if let slash = s.lastIndex(of: "/") { s = String(s[s.index(after: slash)...]) }
        if let b = s.firstIndex(of: "[") { s = String(s[..<b]) }
        s = s.replacingOccurrences(of: "(latest)", with: "")
        while s.hasSuffix("-") || s.hasSuffix(" ") { s.removeLast() }
        return s
    }

    // MARK: Delivery

    /// Submit `text` to a running agent as the user's next message.
    public static func send(_ text: String, to agent: LiveAgent) throws {
        switch agent.host {
        case .herdr: try Herdr.prompt(agent.address, text: text, who: agent.harness)
        case .tmux: try Tmux.paste(agent.address, text: text)
        case .terminal: try Terminals.typeInTerminal(tty: agent.address, text: text)
        case .iterm: try Terminals.typeInITerm(tty: agent.address, text: text)
        case .other: throw AgentError.failed("Iterum can’t type into \(agent.place). Paste it there.")
        }
    }

    /// Start a new thread: `launcher` in `cwd`, with `text` as the first message.
    /// Opens in herdr when it is running (a new tab beside that folder's agents), else in a new
    /// tmux window, else in a new Terminal window. Returns where it opened.
    @discardableResult
    public static func launch(_ launcher: Launcher, cwd: String, text: String, snapshot: Snapshot? = nil) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iterum-run", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("\(UUID().uuidString.prefix(8)).md")
        try text.write(to: file, atomically: true, encoding: .utf8)
        let flags = firstMessageArgs(launcher.family).map { $0 + " " }.joined()
        let command = "\(launcher.name) \(flags)\"$(cat \(Shell.quote(file.path)))\""
        if snapshot?.herdr ?? Herdr.available() {
            return try Herdr.launch(command: command, cwd: cwd, label: launcher.name, agents: snapshot?.agents ?? [])
        }
        if snapshot?.tmux ?? false {
            return try Tmux.launch(command: command, cwd: cwd)
        }
        return try Terminals.launchInTerminal(command: "cd \(Shell.quote(cwd)) && \(command)")
    }

    /// Bring the agent's pane to the front inside its multiplexer or terminal.
    /// Returns the path of the terminal app that shows it, for the caller to activate.
    @discardableResult
    public static func focus(_ agent: LiveAgent) -> String? {
        let table = ProcessTable.read()
        func appOf(_ pid: Int32) -> String? {
            for a in table.ancestors(of: pid) {
                if let r = a.argv.first?.range(of: ".app/Contents/MacOS/") { return String(a.argv[0][..<r.lowerBound]) + ".app" }
            }
            return nil
        }
        switch agent.host {
        case .herdr:
            if let h = Herdr.exe() { _ = Shell.run(h, ["agent", "focus", agent.address], timeout: 3) }
            let client = table.procs.values.first { (($0.argv.first ?? "") as NSString).lastPathComponent == "herdr" && !$0.argv.contains("server") && $0.tty != "??" }
            return client.flatMap { appOf($0.pid) }
        case .tmux:
            if let t = Shell.which("tmux") {
                _ = Shell.run(t, ["switch-client", "-t", agent.address])
                _ = Shell.run(t, ["select-window", "-t", agent.address])
                _ = Shell.run(t, ["select-pane", "-t", agent.address])
            }
            let client = table.procs.values.first { (($0.argv.first ?? "") as NSString).lastPathComponent.hasPrefix("tmux") && $0.tty != "??" }
            return client.flatMap { appOf($0.pid) }
        case .terminal:
            try? Terminals.osascript("""
            on run argv
              tell application "Terminal"
                repeat with w in windows
                  repeat with t in tabs of w
                    if tty of t is (item 1 of argv) then
                      set selected of t to true
                      set index of w to 1
                      return "ok"
                    end if
                  end repeat
                end repeat
              end tell
              return "ok"
            end run
            """, [agent.address])
            return "/System/Applications/Utilities/Terminal.app"
        case .iterm:
            try? Terminals.osascript("""
            on run argv
              tell application "iTerm2"
                repeat with w in windows
                  repeat with t in tabs of w
                    repeat with s in sessions of t
                      if tty of s is (item 1 of argv) then
                        select t
                        select s
                        return "ok"
                      end if
                    end repeat
                  end repeat
                end repeat
              end tell
              return "ok"
            end run
            """, [agent.address])
            return agent.pids.first.flatMap(appOf)
        case .other:
            return agent.pids.first.flatMap(appOf)
        }
    }

    /// Resolve "claude-work", "w1:p2", "my-app" or a thread title to one agent (CLI).
    public static func find(_ query: String, in agents: [LiveAgent]) -> LiveAgent? {
        let q = query.lowercased()
        return agents.first { $0.address.lowercased() == q || $0.id.lowercased() == q }
            ?? agents.first { $0.harness.lowercased() == q }
            ?? agents.first { $0.folder.lowercased() == q }
            ?? agents.first { ($0.title ?? "").lowercased().contains(q) }
            ?? agents.first { $0.cwd.lowercased().contains(q) }
    }
}

// MARK: - Launchers (the user's own commands)

enum Launchers {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: (Date, [Launcher])?

    /// Real agent binaries on the PATH plus the user's wrappers. Cached for a minute.
    static func all() -> [Launcher] {
        lock.lock(); defer { lock.unlock() }
        if let c = cached, -c.0.timeIntervalSinceNow < 60 { return c.1 }
        var out: [String: Launcher] = [:]
        for (name, fam) in Agents.families where name != "cmd" && Shell.which(name) != nil {
            out[name] = Launcher(name: name, family: fam)
        }
        for l in fromAliases() + fromScripts() { out[l.name] = l }
        let list = out.values.sorted { $0.name < $1.name }
        cached = (Date(), list)
        return list
    }

    /// `alias` from an interactive zsh: `claude-work='CLAUDE_CONFIG_DIR=$HOME/.claude-work claude'`.
    static func fromAliases() -> [Launcher] {
        let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.hasSuffix("zsh") || $0.hasSuffix("bash") ? $0 : nil } ?? "/bin/zsh"
        let r = Shell.run(shell, ["-ic", "alias"], timeout: 4)
        var out: [Launcher] = []
        for line in r.out.split(separator: "\n") {
            var s = String(line)
            if s.hasPrefix("alias ") { s.removeFirst(6) }
            guard let eq = s.firstIndex(of: "=") else { continue }
            let name = String(s[..<eq])
            var value = String(s[s.index(after: eq)...])
            if value.hasPrefix("'") && value.hasSuffix("'") && value.count >= 2 { value = String(value.dropFirst().dropLast()) }
            value = value.replacingOccurrences(of: "'\\''", with: "'")
            if let l = launcher(name: name, definition: value) { out.append(l) }
        }
        return out
    }

    /// Small shell wrappers in ~/.local/bin and ~/bin: `exec node '/…/pi-dev.mjs' "$@"`.
    static func fromScripts() -> [Launcher] {
        var out: [Launcher] = []
        for dir in ["\(Agents.home)/.local/bin", "\(Agents.home)/bin"] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where Agents.families[name] == nil {
                let path = "\(dir)/\(name)"
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
                      (attrs[.size] as? Int ?? 0) < 8192, (attrs[.type] as? FileAttributeType) == .typeRegular,
                      let text = try? String(contentsOfFile: path, encoding: .utf8), text.hasPrefix("#!") else { continue }
                if let l = launcher(name: name, definition: text) { out.append(l) }
            }
        }
        return out
    }

    static func launcher(name: String, definition d: String) -> Launcher? {
        guard name.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.-]*$"#, options: .regularExpression) != nil else { return nil }
        var configDir: String?
        if let m = d.range(of: #"(CLAUDE_CONFIG_DIR|CODEX_HOME|PIK?_CODING_AGENT_DIR)=("[^"]+"|'[^']+'|\S+)"#, options: .regularExpression) {
            configDir = Agents.normalize(String(d[m].split(separator: "=", maxSplits: 1)[1]))
        }
        var script: String?
        if let m = d.range(of: #"[~$/\w{}.\-]+\.(mjs|cjs|js|ts)\b"#, options: .regularExpression) {
            script = Agents.normalize(String(d[m]))
        }
        var family: String?
        let words = Set(d.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "-") }).map(String.init))
        for (exe, fam) in Agents.families where exe != "cmd" && words.contains(exe) { family = fam; break }
        // A wrapper is usually named after what it wraps: claude-work, myclaude, pi-dev.
        if family == nil {
            let n = name.lowercased()
            if n.contains("claude") { family = "claude" } else if n.contains("codex") { family = "codex" } else if n.hasPrefix("pi") { family = "pi" }
        }
        if family == nil, let script, let src = try? String(contentsOfFile: script, encoding: .utf8) {
            let head = src.prefix(40_000)
            // Otherwise it names what it starts: spawn("claude", …), "pi", "codex".
            for exe in ["claude", "codex", "pi", "opencode", "gemini", "kimi", "amp", "goose", "droid"] {
                if head.contains("\"\(exe)\"") || head.contains("'\(exe)'") { family = Agents.families[exe]; break }
            }
        }
        guard let family, configDir != nil || script != nil || name != family else { return nil }
        return Launcher(name: name, family: family, configDir: configDir, script: script)
    }
}

// MARK: - Session files (model and title when the process doesn't say)

enum Models {
    static func fromSession(family: String, configDir: String?, cwd: String, sessionID: String?) -> String? {
        let fm = FileManager.default
        switch family {
        case "claude":
            let root = (configDir ?? "\(Agents.home)/.claude") + "/projects/" + slug(cwd)
            var file: String?
            if let s = sessionID, fm.fileExists(atPath: "\(root)/\(s).jsonl") { file = "\(root)/\(s).jsonl" }
            if file == nil { file = newest(in: root, ext: "jsonl") }
            return file.flatMap { lastMatch(#""model":"([^"<][^"]*)""#, inTailOf: $0) }
        case "codex":
            let root = (configDir ?? "\(Agents.home)/.codex")
            if let s = sessionID, let f = find(in: root + "/sessions", containing: s), let m = lastMatch(#""model":"([^"]+)""#, inTailOf: f) { return m }
            return lastMatch(#"(?m)^model\s*=\s*"([^"]+)""#, inTailOf: root + "/config.toml")
        case "pi":
            let root = configDir ?? "\(Agents.home)/.pi/agent"
            return lastMatch(#""defaultModel"\s*:\s*"([^"]+)""#, inTailOf: root + "/settings.json")
        default:
            return nil
        }
    }

    /// Claude Code's project folder name: every non-alphanumeric character becomes "-".
    static func slug(_ path: String) -> String {
        String(path.map { $0.isLetter || $0.isNumber ? $0 : "-" })
    }

    static func newest(in dir: String, ext: String) -> String? {
        let key = URLResourceKey.contentModificationDateKey
        guard let urls = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: [key]) else { return nil }
        return urls.filter { $0.pathExtension == ext }
            .map { ($0, (try? $0.resourceValues(forKeys: [key]).contentModificationDate) ?? .distantPast) }
            .max { $0.1 < $1.1 }?.0.path
    }

    static func find(in dir: String, containing token: String) -> String? {
        guard let e = FileManager.default.enumerator(atPath: dir) else { return nil }
        var hits = 0
        while let p = e.nextObject() as? String {
            hits += 1
            if hits > 20_000 { return nil }
            if p.contains(token) && p.hasSuffix(".jsonl") { return "\(dir)/\(p)" }
        }
        return nil
    }

    static func lastMatch(_ pattern: String, inTailOf path: String, bytes: Int = 160_000) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > UInt64(bytes) ? size - UInt64(bytes) : 0)
        guard let data = try? h.readToEnd(), let s = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = s as NSString
        guard let m = re.matches(in: s, range: NSRange(location: 0, length: ns.length)).last, m.numberOfRanges > 1 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }
}

// MARK: - Process table

struct ProcessTable {
    var procs: [Int32: Agents.Proc] = [:]
    var children: [Int32: [Int32]] = [:]

    /// One `ps` for argv and one `ps -E` for the allow-listed environment keys.
    static func read() -> ProcessTable {
        var t = ProcessTable()
        let plain = Shell.run("/bin/ps", ["-axww", "-o", "pid=,ppid=,tty=,command="]).out
        var commands: [Int32: String] = [:]
        for line in plain.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = Int32(parts[0]), let ppid = Int32(parts[1]) else { continue }
            let cmd = String(parts[3].drop(while: { $0 == " " }))
            commands[pid] = cmd
            t.procs[pid] = Agents.Proc(pid: pid, ppid: ppid, tty: String(parts[2]), argv: split(cmd), env: [:])
            t.children[ppid, default: []].append(pid)
        }
        // Environment only for processes that look like agents or their launchers.
        let interesting = t.procs.values.filter { p in
            let exe = ((p.argv.first ?? "") as NSString).lastPathComponent
            return Agents.families[exe] != nil || exe.hasPrefix("node") || exe == "bun"
        }.map(\.pid)
        if !interesting.isEmpty {
            let withEnv = Shell.run("/bin/ps", ["-Eww", "-o", "pid=,command=", "-p", interesting.map(String.init).joined(separator: ",")]).out
            for line in withEnv.split(separator: "\n") {
                let s = line.drop(while: { $0 == " " })
                guard let sp = s.firstIndex(of: " "), let pid = Int32(s[..<sp]), let cmd = commands[pid] else { continue }
                let rest = s[s.index(after: sp)...]
                guard rest.hasPrefix(cmd) else { continue }
                var env: [String: String] = [:]
                for token in rest.dropFirst(cmd.count).split(separator: " ") {
                    guard let eq = token.firstIndex(of: "=") else { continue }
                    let key = String(token[..<eq])
                    if Agents.envAllowList.contains(key) { env[key] = String(token[token.index(after: eq)...]) }
                }
                t.procs[pid]?.env = env
            }
        }
        return t
    }

    /// Good-enough argv from a `ps` command line (paths with spaces are rare for agents).
    static func split(_ cmd: String) -> [String] { cmd.split(separator: " ").map(String.init) }

    func descendants(of pid: Int32) -> [Agents.Proc] {
        var out: [Agents.Proc] = [], stack = [pid]
        while let p = stack.popLast() {
            if let pr = procs[p] { out.append(pr) }
            stack += children[p] ?? []
            if out.count > 200 { break }
        }
        return out
    }

    func ancestors(of pid: Int32) -> [Agents.Proc] {
        var out: [Agents.Proc] = [], cur = procs[pid]?.ppid ?? 0
        while cur > 1, let p = procs[cur], out.count < 40 { out.append(p); cur = p.ppid }
        return out
    }
}

// MARK: - herdr

enum Herdr {
    static func exe() -> String? { Shell.which("herdr") }
    static func available() -> Bool {
        guard let h = exe() else { return false }
        return Shell.run(h, ["workspace", "list"], timeout: 2).status == 0
    }

    static func json(_ args: [String]) -> [String: Any]? {
        guard let h = exe() else { return nil }
        let r = Shell.run(h, args, timeout: 4)
        guard r.status == 0, let d = r.out.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return o["result"] as? [String: Any]
    }

    static func agents(table: ProcessTable, launchers: [Launcher]) -> (agents: [LiveAgent], pids: Set<Int32>)? {
        guard let list = json(["agent", "list"])?["agents"] as? [[String: Any]] else { return nil }
        var labels: [String: String] = [:]
        for w in (json(["workspace", "list"])?["workspaces"] as? [[String: Any]]) ?? [] {
            if let id = w["workspace_id"] as? String { labels[id] = w["label"] as? String ?? id }
        }
        // Each agent costs a process-info call and maybe a session-file read: do them in parallel.
        var results = [LiveAgent?](repeating: nil, count: list.count)
        var pidSets = [Set<Int32>](repeating: [], count: list.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let a = list[i]
            guard let pane = a["pane_id"] as? String else { return }
            let kind = a["agent"] as? String ?? ""
            let cwd = a["foreground_cwd"] as? String ?? a["cwd"] as? String ?? Agents.home
            var procs: [Agents.Proc] = [], mine = Set<Int32>()
            if let info = json(["pane", "process-info", "--pane", pane])?["process_info"] as? [String: Any] {
                for fp in (info["foreground_processes"] as? [[String: Any]]) ?? [] {
                    guard let pid = (fp["pid"] as? NSNumber)?.int32Value else { continue }
                    var p = table.procs[pid] ?? Agents.Proc(pid: pid, ppid: 0, tty: "", argv: [], env: [:])
                    if let argv = fp["argv"] as? [String], !argv.isEmpty { p.argv = argv }
                    procs.append(p)
                    // A launcher's children (node → claude) carry the config dir and model.
                    procs += table.descendants(of: pid).filter { $0.pid != pid }
                }
                if let shell = (info["shell_pid"] as? NSNumber)?.int32Value {
                    mine.formUnion(table.descendants(of: shell).map(\.pid))
                }
            }
            mine.formUnion(procs.map(\.pid))
            let session = (a["agent_session"] as? [String: Any])?["value"] as? String
            var (title, titleModel) = Titles.parse(a["terminal_title_stripped"] as? String)
            // Codex appends " | folder" to the thread title.
            let folderName = (cwd as NSString).lastPathComponent
            if let t = title, t.hasSuffix(" | \(folderName)") { title = String(t.dropLast(folderName.count + 3)) }
            var agent: LiveAgent?
            if var id = Agents.identify(procs, cwd: cwd, launchers: launchers, hint: kind, sessionID: session) {
                if id.model == nil { id.model = titleModel.map(Agents.shortModel) }
                let ws = a["workspace_id"] as? String ?? ""
                agent = LiveAgent(
                    id: "herdr:\(pane)", host: .herdr, address: pane, harness: id.harness, family: id.family,
                    model: id.model, title: title, cwd: cwd,
                    status: LiveAgent.Status(rawValue: a["agent_status"] as? String ?? "") ?? .unknown,
                    place: "herdr · \(labels[ws] ?? ws)", app: nil,
                    activity: (a["state_change_seq"] as? NSNumber)?.intValue ?? 0,
                    pids: procs.map(\.pid), configDir: id.configDir)
                Sessions.refine(&agent!)
            }
            lock.lock(); results[i] = agent; pidSets[i] = mine; lock.unlock()
        }
        let out = results.compactMap { $0 }
        let pids = pidSets.reduce(into: Set<Int32>()) { $0.formUnion($1) }
        return (out, pids)
    }

    /// The live status of one pane (cheap: one call).
    static func status(_ pane: String) -> LiveAgent.Status? {
        guard let a = json(["agent", "get", pane])?["agent"] as? [String: Any] else { return nil }
        return LiveAgent.Status(rawValue: a["agent_status"] as? String ?? "")
    }

    static func prompt(_ pane: String, text: String, who: String) throws {
        guard let h = exe() else { throw AgentError.failed("herdr is not installed.") }
        let r = Shell.run(h, ["agent", "prompt", pane, text], timeout: 15)
        guard r.status != 0 else { return }
        let err = r.err + r.out
        if err.contains("agent_blocked") { throw AgentError.blocked(who) }
        if err.contains("not_found") || err.contains("no agent") || err.contains("unknown pane") { throw AgentError.gone }
        throw AgentError.failed("herdr: " + (Shell.errorMessage(err) ?? "could not submit (exit \(r.status))."))
    }

    static func launch(command: String, cwd: String, label: String, agents: [LiveAgent]) throws -> String {
        guard let h = exe() else { throw AgentError.failed("herdr is not installed.") }
        // Beside the agents already working in that folder, else in the focused workspace.
        var ws = agents.first { $0.host == .herdr && $0.cwd == cwd }.map { String($0.address.split(separator: ":")[0]) }
        if ws == nil {
            ws = ((json(["workspace", "list"])?["workspaces"] as? [[String: Any]]) ?? [])
                .first { $0["focused"] as? Bool == true }?["workspace_id"] as? String
        }
        var args = ["tab", "create", "--cwd", cwd, "--label", label, "--focus"]
        if let ws { args += ["--workspace", ws] }
        let r = Shell.run(h, args, timeout: 6)
        guard r.status == 0, let d = r.out.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let res = o["result"] as? [String: Any],
              let pane = (res["root_pane"] as? [String: Any])?["pane_id"] as? String else {
            throw AgentError.failed("herdr: " + (Shell.errorMessage(r.err) ?? "could not open a tab."))
        }
        // Give the new shell a moment to reach its prompt, then type the command.
        Thread.sleep(forTimeInterval: 0.35)
        let run = Shell.run(h, ["pane", "run", pane, command], timeout: 6)
        guard run.status == 0 else { throw AgentError.failed("herdr: " + (Shell.errorMessage(run.err) ?? "could not start \(label).")) }
        return "herdr"
    }
}

// MARK: - tmux

enum Tmux {
    static func agents(table: ProcessTable, launchers: [Launcher]) -> (agents: [LiveAgent], pids: Set<Int32>)? {
        guard let t = Shell.which("tmux") else { return nil }
        let r = Shell.run(t, ["list-panes", "-a", "-F", "#{pane_id}\t#{pane_pid}\t#{pane_current_path}\t#{session_name}:#{window_index}.#{pane_index}\t#{pane_title}"], timeout: 2)
        guard r.status == 0 else { return nil }
        var out: [LiveAgent] = [], pids = Set<Int32>()
        for line in r.out.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 5, let shell = Int32(f[1]) else { continue }
            let procs = table.descendants(of: shell)
            pids.formUnion(procs.map(\.pid))
            // The pane's own process may be a shell or the agent itself (`tmux new 'claude'`).
            let shells: Set<String> = ["zsh", "-zsh", "bash", "-bash", "fish", "sh", "login"]
            let candidates = procs.filter { !shells.contains((($0.argv.first ?? "") as NSString).lastPathComponent) }
            guard let id = Agents.identify(candidates, cwd: f[2], launchers: launchers) else { continue }
            let (title, _) = Titles.parse(f[4])
            var agent = LiveAgent(id: "tmux:\(f[0])", host: .tmux, address: f[0], harness: id.harness, family: id.family,
                                  model: id.model, title: title, cwd: f[2], status: .unknown, place: "tmux · \(f[3])", app: nil,
                                  pids: candidates.map(\.pid), configDir: id.configDir)
            Sessions.refine(&agent)
            out.append(agent)
        }
        return (out, pids)
    }

    static func paste(_ pane: String, text: String) throws {
        guard let t = Shell.which("tmux") else { throw AgentError.failed("tmux is not installed.") }
        let buffer = "iterum-\(UUID().uuidString.prefix(6))"
        guard Shell.run(t, ["load-buffer", "-b", buffer, "-"], stdin: text).status == 0 else { throw AgentError.failed("tmux: could not load the prompt.") }
        let p = Shell.run(t, ["paste-buffer", "-p", "-d", "-b", buffer, "-t", pane])
        guard p.status == 0 else { throw p.err.contains("can't find") ? AgentError.gone : AgentError.failed("tmux: " + p.err) }
        Thread.sleep(forTimeInterval: 0.12)
        _ = Shell.run(t, ["send-keys", "-t", pane, "Enter"])
    }

    static func launch(command: String, cwd: String) throws -> String {
        guard let t = Shell.which("tmux") else { throw AgentError.failed("tmux is not installed.") }
        let r = Shell.run(t, ["new-window", "-P", "-F", "#{pane_id}", "-c", cwd])
        guard r.status == 0 else { throw AgentError.failed("tmux: " + r.err) }
        let pane = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = Shell.run(t, ["send-keys", "-t", pane, "-l", command])
        _ = Shell.run(t, ["send-keys", "-t", pane, "Enter"])
        return "tmux"
    }
}

// MARK: - Plain terminals

enum Terminals {
    static let hostApps: [(String, LiveAgent.Host)] = [("Terminal", .terminal), ("iTerm2", .iterm), ("iTerm", .iterm)]

    static func agents(table: ProcessTable, launchers: [Launcher], skip: Set<Int32>) -> [LiveAgent] {
        // Group candidate agent processes by tty, outside herdr and tmux.
        var byTTY: [String: [Agents.Proc]] = [:]
        for p in table.procs.values where !skip.contains(p.pid) && p.tty != "??" && !p.tty.isEmpty {
            let exe = ((p.argv.first ?? "") as NSString).lastPathComponent
            guard Agents.families[exe] != nil || exe.hasPrefix("node") || exe == "bun" else { continue }
            let anc = table.ancestors(of: p.pid)
            if anc.contains(where: { let e = (($0.argv.first ?? "") as NSString).lastPathComponent; return e == "herdr" || e.hasPrefix("tmux") }) { continue }
            byTTY[p.tty, default: []].append(p)
        }
        var out: [LiveAgent] = []
        for (tty, procs) in byTTY {
            // Cheap check first: only real agents are worth an lsof for their folder.
            guard Agents.identify(procs, cwd: "/", launchers: launchers, skipModel: true) != nil else { continue }
            let cwd = Shell.cwd(of: procs.map(\.pid)) ?? Agents.home
            guard let id = Agents.identify(procs, cwd: cwd, launchers: launchers) else { continue }
            // The terminal app is the first ancestor that lives in an .app bundle.
            var appName = "Terminal window"
            for a in table.ancestors(of: procs[0].pid) {
                if let r = a.argv.first?.range(of: ".app/Contents/MacOS/") {
                    appName = ((String(a.argv[0][..<r.lowerBound]) as NSString).lastPathComponent)
                    break
                }
            }
            let host = hostApps.first { appName == $0.0 }?.1 ?? .other
            let path = tty.hasPrefix("/dev/") ? tty : "/dev/" + tty
            var agent = LiveAgent(id: "tty:\(path)", host: host, address: path, harness: id.harness, family: id.family,
                                  model: id.model, title: nil, cwd: cwd, status: .unknown, place: appName, app: appName,
                                  pids: procs.map(\.pid), configDir: id.configDir)
            Sessions.refine(&agent)
            out.append(agent)
        }
        return out
    }

    /// The tab is found by its tty; text goes in as one bracketed paste, then Return.
    static func typeInTerminal(tty: String, text: String) throws {
        let script = """
        on run argv
          set payload to (ASCII character 27) & "[200~" & (item 1 of argv) & (ASCII character 27) & "[201~"
          tell application "Terminal"
            repeat with w in windows
              repeat with t in tabs of w
                if tty of t is (item 2 of argv) then
                  do script payload in t
                  return "ok"
                end if
              end repeat
            end repeat
          end tell
          return "gone"
        end run
        """
        try osascript(script, [text, tty])
    }

    static func typeInITerm(tty: String, text: String) throws {
        let script = """
        on run argv
          set payload to (ASCII character 27) & "[200~" & (item 1 of argv) & (ASCII character 27) & "[201~"
          tell application "iTerm2"
            repeat with w in windows
              repeat with t in tabs of w
                repeat with s in sessions of t
                  if tty of s is (item 2 of argv) then
                    tell s to write text payload
                    return "ok"
                  end if
                end repeat
              end repeat
            end repeat
          end tell
          return "gone"
        end run
        """
        try osascript(script, [text, tty])
    }

    static func launchInTerminal(command: String) throws -> String {
        try osascript("""
        on run argv
          tell application "Terminal"
            activate
            do script (item 1 of argv)
          end tell
          return "ok"
        end run
        """, [command])
        return "Terminal"
    }

    /// Arguments travel as argv, never spliced into the script source.
    static func osascript(_ source: String, _ args: [String]) throws {
        let r = Shell.run("/usr/bin/osascript", ["-"] + args, stdin: source, timeout: 15)
        let out = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        if out == "gone" { throw AgentError.gone }
        guard r.status == 0 else {
            if r.err.contains("-1743") || r.err.contains("Not authorized") {
                throw AgentError.failed("Allow Iterum to control your terminal: System Settings → Privacy & Security → Automation.")
            }
            throw AgentError.failed(Shell.errorMessage(r.err) ?? "The terminal did not accept the prompt.")
        }
    }
}

// MARK: - Titles

enum Titles {
    static let generic: Set<String> = ["claude code", "claude", "codex", "pi", "command code", "opencode", "gemini", "zsh", "bash", "fish", "kimi"]

    /// Terminal titles carry the thread name, sometimes "Thread · folder · model".
    static func parse(_ raw: String?) -> (title: String?, model: String?) {
        guard var t = raw?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return (nil, nil) }
        t = String(t.drop(while: { !($0.isLetter || $0.isNumber) }))
        var model: String?
        let parts = t.components(separatedBy: " · ")
        if parts.count >= 2, let last = parts.last, last.rangeOfCharacter(from: .decimalDigits) != nil, last.contains("-") || last.contains(".") {
            model = last.trimmingCharacters(in: CharacterSet(charactersIn: "… "))
            t = parts[0]
        }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "… ").union(.whitespaces))
        let host = ProcessInfo.processInfo.hostName.lowercased()
        if generic.contains(t.lowercased()) || t.count < 2 || t.lowercased() == host || t.hasSuffix(".local") { return (nil, model) }
        return (t, model)
    }
}

// MARK: - Shell

public enum Shell {
    public struct Result { public var status: Int32; public var out: String; public var err: String }

    /// Run a program with arguments as argv (no shell), reading both pipes without deadlock.
    public static func run(_ exe: String, _ args: [String], stdin: String? = nil, timeout: Double = 5) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPath.joined(separator: ":")
        p.environment = env
        let out = Pipe(), err = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardError = err
        p.standardInput = stdin == nil ? FileHandle.nullDevice : inp
        do { try p.run() } catch { return Result(status: -1, out: "", err: "\(error.localizedDescription)") }
        if let stdin {
            DispatchQueue.global().async {
                try? inp.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
                try? inp.fileHandleForWriting.close()
            }
        }
        var errData = Data()
        let g = DispatchGroup()
        g.enter()
        DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        g.wait()
        return Result(status: p.terminationStatus, out: String(decoding: outData, as: UTF8.self), err: String(decoding: errData, as: UTF8.self))
    }

    /// The user's PATH as a login shell sees it, plus the usual install locations.
    public static let searchPath: [String] = {
        let h = NSHomeDirectory()
        var dirs = ["\(h)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(h)/bin", "\(h)/.bun/bin",
                    "\(h)/.npm-global/bin", "\(h)/.cargo/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        for d in (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init) where !dirs.contains(d) { dirs.append(d) }
        return dirs
    }()

    public static func which(_ name: String) -> String? {
        for d in searchPath {
            let p = "\(d)/\(name)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// The working directory of the first of these processes that reports one.
    static func cwd(of pids: [Int32]) -> String? {
        for pid in pids {
            let r = run("/usr/sbin/lsof", ["-a", "-d", "cwd", "-p", String(pid), "-Fn"], timeout: 2)
            if let line = r.out.split(separator: "\n").first(where: { $0.hasPrefix("n/") }) { return String(line.dropFirst()) }
        }
        return nil
    }

    /// herdr and others print `{"error":{"code":…,"message":…}}` on stderr.
    static func errorMessage(_ s: String) -> String? {
        if let d = s.data(using: .utf8), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
           let e = o["error"] as? [String: Any], let m = e["message"] as? String { return m }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : String(t.prefix(200))
    }
}
