import SwiftUI
import AppKit
import QuartzCore
import UniformTypeIdentifiers
import IterumCore

extension UTType {
    /// A prompt or project dragged inside the sidebar (declared in Info.plist by build-app.sh).
    static let iterumLibraryItem = UTType(exportedAs: "dev.thekeenest.iterum.library-item")
}

/// What the sidebar drags: a prompt or a project, by id. It never leaves the app as text, so dropping a
/// row on the page or in another app does nothing instead of pasting an id.
struct LibraryItemRef: Codable, Hashable, Transferable {
    enum Kind: String, Codable { case prompt, project }
    var kind: Kind
    var id: ID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .iterumLibraryItem)
    }
}

/// The chip that follows the pointer while a row is dragged.
struct DragChip: View {
    let title: String
    var color: String?
    var body: some View {
        HStack(spacing: 7) {
            if let color { ColorKey(hex: color, size: 8) }
            Text(title.isEmpty ? "Untitled prompt" : title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(Folio.ink)
        .padding(.horizontal, 10).frame(height: 26)
        .background(Capsule().fill(Folio.raised))
        .overlay(Capsule().strokeBorder(Folio.rule, lineWidth: 1))
    }
}

/// Hovering a folded space or project during a drag opens it after a moment, like a Finder folder.
struct SpringOpen: ViewModifier {
    let targeted: Bool
    let isOpen: Bool
    let open: () -> Void
    @State private var work: DispatchWorkItem?
    func body(content: Content) -> some View {
        content.onChange(of: targeted) { _, t in
            work?.cancel(); work = nil
            guard t, !isOpen else { return }
            let w = DispatchWorkItem { open() }
            work = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: w)
        }
    }
}

/// While a prompt or project is dragged, holding the pointer near the top or bottom of the sidebar list
/// scrolls it, slowly at the edge of the band and faster the deeper you go (and faster still past the
/// edge), the way Finder and Mail do. SwiftUI's ScrollView does not do this on its own.
///
/// The drag session runs its own event loop, so a timer in the common run loop modes polls the pointer;
/// it starts when a row in the list first becomes a drop target and stops when the mouse button is up.
final class DragAutoscroller {
    static let shared = DragAutoscroller()
    weak var scrollView: NSScrollView?
    private var timer: Timer?
    private var last: CFTimeInterval = 0
    /// A drag that starts inside an edge band waits until the pointer has left it once.
    private var armed = false
    private var dwell: CFTimeInterval = 0

    /// Height of the band at each edge where holding the pointer scrolls, in points.
    static let band: CGFloat = 48

    func dragActivity() {
        guard timer == nil, let sv = scrollView, sv.window != nil else { return }
        armed = edgeDepth(in: sv) == 0
        dwell = 0
        last = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stop() { timer?.invalidate(); timer = nil }

    /// How far into an edge band the pointer is (EdgeScroll.depth), with some sideways slack.
    private func edgeDepth(in sv: NSScrollView) -> CGFloat {
        guard let win = sv.window else { return 0 }
        let p = win.convertPoint(fromScreen: NSEvent.mouseLocation)   // window coordinates, y up
        let f = sv.convert(sv.bounds, to: nil)
        guard p.x > f.minX - 60, p.x < f.maxX + 60 else { return 0 }
        return CGFloat(EdgeScroll.depth(pointerY: p.y, listMinY: f.minY, listMaxY: f.maxY, band: Self.band))
    }

    private func tick() {
        guard NSEvent.pressedMouseButtons & 1 != 0, let sv = scrollView, sv.window != nil,
              let doc = sv.documentView else { stop(); return }
        let now = CACurrentMediaTime()
        let dt = min(0.05, now - last)
        last = now
        let depth = edgeDepth(in: sv)
        if depth == 0 { armed = true; dwell = 0; return }
        guard armed else { return }
        // A short dwell, so passing through the band on the way somewhere else doesn't jolt the list.
        dwell += dt
        guard dwell > 0.08 else { return }
        let clip = sv.contentView
        let maxY = max(0, doc.frame.height - clip.bounds.height)
        var o = clip.bounds.origin
        let ny = CGFloat(EdgeScroll.offset(from: o.y, maxOffset: maxY, depth: depth, dt: dt, flipped: doc.isFlipped))
        guard ny != o.y else { return }
        o.y = ny
        clip.scroll(to: o)
        sv.reflectScrolledClipView(clip)
    }
}

/// Finds the NSScrollView behind a SwiftUI ScrollView, for DragAutoscroller.
struct EnclosingScrollView: NSViewRepresentable {
    let found: (NSScrollView) -> Void
    func makeNSView(context: Context) -> NSView { Probe(found) }
    func updateNSView(_ v: NSView, context: Context) {}
    final class Probe: NSView {
        let found: (NSScrollView) -> Void
        init(_ found: @escaping (NSScrollView) -> Void) { self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let sv = enclosingScrollView { found(sv) }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
