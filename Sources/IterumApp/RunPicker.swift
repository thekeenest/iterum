import SwiftUI
import AppKit
import IterumCore

// Run: the prompt goes straight into a live agent's thread, typed as if by the user.
// Copy stays the one filled button; Run is its quiet neighbour. Its picker lists every agent
// running on this Mac (herdr, tmux, Terminal, iTerm2, other terminals), with the thread title,
// harness, model and folder that tell two Claude sessions apart, and a row to start a new thread.

struct RunButton: View {
    @Environment(AppModel.self) private var model
    var height: CGFloat = 32

    var body: some View {
        @Bindable var model = model
        Button {
            if !model.showRunPicker { model.refreshAgents() }
            model.showRunPicker.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "play.fill").font(.system(size: 9)).foregroundStyle(Folio.rubric)
                Text("Run")
            }
        }
        .buttonStyle(GhostButtonStyle(height: height))
        .help(model.lastAgent.map { "Run in a live agent (⌘R). ⌥⌘↩ runs it again in \($0.harness) · \($0.title ?? $0.folder)." }
              ?? "Run in a live agent’s thread, or start a new one (⌘R)")
        .accessibilityLabel("Run in an agent")
        .popover(isPresented: $model.showRunPicker, arrowEdge: .bottom) {
            RunPicker(onRun: { model.run(to: $0, now: $1) },
                      onNew: { model.runNew($0, in: $1) },
                      onClose: { model.showRunPicker = false })
                .environment(model)
        }
        .task { if model.agents.isEmpty && model.launchers.isEmpty { model.refreshAgents() } }
    }
}

struct RunPicker: View {
    @Environment(AppModel.self) private var model
    /// The chosen agents, and whether to send now even if one is mid-turn (⌥↩).
    var onRun: ([LiveAgent], Bool) -> Void
    var onNew: (Launcher, String) -> Void
    var onClose: () -> Void
    var width: CGFloat = 380
    @State private var query = ""
    @State private var selection = 0
    /// Agents picked with ⇥ or ⌘-click: one prompt goes to all of them.
    @State private var picked: [String] = []
    @FocusState private var searchFocused: Bool

    private var rows: [LiveAgent] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return model.agentsForPicker }
        return model.agentsForPicker.filter {
            [$0.harness, $0.family, $0.model ?? "", $0.title ?? "", $0.folder, $0.place].joined(separator: " ").lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            search
            Hairline()
            agentList
            if !rows.isEmpty { footer }
            Hairline()
            NewThreadSection(onNew: onNew)
        }
        .frame(width: width)
        .presentationBackground(Folio.raised)
        .onAppear { searchFocused = true; selection = 0; picked = model.demoPicked }
        .onChange(of: model.agents) { if !model.demoPicked.isEmpty { picked = model.demoPicked } }
        .onChange(of: query) { selection = 0 }
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Folio.slate)
            TextField("Run in…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searchFocused)
                .onKeyPress(keys: [.return]) { press in runSelected(now: press.modifiers.contains(.option)); return .handled }
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onKeyPress(.tab) { togglePick(); return .handled }
                .onExitCommand { onClose() }
            if model.agentsLoading {
                ProgressView().controlSize(.mini)
            } else {
                Button { model.refreshAgents() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(IconButtonStyle(size: 22))
                    .help("Look again")
                    .accessibilityLabel("Refresh agents")
            }
        }
        .padding(.leading, 14).padding(.trailing, 8)
        .frame(height: 42)
    }

    @ViewBuilder private var agentList: some View {
        let list = rows
        if list.isEmpty {
            Text(emptyText)
                .font(.system(size: 12)).foregroundStyle(Folio.slate)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16).padding(.vertical, 18)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, a in
                            AgentRow(agent: a, selected: i == selection, last: a.id == model.lastAgentID,
                                     picked: picked.contains(a.id), picking: !picked.isEmpty)
                                .id(a.id)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if NSEvent.modifierFlags.contains(.command) || !picked.isEmpty { selection = i; togglePick() }
                                    else { onRun([a], NSEvent.modifierFlags.contains(.option)) }
                                }
                                .onHover { if $0 { selection = i } }
                        }
                    }
                    .padding(6)
                }
                // A scroll view in a popover has no ideal height: give it one (rows are ~46 pt).
                .frame(height: min(CGFloat(list.count) * 46 + 12, 348))
                .onChange(of: selection) { if selection < list.count { proxy.scrollTo(list[selection].id) } }
            }
        }
    }

    private var emptyText: String {
        if model.agentsLoading && model.agents.isEmpty { return "Looking for agents…" }
        if !query.isEmpty { return "No agent matches “\(query)”." }
        return "No agents running. Start one below, or start Claude Code, Codex, Pi or any agent in herdr, tmux, Terminal or iTerm2. It shows up here."
    }

    private func move(_ d: Int) {
        let n = rows.count
        guard n > 0 else { return }
        selection = max(0, min(n - 1, selection + d))
    }

    /// One quiet line: how many are picked, or how to pick more.
    private var footer: some View {
        HStack(spacing: 10) {
            if picked.isEmpty {
                Text("⇥ or ⌘-click to pick several · a busy agent gets it when its turn ends")
                    .font(.system(size: 10.5)).foregroundStyle(Folio.ash).lineLimit(1)
            } else {
                Text("\(picked.count) picked").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Folio.ink)
                Button("Clear") { picked = [] }.buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(Folio.slate)
                Spacer()
                Button { runSelected(now: false) } label: { Text("Run in \(picked.count) ↩") }
                    .buttonStyle(FilledButtonStyle(height: 26))
            }
            if picked.isEmpty { Spacer(minLength: 0) }
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
    }

    private func togglePick() {
        let list = rows
        guard selection < list.count else { return }
        let id = list[selection].id
        if let i = picked.firstIndex(of: id) { picked.remove(at: i) } else { picked.append(id) }
    }

    private func runSelected(now: Bool) {
        if !picked.isEmpty {
            let chosen = picked.compactMap { id in model.agents.first { $0.id == id } }
            onRun(chosen, now)
            return
        }
        let list = rows
        guard selection < list.count else { return }
        onRun([list[selection]], now)
    }
}

private struct AgentRow: View {
    let agent: LiveAgent
    let selected: Bool
    let last: Bool
    var picked = false
    var picking = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if picking {
                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12)).foregroundStyle(picked ? Folio.rubric : Folio.ash)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            } else {
                StatusDot(status: agent.status).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(agent.title ?? agent.folder)
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Folio.ink).lineLimit(1)
                    if last {
                        Text("last").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Folio.rubric)
                    }
                }
                Text(detail)
                    .font(.system(size: 11)).foregroundStyle(Folio.slate).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let s = statusText {
                Text(s).font(.system(size: 11)).foregroundStyle(agent.status == .blocked ? Folio.rubric : Folio.ash)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: Folio.rowRadius, style: .continuous).fill(Folio.ink.opacity(selected ? 0.08 : 0)))
        .help("\(agent.cwd)\n\(agent.place)")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(agent.title ?? agent.folder), \(detail)\(statusText.map { ", " + $0 } ?? "")")
        .accessibilityAddTraits(.isButton)
    }

    private var detail: String {
        var parts = [agent.harness]
        if let m = agent.model { parts.append(m) }
        if agent.title != nil { parts.append(agent.folder) }
        // herdr is the usual home; name the place only when it is somewhere else.
        if agent.host != .herdr { parts.append(agent.place) }
        return parts.joined(separator: " · ")
    }

    private var statusText: String? {
        if !agent.canSubmit { return "paste" }
        switch agent.status {
        case .working: return "working · queues"
        case .blocked: return agent.waitingFor.map { "needs you: \($0)" } ?? "needs you"
        case .done: return "done"
        default: return nil
        }
    }
}

/// Idle: an open ring. Working: filled wine. Waiting on the user: a wine ring.
private struct StatusDot: View {
    let status: LiveAgent.Status
    var body: some View {
        ZStack {
            switch status {
            case .working: Circle().fill(Folio.rubric)
            case .blocked: Circle().strokeBorder(Folio.rubric, lineWidth: 1.5)
            case .unknown: Circle().fill(Folio.ash.opacity(0.6)).frame(width: 5, height: 5)
            default: Circle().strokeBorder(Folio.slate, lineWidth: 1.2)
            }
        }
        .frame(width: 7, height: 7)
    }
}

/// Start a fresh thread with this prompt as the first message: any harness, any folder.
private struct NewThreadSection: View {
    @Environment(AppModel.self) private var model
    var onNew: (Launcher, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text("New thread in").font(.system(size: 11.5)).foregroundStyle(Folio.slate)
                Menu {
                    ForEach(folders, id: \.self) { f in
                        Button((f as NSString).abbreviatingWithTildeInPath) { model.runFolder = f }
                    }
                    Divider()
                    Button("Choose Folder…") { chooseFolder() }
                } label: {
                    Text(folderName).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Folio.ink)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(model.runFolder)
                Spacer()
            }
            if model.launchers.isEmpty {
                Text(model.agentsLoading ? "Finding your harnesses…" : "No agent CLI found on your PATH.")
                    .font(.system(size: 11.5)).foregroundStyle(Folio.ash)
            } else {
                FlowRow(spacing: 6) {
                    ForEach(orderedLaunchers) { l in
                        Button { onNew(l, model.runFolder) } label: { Text(l.name) }
                            .buttonStyle(GhostButtonStyle(height: 24))
                            .help(launcherHelp(l))
                    }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    private var folderName: String {
        model.runFolder == NSHomeDirectory() ? "~" : (model.runFolder as NSString).lastPathComponent
    }

    /// Folders agents are working in now, most used first, then the current choice.
    private var folders: [String] {
        var counts: [String: Int] = [:]
        for a in model.agents { counts[a.cwd, default: 0] += 1 }
        var out = counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
        if !out.contains(model.runFolder) { out.insert(model.runFolder, at: 0) }
        return Array(out.prefix(12))
    }

    /// Harnesses in use right now first, then the rest alphabetically.
    private var orderedLaunchers: [Launcher] {
        let inUse = Dictionary(model.agents.map { ($0.harness, 1) }, uniquingKeysWith: +)
        return model.launchers.sorted { (inUse[$0.name] ?? 0, $1.name) > (inUse[$1.name] ?? 0, $0.name) }
    }

    private func launcherHelp(_ l: Launcher) -> String {
        var s = "Start \(l.name) in \(folderName) with this prompt"
        if l.name != l.family { s += " (\(l.family)" + (l.configDir.map { ", \(($0 as NSString).abbreviatingWithTildeInPath)" } ?? "") + ")" }
        return s
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: model.runFolder)
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { model.runFolder = url.path }
    }
}

/// Left-to-right wrapping row for small buttons.
struct FlowRow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += line + spacing; line = 0 }
            x += s.width + spacing; line = max(line, s.height)
        }
        return CGSize(width: width, height: y + line)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += line + spacing; line = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; line = max(line, s.height)
        }
    }
}
