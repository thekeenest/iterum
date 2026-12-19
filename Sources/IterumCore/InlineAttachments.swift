import Foundation

/// Files and images live in the prompt's text where they were pasted or dropped, as Markdown links that
/// read fine anywhere: `![screenshot.png](attachment:screenshot.png)` for an image, `[spec.pdf](attachment:spec.pdf)`
/// for any other file. The file itself is a copy in the library's Attachments folder. Copy and Run replace
/// each reference with the file's absolute path, which is what Claude Code, Codex and other agents open.
public enum InlineAttachments {
    /// 1: "!" for an image, 2: the label, 3: the attachment's file name (percent-encoded).
    public static let pattern = try! NSRegularExpression(pattern: #"(!?)\[([^\]\n]*)\]\(attachment:([^)\s]+)\)"#)

    public struct Ref: Equatable, Sendable {
        public var range: NSRange
        public var isImage: Bool
        public var label: String
        public var name: String
    }

    public static func refs(in text: String, range: NSRange? = nil) -> [Ref] {
        guard text.contains("(attachment:") else { return [] }
        let ns = text as NSString
        return pattern.matches(in: text, range: range ?? NSRange(location: 0, length: ns.length)).map { m in
            Ref(range: m.range, isImage: m.range(at: 1).length > 0, label: ns.substring(with: m.range(at: 2)),
                name: decode(ns.substring(with: m.range(at: 3))))
        }
    }

    /// The reference to put in the text for an attachment.
    public static func token(for a: Attachment) -> String {
        let label = a.name.replacingOccurrences(of: "]", with: ")").replacingOccurrences(of: "[", with: "(")
        return (a.kind == .image ? "!" : "") + "[\(label)](attachment:\(encode(a.name)))"
    }

    public static func encode(_ name: String) -> String {
        var allowed = CharacterSet.urlPathAllowed; allowed.remove(charactersIn: "()[] ")
        return name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name
    }
    public static func decode(_ s: String) -> String { s.removingPercentEncoding ?? s }

    /// A path as an agent's prompt should carry it: quoted when it has spaces.
    public static func shellPath(_ path: String) -> String { path.contains(" ") ? "\"\(path)\"" : path }

    /// Replaces each reference with what `resolve` gives for its file name (or leaves it when nil).
    public static func expand(_ text: String, _ resolve: (Ref) -> String?) -> String {
        let found = refs(in: text)
        guard !found.isEmpty else { return text }
        let out = NSMutableString(string: text)
        for r in found.reversed() { if let s = resolve(r) { out.replaceCharacters(in: r.range, with: s) } }
        return out as String
    }
}
