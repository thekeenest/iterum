import Foundation

/// Values read from a working folder at send time: `{{@branch}}`, `{{@status}}`, `{{@diff}}`, `{{@folder}}`.
///
/// Git runs with optional locks off, so it never takes `index.lock` while an agent in the same
/// folder is using git. `{{@diff}}` stays small on purpose: the file list with line counts, plus
/// the full diff only when it is short. The agent receiving the prompt can run `git diff` itself.
/// Paths that usually hold secrets (.env, keys, certificates) are never inlined.
public enum Workspace {
    static let inlineLimit = 8_000
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (Date, String)] = [:]

    public static func value(_ name: String, in folder: String) -> String {
        let key = name + "\u{1}" + folder
        lock.lock()
        if let c = cache[key], -c.0.timeIntervalSinceNow < 5 { lock.unlock(); return c.1 }
        lock.unlock()
        let v = compute(name, folder)
        lock.lock(); cache[key] = (Date(), v); lock.unlock()
        return v
    }

    static func compute(_ name: String, _ folder: String) -> String {
        switch name {
        case "folder": return folder
        case "branch":
            let b = git(["symbolic-ref", "--short", "-q", "HEAD"], folder)
            if !b.isEmpty { return b }
            let sha = git(["rev-parse", "--short", "HEAD"], folder)
            return sha.isEmpty ? "(not a git repository)" : "detached at \(sha)"
        case "status":
            guard isRepo(folder) else { return "(not a git repository)" }
            let lines = git(["status", "--short", "--untracked-files=normal"], folder).split(separator: "\n").map(String.init)
            if lines.isEmpty { return "clean" }
            return lines.count > 50 ? (lines.prefix(50) + ["… and \(lines.count - 50) more"]).joined(separator: "\n") : lines.joined(separator: "\n")
        case "diff":
            guard isRepo(folder) else { return "(not a git repository)" }
            let base = git(["rev-parse", "-q", "--verify", "HEAD"], folder).isEmpty ? [] : ["HEAD"]
            let stat = git(["diff", "--stat=100", "--no-color"] + base, folder)
            if stat.isEmpty { return "No uncommitted changes." }
            let files = git(["diff", "--name-only"] + base, folder).split(separator: "\n").map(String.init)
            let safe = files.filter { !isSecret($0) }
            var full = safe.isEmpty ? "" : git(["diff", "--no-color", "--no-ext-diff", "--no-textconv", "-U3"] + base + ["--"] + safe, folder)
            if full.utf8.count > inlineLimit { full = "" }
            var out = stat
            if !full.isEmpty { out += "\n\n```diff\n" + full + "\n```" }
            else { out += "\n\n(Run `git diff` in \((folder as NSString).abbreviatingWithTildeInPath) for the full change.)" }
            if safe.count < files.count { out += "\n(Files that may hold secrets are listed above but not shown.)" }
            return out
        default: return ""
        }
    }

    static func isRepo(_ folder: String) -> Bool { git(["rev-parse", "--is-inside-work-tree"], folder) == "true" }

    static func isSecret(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        if name.hasPrefix(".env") || name.hasPrefix("id_rsa") || name.hasPrefix("id_ed25519") || name.contains("secret") { return true }
        return ["pem", "key", "p12", "pfx", "keystore"].contains((name as NSString).pathExtension)
    }

    static func git(_ args: [String], _ folder: String) -> String {
        guard let g = Shell.which("git") else { return "" }
        let r = Shell.run(g, ["--no-optional-locks", "-C", folder] + args, timeout: 4)
        return r.status == 0 ? r.out.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }
}
