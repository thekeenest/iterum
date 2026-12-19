import SwiftUI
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
