import AppKit
import ImageIO
import IterumCore

extension NSAttributedString.Key {
    /// On the visible label of a file or image reference in the text; the value is the attachment's file name.
    static let iterumAttachment = NSAttributedString.Key("IterumAttachment")
}

extension Notification.Name {
    /// Inserts attachment references at the caret of the open page: object = prompt id, userInfo["tokens"] = [String].
    static let iterumInsertAttachments = Notification.Name("IterumInsertAttachments")
}

/// Sizes for images shown in the text: a preview under the line that holds only the image.
enum AttachmentLayout {
    static let maxPreview = CGSize(width: 520, height: 240)
    static let previewGap: CGFloat = 8
    private static var sizes: [String: CGSize] = [:]

    /// Pixel size from the file's header (no decoding), cached.
    static func imageSize(_ path: String) -> CGSize? {
        if let s = sizes[path] { return s }
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? CGFloat, let h = p[kCGImagePropertyPixelHeight] as? CGFloat, w > 0, h > 0
        else { return nil }
        let o = (p[kCGImagePropertyOrientation] as? Int) ?? 1
        let s = o >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
        sizes[path] = s
        return s
    }

    /// Fits the image in the preview box at no more than its point size (Retina screenshots at half).
    static func previewSize(_ pixels: CGSize) -> CGSize {
        let natural = CGSize(width: pixels.width / 2, height: pixels.height / 2)
        let k = min(1, maxPreview.width / natural.width, maxPreview.height / natural.height)
        return CGSize(width: max(24, (natural.width * k).rounded()), height: max(24, (natural.height * k).rounded()))
    }

    static func symbol(for name: String, image: Bool) -> String {
        if image { return "photo" }
        switch (name as NSString).pathExtension.lowercased() {
        case "mov", "mp4", "m4v", "webm", "avi", "mkv": return "film"
        case "mp3", "wav", "m4a", "aac", "flac": return "waveform"
        case "pdf": return "doc.richtext"
        case "zip", "gz", "tar", "tgz", "7z": return "archivebox"
        case "": return "folder"
        default: return "doc.text"
        }
    }
}

extension PromptTextView {
    // MARK: Inserting

    /// Puts references at the caret: an image on a line of its own (so its preview shows under it), a file
    /// inline with a space on either side. One undoable edit.
    func insertAttachmentTokens(_ tokens: [String]) {
        guard !tokens.isEmpty, let s = textStorage else { return }
        let ns = s.string as NSString
        let sel = selectedRange()
        let before = sel.location > 0 ? ns.character(at: sel.location - 1) : 10
        let after = NSMaxRange(sel) < ns.length ? ns.character(at: NSMaxRange(sel)) : 10
        let images = tokens.allSatisfy { $0.hasPrefix("!") }
        var text: String
        if images {
            text = (before == 10 ? "" : "\n") + tokens.joined(separator: "\n") + (after == 10 ? "" : "\n")
        } else {
            let lead = before == 10 || before == 32 ? "" : " "
            let trail = after == 32 || after == 10 && NSMaxRange(sel) < ns.length ? "" : " "
            text = lead + tokens.joined(separator: " ") + trail
        }
        if images && NSMaxRange(sel) >= ns.length { text += "\n" }
        breakUndoCoalescing()          // its own step in Undo, not merged into the typing around it
        insertText(text, replacementRange: sel)
        breakUndoCoalescing()
    }

    // MARK: Chips are one character

    /// The reference around `loc` (strictly inside it), if any.
    func attachmentToken(around loc: Int) -> NSRange? {
        guard let s = textStorage, s.length > 0 else { return nil }
        let ns = s.string as NSString
        let para = ns.paragraphRange(for: NSRange(location: min(loc, ns.length), length: 0))
        let r = InlineAttachments.refs(in: s.string, range: para).first { $0.range.location < loc && loc < NSMaxRange($0.range) }
        return r?.range
    }

    /// References a range cuts into, widened to whole references.
    func widenToAttachments(_ range: NSRange) -> NSRange {
        var r = range
        if let a = attachmentToken(around: r.location) { r = NSUnionRange(r, a) }
        if let b = attachmentToken(around: NSMaxRange(r)) { r = NSUnionRange(r, b) }
        return r
    }

    // MARK: Drawing

    struct AttachmentHit { let rect: NSRect; let name: String }

    /// A chip behind each reference's label (with its kind's symbol) and, for an image on its own line,
    /// the picture under it. Drawn behind the text, like code panels.
    func drawAttachments(in dirtyRect: NSRect) {
        attachmentHits.removeAll()
        guard let s = textStorage, s.length > 0, let tlm = textLayoutManager, let tcm = tlm.textContentManager,
              let viewport = tlm.textViewportLayoutController.viewportRange else { return }
        let origin = textContainerOrigin
        let start = tcm.offset(from: tcm.documentRange.location, to: viewport.location)
        let end = tcm.offset(from: tcm.documentRange.location, to: viewport.endLocation)
        guard end > start else { return }
        let ns = s.string as NSString
        let span = ns.paragraphRange(for: NSRange(location: start, length: min(end, ns.length) - start))
        s.enumerateAttribute(.iterumAttachment, in: span) { value, labelRange, _ in
            guard let name = value as? String,
                  let a = tcm.location(tcm.documentRange.location, offsetBy: labelRange.location),
                  let b = tcm.location(a, offsetBy: labelRange.length), let tr = NSTextRange(location: a, end: b) else { return }
            var rect = NSRect.null
            tlm.enumerateTextSegments(in: tr, type: .standard, options: []) { _, r, _, _ in rect = rect.union(r); return true }
            guard !rect.isNull else { return }
            // The hidden "[" before the label is kerned to make room for the symbol, plus a little air before the chip.
            let iconW = ((s.attribute(.kern, at: max(0, labelRange.location - 1), effectiveRange: nil) as? CGFloat) ?? 18) - 4
            let chip = NSRect(x: origin.x + rect.minX - iconW, y: origin.y + rect.minY + 1,
                              width: rect.width + iconW + 2, height: rect.height - 2)
            let isImage = labelRange.location >= 2 && ns.character(at: labelRange.location - 2) == 33   // "!"
            let path = coordinator?.parent.resolveAttachment(name)
            attachmentHits.append(AttachmentHit(rect: chip, name: name))
            if chip.intersects(dirtyRect) {
                let shape = NSBezierPath(roundedRect: chip, xRadius: 6, yRadius: 6)
                (path == nil ? Folio.nsRubric.withAlphaComponent(0.12) : Folio.nsCodePanel).setFill(); shape.fill()
                Folio.nsRule.setStroke(); shape.lineWidth = 1; shape.stroke()
                let symbol = path == nil ? "exclamationmark.triangle" : AttachmentLayout.symbol(for: name, image: isImage)
                let cfg = NSImage.SymbolConfiguration(pointSize: max(9, chip.height * 0.46), weight: .medium)
                if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                    let tinted = img.tinted(path == nil ? Folio.nsRubric : Folio.nsSlate)
                    let sz = tinted.size
                    let slot = NSRect(x: chip.minX + 4, y: chip.minY, width: iconW - 2, height: chip.height)
                    tinted.draw(in: NSRect(x: slot.midX - sz.width / 2, y: slot.midY - sz.height / 2 + 1, width: sz.width, height: sz.height),
                                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
            // The picture, under a line that holds only this image.
            guard isImage, let path, let pixels = AttachmentLayout.imageSize(path) else { return }
            let para = ns.paragraphRange(for: labelRange)
            let line = ns.substring(with: para).trimmingCharacters(in: .whitespacesAndNewlines)
            guard InlineAttachments.refs(in: line).first?.range.length == (line as NSString).length else { return }
            let size = AttachmentLayout.previewSize(pixels)
            let box = NSRect(x: origin.x, y: origin.y + rect.maxY + AttachmentLayout.previewGap, width: size.width, height: size.height)
            attachmentHits.append(AttachmentHit(rect: box, name: name))
            guard box.intersects(dirtyRect) else { return }
            let clip = NSBezierPath(roundedRect: box, xRadius: 8, yRadius: 8)
            if let img = Thumbs.cache.object(forKey: path as NSString) {
                NSGraphicsContext.saveGraphicsState(); clip.addClip()
                img.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                NSGraphicsContext.restoreGraphicsState()
            } else {
                Folio.nsCodePanel.setFill(); clip.fill()
                Task { @MainActor [weak self] in
                    if await Thumbs.load(path, max: Int(AttachmentLayout.maxPreview.width)) != nil { self?.needsDisplay = true }
                }
            }
            Folio.nsRule.setStroke(); clip.lineWidth = 1; clip.stroke()
        }
    }

    func attachmentHit(at event: NSEvent) -> String? {
        let p = convert(event.locationInWindow, from: nil)
        return attachmentHits.first { $0.rect.contains(p) }?.name
    }
}

extension NSImage {
    func tinted(_ color: NSColor) -> NSImage {
        let img = NSImage(size: size, flipped: false) { r in
            self.draw(in: r)
            color.set()
            r.fill(using: .sourceAtop)
            return true
        }
        img.isTemplate = false
        return img
    }
}
