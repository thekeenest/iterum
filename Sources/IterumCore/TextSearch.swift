import Foundation

/// Find and replace inside one prompt's text. Plain text by default; whole words and regular
/// expressions on request. Ranges are UTF-16, the way NSString and the editor count.
public struct TextSearch: Equatable, Sendable {
    public var query: String
    public var matchCase: Bool
    public var wholeWord: Bool
    public var regex: Bool

    public init(_ query: String, matchCase: Bool = false, wholeWord: Bool = false, regex: Bool = false) {
        self.query = query
        self.matchCase = matchCase
        self.wholeWord = wholeWord
        self.regex = regex
    }

    public enum Outcome: Equatable, Sendable {
        case empty
        case invalidPattern
        case matches([NSRange], capped: Bool)
    }

    /// The compiled expression, or nil when the query is empty or not a valid pattern.
    public func expression() -> NSRegularExpression? {
        guard !query.isEmpty else { return nil }
        var pattern = regex ? query : NSRegularExpression.escapedPattern(for: query)
        // Word edges by letters and digits, so "{{scope" still matches as a whole word.
        if wholeWord { pattern = #"(?<![\p{L}\p{N}_])(?:"# + pattern + #")(?![\p{L}\p{N}_])"# }
        var options: NSRegularExpression.Options = []
        if !matchCase { options.insert(.caseInsensitive) }
        if regex { options.insert(.anchorsMatchLines) }
        return try? NSRegularExpression(pattern: pattern, options: options)
    }

    /// Every match, in order. Zero-length matches (`^`, `\b`, `a*`) are skipped: there is nothing to
    /// show or replace. Stops after `limit` matches.
    public func run(in text: String, limit: Int = 50_000) -> Outcome {
        guard !query.isEmpty else { return .empty }
        guard let re = expression() else { return .invalidPattern }
        var out: [NSRange] = []
        var capped = false
        re.enumerateMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) { m, _, stop in
            guard let r = m?.range, r.length > 0 else { return }
            if out.count == limit { capped = true; stop.pointee = true; return }
            out.append(r)
        }
        return .matches(out, capped: capped)
    }

    /// What one match becomes. In regex mode the replacement is a template (`$1`, `\$` for a dollar
    /// sign); otherwise it is taken literally.
    public func replacement(for range: NSRange, in text: String, with template: String) -> String {
        guard let re = expression() else { return template }
        let t = regex ? template : NSRegularExpression.escapedTemplate(for: template)
        // Transparent bounds: lookarounds (whole word) still see the text around the match.
        guard let m = re.firstMatch(in: text, options: [.anchored, .withTransparentBounds, .withoutAnchoringBounds], range: range),
              m.range == range
        else { return template }
        return re.replacementString(for: m, in: text, offset: 0, template: t)
    }

    /// The text with every given match replaced, and the replacements themselves (in match order),
    /// for one undoable edit.
    public func replacingAll(_ ranges: [NSRange], in text: String, with template: String) -> (text: String, replacements: [String]) {
        let reps = ranges.map { replacement(for: $0, in: text, with: template) }
        let out = NSMutableString(string: text)
        for (r, s) in zip(ranges, reps).reversed() { out.replaceCharacters(in: r, with: s) }
        return (out as String, reps)
    }
}
