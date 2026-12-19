import SwiftUI
import AppKit
import IterumCore

// Shared components. Rules: buttons hug their content, every corner is rounded,
// and there is exactly one way to get a prompt out, called Copy.

// MARK: Buttons

/// Solid: an 8 pt rounded rectangle. Glass: a capsule, as glass controls are.
struct ControlShape: Shape {
    func path(in rect: CGRect) -> Path {
        Variant.glass
            ? Capsule(style: .continuous).path(in: rect)
            : RoundedRectangle(cornerRadius: min(8, rect.height / 2), style: .continuous).path(in: rect)
    }
}

/// The filled wine button. There is one on screen at a time: Copy Prompt.
/// Hover is quiet on purpose: the fill lifts a little, nothing moves.
struct FilledButtonStyle: ButtonStyle {
    var height: CGFloat = 30
    var fontSize: CGFloat = 12.5
    func makeBody(configuration: Configuration) -> some View {
        FilledBody(label: configuration.label, pressed: configuration.isPressed, height: height, fontSize: fontSize)
    }

    private struct FilledBody<L: View>: View {
        let label: L
        let pressed: Bool
        let height: CGFloat
        let fontSize: CGFloat
        @State private var hovering = false

        var body: some View {
            let shape = ControlShape()
            label
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(Folio.onFill)
                .padding(.horizontal, Variant.glass ? 14 : 12)
                .frame(height: height)
                .fixedSize()
                .background {
                    ZStack {
                        shape.fill(Folio.fill)
                        shape.fill(Color.white.opacity(hovering && !pressed ? 0.08 : 0))
                        shape.fill(Color.black.opacity(pressed ? 0.12 : 0))
                    }
                }
                .overlay(shape.stroke(Color.white.opacity(0.1), lineWidth: 1))
                .animation(.easeOut(duration: 0.12), value: hovering)
                .animation(.easeOut(duration: 0.08), value: pressed)
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}

/// Secondary actions (New Prompt, Harvest, Add Files): a hairline edge and a faint wash that
/// deepens slightly on hover.
struct GhostButtonStyle: ButtonStyle {
    var height: CGFloat = 28
    func makeBody(configuration: Configuration) -> some View {
        GhostBody(label: configuration.label, pressed: configuration.isPressed, height: height)
    }
    private struct GhostBody<L: View>: View {
        let label: L
        let pressed: Bool
        let height: CGFloat
        @State private var hovering = false
        var body: some View {
            let shape = ControlShape()
            label
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Folio.ink)
                .padding(.horizontal, 11)
                .frame(minWidth: height, minHeight: height)
                .fixedSize()
                .background(shape.fill(Folio.ink.opacity(pressed ? 0.12 : hovering ? 0.08 : (Variant.glass ? 0.05 : 0.025))))
                .overlay(shape.stroke(Folio.rule, lineWidth: 1))
                .animation(.easeOut(duration: 0.12), value: hovering)
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}

/// A glyph-only button: slate at rest; on hover the glyph turns ink over a faint circle.
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 28
    func makeBody(configuration: Configuration) -> some View {
        IconBody(label: configuration.label, pressed: configuration.isPressed, size: size)
    }
    private struct IconBody<L: View>: View {
        let label: L
        let pressed: Bool
        let size: CGFloat
        @State private var hovering = false
        var body: some View {
            label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovering ? Folio.ink : Folio.slate)
                .frame(width: size, height: size)
                .background(Circle().fill(Folio.ink.opacity(pressed ? 0.14 : hovering ? 0.08 : 0)))
                .animation(.easeOut(duration: 0.12), value: hovering)
                .contentShape(Circle())
                .onHover { hovering = $0 }
        }
    }
}

/// "+ New Prompt": always visible, but secondary. Copy is the one filled button. It adds to the project
/// you are working in (marked in the sidebar, named in the tooltip); the chevron picks another one.
struct NewPromptButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let target = model.targetProjectID
        HStack(spacing: 2) {
            Button { model.newPrompt() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(Folio.rubric)
                    Text("New Prompt")
                }
            }
            .buttonStyle(GhostButtonStyle(height: 28))
            .help("New prompt in \(model.placeName(target)) (⌘N)")
            Menu {
                Text("New prompt in…")
                ProjectChoices(current: target) { model.newPrompt(in: $0) }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(IconButtonStyle(size: 22)).fixedSize()
            .help("New prompt in another project")
            .accessibilityLabel("New prompt in another project")
        }
    }
}

/// The primary action: blanks filled, includes expanded, file paths appended. It answers in
/// place: "Copied", or how many blanks are still empty. Its width never changes.
struct CopyButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button { model.copyCurrent() } label: { CopyLabel(state: model.copyState) }
            .buttonStyle(FilledButtonStyle(height: 32, fontSize: 12.5))
            .help(model.attachments.isEmpty ? "Copy with the blanks filled in (⌘↩)"
                                            : "Copy with the blanks filled in and the file paths appended (⌘↩)")
            .accessibilityLabel("Copy Prompt")
    }
}

private struct CopyLabel: View {
    let state: AppModel.CopyState
    var body: some View {
        let copied = state == .copied
        let missing: Int? = { if case .missing(let m) = state { return m.count }; return nil }()
        ZStack {
            HStack(spacing: 7) {
                Image(systemName: "doc.on.doc.fill").font(.system(size: 11))
                Text("Copy Prompt")
                Text("⌘↩").font(.system(size: 11, weight: .medium).monospacedDigit()).opacity(0.72)
            }
            .opacity(copied || missing != nil ? 0 : 1)
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                Text("Copied")
            }
            .opacity(copied ? 1 : 0)
            if let missing {
                Text(missing == 1 ? "1 blank empty" : "\(missing) blanks empty")
            }
        }
    }
}

/// Icon and text on one baseline, 5 pt apart.
struct NoteLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) { configuration.icon; configuration.title }
    }
}

// MARK: Inspector

/// Beside the page: the blanks and Copy first, everything else folded away until asked for.
struct InspectorView: View {
    @Environment(AppModel.self) private var model
    let prompt: Prompt
    @FocusState private var focused: String?
    @AppStorage("fold.includes") private var openIncludes = false
    @AppStorage("fold.files") private var openFiles = false
    @AppStorage("fold.agents") private var openAgents = false
    @AppStorage("fold.record") private var openRecord = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button { model.showMargin = false } label: { Image(systemName: "sidebar.right") }
                    .buttonStyle(IconButtonStyle(size: 26))
                    .help("Hide the inspector (⌥⌘0)")
                    .accessibilityLabel("Hide the inspector")
            }
            .padding(.horizontal, 10)
            .frame(height: Folio.bandHeight)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Caps("Blanks", color: Folio.ink, size: 11)
                        Spacer()
                        if !model.blanks.isEmpty { Caps("\(model.blanks.count)") }
                    }
                    .padding(.bottom, 12)
                    .help("⌘J jumps to the first empty blank. Tab moves between them.")

                    if model.blanks.isEmpty {
                        Text("No blanks. Copy takes the prompt as written.")
                            .font(.system(size: 12))
                            .foregroundStyle(Folio.slate)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if model.blanks.count > 5 {
                        ScrollView { fields.padding(.vertical, 2) }
                            .frame(maxHeight: 330)
                            .scrollIndicators(.automatic)
                    } else {
                        fields
                    }
                    HStack(spacing: 8) {
                        CopyButton()
                        RunButton()
                    }
                    .padding(.top, 16)
                    note
                    RunsList()
                    ContextPreview(prompt: prompt)

                    VStack(alignment: .leading, spacing: 0) {
                        Fold(title: "Includes", detail: model.includes.isEmpty ? "none" : "\(model.includes.count)", open: $openIncludes) {
                            IncludesSection(names: model.includes)
                        }
                        Fold(title: "Files & links", detail: model.attachments.isEmpty ? "none" : "\(model.attachments.count)", open: $openFiles) {
                            FilesSection(attachments: model.attachments)
                        }
                        Fold(title: "Agents", detail: prompt.exportCommand ? "/\(prompt.slug)" : "off", open: $openAgents,
                             toggle: Binding(get: { prompt.exportCommand }, set: { _ in model.toggleAgentCommand(prompt.id) })) {
                            PublishSection(prompt: prompt)
                        }
                        Fold(title: "History", detail: prompt.useCount > 0 ? "played \(prompt.useCount)×" : "never played", open: $openRecord) {
                            RecordSection(prompt: prompt)
                        }
                    }
                    .padding(.top, 24)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 18)
            }
            .scrollIndicators(.never)
        }
        .onChange(of: model.focusRequest.token) { focusIfAsked() }
        .onAppear { focusIfAsked() }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(model.blanks) { v in BlankField(variable: v, focused: $focused) }
        }
    }

    /// One quiet line under Copy, only when there is something to say.
    @ViewBuilder private var note: some View {
        switch model.copyState {
        case .missing(let names):
            Text("Fill “\(names[0])”\(names.count > 1 ? " and \(names.count - 1) more" : ""), or press ⌘↩ again to copy anyway.")
                .font(.system(size: 11.5)).foregroundStyle(Folio.slate)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .transition(.opacity)
        case .hint(let text):
            Text(text)
                .font(.system(size: 11.5)).foregroundStyle(Folio.slate)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .transition(.opacity)
        case .sent(let text):
            Label { Text(text) } icon: { Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold)) }
                .labelStyle(NoteLabelStyle())
                .font(.system(size: 11.5)).foregroundStyle(Folio.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .transition(.opacity)
        case .failed(let text):
            Text(text)
                .font(.system(size: 11.5)).foregroundStyle(Folio.rubric)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.top, 8)
                .transition(.opacity)
        default:
            EmptyView()
        }
    }

    private func focusIfAsked() {
        if case .blank(let name) = model.focusRequest.target, model.focusRequest.token > 0 {
            DispatchQueue.main.async { focused = name }
        }
    }
}

/// A folded section: one quiet line until opened. An optional switch sits on the line itself.
struct Fold<Content: View>: View {
    let title: String
    let detail: String
    @Binding var open: Bool
    var toggle: Binding<Bool>? = nil
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            HStack(spacing: 8) {
                Button { withAnimation(.easeOut(duration: 0.18)) { open.toggle() } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Folio.slate)
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .frame(width: 10)
                        Caps(title, color: hovering ? Folio.ink : Folio.ink.opacity(0.85), size: 11)
                        Spacer(minLength: 8)
                        if toggle == nil {
                            Text(detail)
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Folio.slate)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .frame(height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .accessibilityLabel("\(title), \(detail)")
                .accessibilityHint(open ? "Folds this section" : "Unfolds this section")
                if let toggle {
                    Toggle("", isOn: toggle)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                        .help(toggle.wrappedValue ? "Unpublish the slash command (⇧⌘T)" : "Publish as a slash command (⇧⌘T)")
                }
            }
            if open {
                content
                    .padding(.leading, 18)
                    .padding(.bottom, 14)
                    .transition(.opacity)
            }
        }
    }
}

struct BlankField: View {
    @Environment(AppModel.self) private var model
    let variable: Template.Variable
    var focused: FocusState<String?>.Binding

    var body: some View {
        let isFocused = focused.wrappedValue == variable.name
        let value = model.fillValues[variable.name] ?? ""
        let flagged: Bool = { if case .missing(let m) = model.copyState { return m.contains(variable.name) }; return false }()
        let shape = RoundedRectangle(cornerRadius: Folio.fieldRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(variable.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isFocused ? Folio.ink : Folio.slate)
                Spacer(minLength: 6)
                // Say plainly when the default will be used, so it can't be mistaken for a hint.
                if !variable.isChoice, value.isEmpty, !variable.defaultValue.isEmpty {
                    Text("default").font(.system(size: 10.5)).foregroundStyle(Folio.slate)
                }
            }
            if variable.isChoice {
                let current = model.fillValues[variable.name] ?? variable.defaultValue
                Menu {
                    ForEach(variable.options, id: \.self) { o in
                        Button { model.fillValues[variable.name] = o } label: {
                            if o == current { Label(o, systemImage: "checkmark") } else { Text(o) }
                        }
                    }
                } label: {
                    HStack {
                        Text(current).font(.system(size: 13)).foregroundStyle(Folio.ink)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Folio.slate)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(FieldFill(), in: shape)
                    .overlay(shape.strokeBorder(Folio.rule, lineWidth: 1))
                    .contentShape(shape)
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .accessibilityLabel(variable.name)
            } else {
                TextField(variable.defaultValue,
                          text: Binding(get: { model.fillValues[variable.name] ?? "" },
                                        set: { model.fillValues[variable.name] = $0 }),
                          axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(Folio.ink)
                    .lineLimit(1...6)
                    .focused(focused, equals: variable.name)
                    .onSubmit { model.focusNextBlank(after: variable.name) }
                    .onExitCommand { model.requestFocus(.list) }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(FieldFill(), in: shape)
                    .overlay(shape.strokeBorder(isFocused || flagged ? Folio.rubric : Folio.rule, lineWidth: flagged ? 1.5 : 1))
                    .animation(.easeOut(duration: 0.15), value: isFocused)
                    .accessibilityLabel(variable.name)
            }
        }
    }
}

/// Field backgrounds: raised paper in solid, a darker well in glass.
struct FieldFill: ShapeStyle {
    func resolve(in env: EnvironmentValues) -> Color.Resolved {
        if Variant.glass {
            return (env.colorScheme == .dark ? Color.black.opacity(0.22) : Color.white.opacity(0.55)).resolve(in: env)
        }
        return Folio.raised.resolve(in: env)
    }
}

// MARK: Menus

/// Everything you can do to a prompt besides copying it.
struct PromptActions: View {
    @Environment(AppModel.self) private var model
    let prompt: Prompt
    var body: some View {
        if prompt.trashed {
            Button("Restore") { model.trash(prompt.id) }
            Button("Delete Forever", role: .destructive) { model.deleteForever(prompt.id) }
        } else {
            Button(prompt.pinned ? "Unpin" : "Pin") { model.togglePin(prompt.id) }
            Button("Duplicate") { model.duplicate(prompt.id) }
            MoveMenu(promptID: prompt.id, current: prompt.projectID)
            Divider()
            Button("Copy Template Source") { model.copyRaw(prompt.id) }
            Button(prompt.exportCommand ? "Unpublish Slash Command" : "Publish as Slash Command") { model.toggleAgentCommand(prompt.id) }
            Button("Earlier Versions…") {
                model.flushSave(); try? model.store.snapshot(prompt.id); model.historyTarget = prompt
            }
            Divider()
            Button("Move to Trash", role: .destructive) { model.trash(prompt.id) }
        }
    }
}

/// Spaces as sections, their projects as items, and the way to make new ones.
struct MoveMenu: View {
    @Environment(AppModel.self) private var model
    let promptID: ID
    let current: ID
    var body: some View {
        Menu("Move to") { ProjectChoices(current: current) { model.move(promptID, to: $0) } }
    }
}

struct ProjectChoices: View {
    @Environment(AppModel.self) private var model
    let current: ID
    let pick: (ID) -> Void
    var body: some View {
        ForEach(model.spaces) { s in
            Section(s.name) {
                ForEach(model.projects.filter { $0.spaceID == s.id }) { p in
                    Button { pick(p.id) } label: {
                        if p.id == current { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                    }
                }
            }
        }
        Divider()
        Button("New Project…") {
            model.namingRequest = .init(kind: .newProject(spaceID: model.project(current)?.spaceID ?? model.spaces.first?.id ?? 1))
        }
        Button("New Space…") { model.namingRequest = .init(kind: .newSpace) }
    }
}

struct ActionsButton: View {
    let prompt: Prompt
    var body: some View {
        Menu { PromptActions(prompt: prompt) } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(IconButtonStyle())
        .fixedSize()
        .help("Pin, duplicate, move, publish, history, trash")
        .accessibilityLabel("More actions")
    }
}

/// Shown when nothing is open.
struct StartHere: View {
    var title = "Select a prompt, or write a new one."
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            IterumMark(size: 30)
            Text(title)
                .font(.text(20))
                .foregroundStyle(Folio.ink)
            VStack(alignment: .leading, spacing: 8) {
                ForEach([("⌘N", "New prompt"), ("⌥⌘P", "Quick Panel from any app"), ("⇧⌘H", "Harvest from agent history")], id: \.0) { k, t in
                    HStack(spacing: 10) {
                        KeyCap(key: k).frame(width: 44, alignment: .leading)
                        Text(t).font(.system(size: 12.5)).foregroundStyle(Folio.slate)
                    }
                }
            }
            NewPromptButton().padding(.top, 4)
        }
    }
}
