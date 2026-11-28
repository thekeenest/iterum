import SwiftUI
import AppKit
import UserNotifications
import IterumCore

// A run follows the prompt after it leaves: queued until the agent finishes its turn, then sent,
// then working, then done (with the first line of the answer) or waiting on you. Reading comes
// from each harness's own records (see Replies.swift); nothing is stored once the app quits.

struct RunRecord: Identifiable, Equatable {
    enum State: Equatable {
        case queued, sending, sent, working, done, needsYou(String), unconfirmed, failed(String), cancelled
        var isLive: Bool { switch self { case .queued, .sending, .sent, .working: true; default: false } }
    }
    let id = UUID()
    var agent: LiveAgent
    var promptTitle: String
    var state: State
    var summary: String?
    var started = Date()
    var finished: Date?

    var label: String { "\(agent.harness) · \(agent.title ?? agent.folder)" }
}

extension AppModel {
    /// Send `p` to every target. Each gets its own copy, with {{@branch}}, {{@diff}}… read in its folder.
    /// A busy target gets it when its turn ends, unless `now` (⌥↩) says to send at once.
    func dispatch(_ p: Prompt, values: [String: String], to targets: [LiveAgent], now: Bool = false) {
        guard let first = targets.first else { return }
        lastAgentID = first.id
        runFolder = first.cwd
        if targets.count == 1, !first.canSubmit {
            // A terminal Iterum can't type into: copy, and bring that window forward.
            Paster.copy(payload(p, values: values, for: first))
            markPlayed(p, values: values)
            if let app = first.app, let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == app }) {
                running.activate()
            }
            flash(.hint("Copied. Paste it into \(first.place) with ⌘V, then ↩."), for: 5)
            return
        }
        Notifier.shared.prepare()
        var played = false
        for agent in targets where agent.canSubmit {
            let text = payload(p, values: values, for: agent)
            let record = RunRecord(agent: agent, promptTitle: p.title, state: .sending)
            runs.insert(record, at: 0)
            if runs.count > 30 { runs.removeLast(runs.count - 30) }
            track(record.id, agent: agent, text: text, waitFirst: !now)
            if !played { markPlayed(p, values: values); played = true }
        }
        let n = targets.filter(\.canSubmit).count
        if n > 1 { flash(.sent("Sending to \(n) agents."), for: 3) }
        else if let r = runs.first { flash(.hint("Sending to \(r.label)…"), for: 4) }
    }

    func cancelRun(_ id: UUID) { update(id) { if $0.state == .queued { $0.state = .cancelled; $0.summary = nil; $0.finished = Date() } } }
    func clearFinishedRuns() { runs.removeAll { !$0.state.isLive } }

    /// Bring the agent's pane forward in its terminal.
    func jump(to agent: LiveAgent) {
        Task.detached(priority: .userInitiated) {
            let app = Agents.focus(agent)
            await MainActor.run {
                if let app { NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app), configuration: .init()) }
            }
        }
    }

    fileprivate func update(_ id: UUID, _ change: (inout RunRecord) -> Void) {
        guard let i = runs.firstIndex(where: { $0.id == id }) else { return }
        change(&runs[i])
    }

    fileprivate func state(of id: UUID) -> RunRecord.State? { runs.first { $0.id == id }?.state }

    private func track(_ id: UUID, agent: LiveAgent, text: String, waitFirst: Bool) {
        Task { [weak self] in
            guard let self else { return }
            // 1. Mid-turn? Queue it, and wait for two ready readings in a row, so a pause between
            //    tool calls doesn't count. (Mid-turn input means steer in one harness, queue in another.)
            if waitFirst, Readiness.ready(await Self.read(agent), fallback: .unknown) == false {
                self.update(id) { $0.state = .queued; $0.summary = "Sends when this turn ends" }
                if self.runs.filter(\.state.isLive).count == 1 { self.flash(.hint("Queued. It goes to \(agent.harness) when this turn ends."), for: 4) }
                var streak = 0
                while self.state(of: id) == .queued {
                    let r = await Self.read(agent)
                    let ready = Readiness.ready(r, fallback: agent.status)
                    if ready == nil { break }
                    streak = ready == true ? streak + 1 : 0
                    if streak >= 2 { break }
                    if r.state == .waiting { self.update(id) { $0.summary = "Waiting for you to answer \(agent.harness) first" } }
                    else if r.state == .working { self.update(id) { $0.summary = "Sends when this turn ends" } }
                    try? await Task.sleep(for: .seconds(1.2))
                }
                guard self.state(of: id) == .queued else { return }
                self.update(id) { $0.state = .sending; $0.summary = nil }
            }
            // 2. Send. The reply id before sending tells a new answer from the old one.
            let baseline = await Self.read(agent).replyID
            do {
                try await Task.detached(priority: .userInitiated) { try Agents.send(text, to: agent) }.value
            } catch {
                self.update(id) { $0.state = .failed(error.localizedDescription); $0.finished = Date() }
                if runs.count == 1 || runs.first?.id == id { flash(.failed(error.localizedDescription), for: 6) }
                if (error as? AgentError) == .gone { self.refreshAgents() }
                return
            }
            self.update(id) { $0.state = .sent }
            if self.runs.first?.id == id, self.runs.filter(\.state.isLive).count == 1 { self.flash(.sent("Sent to \(agent.harness) · \(agent.title ?? agent.folder)."), for: 3) }
            // 3. Follow the turn: working → done (with the answer's first line) or waiting on you.
            let started = Date()
            var sawWork = false
            while let s = self.state(of: id), s.isLive, -started.timeIntervalSinceNow < 3600 {
                try? await Task.sleep(for: .seconds(sawWork ? 2 : 1.2))
                let r = await Self.read(agent)
                switch r.state {
                case .working:
                    sawWork = true
                    if self.state(of: id) != .working { self.update(id) { $0.state = .working } }
                case .waiting:
                    let why = r.waitingFor ?? "an answer"
                    self.update(id) { $0.state = .needsYou(why); $0.finished = Date() }
                    Notifier.shared.post(title: "\(agent.harness) needs you", body: "\(agent.title ?? agent.folder): \(why)", runID: id)
                case .idle where r.replyID != nil && r.replyID != baseline:
                    self.update(id) { $0.state = .done; $0.summary = r.summary; $0.finished = Date() }
                    Notifier.shared.post(title: "\(agent.harness) is done", body: r.summary ?? (agent.title ?? agent.folder), runID: id)
                case .idle, .unknown:
                    // No sign the message started a turn: say so once, keep the record honest.
                    if !sawWork, -started.timeIntervalSinceNow > 20 {
                        let known = r.state == .idle || agent.status != .unknown
                        self.update(id) { $0.state = known ? .unconfirmed : .sent; $0.finished = Date() }
                    } else if sawWork, r.state == .idle, -started.timeIntervalSinceNow > 4 {
                        // The turn ended without an answer this harness lets us read.
                        self.update(id) { $0.state = .done; $0.finished = Date() }
                        Notifier.shared.post(title: "\(agent.harness) is done", body: agent.title ?? agent.folder, runID: id)
                    }
                }
            }
        }
    }

    private static func read(_ agent: LiveAgent) async -> AgentReading {
        await Task.detached(priority: .utility) { Replies.observe(agent) }.value
    }

    func run(withID id: UUID) -> RunRecord? { runs.first { $0.id == id } }
}

// MARK: - Notifications

/// "Done" and "needs you", only while Iterum is in the background. Clicking one jumps to the agent.
final class Notifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = Notifier()
    private var asked = false

    func prepare() {
        guard !asked, Prefs.d.object(forKey: "run.notify") as? Bool ?? true else { return }
        asked = true
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    @MainActor func post(title: String, body: String, runID: UUID) {
        guard Prefs.d.object(forKey: "run.notify") as? Bool ?? true, !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = ["run": runID.uuidString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: runID.uuidString, content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let s = response.notification.request.content.userInfo["run"] as? String, let id = UUID(uuidString: s) else { return }
        await MainActor.run {
            if let r = AppModel.shared.run(withID: id) { AppModel.shared.jump(to: r.agent) }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [] }
}

// MARK: - The runs list (inspector)

struct RunsList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let shown = Array(model.runs.prefix(5))
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Caps("Runs", color: Folio.ink, size: 11)
                    Spacer()
                    if model.runs.contains(where: { !$0.state.isLive }) {
                        Button("Clear") { withAnimation(.easeOut(duration: 0.15)) { model.clearFinishedRuns() } }
                            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Folio.slate)
                    }
                }
                .padding(.bottom, 6)
                ForEach(shown) { r in RunRow(run: r) }
            }
            .padding(.top, 20)
        }
    }
}

private struct RunRow: View {
    @Environment(AppModel.self) private var model
    let run: RunRecord
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            RunGlyph(state: run.state, settled: run.finished != nil).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(run.agent.title ?? run.agent.folder).font(.system(size: 12, weight: .medium)).foregroundStyle(Folio.ink).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(stateWord).font(.system(size: 11)).foregroundStyle(stateColor).lineLimit(1)
                }
                Text(detail).font(.system(size: 11)).foregroundStyle(Folio.slate).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Folio.rowRadius, style: .continuous).fill(Folio.ink.opacity(hovering ? 0.05 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.jump(to: run.agent) }
        .contextMenu {
            Button("Show in Terminal") { model.jump(to: run.agent) }
            if run.state == .queued { Button("Cancel") { model.cancelRun(run.id) } }
        }
        .help("\(run.promptTitle) → \(run.label)\nClick to show it in its terminal.")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var detail: String {
        if let s = run.summary { return s }
        var parts = [run.agent.harness]
        if let m = run.agent.model { parts.append(m) }
        parts.append(run.promptTitle)
        return parts.joined(separator: " · ")
    }

    private var stateWord: String {
        switch run.state {
        case .queued: "queued"
        case .sending: "sending"
        case .sent: "sent"
        case .working: "working"
        case .done: "done"
        case .needsYou: "needs you"
        case .unconfirmed: "not confirmed"
        case .failed: "failed"
        case .cancelled: "cancelled"
        }
    }

    private var stateColor: Color {
        switch run.state {
        case .needsYou, .failed: Folio.rubric
        case .done: Folio.ink
        default: Folio.slate
        }
    }
}

/// Queued: a dotted ring. Working: filled wine. Done: a check. Needs you: a wine ring.
struct RunGlyph: View {
    let state: RunRecord.State
    var settled = false
    var body: some View {
        ZStack {
            switch state {
            case .queued: Circle().strokeBorder(Folio.slate, style: StrokeStyle(lineWidth: 1.2, dash: [1.5, 1.5]))
            case .sent where settled: Circle().fill(Folio.slate).frame(width: 5, height: 5)
            case .sending, .sent, .working: Circle().fill(Folio.rubric)
            case .done: Image(systemName: "checkmark").font(.system(size: 7.5, weight: .bold)).foregroundStyle(Folio.ink)
            case .needsYou, .failed: Circle().strokeBorder(Folio.rubric, lineWidth: 1.5)
            case .unconfirmed, .cancelled: Circle().strokeBorder(Folio.ash, lineWidth: 1.2)
            }
        }
        .frame(width: 8, height: 8)
    }
}

// MARK: - Context preview (inspector)

/// What {{@branch}}, {{@diff}}… will read, and from which folder. Refreshes when the target changes.
struct ContextPreview: View {
    @Environment(AppModel.self) private var model
    let prompt: Prompt
    @State private var values: [(String, String)] = []

    var body: some View {
        let names = model.store.workspaceBuiltins(prompt)
        let folder = model.lastAgent?.cwd ?? model.runFolder
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Caps("Context", color: Folio.ink, size: 11)
                    Spacer()
                    Text((folder as NSString).lastPathComponent).font(.system(size: 11)).foregroundStyle(Folio.slate).lineLimit(1)
                }
                ForEach(values, id: \.0) { name, value in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("@" + name).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Folio.slate)
                            .frame(width: 58, alignment: .leading)
                        Text(value).font(.system(size: 11.5)).foregroundStyle(Folio.ink).lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("Read from the folder of the agent you run it in.").font(.system(size: 10.5)).foregroundStyle(Folio.ash)
            }
            .padding(.top, 18)
            .help("Read at send time in the folder of the agent that receives the prompt. Large diffs are summarized; files that may hold secrets are never shown.")
            .task(id: names.joined() + folder) {
                let v = await Task.detached(priority: .utility) {
                    names.map { n -> (String, String) in
                        let full = Workspace.value(n, in: folder)
                        let first = full.split(separator: "\n").prefix(n == "diff" ? 1 : 3).joined(separator: "\n")
                        return (n, n == "diff" ? Self.diffLine(full) ?? first : first)
                    }
                }.value
                values = v
            }
        }
    }

    /// git's last stat line: "3 files changed, 40 insertions(+), 2 deletions(-)".
    nonisolated static func diffLine(_ s: String) -> String? {
        s.split(separator: "\n").first { $0.contains("changed") }.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
