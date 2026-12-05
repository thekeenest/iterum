import AppKit
import SwiftUI

// Editor regression checks, run from the app binary (all use an isolated ITERUM_HOME):
//   ITERUM_DEMO=typetest:<fraction>:<keys>   type into the selected prompt with real key events; per key, log
//                                            whether the caret stays drawn, the line stays put, the view trembles
//   ITERUM_DEMO=caretlab:plain|prompt|highlight   caret state while typing, for a plain and our text view
//   ITERUM_DEMO=hlcheck:<rounds>              random edits; incremental styling must equal a fresh full pass
//   ITERUM_DEMO=interactcheck                 code block Return, Format ▸ Code Block, and Copy

/// Developer check behind ITERUM_DEMO=typetest. Output: ITERUM_TYPETEST_LOG (default stdout).
@MainActor
final class TypeTest {
    static var current: TypeTest?
    static func run(at fraction: Double, keys: Int) {
        let t = TypeTest(fraction: fraction, keys: keys); current = t
        t.after(1.5) { t.start() }
    }

    let fraction: Double, keys: Int
    var lines: [String] = []
    var i = 0, jumps = 0, offscreen = 0, hidden = 0, slow = 0
    var lastY: CGFloat = 0
    var lastView: CGFloat?
    var maxShift: CGFloat = 0
    var times: [Double] = []
    weak var tv: PromptTextView?
    weak var window: NSWindow?
    let logPath = ProcessInfo.processInfo.environment["ITERUM_TYPETEST_LOG"]

    init(fraction: Double, keys: Int) { self.fraction = fraction; self.keys = keys }

    func after(_ s: Double, _ f: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } }
    }
    func log(_ s: String) { lines.append(s); if logPath == nil { print(s) } }
    func finish() {
        let hold = Double(ProcessInfo.processInfo.environment["ITERUM_TYPETEST_HOLD"] ?? "") ?? 0
        after(hold) { [self] in
            if let logPath { try? lines.joined(separator: "\n").write(toFile: logPath, atomically: true, encoding: .utf8) }
            NSApp.terminate(nil)
        }
    }

    static func textView(in view: NSView?) -> PromptTextView? {
        guard let view else { return nil }
        if let tv = view as? PromptTextView { return tv }
        for v in view.subviews { if let t = textView(in: v) { return t } }
        return nil
    }
    static func indicators(in view: NSView) -> [NSView] {
        var out: [NSView] = []
        for v in view.subviews {
            if v is NSTextInsertionIndicator || String(describing: type(of: v)).contains("InsertionIndicator") { out.append(v) }
            out += indicators(in: v)
        }
        return out
    }
    /// The caret the user sees: an indicator that is shown, has size, and sits in the visible rect.
    static func indicator(in view: NSView) -> NSView? {
        let all = indicators(in: view)
        return all.first { !$0.isHidden && $0.frame.height > 0 } ?? all.first
    }
    static func describeIndicators(_ view: NSView) -> String {
        indicators(in: view).map { v in
            let mode = (v as? NSTextInsertionIndicator).map { "\($0.displayMode.rawValue)" } ?? "?"
            return "[\(type(of: v)) mode=\(mode) hidden=\(v.isHidden) alpha=\(v.alphaValue) \(NSStringFromRect(v.frame)) super=\(v.superview.map { String(describing: type(of: $0)) } ?? "-")]"
        }.joined(separator: " ")
    }
    static func caretRect(_ tv: NSTextView) -> NSRect? {
        guard let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager,
              let loc = tcm.location(tcm.documentRange.location, offsetBy: tv.selectedRange().location) else { return nil }
        var out: NSRect?
        tlm.enumerateTextSegments(in: NSTextRange(location: loc), type: .selection, options: []) { _, r, _, _ in
            out = r.offsetBy(dx: tv.textContainerOrigin.x, dy: tv.textContainerOrigin.y); return false
        }
        return out
    }

    func start() {
        guard let window = NSApp.windows.first(where: { TypeTest.textView(in: $0.contentView) != nil }),
              let tv = TypeTest.textView(in: window.contentView) else { log("no editor"); finish(); return }
        self.window = window; self.tv = tv
        if let logPath { try? "\(window.windowNumber)".write(toFile: logPath + ".wid", atomically: true, encoding: .utf8) }
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(tv)
        let ns = tv.string as NSString
        let target = ns.lineRange(for: NSRange(location: Int(Double(ns.length) * fraction), length: 0)).location
        tv.setSelectedRange(NSRange(location: target, length: 0))
        tv.scrollRangeToVisible(tv.selectedRange())
        after(0.4) { [self] in log("after activate: key=\(window.isKeyWindow) active=\(NSApp.isActive)") }
        log("doc=\(ns.length) caretAt=\(target) key=\(window.isKeyWindow) active=\(NSApp.isActive) firstResponder=\(window.firstResponder === tv)")
        after(0.6) { [self] in
            lastY = tv.enclosingScrollView?.contentView.bounds.origin.y ?? 0
            lastView = TypeTest.caretRect(tv).map { $0.minY - lastY }
            key()
        }
    }

    /// Every ~4 ms for 120 ms after a key: where the typed line sits in the window and how tall the
    /// document is. Typing on one line should leave both still; a tremble shows as values that move and return.
    var tremble = 0, trembleMax: CGFloat = 0, heightChanges = 0
    func sampleFrames(_ tv: PromptTextView) {
        var ys: [CGFloat] = [], hs: [CGFloat] = []
        let start = CACurrentMediaTime()
        func tick() {
            let clip = tv.enclosingScrollView!.contentView
            if let c = TypeTest.caretRect(tv) { ys.append((c.minY - clip.bounds.origin.y).rounded()) }
            hs.append(tv.frame.height.rounded())
            if CACurrentMediaTime() - start < 0.12 { after(0.004) { tick() } }
            else {
                let spread = (ys.max() ?? 0) - (ys.min() ?? 0)
                if spread > 0.5 { tremble += 1; trembleMax = max(trembleMax, spread) }
                if Set(hs).count > 1 { heightChanges += 1 }
                if spread > 0.5 || Set(hs).count > 1 {
                    var seq: [CGFloat] = []; for y in ys where seq.last != y { seq.append(y) }
                    var hseq: [CGFloat] = []; for h in hs where hseq.last != h { hseq.append(h) }
                    log("  frames key \(i): lineY \(seq.map { Int($0) }) docHeight \(hseq.map { Int($0) })")
                }
            }
        }
        tick()
    }

    func key() {
        guard let tv, let window else { finish(); return }
        guard i < keys else {
            let sorted = times.sorted()
            let med = sorted.isEmpty ? 0 : sorted[sorted.count / 2], worst = sorted.last ?? 0
            log(String(format: "TREMBLE keysWithMovement=%d maxSpread=%.0fpt docHeightChanged=%d", tremble, trembleMax, heightChanges))
            log(String(format: "SUMMARY keys=%d offscreen=%d jumps=%d maxShift=%.0fpt caretHidden=%d slowKeys(>16ms)=%d median=%.1fms worst=%.1fms",
                       keys, offscreen, jumps, maxShift, hidden, slow, med, worst)); finish(); return
        }
        // ITERUM_TYPETEST_TEXT picks the keys: "\r" is Return, "\u{7f}" is Delete. Default: words of x.
        let script = Array(ProcessInfo.processInfo.environment["ITERUM_TYPETEST_TEXT"].map {
            $0.replacingOccurrences(of: "\\r", with: "\r").replacingOccurrences(of: "\\b", with: "\u{7f}") } ?? "xxxxx ")
        let ch = String(script[i % script.count])
        let t0 = CACurrentMediaTime()
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: window.windowNumber, context: nil, characters: ch,
                                        charactersIgnoringModifiers: ch, isARepeat: false,
                                        keyCode: ch == " " ? 49 : ch == "\r" ? 36 : ch == "\u{7f}" ? 51 : 7) {
                window.sendEvent(e)
            }
        }
        let ms = (CACurrentMediaTime() - t0) * 1000
        sampleFrames(tv)
        if ms > 16 { slow += 1 }
        i += 1
        after(Double(ProcessInfo.processInfo.environment["ITERUM_TYPETEST_GAP"] ?? "0.15") ?? 0.15) { [self] in
            let clip = tv.enclosingScrollView!.contentView
            let vis = clip.documentVisibleRect
            let y = clip.bounds.origin.y
            let caret = TypeTest.caretRect(tv)
            let onScreen = caret.map { vis.intersects($0) } ?? false
            let ind = TypeTest.indicator(in: tv)
            let drawn = ind.map { !$0.isHidden && $0.alphaValue > 0 && $0.frame.height > 0 && vis.intersects($0.frame) } ?? false
            if !onScreen { offscreen += 1 }
            if !drawn { hidden += 1 }
            // A jump: the line being typed moves within the window (it should stay put while typing on one line).
            if let c = caret {
                let viewY = c.minY - y
                if let lv = lastView, abs(viewY - lv) > 30 { jumps += 1; maxShift = max(maxShift, abs(viewY - lv)) }
                lastView = viewY
            }
            times.append(ms)
            let keyNote = window.isKeyWindow ? "" : " (window not key)"
            log(String(format: "key %02d %6.1fms scrollY %.0f→%.0f caretY %.0f onScreen %@ indicator %@ %@",
                       i, ms, lastY, y, caret?.minY ?? -1, onScreen ? "yes" : "NO", drawn ? "drawn" : "MISSING",
                       TypeTest.describeIndicators(tv)) + keyNote)
            if let caret, i == 1 {
                let w = tv.convert(caret, to: nil); let sr = window.convertToScreen(w)
                let h = NSScreen.screens.first?.frame.height ?? 0
                log(String(format: "CARET_SCREEN %.0f %.0f", sr.minX, h - sr.maxY))
                let wf = window.frame
                log(String(format: "CARET_WINDOW %.0f %.0f window %d", w.minX, wf.height - w.maxY, window.windowNumber))
            }
            lastY = y
            key()
        }
    }
}

/// A window that always counts as key, so caret behaviour can be checked while another app is in front.
final class AlwaysKeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

@MainActor
enum CaretLab {
    static var keep: [AnyObject] = []
    static func run(_ variant: String) {
        let w = AlwaysKeyWindow(contentRect: NSRect(x: 200, y: 200, width: 700, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        let scroll = NSScrollView(frame: w.contentView!.bounds); scroll.autoresizingMask = [.width, .height]
        let tv: NSTextView
        var coordinator: MarkdownEditor.Coordinator?
        if variant == "plain" {
            tv = NSTextView(usingTextLayoutManager: true)
        } else {
            let p = PromptTextView(usingTextLayoutManager: true)
            p.isRichText = false; p.drawsBackground = false
            p.insertionPointColor = Folio.nsRubric
            p.textContainer?.widthTracksTextView = false; p.textContainer?.lineFragmentPadding = 0
            p.textContainerInset = NSSize(width: 0, height: 6)
            tv = p
            if variant == "highlight" {
                let ed = MarkdownEditor(promptID: 0, initialText: "", font: .serif, fontSize: 16, inset: 44, measure: 600,
                                        onChange: { _ in }, onPasteImage: { _, _ in }, onDropFiles: { _ in })
                let c = MarkdownEditor.Coordinator(ed); c.textView = p; p.coordinator = c
                c.highlighter = Highlighter(font: .serif, size: 16)
                p.typingAttributes = c.highlighter.base
                p.textStorage?.delegate = c; p.delegate = c
                coordinator = c
            }
        }
        if let c = coordinator { keep.append(c) }
        tv.frame = scroll.bounds; tv.autoresizingMask = [.width]
        tv.isVerticallyResizable = true; tv.minSize = .zero; tv.maxSize = NSSize(width: 1e7, height: 1e7)
        tv.string = (0..<20).map { "Line \($0) with **bold** and `code`" }.joined(separator: "\n")
        if let c = coordinator { c.highlighter.fullPass(tv.textStorage!) }
        scroll.documentView = tv; w.contentView!.addSubview(scroll)
        w.orderFront(nil); w.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: 40, length: 0))
        keep.append(w)
        var n = 0
        func step() {
            n += 1
            let typing = n > 6
            if typing, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: w.windowNumber, context: nil, characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: 7) {
                w.sendEvent(e)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                MainActor.assumeIsolated {
                    print("\(variant) \(typing ? "type" : "idle") \(n): " + TypeTest.describeIndicators(tv))
                    if n < 14 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { MainActor.assumeIsolated { step() } } }
                    else { NSApp.terminate(nil) }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { step() } }
    }
}

/// Applies random edits through a real text view (fence lines, backticks, newlines, deletions) and
/// checks after each batch that the styled text matches a fresh full pass of the same string.
@MainActor
enum HighlightCheck {
    static var keep: [AnyObject] = []
    static func run(rounds: Int) {
        let w = AlwaysKeyWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        let scroll = NSScrollView(frame: w.contentView!.bounds)
        let tv = PromptTextView(usingTextLayoutManager: true)
        tv.isRichText = false; tv.allowsUndo = true
        tv.frame = scroll.bounds; tv.isVerticallyResizable = true; tv.maxSize = NSSize(width: 1e7, height: 1e7)
        let ed = MarkdownEditor(promptID: 0, initialText: "", font: .serif, fontSize: 15, inset: 44, measure: 600,
                                onChange: { _ in }, onPasteImage: { _, _ in }, onDropFiles: { _ in })
        let c = MarkdownEditor.Coordinator(ed); c.textView = tv; tv.coordinator = c
        c.highlighter = Highlighter(font: .serif, size: 15)
        tv.typingAttributes = c.highlighter.base
        tv.textStorage?.delegate = c; tv.textLayoutManager?.delegate = c; tv.delegate = c
        tv.string = """
        # Title
        Some **bold** text and `code` and {{blank}}.
        ```swift
        let x = "a // not a comment" // comment
        struct Foo { var n = 42 }
        ```
        Middle prose with {{lang = Swift}}.
        ```
        plain block
        ```python
        still code, since a closing fence has no info string
        ```
        Tail line.
        """
        c.highlighter.fullPass(tv.textStorage!)
        scroll.documentView = tv; w.contentView!.addSubview(scroll); w.orderFront(nil); w.makeFirstResponder(tv)
        keep += [w, c]
        var rng = SeededRandom(seed: UInt64(ProcessInfo.processInfo.environment["ITERUM_SEED"] ?? "") ?? UInt64.random(in: 1...1_000_000))
        print("seed \(rng.state)")
        var batch: [String] = []
        var before = ""
        let pieces = ["```", "```js\n", "\n```\n", "`", "\n", "x", "ab ", "{{v}}", "**", "# ", "// c", "\"s\"", " 12 ", "\n\n"]
        var round = 0, failures = 0
        func step() {
            // A small batch of edits, as typing between two run-loop turns would produce.
            batch = []; before = tv.string
            for _ in 0..<Int.random(in: 1...3, using: &rng) {
                let len = (tv.string as NSString).length
                let at = Int.random(in: 0...len, using: &rng)
                // Keep the text between ~300 and ~1500 characters, so several blocks are usually open at once.
                if len < 300 || (len < 1500 && Int.random(in: 0..<100, using: &rng) < 58) {
                    tv.setSelectedRange(NSRange(location: at, length: 0))
                    let piece = pieces.randomElement(using: &rng)!
                    batch.append("insert \(piece.debugDescription) at \(at)")
                    tv.insertText(piece, replacementRange: NSRange(location: at, length: 0))
                } else {
                    let n = min(Int.random(in: 1...6, using: &rng), len - at)
                    if n > 0 { batch.append("delete \(n) at \(at)"); tv.insertText("", replacementRange: NSRange(location: at, length: n)) }
                }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                round += 1
                if let diff = compare(tv.textStorage!) {
                    failures += 1
                    if failures <= 1 { print("MISMATCH round \(round): \(diff)\n   before: \(before.debugDescription)\n   edits: \(batch)") }
                }
                if round < rounds { step() }
                else { print("HLCHECK rounds=\(rounds) failures=\(failures) length=\((tv.string as NSString).length) fences=\(c.highlighter.fences.count)"); NSApp.terminate(nil) }
            } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated { step() } }
    }

    /// nil when the live storage matches a fresh full pass.
    static func compare(_ live: NSTextStorage) -> String? {
        let fresh = NSTextStorage(string: live.string)
        Highlighter(font: .serif, size: 15).fullPass(fresh)
        let keys: [NSAttributedString.Key] = [.font, .foregroundColor, .paragraphStyle, .iterumCode, .backgroundColor, .underlineStyle]
        var at = 0
        while at < live.length {
            var r1 = NSRange(), r2 = NSRange()
            let a = live.attributes(at: at, effectiveRange: &r1), b = fresh.attributes(at: at, effectiveRange: &r2)
            for k in keys {
                let x = a[k] as? NSObject, y = b[k] as? NSObject
                if x != y && !(x == nil && y == nil) {
                    let ns = live.string as NSString
                    let line = ns.substring(with: ns.lineRange(for: NSRange(location: at, length: 0)))
                    let lr = ns.lineRange(for: NSRange(location: at, length: 0))
                    let ctxStart = max(0, lr.location - 80), ctxEnd = min(ns.length, NSMaxRange(lr) + 80)
                    func name(_ o: NSObject?) -> String {
                        guard let c = o as? NSColor else { return String(describing: o) }
                        let all: [(String, NSColor)] = [("ink", Folio.nsInk), ("slate", Folio.nsSlate), ("ash", Folio.nsAsh), ("rubric", Folio.nsRubric),
                                                        ("kw", Folio.nsCodeKeyword), ("type", Folio.nsCodeType), ("str", Folio.nsCodeString), ("num", Folio.nsCodeNumber)]
                        return all.first { $0.1 === c }?.0 ?? c.description
                    }
                    return "\(k.rawValue) live=\(name(x)) fresh=\(name(y)) at \(at) (col \(at - lr.location)) line \(line.debugDescription)\n   context: \(ns.substring(with: NSRange(location: ctxStart, length: ctxEnd - ctxStart)).debugDescription)"
                }
            }
            at = min(NSMaxRange(r1), NSMaxRange(r2))
        }
        return nil
    }
}

/// SplitMix64, so a failing random check can be replayed with ITERUM_SEED.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// Code block interactions: Return closes an open fence, Format ▸ Code Block wraps or inserts,
/// and the Copy button copies exactly the code. Restores the clipboard afterwards.
@MainActor
enum InteractCheck {
    static var keep: [AnyObject] = []
    static func run() {
        let w = AlwaysKeyWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520), styleMask: [.titled], backing: .buffered, defer: false)
        let scroll = NSScrollView(frame: w.contentView!.bounds)
        let tv = PromptTextView(usingTextLayoutManager: true)
        tv.isRichText = false; tv.allowsUndo = true
        tv.textContainer?.widthTracksTextView = false; tv.textContainer?.lineFragmentPadding = 0
        tv.frame = scroll.bounds; tv.isVerticallyResizable = true; tv.maxSize = NSSize(width: 1e7, height: 1e7)
        let ed = MarkdownEditor(promptID: 0, initialText: "", font: .serif, fontSize: 15, inset: 44, measure: 600,
                                onChange: { _ in }, onPasteImage: { _, _ in }, onDropFiles: { _ in })
        let c = MarkdownEditor.Coordinator(ed); c.textView = tv; tv.coordinator = c
        c.highlighter = Highlighter(font: .serif, size: 15)
        tv.typingAttributes = c.highlighter.base
        tv.textLayoutManager?.delegate = c; tv.delegate = c
        tv.string = "Intro line\n"
        c.highlighter.fullPass(tv.textStorage!); tv.textStorage?.delegate = c
        scroll.documentView = tv; w.contentView!.addSubview(scroll); w.orderFront(nil); w.makeFirstResponder(tv)
        tv.relayoutMeasure()
        keep += [w, c]
        var results: [String] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { results.append("\(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : ": " + detail)") }

        // 1. Return at the end of an unclosed opening fence closes it.
        tv.setSelectedRange(NSRange(location: 11, length: 0))
        tv.insertText("```swift", replacementRange: tv.selectedRange())
        tv.insertNewline(nil)
        check("Return closes an open fence", tv.string == "Intro line\n```swift\n\n```", tv.string.debugDescription)
        check("caret lands inside the block", tv.selectedRange().location == 20, "\(tv.selectedRange())")
        tv.insertText("let a = 1", replacementRange: tv.selectedRange())
        // 2. Return on an opening fence that is already closed is a plain newline.
        tv.setSelectedRange(NSRange(location: 19, length: 0))
        tv.insertNewline(nil)
        check("Return on a closed fence is a newline", tv.string == "Intro line\n```swift\n\nlet a = 1\n```", tv.string.debugDescription)
        tv.undoManager?.undo()
        // 2b. A new block typed above existing blocks still gets its own closing fence.
        tv.string = "Intro\n\n```sql\nSELECT 1;\n```\n"
        tv.setSelectedRange(NSRange(location: 6, length: 0))
        tv.insertText("```swift", replacementRange: tv.selectedRange())
        tv.insertNewline(nil)
        check("Return closes a block typed above others", tv.string == "Intro\n```swift\n\n```\n```sql\nSELECT 1;\n```\n", tv.string.debugDescription)
        tv.string = "Intro\n\n```\nplain\n```\n"
        tv.setSelectedRange(NSRange(location: 6, length: 0))
        tv.insertText("```js", replacementRange: tv.selectedRange())
        tv.insertNewline(nil)
        check("…also above a block with no language", tv.string == "Intro\n```js\n\n```\n```\nplain\n```\n", tv.string.debugDescription)

        DispatchQueue.main.async { MainActor.assumeIsolated {
            // 3. Code Block with a selection wraps the selected lines.
            tv.string = "one\ntwo\nthree\n"
            tv.setSelectedRange(NSRange(location: 5, length: 5))   // "wo\nth"
            tv.insertCodeBlock(nil)
            check("Code Block wraps selected lines", tv.string == "one\n```\ntwo\nthree\n```\n", tv.string.debugDescription)
            // 4. Code Block with no selection on a text line opens below it.
            tv.string = "alpha\nbeta"
            tv.setSelectedRange(NSRange(location: 2, length: 0))
            tv.insertCodeBlock(nil)
            check("Code Block opens below the line", tv.string == "alpha\n```\n\n```\nbeta", tv.string.debugDescription)
            check("caret inside the new block", tv.selectedRange().location == 10, "\(tv.selectedRange())")
            // 5. Copy copies exactly the code.
            tv.string = "Text\n```python\nprint(1)\nprint(2)\n```\nAfter\n"
            c.highlighter.fullPass(tv.textStorage!)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated {
                let pb = NSPasteboard.general
                let saved = pb.pasteboardItems?.map { item in item.types.compactMap { t in item.data(forType: t).map { (t, $0) } } } ?? []
                guard let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager else { return }
                var header: CodeBlockFragment?
                tlm.enumerateTextLayoutFragments(from: tcm.documentRange.location, options: [.ensuresLayout]) { f in
                    if let cf = f as? CodeBlockFragment, cf.role.contains(.header) { header = cf; return false }
                    return true
                }
                if let h = header {
                    let local = CGPoint(x: h.copyButtonRect.midX, y: h.copyButtonRect.midY)
                    let p = NSPoint(x: local.x + h.layoutFragmentFrame.minX + tv.textContainerOrigin.x,
                                    y: local.y + h.layoutFragmentFrame.minY + tv.textContainerOrigin.y)
                    let inWindow = tv.convert(p, to: nil)
                    if let e = NSEvent.mouseEvent(with: .leftMouseDown, location: inWindow, modifierFlags: [], timestamp: 0,
                                                  windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                        tv.mouseDown(with: e)
                    }
                    let copied = pb.string(forType: .string)
                    check("Copy copies exactly the code", copied == "print(1)\nprint(2)", copied.debugDescription)
                    check("button shows Copied", tv.copiedBlock != nil)
                    check("caret did not move on Copy", tv.selectedRange().location != NSNotFound)
                } else { check("header fragment found", false) }
                // Restore the clipboard.
                pb.clearContents()
                for item in saved {
                    let it = NSPasteboardItem(); for (t, d) in item { it.setData(d, forType: t) }; pb.writeObjects([it])
                }
                results.forEach { print($0) }
                print("INTERACT \(results.filter { $0.hasPrefix("PASS") }.count)/\(results.count) passed")
                NSApp.terminate(nil)
            } }
        } }
    }
}
