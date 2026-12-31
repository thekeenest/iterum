import SwiftUI
import AppKit
import IterumCore

/// The editor. AppKit TextKit 2 under the hood: layout is viewport-based, so a 5 MB prompt
/// scrolls like a 5 KB one. Syntax highlighting is incremental — only the edited paragraphs
/// are re-styled on each keystroke; a full pass only happens when a code fence opens/closes.
struct MarkdownEditor: NSViewRepresentable {
    let promptID: ID
    let initialText: String
    var font: EditorFont
    var fontSize: CGFloat
    var inset: CGFloat
    var measure: CGFloat
    var onChange: (String) -> Void
    /// Stores pasted image data as an attachment and returns the reference to put in the text.
    var onPasteImage: (Data, String) -> String?
    /// Copies dropped or pasted files into the library and returns their references.
    var onDropFiles: ([URL]) -> [String]
    /// The file behind a reference's name, for previews and Quick Look.
    var resolveAttachment: (String) -> String? = { _ in nil }
    var onOpenAttachment: (String) -> Void = { _ in }
    /// Find in prompt, when this editor is the page's.
    var finder: PromptFinder? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.contentInsets = NSEdgeInsets(top: 4, left: 0, bottom: 60, right: 0)

        let tv = PromptTextView(usingTextLayoutManager: true)
        tv.coordinator = context.coordinator
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.smartInsertDeleteEnabled = false
        // Find is Iterum's own bar (FindBar.swift), on the page's measure.
        tv.usesFindBar = false
        tv.drawsBackground = false
        tv.leftInset = inset
        tv.measure = measure
        tv.textContainerInset = NSSize(width: 0, height: 6)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.lineFragmentPadding = 0
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.insertionPointColor = Folio.nsRubric
        tv.selectedTextAttributes = [.backgroundColor: Folio.nsSelection]

        let c = context.coordinator
        c.textView = tv
        c.highlighter = c.makeHighlighter(font: font, size: fontSize)
        tv.typingAttributes = c.highlighter.base
        tv.textLayoutManager?.delegate = c
        tv.string = initialText
        c.highlighter.fullPass(tv.textStorage!)
        // Attached after loading, so the initial text isn't restyled a second time as an "edit".
        tv.textStorage?.delegate = c
        tv.delegate = c

        scroll.documentView = tv
        if let finder {
            scroll.contentView.postsBoundsChangedNotifications = true
            c.scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                                                                      object: scroll.contentView, queue: .main) { [weak finder] _ in
                MainActor.assumeIsolated { finder?.viewportDidChange() }
            }
            DispatchQueue.main.async { finder.attach(tv) }
        }
        DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator c: Coordinator) {
        if let o = c.scrollObserver { NotificationCenter.default.removeObserver(o) }
        if let tv = c.textView { c.parent.finder?.detach(tv) }
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self
        guard let tv = c.textView else { return }
        if tv.measure != measure || tv.leftInset != inset {
            tv.measure = measure; tv.leftInset = inset; tv.relayoutMeasure()
        }
        if c.highlighter.needsRebuild(font: font, size: fontSize) {
            c.highlighter = c.makeHighlighter(font: font, size: fontSize)
            tv.typingAttributes = c.highlighter.base
            c.highlighter.fullPass(tv.textStorage!)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate, NSTextLayoutManagerDelegate {
        var parent: MarkdownEditor
        weak var textView: PromptTextView?
        var highlighter: Highlighter!
        /// Characters edited since the last restyle, in current coordinates, and the net change in length.
        private var pending: NSRange?
        private var pendingDelta = 0
        private var flushScheduled = false
        var scrollObserver: NSObjectProtocol?
        /// The text changed and the delegate has not heard: NSTextView's undo and redo change the text
        /// without calling textDidChange, so an undone edit was shown but never saved.
        private var unreported = false

        init(_ parent: MarkdownEditor) {
            self.parent = parent
            super.init()
            NotificationCenter.default.addObserver(forName: .iterumInsertAttachments, object: nil, queue: .main) { [weak self] n in
                guard let tokens = n.userInfo?["tokens"] as? [String], let id = n.object as? ID else { return }
                MainActor.assumeIsolated {
                    guard let self, self.parent.promptID == id, let tv = self.textView else { return }
                    tv.window?.makeFirstResponder(tv)
                    tv.insertAttachmentTokens(tokens)
                }
            }
        }

        func makeHighlighter(font: EditorFont, size: CGFloat) -> Highlighter {
            let h = Highlighter(font: font, size: size)
            h.attachmentImageSize = { [weak self] name in
                self?.parent.resolveAttachment(name).flatMap(AttachmentLayout.imageSize)
            }
            return h
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            tv.needsDisplay = true   // code panels follow the layout
            unreported = false
            parent.onChange(tv.string)
            parent.finder?.textDidChange()
        }

        /// A plain-text view gives every typed character the same typing attributes. Restyling is
        /// deferred (see below), so new text would show in body style for a frame and then snap to the
        /// paragraph's real style: inside a code block or heading the line height flipped on every key and
        /// the text below trembled. New text takes the style already at the caret instead.
        func textView(_ tv: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            // A file or image reference is one piece: an edit that cuts into it takes all of it.
            if let p = tv as? PromptTextView, !p.hasMarkedText() {
                var wide = p.widenToAttachments(range)
                // Deleting a whole reference between two spaces takes one of them too.
                if wide != range, (replacementString ?? "").isEmpty, wide.location > 0, NSMaxRange(wide) < (p.string as NSString).length {
                    let ns = p.string as NSString
                    if ns.character(at: wide.location - 1) == 32 && ns.character(at: NSMaxRange(wide)) == 32 { wide.length += 1 }
                }
                if wide != range {
                    p.breakUndoCoalescing()
                    p.insertText(replacementString ?? "", replacementRange: wide)
                    p.breakUndoCoalescing()
                    return false
                }
            }
            matchTypingAttributes(tv, at: range.location)
            return true
        }

        /// The caret steps over a reference instead of into its hidden markup.
        func textView(_ tv: NSTextView, willChangeSelectionFromCharacterRange old: NSRange,
                      toCharacterRange new: NSRange) -> NSRange {
            guard let p = tv as? PromptTextView else { return new }
            if new.length == 0, let t = p.attachmentToken(around: new.location) {
                let forward = new.location > old.location
                let backward = new.location < old.location && old.length == 0
                let loc = forward && !backward ? NSMaxRange(t)
                    : backward ? t.location
                    : (new.location - t.location < NSMaxRange(t) - new.location ? t.location : NSMaxRange(t))
                return NSRange(location: loc, length: 0)
            }
            return new.length > 0 ? p.widenToAttachments(new) : new
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = textView else { return }
            matchTypingAttributes(tv, at: tv.selectedRange().location)
        }

        private func matchTypingAttributes(_ tv: NSTextView, at loc: Int) {
            guard let s = tv.textStorage, s.length > 0, highlighter != nil else { return }
            let ns = s.string as NSString
            let para = ns.paragraphRange(for: NSRange(location: min(loc, ns.length), length: 0))
            // The character before the caret in the same paragraph, else the paragraph's first character
            // (its newline when empty), else the body style.
            let at: Int?
            if loc > para.location { at = loc - 1 }
            else if para.length > 0 { at = para.location }
            else { at = nil }
            var attrs = at.map { s.attributes(at: $0, effectiveRange: nil) } ?? highlighter.base
            attrs[.backgroundColor] = nil
            attrs[.underlineStyle] = nil
            tv.typingAttributes = attrs
        }

        /// Restyling waits for the next turn of the run loop. Changing attributes while the text view is
        /// still inside its own edit makes TextKit 2 hide the insertion point and misplace it, so the caret
        /// vanished for as long as you kept typing.
        func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
            guard mask.contains(.editedCharacters) else { return }
            unreported = true
            if var p = pending {
                // Move the earlier range through this edit, then cover both.
                let oldEnd = range.location + range.length - delta
                if p.location >= oldEnd { p.location += delta }
                else if NSMaxRange(p) > range.location { p.length = max(0, p.length + delta) }
                pending = NSUnionRange(p, range)
            } else {
                pending = range
            }
            pendingDelta += delta
            guard !flushScheduled else { return }
            flushScheduled = true
            DispatchQueue.main.async { [weak self] in self?.flush() }
        }

        func flush() {
            flushScheduled = false
            if unreported, let tv = textView {
                unreported = false
                tv.needsDisplay = true
                parent.onChange(tv.string)
                parent.finder?.textDidChange()
            }
            guard let s = textView?.textStorage, let edited = pending else { return }
            // Leave text being composed (input methods, press-and-hold accents) alone until it is committed.
            if textView?.hasMarkedText() == true { return }
            pending = nil
            let delta = pendingDelta; pendingDelta = 0
            let r = NSIntersectionRange(edited, NSRange(location: 0, length: s.length))
            highlighter.update(s, edited: NSRange(location: min(edited.location, s.length), length: r.length), delta: delta)
            textView?.needsDisplay = true
        }

        func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: NSTextLocation,
                               in textElement: NSTextElement) -> NSTextLayoutFragment {
            if let p = textElement as? NSTextParagraph, p.attributedString.length > 0,
               let raw = p.attributedString.attribute(.iterumCode, at: 0, effectiveRange: nil) as? Int {
                return CodeBlockFragment(textElement: textElement, range: textElement.elementRange, role: CodeRole(rawValue: raw))
            }
            return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
        }
    }
}

final class PromptTextView: NSTextView {
    /// When a newline makes the view taller, SwiftUI's layout pass can resize it in the middle of TextKit's
    /// viewport layout, which then comes out empty: nothing laid out, so the caret was hidden and code
    /// panels vanished until the next key. Lay the viewport out again once the size has settled.
    override func layout() {
        super.layout()
        if let tlm = textLayoutManager, let tcm = tlm.textContentManager, !tcm.documentRange.isEmpty {
            let vc = tlm.textViewportLayoutController
            if vc.viewportRange?.isEmpty ?? true {
                vc.layoutViewport()
                needsDisplay = true
                updateInsertionPointStateAndRestartTimer(true)
            }
        }
    }
    weak var coordinator: MarkdownEditor.Coordinator?
    /// The text sits at a book measure, left-aligned to the page's inset, not stretched across the window.
    var leftInset: CGFloat = 44
    var measure: CGFloat = 660
    /// The code block whose Copy button was just used (its opening line's offset), shown as "Copied".
    var copiedBlock: Int?
    /// Chips and image previews drawn last, for clicks.
    var attachmentHits: [AttachmentHit] = []
    /// The match Find is on, outlined in the accent.
    var findCurrent: NSRange? { didSet { if findCurrent != oldValue { needsDisplay = true } } }

    override var textContainerOrigin: NSPoint {
        NSPoint(x: leftInset, y: textContainerInset.height)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayoutMeasure()
    }

    func relayoutMeasure() {
        let w = max(120, min(measure, bounds.width - leftInset - 28))
        if let tc = textContainer, abs(tc.size.width - w) > 0.5 {
            tc.size = NSSize(width: w, height: CGFloat.greatestFiniteMagnitude)
        }
    }

    /// Files and images go into the text where you paste them (as references to copies in the library);
    /// everything else pastes as plain text.
    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        if pb.types?.contains(.fileURL) == true,
           let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            insertAttachmentTokens(coordinator?.parent.onDropFiles(urls) ?? [])
            return
        }
        // Image data (a screenshot to the clipboard, Copy Image in a browser or Preview). A browser adds the
        // image's address as text; a lone URL beside the picture still means the picture.
        let str = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let textIsJustAddress = str.map { !$0.contains(" ") && !$0.contains("\n") && ($0.hasPrefix("http") || $0.hasPrefix("file:")) } ?? true
        if textIsJustAddress, let png = PromptTextView.pngData(from: pb) {
            if let token = coordinator?.parent.onPasteImage(png, "png") { insertAttachmentTokens([token]) }
            return
        }
        pasteAsPlainText(sender)
    }

    static func pngData(from pb: NSPasteboard) -> Data? {
        if let png = pb.data(forType: .png) { return png }
        for t in [NSPasteboard.PasteboardType.tiff, .init("public.jpeg"), .init("public.heic")] {
            if let d = pb.data(forType: t), let rep = NSBitmapImageRep(data: d) { return rep.representation(using: .png, properties: [:]) }
        }
        return nil
    }

    /// Files dropped on the page land where they are dropped.
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            let at = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
            if at != NSNotFound { setSelectedRange(NSRange(location: widenToAttachments(NSRange(location: at, length: 0)).location, length: 0)) }
            window?.makeFirstResponder(self)
            insertAttachmentTokens(coordinator?.parent.onDropFiles(urls) ?? [])
            return true
        }
        if !pb.canReadObject(forClasses: [NSString.self], options: nil), let png = PromptTextView.pngData(from: pb) {
            if let token = coordinator?.parent.onPasteImage(png, "png") { insertAttachmentTokens([token]) }
            return true
        }
        return super.performDragOperation(sender)
    }

    /// Tab inside a list indents; ⌘↩ is handled by the app's menu ("Use").
    override func insertTab(_ sender: Any?) {
        insertText("    ", replacementRange: selectedRange())
    }

    // MARK: Code blocks

    /// Return at the end of an opening fence that has no closing fence yet closes the block,
    /// leaving the caret on the empty line inside it.
    override func insertNewline(_ sender: Any?) {
        let ns = string as NSString
        let sel = selectedRange()
        if sel.length == 0, !hasMarkedText() {
            let line = ns.lineRange(for: NSRange(location: sel.location, length: 0))
            let lineEnd = NSMaxRange(line) - (NSMaxRange(line) > line.location && ns.character(at: NSMaxRange(line) - 1) == 10 ? 1 : 0)
            if sel.location == lineEnd,
               let fence = Highlighter.findFences(ns).first(where: { $0.open.location == line.location }),
               PromptTextView.needsClosingFence(fence, in: ns, lineEnd: lineEnd) {
                let indent = Highlighter.fenceIndent(ns.substring(with: line))
                insertText("\n" + indent + "\n" + indent + "```", replacementRange: sel)
                setSelectedRange(NSRange(location: sel.location + 1 + (indent as NSString).length, length: 0))
                return
            }
        }
        super.insertNewline(sender)
    }

    /// Whether Return after this opening fence should add a closing one. Yes when nothing closes it; also
    /// when the fence that would close it belongs to a complete block further down (read the text without
    /// this line to see that), since a new block typed above existing ones pairs with their fences.
    /// A stray closing fence with nothing else to pair with is taken as this block's own.
    static func needsClosingFence(_ fence: Highlighter.Fence, in ns: NSString, lineEnd: Int) -> Bool {
        guard let close = fence.close else { return true }
        let content = NSRange(location: fence.open.location, length: lineEnd - fence.open.location)
        let alt = ns.replacingCharacters(in: content, with: "") as NSString
        let x = close.location - content.length
        return Highlighter.findFences(alt).contains { f in
            f.close != nil && f.open.location >= fence.open.location && (f.open.location == x || f.close?.location == x)
        }
    }

    /// Format ▸ Code Block: wraps the selected lines in a fence, or starts an empty block.
    @objc func insertCodeBlock(_ sender: Any?) {
        let ns = string as NSString
        let sel = selectedRange()
        if sel.length > 0 {
            let lines = ns.lineRange(for: sel)
            var body = ns.substring(with: lines)
            if body.hasSuffix("\n") { body.removeLast() }
            let atEnd = NSMaxRange(lines) >= ns.length && !ns.substring(with: lines).hasSuffix("\n")
            let text = "```\n" + body + "\n```" + (atEnd ? "" : "\n")
            insertText(text, replacementRange: lines)
            setSelectedRange(NSRange(location: lines.location + 3, length: 0))
        } else {
            let line = ns.lineRange(for: sel)
            let lineText = ns.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
            // On an empty line the block takes that line; otherwise it opens below the current one.
            let lead = lineText.isEmpty ? "" : "\n"
            let at = lineText.isEmpty ? sel.location : NSMaxRange(line) - (ns.substring(with: line).hasSuffix("\n") ? 1 : 0)
            insertText(lead + "```\n\n```", replacementRange: NSRange(location: at, length: 0))
            setSelectedRange(NSRange(location: at + (lead as NSString).length + 4, length: 0))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawCodePanels(in: dirtyRect)
        drawAttachments(in: dirtyRect)
        drawFindCurrent(in: dirtyRect)
    }

    /// One outlined panel per code block, from the fragments TextKit 2 has laid out in the viewport.
    /// A block that runs past the viewport is drawn open-ended on that side.
    private func drawCodePanels(in dirtyRect: NSRect) {
        guard let tlm = textLayoutManager, let viewport = tlm.textViewportLayoutController.viewportRange else { return }
        let origin = textContainerOrigin
        let width = textContainer?.size.width ?? 0
        var blocks: [(top: CGFloat, bottom: CGFloat, header: CodeBlockFragment?, openTop: Bool, openBottom: Bool)] = []
        var current: (top: CGFloat, bottom: CGFloat, header: CodeBlockFragment?, openTop: Bool, openBottom: Bool)?
        tlm.enumerateTextLayoutFragments(from: viewport.location, options: [.ensuresLayout]) { f in
            if tlm.offset(from: viewport.endLocation, to: f.rangeInElement.location) > 0 { return false }
            guard let code = f as? CodeBlockFragment else {
                if let c = current { blocks.append(c); current = nil }
                return true
            }
            if code.role.contains(.top) || current == nil {
                if let c = current { blocks.append(c) }
                let top = code.role.contains(.top)
                current = (top ? code.panelTop : f.layoutFragmentFrame.minY - 40, f.layoutFragmentFrame.maxY,
                           code.role.contains(.header) ? code : nil, !top, true)
            }
            current?.bottom = code.role.contains(.bottom) ? code.panelBottom : f.layoutFragmentFrame.maxY
            if code.role.contains(.bottom) { current?.openBottom = false; blocks.append(current!); current = nil }
            return true
        }
        if var c = current { c.bottom += 40; blocks.append(c) }
        guard !blocks.isEmpty else { return }

        let fill = Folio.nsCodePanel, header = Folio.nsCodeHeader, rule = Folio.nsRule
        for b in blocks {
            let rect = NSRect(x: origin.x + 0.5, y: origin.y + b.top + 0.5, width: width - 1, height: b.bottom - b.top - 1)
            guard rect.intersects(dirtyRect.insetBy(dx: 0, dy: -20)) else { continue }
            let path = NSBezierPath(roundedRect: rect, xRadius: CodeBlockFragment.radius, yRadius: CodeBlockFragment.radius)
            fill.setFill(); path.fill()
            if let h = b.header {
                NSGraphicsContext.saveGraphicsState()
                path.addClip()
                let divider = origin.y + h.headerDivider
                header.setFill(); NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: divider - rect.minY).fill()
                rule.setFill(); NSRect(x: rect.minX, y: divider.rounded(), width: rect.width, height: 1).fill()
                NSGraphicsContext.restoreGraphicsState()
                let r = h.copyButtonRect.offsetBy(dx: origin.x + h.layoutFragmentFrame.minX, dy: origin.y + h.layoutFragmentFrame.minY)
                let offset = tlm.offset(from: tlm.documentRange.location, to: h.rangeInElement.location)
                CodeBlockFragment.copyLabel(copied: copiedBlock == offset).draw(at: r.origin)
            }
            rule.setStroke(); path.lineWidth = 1; path.stroke()
        }
    }

    private func codeFragment(at event: NSEvent) -> (CodeBlockFragment, CGPoint)? {
        guard let tlm = textLayoutManager else { return nil }
        let p = convert(event.locationInWindow, from: nil)
        let cp = CGPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        guard let f = tlm.textLayoutFragment(for: cp) as? CodeBlockFragment, f.role.contains(.header) else { return nil }
        return (f, CGPoint(x: cp.x - f.layoutFragmentFrame.minX, y: cp.y - f.layoutFragmentFrame.minY))
    }

    override func mouseDown(with event: NSEvent) {
        if let name = attachmentHit(at: event) {
            coordinator?.parent.onOpenAttachment(name)
            return
        }
        if let (f, local) = codeFragment(at: event), f.copyButtonRect.insetBy(dx: -6, dy: -4).contains(local),
           let tlm = textLayoutManager, let tcm = tlm.textContentManager {
            let offset = tcm.offset(from: tcm.documentRange.location, to: f.rangeInElement.location)
            if let fence = Highlighter.findFences(string as NSString).first(where: { $0.open.location == offset }) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(fence.copyText(in: string as NSString), forType: .string)
                copiedBlock = offset
                needsDisplay = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                    guard let self, self.copiedBlock == offset else { return }
                    self.copiedBlock = nil
                    self.needsDisplay = true
                }
            }
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if attachmentHit(at: event) != nil { NSCursor.pointingHand.set(); return }
        if let (f, local) = codeFragment(at: event), f.copyButtonRect.insetBy(dx: -6, dy: -4).contains(local) {
            NSCursor.pointingHand.set()
        }
    }
}

extension NSAttributedString.Key {
    /// Marks a paragraph as part of a fenced code block; the value is a `CodeRole` raw value.
    static let iterumCode = NSAttributedString.Key("IterumCodeBlock")
}

/// Where a paragraph sits in its code block.
struct CodeRole: OptionSet {
    let rawValue: Int
    static let top = CodeRole(rawValue: 1)      // first row: rounded top
    static let bottom = CodeRole(rawValue: 2)   // last row: rounded bottom
    static let header = CodeRole(rawValue: 4)   // the opening fence, shown as the header with Copy
    static let footer = CodeRole(rawValue: 8)   // the closing fence
}

/// A paragraph inside a fenced code block. It only carries its role and geometry; the text view draws
/// each block's panel in one piece behind the text (see `PromptTextView.drawCodePanels`), because
/// TextKit 2 renders every paragraph in its own layer and per-paragraph slices of a translucent fill
/// leave seams where they meet.
final class CodeBlockFragment: NSTextLayoutFragment {
    let role: CodeRole
    static let padTop: CGFloat = 7, padBottom: CGFloat = 7, padX: CGFloat = 14, radius: CGFloat = 8

    init(textElement: NSTextElement, range: NSTextRange?, role: CodeRole) {
        self.role = role
        super.init(textElement: textElement, range: range)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The panel's top and bottom edges in container coordinates, for the first and last rows.
    var panelTop: CGFloat { layoutFragmentFrame.minY + (textLineFragments.first?.typographicBounds.minY ?? 0) - Self.padTop }
    /// The last row ends at the last line that holds text: when the block closes the document, TextKit adds
    /// an empty line after its trailing newline to this fragment, and that line is outside the block.
    var panelBottom: CGFloat {
        let line = textLineFragments.last(where: { $0.characterRange.length > 0 }) ?? textLineFragments.last
        return layoutFragmentFrame.minY + (line?.typographicBounds.maxY ?? layoutFragmentFrame.height) + Self.padBottom
    }
    /// Bottom of the header row (where its divider sits), in container coordinates.
    var headerDivider: CGFloat {
        layoutFragmentFrame.minY + (textLineFragments.first?.typographicBounds.maxY ?? 0) + 3
    }

    /// The Copy button, at the right of the header row, in fragment coordinates.
    var copyButtonRect: CGRect {
        guard role.contains(.header), let line = textLineFragments.first else { return .zero }
        let size = Self.copyLabel(copied: false).size()
        let w = max(size.width, Self.copyLabel(copied: true).size().width)
        let width = textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width
        let b = line.typographicBounds
        return CGRect(x: width - layoutFragmentFrame.minX - Self.padX - w, y: b.midY - size.height / 2, width: w, height: size.height)
    }

    static func copyLabel(copied: Bool) -> NSAttributedString {
        NSAttributedString(string: copied ? "Copied" : "Copy",
                           attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: Folio.nsSlate])
    }
}

/// Markdown + prompt-engineering aware highlighter, in the edition's inks.
/// Structure is carried by weight and slate; rubric is reserved for blanks, the things you fill in.
final class Highlighter {
    /// `{{ name = default }}` or `{{ name: a | b }}` → 1: the name, 2: the default or the choices.
    static let blankParts = try! NSRegularExpression(pattern: #"^\{\{\s*([^=:}\s]+)\s*(?:[=:]\s*(.*?))?\s*\}\}$"#)

    let base: [NSAttributedString.Key: Any]
    private let fontKind: EditorFont
    private let size: CGFloat
    private let mono: NSFont
    private let monoStrong: NSFont
    private let monoSmall: NSFont
    private let labelFont: NSFont
    private let bodyFont: NSFont
    private let boldFont: NSFont
    private let italicFont: NSFont
    private let text = Folio.nsInk
    private let secondary = Folio.nsSlate
    private let tertiary = Folio.nsAsh
    private let rubric = Folio.nsRubric
    private let codeBG = Folio.nsWash
    private(set) var fences: [Fence] = []
    /// Pixel size of an attached image by its file name (set by the editor), for the preview under its line.
    var attachmentImageSize: (String) -> CGSize? = { _ in nil }
    private let chipFont: NSFont
    private static let hiddenFont = NSFont.systemFont(ofSize: 0.01)

    private static let rx: (String) -> NSRegularExpression = { try! NSRegularExpression(pattern: $0, options: [.anchorsMatchLines]) }
    private static let heading = rx(#"^(#{1,6})[ \t]+.*$"#)
    private static let bold = rx(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    private static let italic = rx(#"(?<![\*\w])(\*|_)(?=\S)([^\*_\n]+?)(?<=\S)\1(?![\*\w])"#)
    private static let code = rx(#"`[^`\n]+`"#)
    private static let list = rx(#"^[ \t]*([-*+]|\d+[.)])[ \t]+"#)
    private static let checkbox = rx(#"^[ \t]*[-*+][ \t]+\[[ xX]\]"#)
    private static let quote = rx(#"^>.*$"#)
    private static let link = rx(#"\[([^\]\n]+)\]\(([^)\s]+)\)|https?://[^\s<>)\]]+"#)
    private static let xmlTag = rx(#"</?[A-Za-z][\w\-]*(?:\s[^<>\n]*)?/?>"#)
    private static let rule = rx(#"^[ \t]*([-*_])([ \t]*\1){2,}[ \t]*$"#)

    init(font: EditorFont, size: CGFloat) {
        self.fontKind = font
        self.size = size
        bodyFont = font.nsFont(size: size)
        boldFont = font.nsFont(size: size, weight: .semibold)
        italicFont = NSFontManager.shared.convert(bodyFont, toHaveTrait: .italicFontMask)
        mono = .monospacedSystemFont(ofSize: size * 0.84, weight: .regular)
        monoStrong = .monospacedSystemFont(ofSize: size * 0.84, weight: .semibold)
        monoSmall = .monospacedSystemFont(ofSize: size * 0.72, weight: .regular)
        labelFont = .systemFont(ofSize: size * 0.74, weight: .medium)
        chipFont = .systemFont(ofSize: size * 0.8, weight: .medium)
        let para = NSMutableParagraphStyle()
        para.lineHeightMultiple = font == .mono ? 1.3 : Folio.style.lineHeight
        para.paragraphSpacing = size * 0.45
        base = [.font: bodyFont, .foregroundColor: text, .paragraphStyle: para]
    }

    func needsRebuild(font: EditorFont, size: CGFloat) -> Bool {
        font != fontKind || size != self.size
    }

    /// Huge documents are painted in paragraph-aligned chunks across run-loop turns,
    /// so opening a multi-megabyte prompt never blocks the UI.
    func fullPass(_ s: NSTextStorage) {
        fences = Highlighter.findFences(s.string as NSString)
        let chunk = 60_000
        guard s.length > chunk * 2 else {
            s.beginEditing(); paint(s, in: NSRange(location: 0, length: s.length)); s.endEditing()
            return
        }
        func step(_ start: Int) {
            guard start < s.length else { return }
            let ns = s.string as NSString
            let end = NSMaxRange(ns.paragraphRange(for: NSRange(location: min(start + chunk, s.length - 1), length: 0)))
            s.beginEditing(); paint(s, in: NSRange(location: start, length: end - start)); s.endEditing()
            DispatchQueue.main.async { [weak self, weak s] in
                guard self != nil, let s else { return }
                _ = s
                step(end)
            }
        }
        step(0)
    }

    /// Restyles after an edit. `edited` is in current coordinates; `delta` is the change in length.
    /// Typing restyles only the touched paragraphs. Only a change to the fences themselves (a fence line
    /// added, removed or retyped) restyles further, because it moves where code begins and ends.
    /// Restyling every fenced range on each keystroke used to invalidate the whole layout of a long
    /// prompt, and TextKit 2 then scrolled away from the line being typed.
    func update(_ s: NSTextStorage, edited: NSRange, delta: Int) {
        let ns = s.string as NSString
        let new = Highlighter.findFences(ns)
        let old = fences
        fences = new
        var dirty = ns.paragraphRange(for: edited)
        if dirty.location > 0 { dirty = NSUnionRange(dirty, ns.paragraphRange(for: NSRange(location: dirty.location - 1, length: 0))) }
        if NSMaxRange(dirty) < ns.length { dirty = NSUnionRange(dirty, ns.paragraphRange(for: NSRange(location: NSMaxRange(dirty), length: 0))) }

        // Map the old fence lines through the edit and compare them with the new ones.
        let oldEnd = edited.location + edited.length - delta
        func mapped(_ p: Int) -> Int? { p < edited.location ? p : (p >= oldEnd ? p + delta : nil) }
        let oldMarks = old.flatMap { f in [(mapped(f.open.location), f.lang)] + (f.close.map { [(mapped($0.location), "")] } ?? []) }
        let newMarks = new.flatMap { f in [(Optional(f.open.location), f.lang)] + (f.close.map { [(Optional($0.location), "")] } ?? []) }
        var firstChange: Int?
        if oldMarks.count != newMarks.count {
            let pairs = Array(zip(oldMarks, newMarks))
            let i = pairs.firstIndex { $0.0.0 != $0.1.0 } ?? pairs.count
            let at = i < newMarks.count ? (newMarks[i].0 ?? edited.location) : edited.location
            firstChange = min(at, edited.location)
        } else {
            let painted = dirty
            for (o, n) in zip(oldMarks, newMarks) {
                // A fence line that was edited and still starts inside the repainted paragraphs: the same
                // structure, but repaint its whole block, since the rows around it change role.
                let inside = o.0 == nil && n.0.map { $0 >= painted.location && $0 < NSMaxRange(painted) } == true
                if o.0 != n.0 && !inside { firstChange = min(n.0 ?? edited.location, edited.location); break }
                if inside, let f = new.first(where: { $0.open.location == n.0 || $0.close?.location == n.0 }) {
                    dirty = NSUnionRange(dirty, f.range)
                }
                if o.1 != n.1, let f = new.first(where: { $0.open.location == n.0 }) {
                    // The language changed: repaint that block's code.
                    dirty = NSUnionRange(dirty, f.range)
                }
            }
        }
        // Strings and comments in code can span lines, so an edit in a block with a language
        // repaints the whole block (up to 16k characters; larger blocks are coloured line by line everywhere).
        for f in new where f.range.length <= Highlighter.wholeBlockLimit && NSIntersectionRange(f.range, dirty).length > 0
            && CodeSyntax.for(f.lang) != nil {
            dirty = NSUnionRange(dirty, f.range)
        }
        if let from = firstChange {
            // Code begins or ends somewhere new: everything after the change can flip.
            let start = ns.paragraphRange(for: NSRange(location: min(from, ns.length), length: 0)).location
            dirty = NSUnionRange(dirty, NSRange(location: start, length: ns.length - start))
        }
        apply(s, in: dirty)
    }

    /// Styles `range` in a scratch copy and writes back only the paragraphs whose attributes changed.
    /// Every attribute write makes TextKit 2 throw away that paragraph's layout (and re-estimate the
    /// heights around it), so unchanged paragraphs are left alone: the line being typed stays put.
    private func apply(_ s: NSTextStorage, in range: NSRange) {
        guard range.length > 0 else { return }
        let scratch = NSMutableAttributedString(string: s.string)
        paint(scratch, in: range)
        let ns = s.string as NSString
        var changed: [NSRange] = []
        var at = range.location
        while at < NSMaxRange(range) {
            let para = ns.paragraphRange(for: NSRange(location: at, length: 0))
            guard para.length > 0 else { break }
            if !s.attributedSubstring(from: para).isEqual(to: scratch.attributedSubstring(from: para)) { changed.append(para) }
            at = NSMaxRange(para)
        }
        guard !changed.isEmpty else { return }
        s.beginEditing()
        for p in changed { scratch.enumerateAttributes(in: p) { a, r, _ in s.setAttributes(a, range: r) } }
        s.endEditing()
    }

    /// A fenced code block. Positions are UTF-16 offsets into the text.
    struct Fence: Equatable {
        var open: NSRange           // the opening fence line, with its newline
        var close: NSRange?         // the closing fence line, or nil while the block is still open
        var lang: String
        var end: Int                // end of the closing line, or of the text
        var range: NSRange { NSRange(location: open.location, length: end - open.location) }
        /// The code itself: everything between the fence lines.
        var code: NSRange {
            let start = NSMaxRange(open)
            let stop = max(start, close?.location ?? end)
            return NSRange(location: start, length: stop - start)
        }
        /// What Copy puts on the clipboard: the code without the newline before the closing fence.
        func copyText(in ns: NSString) -> String {
            var t = ns.substring(with: code)
            if t.hasSuffix("\n") { t.removeLast() }
            return t
        }
    }

    /// The fence marker that opens a line (three or more backticks), if any.
    static func fenceMarker(_ line: String) -> (ticks: Int, info: String)? {
        let t = line.drop { $0 == " " || $0 == "\t" }
        guard line.count - t.count <= 3 else { return nil }
        let ticks = t.prefix { $0 == "`" }.count
        guard ticks >= 3 else { return nil }
        let info = t.dropFirst(ticks).trimmingCharacters(in: .whitespacesAndNewlines)
        if info.contains("`") { return nil }
        return (ticks, info)
    }

    static func fenceIndent(_ line: String) -> String { String(line.prefix { $0 == " " || $0 == "\t" }) }

    /// CommonMark-style fences: a closing fence has at least as many backticks and no info string,
    /// so a "```swift" line inside a block is code, not the end of it.
    static func findFences(_ ns: NSString) -> [Fence] {
        var out: [Fence] = []
        var open: (line: NSRange, ticks: Int, lang: String)?
        var search = NSRange(location: 0, length: ns.length)
        while search.length > 0 {
            let r = ns.range(of: "```", options: [], range: search)
            if r.location == NSNotFound { break }
            let line = ns.lineRange(for: NSRange(location: r.location, length: 0))
            let text = ns.substring(with: line)
            if let m = fenceMarker(text) {
                if let o = open {
                    if m.info.isEmpty && m.ticks >= o.ticks {
                        out.append(Fence(open: o.line, close: line, lang: o.lang, end: NSMaxRange(line)))
                        open = nil
                    }
                } else {
                    let lang = m.info.split(separator: " ").first.map { String($0).lowercased() } ?? ""
                    open = (line, m.ticks, lang)
                }
            }
            let next = NSMaxRange(line)
            search = NSRange(location: next, length: ns.length - next)
        }
        if let o = open { out.append(Fence(open: o.line, close: nil, lang: o.lang, end: ns.length)) }
        return out
    }

    private func paint(_ s: NSMutableAttributedString, in range: NSRange) {
        guard range.length > 0 else { return }
        let ns = s.string as NSString
        s.setAttributes(base, range: range)

        func each(_ re: NSRegularExpression, _ body: (NSTextCheckingResult) -> Void) {
            re.enumerateMatches(in: s.string, options: [], range: range) { m, _, _ in if let m { body(m) } }
        }

        each(Highlighter.heading) { m in
            let level = m.range(at: 1).length
            let scale: CGFloat = [1.4, 1.22, 1.1, 1.0, 1.0, 1.0][min(level, 6) - 1]
            s.addAttributes([.font: fontKind.nsFont(size: size * scale, weight: .semibold)], range: m.range)
            s.addAttribute(.foregroundColor, value: tertiary, range: m.range(at: 1))
        }
        each(Highlighter.rule) { m in s.addAttribute(.foregroundColor, value: tertiary, range: m.range) }
        each(Highlighter.quote) { m in
            s.addAttributes([.foregroundColor: secondary, .font: italicFont], range: m.range)
        }
        each(Highlighter.list) { m in s.addAttributes([.foregroundColor: secondary], range: m.range(at: 1)) }
        each(Highlighter.checkbox) { m in s.addAttribute(.foregroundColor, value: secondary, range: m.range) }
        each(Highlighter.bold) { m in
            s.addAttribute(.font, value: boldFont, range: m.range)
            let d = m.range(at: 1).length
            s.addAttribute(.foregroundColor, value: tertiary, range: NSRange(location: m.range.location, length: d))
            s.addAttribute(.foregroundColor, value: tertiary, range: NSRange(location: NSMaxRange(m.range) - d, length: d))
        }
        each(Highlighter.italic) { m in s.addAttribute(.font, value: italicFont, range: m.range) }
        each(Highlighter.xmlTag) { m in
            s.addAttributes([.foregroundColor: secondary, .font: mono], range: m.range)
        }
        each(Highlighter.link) { m in
            s.addAttributes([.foregroundColor: secondary, .underlineStyle: NSUnderlineStyle.single.rawValue,
                             .underlineColor: tertiary], range: m.range)
        }
        each(Highlighter.code) { m in
            s.addAttributes([.font: mono, .backgroundColor: codeBG], range: m.range)
        }

        // Fenced code blocks: drawn as a panel by CodeBlockFragment, coloured by CodeSyntax.
        for f in fences where NSIntersectionRange(f.range, range).length > 0 || (f.range.length == 0 && f.open.location == range.location) {
            paintFence(s, f, in: range)
        }

        paintAttachments(s, in: range)

        // Template placeholders — painted last so they win.
        let localStart = range.location
        let local = ns.substring(with: range)
        if local.contains("{{") {
            for p in Template.placeholderRanges(in: local) {
                let r = NSRange(location: p.location + localStart, length: p.length)
                let inner = ns.substring(with: r)
                let isInclude = inner.hasPrefix("{{>") || inner.hasPrefix("{{ >")
                let isBuiltin = inner.contains("{{@") || inner.contains("{{ @")
                if isInclude {
                    s.addAttributes([.foregroundColor: secondary, .font: monoStrong,
                                     .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: tertiary], range: r)
                } else if isBuiltin {
                    s.addAttributes([.foregroundColor: secondary, .font: monoStrong], range: r)
                } else {
                    // The name is the blank: wine, semibold. Defaults and choices stay wine but
                    // regular; braces and operators recede so long choice lists stay readable.
                    s.addAttributes([.foregroundColor: tertiary, .font: mono], range: r)
                    let nsInner = inner as NSString
                    for m in Highlighter.blankParts.matches(in: inner, range: NSRange(location: 0, length: nsInner.length)) {
                        let name = m.range(at: 1)
                        if name.location != NSNotFound {
                            s.addAttributes([.foregroundColor: rubric, .font: monoStrong],
                                            range: NSRange(location: r.location + name.location, length: name.length))
                        }
                        let rest = m.range(at: 2)
                        if rest.location != NSNotFound {
                            let restText = nsInner.substring(with: rest) as NSString
                            // Paint each value, skipping the "|" separators between choices.
                            var i = 0
                            for piece in restText.components(separatedBy: "|") {
                                let len = (piece as NSString).length
                                let trimmed = piece.trimmingCharacters(in: .whitespaces)
                                if !trimmed.isEmpty {
                                    let lead = (piece as NSString).range(of: trimmed).location
                                    s.addAttribute(.foregroundColor, value: rubric,
                                                   range: NSRange(location: r.location + rest.location + i + lead, length: (trimmed as NSString).length))
                                }
                                i += len + 1
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Code blocks

    static let wholeBlockLimit = 16_000

    /// Colours the tokens of `block` that fall inside `clip`, tokenizing from the block's start.
    /// A file or image reference shows as a chip with its name; its markup is still in the text but takes no
    /// room. An image alone on its line leaves room under the line for its picture (drawn by the text view).
    private func paintAttachments(_ s: NSMutableAttributedString, in range: NSRange) {
        let ns = s.string as NSString
        for ref in InlineAttachments.refs(in: s.string, range: range) where !ref.label.isEmpty {
            if fences.contains(where: { NSLocationInRange(ref.range.location, $0.range) }) { continue }
            let r = ref.range
            // Air between the words before a chip and the chip itself.
            if r.location > 0, ns.character(at: r.location - 1) == 32 {
                s.addAttribute(.kern, value: 4, range: NSRange(location: r.location - 1, length: 1))
            }
            s.addAttributes([.font: Highlighter.hiddenFont, .foregroundColor: NSColor.clear], range: r)
            s.removeAttribute(.underlineStyle, range: r)
            s.removeAttribute(.backgroundColor, range: r)
            let labelStart = r.location + (ref.isImage ? 2 : 1)
            let label = NSRange(location: labelStart, length: (ref.label as NSString).length)
            s.addAttributes([.font: chipFont, .foregroundColor: text, .iterumAttachment: ref.name], range: label)
            s.addAttribute(.kern, value: (chipFont.pointSize * 1.45).rounded() + 4, range: NSRange(location: labelStart - 1, length: 1))
            s.addAttribute(.kern, value: 7, range: NSRange(location: NSMaxRange(label) - 1, length: 1))
            guard ref.isImage, let px = attachmentImageSize(ref.name) else { continue }
            let para = ns.paragraphRange(for: r)
            let line = ns.substring(with: para).trimmingCharacters(in: .whitespacesAndNewlines)
            guard (line as NSString).length == r.length else { continue }
            let style = ((s.attribute(.paragraphStyle, at: r.location, effectiveRange: nil) as? NSParagraphStyle) ?? NSParagraphStyle())
                .mutableCopy() as! NSMutableParagraphStyle
            style.paragraphSpacing = AttachmentLayout.previewSize(px).height + AttachmentLayout.previewGap * 2
            s.addAttribute(.paragraphStyle, value: style, range: NSIntersectionRange(para, NSRange(location: 0, length: s.length)))
        }
    }

    private func colourClipped(_ s: NSMutableAttributedString, _ syntax: CodeSyntax, block: NSRange, clip: NSRange) {
        let scratch = NSMutableAttributedString(string: (s.string as NSString).substring(with: block))
        syntax.paint(scratch, in: NSRange(location: 0, length: scratch.length), keyword: Folio.nsCodeKeyword, type: Folio.nsCodeType,
                     string: Folio.nsCodeString, number: Folio.nsCodeNumber, comment: tertiary)
        let local = NSRange(location: clip.location - block.location, length: clip.length)
        scratch.enumerateAttribute(.foregroundColor, in: local) { v, r, _ in
            if let v { s.addAttribute(.foregroundColor, value: v, range: NSRange(location: r.location + block.location, length: r.length)) }
        }
    }

    private func codePara(_ role: CodeRole) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineHeightMultiple = 1.22
        p.firstLineHeadIndent = CodeBlockFragment.padX
        p.headIndent = CodeBlockFragment.padX
        // Leave room on the header row for the Copy button.
        p.tailIndent = -(CodeBlockFragment.padX + (role.contains(.header) ? 56 : 0))
        p.paragraphSpacing = role.contains(.bottom) ? CodeBlockFragment.padBottom + 4 : (role.contains(.header) ? 8 : 0)
        p.paragraphSpacingBefore = role.contains(.top) ? CodeBlockFragment.padTop + 2 : 0
        return p
    }

    private func paintFence(_ s: NSMutableAttributedString, _ f: Fence, in range: NSRange) {
        let ns = s.string as NSString
        let span = NSIntersectionRange(f.range, range)
        // Paragraph by paragraph: each knows where it sits in the block.
        var at = span.location
        let lastPara = ns.paragraphRange(for: NSRange(location: max(f.open.location, f.end - 1), length: 0)).location
        repeat {
            let para = ns.paragraphRange(for: NSRange(location: at, length: 0))
            guard para.length > 0 else { break }
            var role: CodeRole = []
            if para.location == f.open.location { role.insert([.top, .header]) }
            if let c = f.close, para.location == c.location { role.insert([.bottom, .footer]) }
            if f.close == nil && para.location == lastPara { role.insert(.bottom) }
            let fenceLine = role.contains(.header) || role.contains(.footer)
            s.setAttributes([.font: fenceLine ? monoSmall : mono, .foregroundColor: fenceLine ? tertiary : text,
                             .paragraphStyle: codePara(role), .iterumCode: role.rawValue], range: para)
            if role.contains(.header), !f.lang.isEmpty {
                let line = ns.substring(with: para) as NSString
                let r = line.range(of: f.lang, options: [.caseInsensitive])
                if r.location != NSNotFound {
                    s.addAttributes([.foregroundColor: secondary, .font: labelFont],
                                    range: NSRange(location: para.location + r.location, length: r.length))
                }
            }
            at = NSMaxRange(para)
        } while at < NSMaxRange(span) && at < ns.length

        guard let syntax = CodeSyntax.for(f.lang) else { return }
        func colour(_ r: NSRange) {
            syntax.paint(s, in: r, keyword: Folio.nsCodeKeyword, type: Folio.nsCodeType, string: Folio.nsCodeString,
                         number: Folio.nsCodeNumber, comment: tertiary)
        }
        if f.code.length <= Highlighter.wholeBlockLimit {
            // Tokenize the whole block, so a string or comment that spans lines is seen from its start;
            // only the part inside this paint takes the colours.
            if NSIntersectionRange(f.code, span).length > 0 {
                if NSEqualRanges(NSIntersectionRange(f.code, span), f.code) { colour(f.code) }
                else { colourClipped(s, syntax, block: f.code, clip: NSIntersectionRange(f.code, span)) }
            }
        } else {
            // A huge block: line by line, the same way in every pass.
            var at = NSIntersectionRange(f.code, span).location
            let stop = NSMaxRange(NSIntersectionRange(f.code, span))
            while at < stop {
                let line = ns.lineRange(for: NSRange(location: at, length: 0))
                colour(NSIntersectionRange(line, NSRange(location: at, length: stop - at)))
                at = NSMaxRange(line)
            }
        }
    }
}

/// Small, fast syntax colouring for fenced code: comments, strings, numbers, keywords and type names.
/// Blocks without a language (or marked text/markdown/prompt) stay plain, since prose would light up.
struct CodeSyntax {
    let regex: NSRegularExpression
    let keywords: Set<String>
    let caseInsensitive: Bool
    let types: Bool
    /// The named groups this regex defines; asking a match for any other name raises.
    var groups: Set<String> { Set(["c", "s", "n", "k", "w"].filter { regex.pattern.contains("(?<\($0)>") }) }

    private static let cache = NSCache<NSString, Box>()
    final class Box { let v: CodeSyntax; init(_ v: CodeSyntax) { self.v = v } }

    static let plain: Set<String> = ["", "text", "txt", "plain", "plaintext", "markdown", "md", "prompt", "output", "log", "console"]
    static let hashComments: Set<String> = ["python", "py", "ruby", "rb", "sh", "bash", "zsh", "shell", "fish", "yaml", "yml", "toml",
                                            "r", "perl", "pl", "dockerfile", "docker", "makefile", "make", "ini", "conf", "nginx",
                                            "elixir", "ex", "exs", "powershell", "ps1", "graphql", "gql", "nix", "julia", "jl", "coffee"]
    static let dashComments: Set<String> = ["sql", "lua", "haskell", "hs", "elm", "ada", "postgres", "postgresql", "mysql", "sqlite"]
    static let markup: Set<String> = ["html", "xml", "svg", "xhtml", "plist", "vue"]

    static let commonKeywords: Set<String> = [
        "func", "let", "var", "const", "if", "else", "elif", "for", "while", "do", "return", "import", "from", "export", "default",
        "class", "struct", "enum", "interface", "type", "def", "fn", "pub", "mut", "impl", "trait", "use", "mod", "crate", "self", "Self",
        "super", "this", "new", "delete", "async", "await", "try", "catch", "except", "finally", "throw", "throws", "rethrows", "raise",
        "in", "of", "is", "as", "with", "lambda", "yield", "match", "case", "switch", "break", "continue", "pass", "guard", "defer",
        "where", "extension", "protocol", "static", "private", "public", "protected", "internal", "fileprivate", "final", "override",
        "package", "go", "chan", "true", "false", "nil", "null", "None", "True", "False", "undefined", "void", "echo", "fi", "then",
        "esac", "done", "function", "local", "readonly", "and", "or", "not", "extends", "implements", "abstract", "virtual", "inline",
        "namespace", "using", "template", "typename", "auto", "sizeof", "typeof", "instanceof", "module", "require", "include", "unsafe",
        "dyn", "ref", "val", "fun", "companion", "sealed", "when", "init", "deinit", "inout", "some", "any", "lazy", "weak", "unowned",
        "mutating", "typealias", "subscript", "operator", "goto", "volatile", "extern", "union", "typedef", "signed", "unsigned",
        "int", "float", "double", "bool", "char", "long", "short", "string", "str", "byte", "uint", "usize", "isize", "i32", "i64",
        "u8", "u32", "u64", "f32", "f64", "global", "nonlocal", "assert", "del", "print", "elseif", "end", "then", "unless", "until",
        "begin", "rescue", "ensure", "yield", "loop", "move", "static", "export", "declare", "keyof", "readonly", "satisfies"]
    static let sqlKeywords: Set<String> = [
        "select", "from", "where", "join", "left", "right", "inner", "outer", "full", "cross", "on", "group", "by", "order", "having",
        "limit", "offset", "insert", "into", "values", "update", "set", "delete", "create", "table", "index", "view", "drop", "alter",
        "add", "primary", "key", "foreign", "references", "not", "null", "default", "and", "or", "as", "distinct", "union", "all",
        "case", "when", "then", "else", "end", "with", "returning", "like", "in", "is", "between", "exists", "asc", "desc", "true",
        "false", "count", "sum", "avg", "min", "max", "coalesce", "begin", "commit", "rollback", "unique", "constraint", "cascade"]
    static let jsonKeywords: Set<String> = ["true", "false", "null"]

    static func `for`(_ lang: String) -> CodeSyntax? {
        if plain.contains(lang) { return nil }
        if let hit = cache.object(forKey: lang as NSString) { return hit.v }
        let comment: String
        var strings = #""(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'"#
        var keywords = commonKeywords, ci = false, types = true
        if markup.contains(lang) {
            comment = #"<!--[\s\S]*?-->"#
            keywords = []; types = false
            let tag = #"(?<k></?[A-Za-z][\w:.-]*|/?>)"#
            let rx = try! NSRegularExpression(pattern: "(?<c>\(comment))|(?<s>\(strings))|\(tag)")
            let v = CodeSyntax(regex: rx, keywords: [], caseInsensitive: false, types: false)
            cache.setObject(Box(v), forKey: lang as NSString)
            return v
        } else if lang == "json" || lang == "jsonc" || lang == "json5" {
            comment = #"//[^\n]*"#; keywords = jsonKeywords; types = false
        } else if hashComments.contains(lang) {
            comment = #"#[^\n]*"#
            if ["python", "py"].contains(lang) { strings = #""{3}[\s\S]*?"{3}|'{3}[\s\S]*?'{3}|"# + strings }
        } else if dashComments.contains(lang) {
            comment = #"--[^\n]*|/\*[\s\S]*?\*/"#
            if lang != "lua" && lang != "haskell" && lang != "hs" && lang != "elm" { keywords = sqlKeywords; ci = true; types = false }
        } else if lang == "diff" || lang == "patch" {
            let rx = try! NSRegularExpression(pattern: #"(?<s>^\+[^\n]*)|(?<n>^-[^\n]*)|(?<k>^@@[^\n]*)"#, options: [.anchorsMatchLines])
            let v = CodeSyntax(regex: rx, keywords: [], caseInsensitive: false, types: false)
            cache.setObject(Box(v), forKey: lang as NSString)
            return v
        } else {
            comment = #"//[^\n]*|/\*[\s\S]*?\*/"#
            strings += #"|`(?:\\.|[^`\\])*`"#
        }
        let number = #"\b(?:0[xX][0-9A-Fa-f_]+|\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?)\b"#
        let word = #"\b[A-Za-z_][A-Za-z0-9_]*\b"#
        let rx = try! NSRegularExpression(pattern: "(?<c>\(comment))|(?<s>\(strings))|(?<n>\(number))|(?<w>\(word))")
        let v = CodeSyntax(regex: rx, keywords: keywords, caseInsensitive: ci, types: types)
        cache.setObject(Box(v), forKey: lang as NSString)
        return v
    }

    func paint(_ s: NSMutableAttributedString, in range: NSRange, keyword: NSColor, type: NSColor, string: NSColor, number: NSColor,
               comment: NSColor) {
        let ns = s.string as NSString
        let groups = self.groups
        regex.enumerateMatches(in: s.string, options: [], range: range) { m, _, _ in
            guard let m else { return }
            func has(_ name: String) -> NSRange? {
                guard groups.contains(name) else { return nil }
                let r = m.range(withName: name); return r.location == NSNotFound ? nil : r
            }
            if let r = has("c") { s.addAttribute(.foregroundColor, value: comment, range: r) }
            else if let r = has("s") { s.addAttribute(.foregroundColor, value: string, range: r) }
            else if let r = has("n") { s.addAttribute(.foregroundColor, value: number, range: r) }
            else if let r = has("k") { s.addAttribute(.foregroundColor, value: keyword, range: r) }
            else if let r = has("w") {
                let w = ns.substring(with: r)
                if keywords.contains(caseInsensitive ? w.lowercased() : w) {
                    s.addAttributes([.foregroundColor: keyword], range: r)
                } else if types, let c = w.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(c), w.count > 1 {
                    s.addAttribute(.foregroundColor, value: type, range: r)
                }
            }
        }
    }

}
