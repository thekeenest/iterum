import SwiftUI
import IterumCore

// The library is two levels you own: Spaces (broad areas: Engineering, Research, Clients)
// hold Projects (Daily Agent Work, Deep Dives). Every prompt lives in one project.
// Both levels are created, renamed, recolored, moved and deleted right here in the sidebar.

// MARK: Sidebar

/// One outline: spaces, their projects, and each project's prompts. Fully keyboard driven:
/// ⌘K searches, ↓ or ↩ moves into the outline, ↑↓ pick a prompt, ↩ goes to its blanks.
struct LibrarySidebar: View {
    @Environment(AppModel.self) private var model
    @FocusState private var listFocused: Bool
    @AppStorage("harvestHintDone") private var harvestHintDone = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button { withAnimation(.easeOut(duration: 0.2)) { model.showSidebar = false } } label: {
                    Image(systemName: "sidebar.left")
                }
                .buttonStyle(IconButtonStyle(size: 26))
                .help("Hide the sidebar (⌃⌘S)")
                .accessibilityLabel("Hide the sidebar")
            }
            .padding(.horizontal, 10)
            .frame(height: Folio.bandHeight)

            SearchField { enterList() }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            FilterChips().padding(.horizontal, 12).padding(.bottom, 8)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        SectionLabel(title: "Spaces") {
                            Button { model.namingRequest = .init(kind: .newSpace) } label: {
                                Image(systemName: "plus").font(.system(size: 10.5, weight: .semibold))
                            }
                            .buttonStyle(IconButtonStyle(size: 22))
                            .help("New space (⌥⌘N): a broad area such as Engineering, Research or a client")
                            .accessibilityLabel("New space")
                        }
                        ForEach(model.spaces) { space in
                            SpaceGroup(space: space)
                        }
                        if model.spaces.isEmpty {
                            Text("Spaces hold your projects. Make one with +.")
                                .font(.system(size: 11.5)).foregroundStyle(Folio.slate)
                                .padding(.horizontal, 14).padding(.vertical, 6)
                        } else if model.filtering && model.scope != .trash && model.items.isEmpty {
                            Text(model.query.isEmpty ? "Nothing here yet." : "Nothing matches “\(model.query)”.")
                                .font(.system(size: 12)).foregroundStyle(Folio.slate)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                        }
                        Color.clear.frame(height: 10)
                        TrashRow()
                            .contextMenu {
                                if (model.counts["trash"] ?? 0) > 0 {
                                    Button("Empty Trash", role: .destructive) { model.emptyTrash() }
                                }
                            }
                        if model.scope == .trash {
                            ForEach(model.items) { OutlinePromptRow(item: $0, indent: 36) }
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 12)
                    .background(EnclosingScrollView { DragAutoscroller.shared.scrollView = $0 })
                }
                .scrollIndicators(.never)
                .focusable()
                .focused($listFocused)
                .focusEffectDisabled()
                .onMoveCommand { dir in
                    switch dir {
                    case .down: step(1)
                    case .up: step(-1)
                    default: break
                    }
                }
                .onKeyPress(.return) { model.fillOrCopy(); return .handled }
                .onChange(of: model.selectedID) { _, id in
                    if let id { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) } }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                if !harvestHintDone {
                    HStack(alignment: .top, spacing: 6) {
                        Text("Find the prompts you keep retyping in Claude Code and Codex.")
                            .font(.system(size: 11.5)).foregroundStyle(Folio.slate)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button { harvestHintDone = true } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
                            .buttonStyle(IconButtonStyle(size: 18))
                            .help("Hide this note")
                            .accessibilityLabel("Hide this note")
                    }
                }
                Button { harvestHintDone = true; model.showHarvest = true } label: {
                    Label("Harvest", systemImage: "arrow.down.to.line").font(.system(size: 12))
                }
                .buttonStyle(GhostButtonStyle(height: 26))
                .help("Find the prompts you keep retyping in Claude Code and Codex (⇧⌘H)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: model.focusRequest.token) {
            if model.focusRequest.target == .list { listFocused = true }
        }
    }

    /// From search into the outline: the first match, ready for ↑↓ and ↩.
    private func enterList() {
        if model.selectedID == nil || !model.visiblePromptIDs.contains(model.selectedID!) {
            model.selectedID = model.visiblePromptIDs.first
        }
        listFocused = true
    }

    private func step(_ d: Int) {
        let ids = model.visiblePromptIDs
        guard !ids.isEmpty else { return }
        let i = model.selectedID.flatMap { ids.firstIndex(of: $0) } ?? (d > 0 ? -1 : ids.count)
        model.selectedID = ids[max(0, min(ids.count - 1, i + d))]
    }
}

struct SearchField: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool
    var enterList: () -> Void = {}

    var body: some View {
        @Bindable var model = model
        let shape = ControlShape()
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Folio.slate)
            TextField("Search", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($focused)
                .onSubmit(enterList)
                .onKeyPress(.downArrow) { enterList(); return .handled }
                .onExitCommand { if !model.query.isEmpty { model.query = "" } else { enterList() } }
            if model.query.isEmpty {
                Text("⌘K").font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Folio.slate.opacity(0.8))
            } else {
                Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Folio.ash)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(shape.fill(Folio.ink.opacity(focused ? 0.08 : 0.055)))
        .overlay(shape.stroke(focused ? Folio.rubric.opacity(0.6) : .clear, lineWidth: 1))
        .animation(.easeOut(duration: 0.15), value: focused)
        .onChange(of: model.focusSearchToken) { focused = true }
    }
}

struct SectionLabel<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack {
            Caps(title, size: 10.5)
            Spacer()
            trailing
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.top, 14)
        .padding(.bottom, 4)
        .frame(minHeight: 22)
    }
}

extension SectionLabel where Trailing == EmptyView {
    init(title: String) { self.title = title; self.trailing = EmptyView() }
}

/// A row in the sidebar: rounded, with a soft fill when selected and a wash on hover.
struct SidebarRowChrome: ViewModifier {
    var selected: Bool
    var indent: CGFloat = 0
    /// The project you are working in: new prompts land here.
    var marked: Bool = false
    /// A drag is over this row and dropping would land here.
    var targeted: Bool = false
    @State private var hovering = false
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Folio.rowRadius, style: .continuous)
        content
            .padding(.leading, 10 + indent)
            .padding(.trailing, 10)
            .frame(height: 28)
            .background(shape.fill(targeted ? Folio.rubric.opacity(0.16) : selected ? Folio.ink.opacity(0.1)
                                   : hovering ? Folio.wash : marked ? Folio.ink.opacity(0.055) : .clear))
            .overlay(shape.strokeBorder(targeted ? Folio.rubric.opacity(0.7) : .clear, lineWidth: 1))
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}

/// Trash. Click to list what's in it under the row; click again to go back.
struct TrashRow: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let selected = model.scope == .trash
        HStack(spacing: 9) {
            Image(systemName: "trash")
                .font(.system(size: 12))
                .foregroundStyle(selected ? Folio.rubric : Folio.slate)
                .frame(width: 16)
            Text("Trash").font(.system(size: 13)).foregroundStyle(Folio.ink)
            Spacer(minLength: 6)
            if let n = model.counts["trash"], n > 0 {
                Text(n.formatted()).font(.system(size: 11).monospacedDigit()).foregroundStyle(Folio.slate)
            }
        }
        .modifier(SidebarRowChrome(selected: selected))
        .onTapGesture { model.scope = selected ? .all : .trash }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// A space and its projects. Click the name to see everything in the space; the chevron folds it.
struct SpaceGroup: View {
    @Environment(AppModel.self) private var model
    let space: Space
    @State private var hovering = false
    @State private var targeted = false

    /// Projects dropped on a space move into it; prompts go to the project you are working in if it is in
    /// this space, else the space's first project.
    private func drop(_ refs: [LibraryItemRef], projects: [Project]) -> Bool {
        var done = false
        for r in refs where r.kind == .project { model.move(project: r.id, toSpace: space.id); done = true }
        let prompts = refs.filter { $0.kind == .prompt }.map(\.id)
        if !prompts.isEmpty {
            let here = projects.first { $0.id == model.activeProjectID } ?? projects.first
            if let here { model.move(prompts, to: here.id); done = true }
        }
        return done
    }

    var body: some View {
        let folded = model.foldedSpaces.contains(space.id)
        let projects = model.projects.filter { $0.spaceID == space.id }
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Button { model.toggleFold(space: space.id) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Folio.slate)
                        .rotationEffect(.degrees(folded ? 0 : 90))
                        .frame(width: 14, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(folded ? "Show projects" : "Hide projects")

                if model.renaming == .space(space.id) {
                    RenameField(initial: space.name) { name in
                        var s = space; s.name = name; model.save(s)
                    }
                } else {
                    Text(space.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Folio.ink)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if hovering && model.renaming != .space(space.id) {
                    Button { model.namingRequest = .init(kind: .newProject(spaceID: space.id)) } label: {
                        Image(systemName: "plus").font(.system(size: 10, weight: .bold))
                    }
                    .buttonStyle(IconButtonStyle(size: 20))
                    .help("New project in \(space.name)")
                    .accessibilityLabel("New project in \(space.name)")
                    Menu { SpaceMenu(space: space) } label: {
                        Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold))
                    }
                    .menuStyle(.button).menuIndicator(.hidden).buttonStyle(IconButtonStyle(size: 20)).fixedSize()
                    .help("Rename, recolor or delete this space")
                    .accessibilityLabel("Space actions")
                }
            }
            .padding(.leading, -4)
            .modifier(SidebarRowChrome(selected: false, targeted: targeted))
            .onTapGesture(count: 2) { model.renaming = .space(space.id) }
            .onTapGesture { model.toggleFold(space: space.id) }
            .dropDestination(for: LibraryItemRef.self) { refs, _ in drop(refs, projects: projects) } isTargeted: { targeted = $0; if $0 { DragAutoscroller.shared.dragActivity() } }
            .modifier(SpringOpen(targeted: targeted, isOpen: !folded) { model.toggleFold(space: space.id) })
            .contextMenu { SpaceMenu(space: space) }
            .help("Double-click to rename. Right-click for more.")
            .accessibilityAddTraits(.isButton)

            if !folded {
                ForEach(projects) { p in
                    ProjectRow(project: p)
                }
            }
        }
        .padding(.top, 2)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
    }
}

struct SpaceMenu: View {
    @Environment(AppModel.self) private var model
    let space: Space
    var body: some View {
        Button("New Project in \(space.name)…") { model.namingRequest = .init(kind: .newProject(spaceID: space.id)) }
        Divider()
        Button("Rename Space") { model.renaming = .space(space.id) }
        Button("Edit Space…") { model.namingRequest = .init(kind: .editSpace(space)) }
        Button("New Color") { var s = space; s.color = Palette.random(); model.save(s) }
        Divider()
        Button("Delete Space…", role: .destructive) { model.confirmDelete = .space(space) }
    }
}

/// A project: its color key, name and count. Click to open it (and work in it: new prompts land here).
/// Hover offers a new prompt here; double-click renames. Drag it onto a space to move it there; drop
/// prompts on it to move them in.
struct ProjectRow: View {
    @Environment(AppModel.self) private var model
    let project: Project
    @State private var targeted = false
    @State private var hovering = false

    var body: some View {
        let count = model.counts["p\(project.id)"] ?? 0
        let unfolded = model.openProjects.contains(project.id) || model.filtering
        let prompts = model.items.filter { $0.projectID == project.id }
        if model.filtering && prompts.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 9) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Folio.slate)
                        .rotationEffect(.degrees(unfolded ? 90 : 0))
                        .frame(width: 8)
                    ColorKey(hex: project.color, size: 8)
                        .frame(width: 12)
                    if model.renaming == .project(project.id) {
                        RenameField(initial: project.name) { name in
                            var p = project; p.name = name; model.save(p)
                        }
                    } else {
                        Text(project.name).font(.system(size: 13)).foregroundStyle(Folio.ink).lineLimit(1)
                    }
                    Spacer(minLength: 30)
                }
                .modifier(SidebarRowChrome(selected: false, indent: 14,
                                           marked: model.activeProjectID == project.id && model.scope != .trash,
                                           targeted: targeted))
                .onHover { hovering = $0 }
                .onTapGesture(count: 2) { model.renaming = .project(project.id) }
                .onTapGesture { model.activate(project: project.id); model.toggleOpen(project: project.id) }
                // The count and the hover "+" sit above the row's click area, so a click on "+" is never
                // taken as a click on the row (which would fold the project shut over the new prompt).
                .overlay(alignment: .trailing) { trailing(count: model.filtering ? prompts.count : count) }
                .draggable(LibraryItemRef(kind: .project, id: project.id)) { DragChip(title: project.name, color: project.color) }
                .dropDestination(for: LibraryItemRef.self) { refs, _ in
                    let ids = refs.filter { $0.kind == .prompt }.map(\.id)
                    guard !ids.isEmpty else { return false }
                    model.move(ids, to: project.id)
                    return true
                } isTargeted: { targeted = $0; if $0 { DragAutoscroller.shared.dragActivity() } }
                .modifier(SpringOpen(targeted: targeted, isOpen: unfolded) { model.toggleOpen(project: project.id) })
                .contextMenu { ProjectMenu(project: project) }
                .help("Click to open; new prompts go to the project you opened last. Double-click to rename. Drag prompts here to move them.")
                .accessibilityAddTraits(.isButton)

                if unfolded {
                    ForEach(prompts) { OutlinePromptRow(item: $0) }
                    if prompts.isEmpty {
                        Text("No prompts yet")
                            .font(.system(size: 11.5)).foregroundStyle(Folio.ash)
                            .padding(.leading, OutlinePromptRow.titleInset).frame(height: 24)
                    }
                }
            }
        }
    }

    private func trailing(count n: Int) -> some View {
        let showPlus = hovering && model.renaming != .project(project.id)
        return ZStack(alignment: .trailing) {
            if n > 0 {
                Text(n.formatted()).font(.system(size: 11).monospacedDigit()).foregroundStyle(Folio.slate)
                    .opacity(showPlus ? 0 : 1)
                    .allowsHitTesting(false)
            }
            Button { model.newPrompt(in: project.id) } label: {
                Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(IconButtonStyle(size: 20))
            .help("New prompt in \(project.name)")
            .accessibilityLabel("New prompt in \(project.name)")
            .opacity(showPlus ? 1 : 0)
            .allowsHitTesting(showPlus)
        }
        .padding(.trailing, 6)
        .onHover { if $0 { hovering = true } }
    }
}

struct ProjectMenu: View {
    @Environment(AppModel.self) private var model
    let project: Project
    var body: some View {
        Button("New Prompt in \(project.name)") { model.newPrompt(in: project.id) }
        Divider()
        Button("Rename Project") { model.renaming = .project(project.id) }
        Button("Edit Project…") { model.namingRequest = .init(kind: .editProject(project)) }
        Button("New Color") { var p = project; p.color = Palette.random(); model.save(p) }
        Menu("Move to Space") {
            ForEach(model.spaces) { s in
                Button { model.move(project: project.id, toSpace: s.id) } label: {
                    if s.id == project.spaceID { Label(s.name, systemImage: "checkmark") } else { Text(s.name) }
                }
            }
            Divider()
            Button("New Space…") { model.namingRequest = .init(kind: .newSpace) }
        }
        Divider()
        Button("Delete Project…", role: .destructive) { model.confirmDelete = .project(project) }
    }
}

/// In-place rename. Names are required: an empty name keeps the old one.
struct RenameField: View {
    @Environment(AppModel.self) private var model
    let initial: String
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Name", text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .focused($focused)
            .padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Folio.raised))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Folio.rubric, lineWidth: 1))
            .onAppear { text = initial; DispatchQueue.main.async { focused = true } }
            .onSubmit(done)
            .onChange(of: focused) { _, f in if !f { done() } }
            .onExitCommand { model.renaming = nil }
    }

    private func done() {
        guard model.renaming != nil else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty, t != initial { commit(t) }
        model.renaming = nil
    }
}

// MARK: Filters

/// All · Pinned · Templates · Recent, as one quiet segmented row.
struct FilterChips: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 4) {
            chip("All", .all)
            chip("Pinned", .pinned)
            chip("Templates", .templates)
            chip("Recent", .recent)
        }
    }

    private func chip(_ t: String, _ s: PromptScope) -> some View {
        let on = model.scope == s
        return Button { withAnimation(.easeOut(duration: 0.15)) { model.scope = s } } label: {
            Text(t)
                .font(.system(size: 11.5, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Folio.ink : Folio.slate)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(ControlShape().fill(on ? Folio.ink.opacity(0.1) : .clear))
                .contentShape(ControlShape())
        }
        .buttonStyle(.plain)
    }
}

/// A prompt in the outline. Its title lines up with its project's name; the right edge shows
/// how often it has been played, which is what a prompt runner cares about.
struct OutlinePromptRow: View {
    @Environment(AppModel.self) private var model
    let item: PromptSummary
    /// Leading inset of the title, measured from the row's edge: level with project names.
    static let titleInset: CGFloat = 62
    var indent: CGFloat = OutlinePromptRow.titleInset
    @State private var hovering = false
    @State private var targeted = false

    var body: some View {
        let selected = item.id == model.selectedID
        let shape = RoundedRectangle(cornerRadius: Folio.rowRadius, style: .continuous)
        HStack(spacing: 6) {
            Text(item.title)
                .font(.system(size: 13, weight: selected ? .medium : .regular))
                .foregroundStyle(selected ? Folio.ink : Folio.ink.opacity(0.86))
                .lineLimit(1)
            if item.pinned {
                Image(systemName: "pin.fill").font(.system(size: 8)).foregroundStyle(Folio.slate)
                    .help("Pinned")
            }
            Spacer(minLength: 6)
            if item.useCount > 0 {
                Text("\(item.useCount)×")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Folio.slate)
                    .help("Played \(item.useCount) time\(item.useCount == 1 ? "" : "s")")
            }
        }
        .padding(.leading, indent)
        .padding(.trailing, 10)
        .frame(height: 27)
        .background(shape.fill(selected ? Folio.rubric.opacity(0.16) : hovering ? Folio.wash : .clear))
        .overlay(alignment: .leading) {
            if selected {
                Capsule().fill(Folio.rubric).frame(width: 3, height: 14).padding(.leading, indent - 12)
            }
        }
        .overlay(shape.strokeBorder(targeted ? Folio.rubric.opacity(0.7) : .clear, lineWidth: 1))
        .contentShape(shape)
        .id(item.id)
        .onHover { hovering = $0 }
        .onTapGesture { model.selectedID = item.id; model.requestFocus(.list) }
        .draggable(LibraryItemRef(kind: .prompt, id: item.id)) { DragChip(title: item.title, color: model.project(item.projectID)?.color) }
        .dropDestination(for: LibraryItemRef.self) { refs, _ in
            let ids = refs.filter { $0.kind == .prompt && $0.id != item.id }.map(\.id)
            guard model.scope != .trash, !ids.isEmpty else { return false }
            model.move(ids, to: item.projectID)
            return true
        } isTargeted: { targeted = $0 && model.scope != .trash; if $0 { DragAutoscroller.shared.dragActivity() } }
        .contextMenu { PromptRowMenu(item: item) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

struct PromptRowMenu: View {
    @Environment(AppModel.self) private var model
    let item: PromptSummary
    var body: some View {
        if model.scope == .trash {
            Button("Restore") { model.trash(item.id) }
            Button("Delete Forever", role: .destructive) { model.deleteForever(item.id) }
        } else {
            Button("Copy Prompt") { model.use(item.id) }
            Button("Copy Template Source") { model.copyRaw(item.id) }
            Divider()
            Button(item.pinned ? "Unpin" : "Pin") { model.togglePin(item.id) }
            Button("Duplicate") { model.duplicate(item.id) }
            MoveMenu(promptID: item.id, current: item.projectID)
            Divider()
            Button("Move to Trash", role: .destructive) { model.trash(item.id) }
        }
    }
}
