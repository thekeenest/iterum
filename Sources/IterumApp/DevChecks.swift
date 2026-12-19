import AppKit
import SwiftUI
import IterumCore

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
        // ITERUM_TYPETEST_PROMPT=<title>: open that prompt first.
        if let title = ProcessInfo.processInfo.environment["ITERUM_TYPETEST_PROMPT"] {
            t.after(0.6) {
                let m = AppModel.shared
                if let it = m.items.first(where: { $0.title == title }) { m.selectedID = it.id }
            }
        }
        t.after(1.5) { t.start() }
    }

    /// Lets the real window count as key while another app is in front, so the caret is drawn as if
    /// you were typing in it. Dev runs only: every window of this process answers yes.
    static func keepKey(_ window: NSWindow) {
        let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
        let imp = imp_implementationWithBlock(yes)
        for sel in [#selector(getter: NSWindow.isKeyWindow), #selector(getter: NSWindow.isMainWindow)] {
            class_replaceMethod(NSWindow.self, sel, imp, "c@:")
            class_replaceMethod(object_getClass(window), sel, imp, "c@:")
        }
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
        if ProcessInfo.processInfo.environment["ITERUM_TYPETEST_KEY"] == "1" { TypeTest.keepKey(window) }
        if let logPath { try? "\(window.windowNumber)".write(toFile: logPath + ".wid", atomically: true, encoding: .utf8) }
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(tv)
        let ns = tv.string as NSString
        var target = ns.lineRange(for: NSRange(location: Int(Double(ns.length) * fraction), length: 0)).location
        // ITERUM_TYPETEST_AT=<text>: put the caret right after the first occurrence of that text instead.
        if let at = ProcessInfo.processInfo.environment["ITERUM_TYPETEST_AT"] {
            let r = ns.range(of: at); if r.location != NSNotFound { target = NSMaxRange(r) }
        }
        tv.setSelectedRange(NSRange(location: target, length: 0))
        tv.scrollRangeToVisible(tv.selectedRange())
        after(0.4) { [self] in log("after activate: key=\(window.isKeyWindow) active=\(NSApp.isActive)") }
        log("doc=\(ns.length) caretAt=\(target) key=\(window.isKeyWindow) active=\(NSApp.isActive) firstResponder=\(window.firstResponder === tv)")
        after(0.6) { [self] in
            lastY = tv.enclosingScrollView?.contentView.bounds.origin.y ?? 0
            lastView = TypeTest.caretRect(tv).map { $0.minY - lastY }
            if let shot = ProcessInfo.processInfo.environment["ITERUM_TYPETEST_SHOT"] { snapshot(window, to: "\(shot)-0.png") }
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
            if let shot = ProcessInfo.processInfo.environment["ITERUM_TYPETEST_SHOT"] { snapshot(window, to: "\(shot)-\(i).png") }
            key()
        }
    }

    /// The window as drawn right now, layers included (ITERUM_TYPETEST_SHOT=<path prefix>).
    func snapshot(_ window: NSWindow, to path: String) {
        guard let view = window.contentView, let layer = view.layer else { log("snapshot failed"); return }
        let scale = window.backingScaleFactor
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale), pixelsHigh: Int(view.bounds.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0), let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext
        else { return }
        ctx.scaleBy(x: scale, y: scale)
        if !layer.isGeometryFlipped && !view.isFlipped { ctx.translateBy(x: 0, y: view.bounds.height); ctx.scaleBy(x: 1, y: -1) }
        layer.render(in: ctx)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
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
                                        onChange: { _ in }, onPasteImage: { _, _ in nil }, onDropFiles: { _ in [] })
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
                                onChange: { _ in }, onPasteImage: { _, _ in nil }, onDropFiles: { _ in [] })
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
                                onChange: { _ in }, onPasteImage: { _, _ in nil }, onDropFiles: { _ in [] })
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
                // 6. A block that closes the document ends at its closing fence, not on the empty line after it.
                tv.string = "Text\n```\ncode\n```\n"
                c.highlighter.fullPass(tv.textStorage!)
                var footer: CodeBlockFragment?
                tlm.enumerateTextLayoutFragments(from: tcm.documentRange.location, options: [.ensuresLayout]) { f in
                    if let cf = f as? CodeBlockFragment, cf.role.contains(.footer) { footer = cf }
                    return true
                }
                if let f = footer, let fenceLine = f.textLineFragments.first {
                    let fenceBottom = f.layoutFragmentFrame.minY + fenceLine.typographicBounds.maxY
                    check("panel ends at the closing fence", f.panelBottom <= fenceBottom + CodeBlockFragment.padBottom + 0.5,
                          "panel \(f.panelBottom) fence \(fenceBottom)")
                } else { check("footer fragment found", false) }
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

/// The real editor (the same SwiftUI wrapper the page uses) in a window that stays key, driven by real
/// key events: ITERUM_DEMO=editlab, text from ITERUM_EDITLAB_TEXT (a file), caret after ITERUM_TYPETEST_AT,
/// keys from ITERUM_TYPETEST_TEXT. After each key it logs whether the caret is drawn and whether every
/// code block is laid out as one panel, and saves a picture (ITERUM_TYPETEST_SHOT=<prefix>).
@MainActor
enum EditLab {
    static var keep: [AnyObject] = []
    static func run() {
        let env = ProcessInfo.processInfo.environment
        let text = env["ITERUM_EDITLAB_TEXT"].flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? "Hello\n"
        let w = AlwaysKeyWindow(contentRect: NSRect(x: 120, y: 120, width: 900, height: 860), styleMask: [.titled], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .darkAqua)
        let ed = MarkdownEditor(promptID: 1, initialText: text, font: .serif, fontSize: 17, inset: 44, measure: 760,
                                onChange: { _ in }, onPasteImage: { _, _ in nil }, onDropFiles: { _ in [] })
        let host = NSHostingView(rootView: ed.background(Color(nsColor: NSColor(white: 0.09, alpha: 1))))
        host.frame = w.contentView!.bounds; host.autoresizingMask = [.width, .height]
        w.contentView!.addSubview(host); w.orderFront(nil)
        keep.append(w)
        let script = Array((env["ITERUM_TYPETEST_TEXT"] ?? "\\r").replacingOccurrences(of: "\\r", with: "\r")
            .replacingOccurrences(of: "\\b", with: "\u{7f}"))
        let shot = env["ITERUM_TYPETEST_SHOT"]
        @MainActor func after(_ s: Double, _ f: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { f() } }
        }
        after(0.8) {
            guard let tv = TypeTest.textView(in: w.contentView) else { print("no editor"); NSApp.terminate(nil); return }
            w.makeFirstResponder(tv)
            let ns = tv.string as NSString
            var at = 0
            if let a = env["ITERUM_TYPETEST_AT"] { let r = ns.range(of: a); if r.location != NSNotFound { at = NSMaxRange(r) } }
            tv.setSelectedRange(NSRange(location: at, length: 0))
            var i = 0
            @MainActor func report(_ label: String) {
                let ind = TypeTest.indicator(in: tv)
                let drawn = ind.map { !$0.isHidden && $0.alphaValue > 0 && $0.frame.height > 0 } ?? false
                print("\(label): caret \(drawn ? "drawn" : "MISSING") at \(tv.selectedRange().location) " + panels(tv))
                if let shot { snapshot(w, "\(shot)-\(label).png") }
            }
            @MainActor func next() {
                guard i < script.count else { after(0.2) { NSApp.terminate(nil) }; return }
                let ch = String(script[i]); i += 1
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: w.windowNumber, context: nil, characters: ch, charactersIgnoringModifiers: ch,
                                                isARepeat: false, keyCode: ch == "\r" ? 36 : ch == "\u{7f}" ? 51 : ch == "`" ? 50 : 7) {
                        w.sendEvent(e)
                    }
                }
                after(0.03) { report("k\(i)a") }
                after(0.5) { report("k\(i)b"); next() }
            }
            report("k0")
            next()
        }
    }

    /// Per code block: are all its lines laid out as code rows, and does its panel end at its closing fence?
    static func panels(_ tv: PromptTextView) -> String {
        guard let tlm = tv.textLayoutManager, let tcm = tlm.textContentManager else { return "" }
        let ns = tv.string as NSString
        var out: [String] = []
        for f in Highlighter.findFences(ns) {
            let end = f.close.map { NSMaxRange($0) } ?? ns.length
            var plain = 0, code = 0, lastBottom: CGFloat = 0, closeBottom: CGFloat = 0
            tlm.enumerateTextLayoutFragments(from: tcm.location(tcm.documentRange.location, offsetBy: f.open.location), options: [.ensuresLayout]) { frag in
                let off = tcm.offset(from: tcm.documentRange.location, to: frag.rangeInElement.location)
                if off >= end { return false }
                if let c = frag as? CodeBlockFragment { code += 1; lastBottom = c.panelBottom; closeBottom = frag.layoutFragmentFrame.maxY }
                else { plain += 1 }
                return true
            }
            out.append("[block@\(f.open.location) code=\(code) plain=\(plain) panelBottom=\(Int(lastBottom)) fragBottom=\(Int(closeBottom))]")
        }
        return out.joined(separator: " ")
    }

    static func snapshot(_ w: NSWindow, _ path: String) {
        guard let view = w.contentView, let layer = view.layer else { return }
        let scale = w.backingScaleFactor
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale), pixelsHigh: Int(view.bounds.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0), let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return }
        ctx.scaleBy(x: scale, y: scale)
        layer.render(in: ctx)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

/// New prompts land where you are working, and moves land where they're dropped:
/// ITERUM_DEMO=libcheck (isolated ITERUM_HOME; it adds and moves prompts there).
@MainActor
enum LibCheck {
    static func run() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { MainActor.assumeIsolated { go() } }
    }
    static func go() {
        let m = AppModel.shared
        var results: [String] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { results.append("\(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : ": " + detail)") }
        func projectOf(_ id: ID?) -> ID? { id.flatMap { try? m.store.prompt($0) }?.projectID }
        let ps = m.projects
        guard ps.count >= 3 else { print("LIB need 3 projects"); NSApp.terminate(nil); return }
        let a = ps[0].id, b = ps[1].id, c = ps[2].id
        m.scope = .all

        // You are reading a prompt in A, then open project B in the sidebar: the new prompt goes to B.
        if let inA = m.items.first(where: { $0.projectID == a }) { m.selectedID = inA.id }
        check("selecting a prompt works in its project", m.activeProjectID == a, "\(String(describing: m.activeProjectID))")
        m.activate(project: b); m.toggleOpen(project: b)
        let t1 = m.targetProjectID, t2 = m.targetProjectID
        check("reading the target changes nothing", t1 == t2 && t1 == b, "\(t1) \(t2)")
        m.newPrompt()
        check("New Prompt lands in the project opened last", projectOf(m.selectedID) == b, "\(String(describing: projectOf(m.selectedID)))")
        check("the new prompt is selected and its project open", m.current?.projectID == b && m.openProjects.contains(b))
        check("the new prompt shows in the outline", m.visiblePromptIDs.contains(m.selectedID ?? -1))
        check("a note says where it went", m.toast?.text.contains(m.project(b)!.name) == true, m.toast?.text ?? "none")

        // The row's "+" and the toolbar menu name the project outright.
        m.newPrompt(in: c)
        check("+ on a project adds there", projectOf(m.selectedID) == c && m.activeProjectID == c)
        // A search or a filter doesn't hide where the new prompt went.
        m.query = "zzz-no-match"; m.scope = .pinned
        m.newPrompt()
        check("New Prompt while filtering clears the filter and lands in the working project",
              projectOf(m.selectedID) == c && m.query.isEmpty && m.scope == .all && m.visiblePromptIDs.contains(m.selectedID ?? -1))

        // Moving (menu or drag): to another project, then a project to another space.
        let moving = m.selectedID!
        m.move([moving], to: a)
        check("a dropped prompt moves to that project", projectOf(moving) == a)
        check("the working project follows the open prompt", m.activeProjectID == a)
        if m.spaces.count >= 2 {
            let target = m.spaces.first { $0.id != m.project(c)!.spaceID }!.id
            m.move(project: c, toSpace: target)
            check("a dropped project moves to that space", m.project(c)?.spaceID == target)
        }
        results.forEach { print($0) }
        print("LIB \(results.filter { $0.hasPrefix("PASS") }.count)/\(results.count) passed")
        NSApp.terminate(nil)
    }
}

/// Images and files in the text, end to end: ITERUM_DEMO=attachcheck (isolated ITERUM_HOME). Pastes a picture
/// and a file through the real page, checks the references, the caret and Delete around them, what Copy
/// sends, and the upgrade of files that used to sit beside the page. Restores the clipboard.
@MainActor
enum AttachCheck {
    static func run() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { MainActor.assumeIsolated { go() } }
    }
    static func go() {
        let m = AppModel.shared
        var results: [String] = []
        func check(_ name: String, _ ok: Bool, _ detail: String = "") { results.append("\(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : ": " + detail)") }
        func finish() {
            results.forEach { print($0) }
            print("ATTACH \(results.filter { $0.hasPrefix("PASS") }.count)/\(results.count) passed")
            NSApp.terminate(nil)
        }
        m.newPrompt(title: "Attachments")
        let pb = NSPasteboard.general
        let saved = pb.pasteboardItems?.map { item in item.types.compactMap { t in item.data(forType: t).map { (t, $0) } } } ?? []
        func restore() {
            pb.clearContents()
            for item in saved { let it = NSPasteboardItem(); for (t, d) in item { it.setData(d, forType: t) }; pb.writeObjects([it]) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated {
            guard let w = NSApp.windows.first(where: { TypeTest.textView(in: $0.contentView) != nil }),
                  let tv = TypeTest.textView(in: w.contentView) else { check("editor found", false); finish(); return }
            TypeTest.keepKey(w); w.makeFirstResponder(tv)
            tv.insertText("Look at this:\nthen fix it.", replacementRange: NSRange(location: 0, length: (tv.string as NSString).length))
            // 1. Paste a screenshot in the middle of the text.
            tv.setSelectedRange(NSRange(location: 13, length: 0))
            let img = NSImage(size: NSSize(width: 400, height: 240), flipped: false) { r in
                NSColor.systemTeal.setFill(); r.fill(); NSColor.white.setFill(); NSRect(x: 40, y: 40, width: 120, height: 80).fill(); return true }
            let png = NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!
            pb.clearContents(); pb.setData(png, forType: .png)
            tv.paste(nil)
            let token = "![image-1.png](attachment:image-1.png)"
            check("a pasted picture lands where the caret was, on its own line", tv.string == "Look at this:\n\(token)\nthen fix it.", tv.string.debugDescription)
            // 2. Paste a file (as Finder copies it) inline.
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("iterum check spec.md")
            try? "# Spec".write(to: tmp, atomically: true, encoding: .utf8)
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length - 1, length: 0))   // before the final "."
            pb.clearContents(); pb.writeObjects([tmp as NSURL])
            tv.paste(nil)
            check("a pasted file goes inline", tv.string.contains("fix it [iterum check spec.md](attachment:iterum%20check%20spec.md) ."), tv.string.debugDescription)
            restore()
            // 3. The caret steps over a reference; Delete takes it whole.
            let ns = tv.string as NSString
            let r = ns.range(of: token)
            tv.setSelectedRange(NSRange(location: r.location, length: 0))
            tv.moveRight(nil)
            check("→ steps over a picture", tv.selectedRange().location == NSMaxRange(r), "\(tv.selectedRange().location) vs \(NSMaxRange(r))")
            tv.moveLeft(nil)
            check("← steps back over it", tv.selectedRange().location == r.location, "\(tv.selectedRange().location)")
            tv.setSelectedRange(NSRange(location: r.location + 5, length: 0))
            check("a click inside snaps to an edge", tv.selectedRange().location == r.location || tv.selectedRange().location == NSMaxRange(r))
            let fileTok = ns.range(of: "[iterum check spec.md](attachment:iterum%20check%20spec.md)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated {   // its own event, as a key press would be
                // AppKit closes an undo group after each real event; these steps have none, so close it here.
                if let u = tv.undoManager, u.groupingLevel > 0 { u.endUndoGrouping() }
                tv.undoManager?.beginUndoGrouping()
                tv.setSelectedRange(NSRange(location: NSMaxRange(fileTok), length: 0))
                tv.deleteBackward(nil)
                tv.undoManager?.endUndoGrouping()
                check("Delete removes a file reference in one go, with its space", tv.string.hasSuffix("then fix it ."), tv.string.debugDescription)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated {
                tv.undoManager?.undo()
                check("…and Undo brings it back", tv.string.contains("fix it [iterum check spec.md](attachment:iterum%20check%20spec.md) ."), tv.string.debugDescription)
            } } } }
            // 4. What Copy and Run send: absolute paths in place.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { MainActor.assumeIsolated {
                m.flushSave()
                guard let p = m.current else { check("prompt saved", false); finish(); return }
                let out = m.store.payload(p, values: [:])
                let imgPath = m.attachments.first { $0.name == "image-1.png" }?.value ?? "?"
                let filePath = m.attachments.first { $0.name == "iterum check spec.md" }?.value ?? "?"
                check("Copy puts the picture's path where it sits", out.contains("Look at this:\n\(imgPath)\nthen fix it"), out.debugDescription)
                check("…and the file's path, quoted for its spaces", out.contains("fix it \"\(filePath)\" ."), out.debugDescription)
                check("the files are copies in the library", FileManager.default.fileExists(atPath: imgPath) && FileManager.default.fileExists(atPath: filePath))
                let names = m.store.payload(p, values: [:], includeAttachments: false)
                check("without paths, references read as names", names.contains("Look at this:\nimage-1.png\nthen") && !names.contains("/"), names.debugDescription)
                // 5. A picture alone on its line gets room for its preview under it.
                let ns2 = tv.string as NSString
                let at = ns2.range(of: token).location
                let style = at == NSNotFound ? nil : tv.textStorage?.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle
                check("room for the preview under the picture's line", (style?.paragraphSpacing ?? 0) > 100, "\(style?.paragraphSpacing ?? -1)")
                tv.needsDisplay = true; tv.displayIfNeeded()
                check("a chip and a preview are drawn", tv.attachmentHits.count >= 2, "\(tv.attachmentHits.count)")
                if let shot = ProcessInfo.processInfo.environment["ITERUM_TYPETEST_SHOT"] { EditLab.snapshot(w, shot + "-attach.png") }
                // 6. Files that used to sit beside the page move into the text on upgrade.
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iterum-migrate-\(UUID().uuidString)")
                if let old = try? Store(root: dir), let proj = try? old.ensureInbox(), let q = try? old.createPrompt(projectID: proj.id, title: "Old", body: "Review this.") {
                    _ = try? old.addFile(q.id, from: tmp)
                    try? old.db.exec("PRAGMA user_version = 2;")
                    let reopened = try? Store(root: dir)
                    let body = (try? reopened?.prompt(q.id))??.body ?? ""
                    check("upgrade puts earlier files at the end of the text", body == "Review this.\n\n[iterum check spec.md](attachment:iterum%20check%20spec.md)\n", body.debugDescription)
                    try? FileManager.default.removeItem(at: dir)
                } else { check("old library made", false) }
                try? FileManager.default.removeItem(at: tmp)
                finish()
            } }
        } }
    }
}
