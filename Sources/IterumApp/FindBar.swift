import SwiftUI
import AppKit
import IterumCore

/// Find and replace in the open prompt (⌘F, ⌥⌘F). Every match is marked as you type, the current one
/// in the accent; ↩ and ⇧↩ (or ⌘G and ⇧⌘G) step through them, and closing leaves the current match
/// selected in the text, ready to edit. Marks are TextKit 2 rendering attributes: they are drawn, never
/// stored, so the prompt's text and its undo history are untouched until you replace.
@Observable
final class PromptFinder {
    var visible = false
    var showReplace = false
    var query = "" { didSet { if query != oldValue { note = nil; refresh() } } }
    var replacement = ""
    var matchCase = false { didSet { if matchCase != oldValue { refresh() } } }
    var wholeWord = false { didSet { if wholeWord != oldValue { refresh() } } }
    var regex = false { didSet { if regex != oldValue { refresh() } } }
    private(set) var count = 0
    private(set) var capped = false
    private(set) var current: Int?
    private(set) var invalid = false
    /// A short result after Replace All ("Replaced 12").
    private(set) var note: String?
    /// Bumped to move keyboard focus into the find or the replace field.
    private(set) var focusFind = 0
    private(set) var focusReplace = 0

    @ObservationIgnored weak var textView: PromptTextView?
    @ObservationIgnored private var ranges: [NSRange] = []
    /// Where the search starts: the caret when the bar opened, then the current match.
    @ObservationIgnored private var anchor = 0
    @ObservationIgnored private var pending: DispatchWorkItem?
    @ObservationIgnored private var painted: NSRange?

    var search: TextSearch { TextSearch(query, matchCase: matchCase, wholeWord: wholeWord, regex: regex) }
    var hasQuery: Bool { !query.isEmpty }

    // MARK: Editor lifecycle

    func attach(_ tv: PromptTextView) {
        textView = tv
        anchor = 0
        if visible { refresh() }
    }

    func detach(_ tv: PromptTextView) {
        guard textView === tv else { return }
        unpaint()
        textView = nil
    }

    /// The prompt's text changed under the bar: find again shortly, from where you are.
    func textDidChange() {
        guard visible, hasQuery else { return }
        if let tv = textView { anchor = tv.selectedRange().location }
        schedule(delay: (textView?.string.utf16.count ?? 0) > 200_000 ? 0.25 : 0.08)
    }

    /// Scrolling brings other matches into view; marks are kept near the viewport only.
    func viewportDidChange() {
        guard visible, !ranges.isEmpty else { return }
        paint(force: false)
    }

    // MARK: Commands

    /// Opens the bar. Selected text (one line) becomes the query; with nothing selected the last query
    /// stays, else the library search is offered.
    func open(replace: Bool = false, fallback: String = "") {
        guard let tv = textView, tv.window?.isKeyWindow ?? true else { return }
        if let sel = selectedLine(tv) { query = sel } else if query.isEmpty, !fallback.isEmpty { query = fallback }
        if replace { showReplace = true }
        anchor = tv.selectedRange().location
        if !visible {
            withAnimation(.easeOut(duration: 0.16)) { visible = true }
        }
        refresh(reveal: true)
        if replace && hasQuery { focusReplace += 1 } else { focusFind += 1 }
    }

    func useSelection() {
        guard let tv = textView, let sel = selectedLine(tv) else { NSSound.beep(); return }
        anchor = tv.selectedRange().location
        query = sel
        if !visible { withAnimation(.easeOut(duration: 0.16)) { visible = true } }
        refresh(reveal: true)
    }

    func close() {
        guard visible else { return }
        let tv = textView
        let hit = current.flatMap { $0 < ranges.count ? ranges[$0] : nil }
        pending?.cancel()
        unpaint()
        ranges = []; count = 0; current = nil; note = nil
        withAnimation(.easeOut(duration: 0.14)) { visible = false }
        guard let tv else { return }
        tv.window?.makeFirstResponder(tv)
        if let hit { tv.setSelectedRange(hit); tv.scrollRangeToVisible(hit) }
    }

    func next() { step(+1) }
    func previous() { step(-1) }

    private func step(_ d: Int) {
        if !visible {
            guard hasQuery, let tv = textView else { open(); return }
            anchor = tv.selectedRange().location + (d > 0 ? tv.selectedRange().length : 0)
            withAnimation(.easeOut(duration: 0.16)) { visible = true }
            refresh(reveal: true, fromCaret: d)
            return
        }
        if pending != nil { refresh(reveal: false) }
        guard !ranges.isEmpty else { NSSound.beep(); return }
        let n = ranges.count
        current = current.map { (($0 + d) % n + n) % n } ?? (d > 0 ? 0 : n - 1)
        anchor = ranges[current!].location
        paint(force: true)
        reveal()
    }

    func replaceCurrent() {
        guard let tv = textView, let i = current, i < ranges.count else { NSSound.beep(); return }
        let r = ranges[i]
        let rep = search.replacement(for: r, in: tv.string, with: replacement)
        guard Self.apply([(r, rep)], to: tv, name: "Replace") else { return }
        anchor = r.location + (rep as NSString).length
        refresh(reveal: true)
    }

    func replaceAll() {
        guard let tv = textView, !ranges.isEmpty else { NSSound.beep(); return }
        let text = tv.string
        let rs = ranges
        let reps = rs.map { search.replacement(for: $0, in: text, with: replacement) }
        guard Self.apply(Array(zip(rs, reps)), to: tv, name: "Replace All") else { return }
        anchor = rs[0].location
        refresh()
        note = "Replaced \(rs.count.formatted())"
    }

    /// One edit of several ranges (ascending, not overlapping), undoable as one step. The text view's own
    /// undo for programmatic edits restores the text without telling its delegate, so the prompt on disk
    /// kept the replaced text; this registers its own undo, which goes through the same path (and saves).
    @discardableResult
    static func apply(_ edits: [(NSRange, String)], to tv: PromptTextView, name: String) -> Bool {
        guard let ts = tv.textStorage, !edits.isEmpty else { return false }
        let ns = ts.string as NSString
        let old = edits.map { ns.substring(with: $0.0) }
        let undoWas = tv.allowsUndo
        let um = tv.undoManager   // nil while allowsUndo is off
        tv.allowsUndo = false
        defer { tv.allowsUndo = undoWas }
        guard tv.shouldChangeText(inRanges: edits.map { NSValue(range: $0.0) }, replacementStrings: edits.map(\.1)) else { return false }
        ts.beginEditing()
        for (r, s) in edits.reversed() { ts.replaceCharacters(in: r, with: s) }
        ts.endEditing()
        tv.didChangeText()
        // The same places in the new text, holding what was there before.
        var shift = 0
        var inverse: [(NSRange, String)] = []
        for ((r, s), o) in zip(edits, old) {
            let len = (s as NSString).length
            inverse.append((NSRange(location: r.location + shift, length: len), o))
            shift += len - r.length
        }
        if undoWas, let um {
            tv.breakUndoCoalescing()
            um.registerUndo(withTarget: tv) { tv in
                apply(inverse, to: tv, name: name)
                tv.setSelectedRange(NSRange(location: inverse[0].0.location, length: 0))
            }
            um.setActionName(name)
        }
        return true
    }

    // MARK: Searching

    private func schedule(delay: Double) {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.refresh() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    /// Finds every match and picks the current one: the first at or after the anchor (wrapping), or
    /// for ⌘G / ⇧⌘G from a closed bar, the next or previous one from the caret.
    func refresh(reveal show: Bool = false, fromCaret d: Int = 0) {
        pending?.cancel(); pending = nil
        guard visible, let tv = textView else { return }
        let text = tv.string
        switch search.run(in: text) {
        case .empty:
            ranges = []; invalid = false; capped = false
        case .invalidPattern:
            ranges = []; invalid = true; capped = false
        case .matches(let found, let c):
            // References to files are drawn as chips; their markup is hidden, so it is never a match.
            let hidden = InlineAttachments.refs(in: text).map(\.range)
            ranges = hidden.isEmpty ? found : found.filter { m in !hidden.contains { NSIntersectionRange($0, m).length > 0 } }
            invalid = false; capped = c
        }
        count = ranges.count
        if ranges.isEmpty {
            current = nil
        } else if d < 0 {
            current = ranges.lastIndex { $0.location < anchor } ?? ranges.count - 1
        } else {
            current = ranges.firstIndex { $0.location >= anchor } ?? 0
        }
        paint(force: true)
        if show || d != 0 { reveal() }
    }

    // MARK: Drawing

    private func unpaint() {
        guard let tv = textView, let tlm = tv.textLayoutManager else { return }
        if painted != nil { tlm.removeRenderingAttribute(.backgroundColor, for: tlm.documentRange) }
        painted = nil
        tv.findCurrent = nil
        tv.redrawText()
    }

    /// Marks the matches around the viewport (a few screens either way), so a prompt with ten thousand
    /// matches costs no more than one with ten.
    private func paint(force: Bool) {
        guard let tv = textView, let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager else { return }
        let doc = tcm.documentRange
        let window: NSRange = {
            guard let vp = tlm.textViewportLayoutController.viewportRange else { return NSRange(location: 0, length: 40_000) }
            let a = tcm.offset(from: doc.location, to: vp.location), b = tcm.offset(from: doc.location, to: vp.endLocation)
            let lo = max(0, a - 20_000)
            return NSRange(location: lo, length: b + 20_000 - lo)
        }()
        if !force, let p = painted, NSIntersectionRange(p, window).length == window.length { return }
        if painted != nil { tlm.removeRenderingAttribute(.backgroundColor, for: doc) }
        painted = window
        let cur = current.flatMap { $0 < ranges.count ? ranges[$0] : nil }
        tv.findCurrent = cur
        let lo = lowerBound(window.location)
        var i = lo
        while i < ranges.count, ranges[i].location < NSMaxRange(window) {
            let r = ranges[i]
            if let tr = textRange(r, tcm) {
                tlm.addRenderingAttribute(.backgroundColor, value: r == cur ? Folio.nsFindCurrent : Folio.nsFindMatch, for: tr)
            }
            i += 1
        }
        tv.redrawText()
    }

    private func lowerBound(_ loc: Int) -> Int {
        var lo = 0, hi = ranges.count
        while lo < hi { let m = (lo + hi) / 2; if NSMaxRange(ranges[m]) <= loc { lo = m + 1 } else { hi = m } }
        return lo
    }

    private func textRange(_ r: NSRange, _ tcm: NSTextContentManager) -> NSTextRange? {
        guard let a = tcm.location(tcm.documentRange.location, offsetBy: r.location),
              let b = tcm.location(a, offsetBy: r.length) else { return nil }
        return NSTextRange(location: a, end: b)
    }

    /// Scrolls the current match into the middle third of the page when it is out of view.
    private func reveal() {
        guard let tv = textView, let r = tv.findCurrent, let rect = tv.rect(for: r), let clip = tv.enclosingScrollView?.contentView
        else { return }
        let visible = clip.documentVisibleRect.insetBy(dx: 0, dy: 40)
        guard !visible.contains(rect) else { return }
        let y = max(0, min(rect.midY - clip.bounds.height / 3, tv.frame.height - clip.bounds.height))
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
        tv.enclosingScrollView?.reflectScrolledClipView(clip)
        paint(force: false)
    }

    private func selectedLine(_ tv: NSTextView) -> String? {
        let r = tv.selectedRange()
        guard r.length > 0, r.length < 300 else { return nil }
        let s = (tv.string as NSString).substring(with: r)
        return s.contains("\n") ? nil : s
    }
}

extension PromptTextView {
    /// TextKit 2 draws each laid-out paragraph in its own subview, and a removed rendering attribute
    /// stays on screen until that view redraws: mark the whole visible tree for display.
    func redrawText() {
        func mark(_ v: NSView) { v.needsDisplay = true; v.subviews.forEach(mark) }
        mark(self)
    }

    /// The bounding rectangle of a character range, in view coordinates.
    func rect(for r: NSRange) -> NSRect? {
        guard let tlm = textLayoutManager, let tcm = tlm.textContentManager,
              let a = tcm.location(tcm.documentRange.location, offsetBy: r.location),
              let b = tcm.location(a, offsetBy: r.length), let tr = NSTextRange(location: a, end: b) else { return nil }
        var out: NSRect?
        tlm.ensureLayout(for: tr)
        tlm.enumerateTextSegments(in: tr, type: .standard, options: []) { _, frame, _, _ in
            out = out.map { $0.union(frame) } ?? frame
            return true
        }
        return out.map { $0.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y) }
    }

    /// A fine accent outline around the current match, so it reads at a glance among the others.
    func drawFindCurrent(in dirtyRect: NSRect) {
        guard let r = findCurrent, let tlm = textLayoutManager, let tcm = tlm.textContentManager,
              let a = tcm.location(tcm.documentRange.location, offsetBy: r.location),
              let b = tcm.location(a, offsetBy: r.length), let tr = NSTextRange(location: a, end: b) else { return }
        Folio.nsRubric.setStroke()
        tlm.enumerateTextSegments(in: tr, type: .standard, options: []) { _, frame, _, _ in
            let f = frame.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y).insetBy(dx: -1.5, dy: -0.5)
            guard f.intersects(dirtyRect) else { return true }
            let p = NSBezierPath(roundedRect: f, xRadius: 3, yRadius: 3)
            p.lineWidth = 1.25
            p.stroke()
            return true
        }
    }
}

// MARK: The bar

/// Sits above the text on the page's measure. ↩ next, ⇧↩ previous, esc closes; in the replace field
/// ↩ replaces the current match and moves on.
struct FindBar: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focus: Field?
    enum Field { case find, replace }

    var body: some View {
        let f = model.finder
        @Bindable var finder = f
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button { withAnimation(.easeOut(duration: 0.15)) { f.showReplace.toggle() }; if f.showReplace { focus = .replace } } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .bold))
                        .rotationEffect(.degrees(f.showReplace ? 90 : 0))
                }
                .buttonStyle(IconButtonStyle(size: 22))
                .help(f.showReplace ? "Hide replace" : "Replace (⌥⌘F)")
                .accessibilityLabel(f.showReplace ? "Hide replace" : "Show replace")

                TextField("Find in prompt", text: $finder.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($focus, equals: .find)
                    .onKeyPress(.return, phases: .down) { press in
                        press.modifiers.contains(.shift) ? f.previous() : f.next()
                        return .handled
                    }
                    .onExitCommand { f.close() }
                    .accessibilityLabel("Find in prompt")

                Text(status(f))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(f.invalid || (f.hasQuery && f.count == 0) ? Folio.rubric : Folio.slate)
                    .lineLimit(1)
                    .fixedSize()

                HStack(spacing: 1) {
                    OptionToggle(on: $finder.matchCase, help: "Match case") { Text("Aa") }
                    OptionToggle(on: $finder.wholeWord, help: "Whole words only") { Text("ab").underline() }
                    OptionToggle(on: $finder.regex, help: "Regular expression: $1 in the replacement inserts a group") { Text(".*") }
                }
                .padding(.leading, 2)

                Rectangle().fill(Folio.rule).frame(width: 1, height: 14).padding(.horizontal, 2)

                Button { f.previous() } label: { Image(systemName: "chevron.up").font(.system(size: 10.5, weight: .semibold)) }
                    .buttonStyle(IconButtonStyle(size: 22)).disabled(f.count == 0)
                    .help("Previous match (⇧↩ or ⇧⌘G)").accessibilityLabel("Previous match")
                Button { f.next() } label: { Image(systemName: "chevron.down").font(.system(size: 10.5, weight: .semibold)) }
                    .buttonStyle(IconButtonStyle(size: 22)).disabled(f.count == 0)
                    .help("Next match (↩ or ⌘G)").accessibilityLabel("Next match")
                Button { f.close() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                    .buttonStyle(IconButtonStyle(size: 22))
                    .help("Done (esc): leaves the current match selected").accessibilityLabel("Close find")
            }
            .frame(height: 32)

            if f.showReplace {
                HStack(spacing: 6) {
                    Color.clear.frame(width: 22, height: 1)
                    TextField("Replace with", text: $finder.replacement)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($focus, equals: .replace)
                        .onKeyPress(.return, phases: .down) { press in
                            press.modifiers.contains(.option) ? f.replaceAll() : f.replaceCurrent()
                            return .handled
                        }
                        .onExitCommand { f.close() }
                        .accessibilityLabel("Replace with")
                    Button("Replace") { f.replaceCurrent() }
                        .buttonStyle(TextChipStyle()).disabled(f.current == nil)
                        .help("Replace this match and go to the next (↩)")
                    Button("All") { f.replaceAll() }
                        .buttonStyle(TextChipStyle()).disabled(f.count == 0)
                        .help("Replace every match, in one step you can undo (⌥↩)")
                }
                .frame(height: 30)
                .padding(.bottom, 2)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, 6)
        .background(RoundedRectangle(cornerRadius: Folio.fieldRadius + 2, style: .continuous).fill(Folio.ink.opacity(0.055)))
        .overlay(RoundedRectangle(cornerRadius: Folio.fieldRadius + 2, style: .continuous)
            .strokeBorder(focus != nil ? Folio.rubric.opacity(0.55) : Folio.rule, lineWidth: 1))
        .animation(.easeOut(duration: 0.15), value: focus)
        // Focus set during onAppear can be dropped while the bar is still joining the window: set it on
        // the next turn, and once more shortly after if it didn't take.
        .onAppear {
            let want: Field = f.showReplace && f.hasQuery && f.focusReplace > 0 ? .replace : .find
            DispatchQueue.main.async { focus = want }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { if focus == nil { focus = want } }
        }
        .onChange(of: f.focusFind) { focus = .find }
        .onChange(of: f.focusReplace) { focus = .replace }
    }

    private func status(_ f: PromptFinder) -> String {
        if let n = f.note { return n }
        if f.invalid { return "Invalid pattern" }
        guard f.hasQuery else { return "" }
        if f.count == 0 { return "No matches" }
        let total = f.count.formatted() + (f.capped ? "+" : "")
        return f.current.map { "\(($0 + 1).formatted()) of \(total)" } ?? total
    }
}

/// A small two-state option: slate when off, the accent on a soft fill when on.
private struct OptionToggle<Label: View>: View {
    @Binding var on: Bool
    let help: String
    @ViewBuilder var label: Label
    @State private var hovering = false
    var body: some View {
        Button { on.toggle() } label: {
            label
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(on ? Folio.rubric : hovering ? Folio.ink : Folio.slate)
                .frame(width: 26, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(on ? Folio.rubric.opacity(0.14) : Folio.ink.opacity(hovering ? 0.07 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A quiet text button for the replace row.
private struct TextChipStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ChipBody(label: configuration.label, pressed: configuration.isPressed)
    }
    private struct ChipBody<L: View>: View {
        let label: L
        let pressed: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false
        var body: some View {
            label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(enabled ? Folio.ink : Folio.ash)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(Capsule().fill(Folio.ink.opacity(pressed ? 0.14 : hovering && enabled ? 0.09 : 0.06)))
                .onHover { hovering = $0 }
        }
    }
}
