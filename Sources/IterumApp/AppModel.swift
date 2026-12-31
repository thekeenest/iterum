import SwiftUI
import AppKit
import Observation
import IterumCore

@MainActor
@Observable
final class AppModel {
    static let shared: AppModel = { Prefs.adoptEarlierSettings(); return AppModel() }()

    let store: Store
    var spaces: [Space] = []
    var projects: [Project] = []
    var counts: [String: Int] = [:]

    var scope: PromptScope = .all { didSet { if oldValue != scope { reloadList() } } }
    var sort: PromptSort = .edited { didSet { reloadList() } }
    var query: String = "" { didSet { scheduleSearch() } }
    var items: [PromptSummary] = []

    var selectedID: ID? { didSet { if oldValue != selectedID { loadSelected(previous: oldValue) } } }
    var current: Prompt?
    var attachments: [Attachment] = []
    var liveStats = LiveStats()
    /// Find in the open prompt (⌘F).
    let finder = PromptFinder()
    /// The margin apparatus for the open prompt, refreshed on load and on each (debounced) save.
    var blanks: [Template.Variable] = []
    var includes: [String] = []

    // Sheets & transient UI
    var fillTarget: Prompt?
    var historyTarget: Prompt?
    var namingRequest: NamingRequest?
    var showHarvest = false
    var toast: Toast?
    var focusTitle = false
    /// The margin apparatus beside the page (blanks, includes, files, publishing).
    var showMargin = UserDefaults.standard.object(forKey: "showMargin") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showMargin, forKey: "showMargin") }
    }
    /// Values typed into the margin's blanks for the current prompt.
    var fillValues: [String: String] = [:] {
        didSet { if let id = current?.id { Prefs.rememberValues(fillValues, for: id) } }
    }

    // MARK: Layout state

    var showSidebar = UserDefaults.standard.object(forKey: "showSidebar") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showSidebar, forKey: "showSidebar") }
    }
    /// Bumped by ⌘K to focus the search field.
    var focusSearchToken = 0

    /// Keyboard flow: search → outline → blanks → Copy. Views watch the token and move focus.
    enum FocusTarget: Equatable { case list, blank(String), page }
    var focusRequest: (target: FocusTarget, token: Int) = (.list, 0)
    func requestFocus(_ t: FocusTarget) { focusRequest = (t, focusRequest.token + 1) }

    /// What the Copy button says right now. It answers in place, where you are looking.
    enum CopyState: Equatable { case ready, copied, missing([String]), hint(String), sent(String), failed(String) }
    var copyState: CopyState = .ready
    @ObservationIgnored private var copyStateWork: DispatchWorkItem?
    @ObservationIgnored private var missingWarnedAt: Date?

    /// Blanks with no value, no default and no choices: copying now would leave a hole.
    var emptyBlanks: [String] {
        blanks.filter { !$0.isChoice && $0.defaultValue.isEmpty
            && (fillValues[$0.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map(\.name)
    }

    func flash(_ state: CopyState, for seconds: Double) {
        copyStateWork?.cancel()
        withAnimation(.easeOut(duration: 0.15)) { copyState = state }
        let w = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.2)) { self?.copyState = .ready }
        }
        copyStateWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    /// Prompts in the order the outline shows them; ↑↓ walk this list.
    var visiblePromptIDs: [ID] {
        if scope == .trash { return items.map(\.id) }
        var out: [ID] = []
        for sp in spaces where !foldedSpaces.contains(sp.id) {
            for pr in projects where pr.spaceID == sp.id && (openProjects.contains(pr.id) || filtering) {
                out += items.filter { $0.projectID == pr.id }.map(\.id)
            }
        }
        return out
    }

    /// ⌘J: to the first empty blank (or the first blank), showing the inspector if needed.
    func focusFirstBlank() {
        guard current != nil, let first = emptyBlanks.first ?? blanks.first(where: { !$0.isChoice })?.name else { return }
        if !showMargin { showMargin = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.requestFocus(.blank(first)) }
    }

    /// Return in a blank: on to the next text blank, empty ones first.
    func focusNextBlank(after name: String) {
        let names = blanks.filter { !$0.isChoice }.map(\.name)
        guard let i = names.firstIndex(of: name) else { return }
        if let next = emptyBlanks.first(where: { $0 != name }) { requestFocus(.blank(next)) }
        else if i + 1 < names.count { requestFocus(.blank(names[i + 1])) }
    }

    /// Return in the outline: go to the first empty blank, or copy when there is nothing to fill.
    func fillOrCopy() {
        guard current != nil else { return }
        if emptyBlanks.first ?? blanks.first(where: { !$0.isChoice })?.name != nil {
            focusFirstBlank()
        } else {
            copyCurrent()
        }
    }
    /// Bumped to open the Settings window (demo recording).
    var openSettingsToken = 0

    enum Renaming: Equatable { case space(ID), project(ID) }
    /// The sidebar row being renamed in place.
    var renaming: Renaming?

    enum Deletion: Identifiable {
        case space(Space), project(Project)
        var id: String { switch self { case .space(let s): "s\(s.id)"; case .project(let p): "p\(p.id)" } }
    }
    var confirmDelete: Deletion?

    /// Spaces folded shut in the sidebar.
    var foldedSpaces: Set<ID> = Set((UserDefaults.standard.array(forKey: "foldedSpaces") as? [NSNumber])?.map(\.int64Value) ?? []) {
        didSet { UserDefaults.standard.set(foldedSpaces.map { NSNumber(value: $0) }, forKey: "foldedSpaces") }
    }
    /// Outline layout: projects unfolded to show their prompts.
    var openProjects: Set<ID> = Set((UserDefaults.standard.array(forKey: "openProjects") as? [NSNumber])?.map(\.int64Value) ?? []) {
        didSet { UserDefaults.standard.set(openProjects.map { NSNumber(value: $0) }, forKey: "openProjects") }
    }

    func toggleFold(space id: ID) {
        withAnimation(.easeOut(duration: 0.18)) {
            if foldedSpaces.contains(id) { foldedSpaces.remove(id) } else { foldedSpaces.insert(id) }
        }
    }

    func toggleOpen(project id: ID) {
        withAnimation(.easeOut(duration: 0.18)) {
            if openProjects.contains(id) { openProjects.remove(id) } else { openProjects.insert(id) }
        }
    }

    /// A search or a filter narrows the library (the outline then shows only matching prompts).
    var filtering: Bool { !query.isEmpty || (scope != .all && scope != .trash) }

    /// Copy the open prompt with the values typed into its blanks.
    /// Empty blanks stop the first ⌘↩ and get focus; a second ⌘↩ within 3 s copies anyway.
    func copyCurrent() {
        guard let p = current, blanksReady() else { return }
        flushSave()
        copy((try? store.prompt(p.id)) ?? p, values: fillValues, quiet: true)
        if let fresh = try? store.prompt(p.id) { current?.useCount = fresh.useCount; current?.lastUsedAt = fresh.lastUsedAt }
        reloadList()
        // Once, after a few copies from the window: the faster way in.
        let n = Prefs.d.integer(forKey: "windowCopies") + 1
        Prefs.d.set(n, forKey: "windowCopies")
        if n == 3, !Prefs.d.bool(forKey: "quickPanelTaught") {
            Prefs.d.set(true, forKey: "quickPanelTaught")
            flash(.copied, for: 1.2)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.25) { [weak self] in
                self?.flash(.hint("Next time, ⌥⌘P copies from any app without opening Iterum."), for: 6)
            }
        } else {
            flash(.copied, for: 1.4)
        }
    }

    /// Empty blanks stop the first attempt (Copy or Run) and get focus; a second one within 3 s goes ahead.
    private func blanksReady() -> Bool {
        let missing = emptyBlanks
        if !missing.isEmpty, (missingWarnedAt.map { -$0.timeIntervalSinceNow > 3 } ?? true) {
            missingWarnedAt = Date()
            requestFocus(.blank(missing[0]))
            flash(.missing(missing), for: 3)
            return false
        }
        missingWarnedAt = nil
        return true
    }

    // MARK: Run — hand the prompt to a live agent, in its own thread

    /// Agents running now (herdr, tmux, terminals) and the commands that start new ones.
    var agents: [LiveAgent] = []
    var launchers: [Launcher] = []
    var agentsLoading = false
    var showRunPicker = false
    @ObservationIgnored private var agentSnapshot: Agents.Snapshot?
    /// The agent the last Run went to; ⌥⌘↩ runs there again.
    var lastAgentID: String? = Prefs.d.string(forKey: "run.lastAgent") {
        didSet { Prefs.d.set(lastAgentID, forKey: "run.lastAgent") }
    }
    var lastAgent: LiveAgent? { agents.first { $0.id == lastAgentID } }
    /// Folder for new threads: the last agent's, else the last one chosen.
    var runFolder: String = Prefs.d.string(forKey: "run.folder") ?? NSHomeDirectory() {
        didSet { Prefs.d.set(runFolder, forKey: "run.folder") }
    }

    func refreshAgents() {
        guard !agentsLoading else { return }
        agentsLoading = true
        Task.detached(priority: .userInitiated) {
            let snap = Agents.discover()
            await MainActor.run {
                self.agentSnapshot = snap
                self.agents = snap.agents
                self.launchers = snap.launchers
                self.agentsLoading = false
                // First time: new threads open where the most recently active agent works.
                if Prefs.d.string(forKey: "run.folder") == nil,
                   let busiest = snap.agents.max(by: { $0.activity < $1.activity }) { self.runFolder = busiest.cwd }
            }
        }
    }

    /// Agents in the order the picker shows them: the last target, then its folder, then ready ones.
    var agentsForPicker: [LiveAgent] {
        let lastCwd = lastAgent?.cwd
        func rank(_ a: LiveAgent) -> Int {
            if a.id == lastAgentID { return 0 }
            if a.cwd == lastCwd { return 1 }
            switch a.status { case .idle, .done: return 2; case .unknown: return 3; case .working: return 4; case .blocked: return 5 }
        }
        return agents.sorted { (rank($0), -$0.activity, $0.place) < (rank($1), -$1.activity, $1.place) }
    }

    /// Runs started from this window or the Quick Panel, newest first: queued, working, done, needs you.
    var runs: [RunRecord] = []
    /// Demo recording only: agents shown as already picked when the picker opens.
    var demoPicked: [String] = []

    /// ⌘R opens the picker; this sends the open prompt to the chosen agents.
    func run(to agent: LiveAgent) { run(to: [agent]) }

    func run(to targets: [LiveAgent], now: Bool = false) {
        guard let p = current, blanksReady(), !targets.isEmpty else { return }
        flushSave()
        let fresh = (try? store.prompt(p.id)) ?? p
        showRunPicker = false
        dispatch(fresh, values: fillValues, to: targets, now: now)
    }

    /// ⌥⌘↩: run again in the last agent, or open the picker when there is none.
    func runAgain() {
        if let a = lastAgent { run(to: a) } else { showRunPicker = true; refreshAgents() }
    }

    /// A new thread: `launcher` in `folder`, with this prompt as its first message.
    func runNew(_ launcher: Launcher, in folder: String) {
        guard let p = current, blanksReady() else { return }
        flushSave()
        let fresh = (try? store.prompt(p.id)) ?? p
        showRunPicker = false
        startThread(fresh, values: fillValues, launcher: launcher, in: folder)
    }

    func startThread(_ p: Prompt, values: [String: String], launcher: Launcher, in folder: String) {
        let text = store.payload(p, values: values, includeAttachments: Prefs.includeAttachmentPaths, clipboard: Paster.clipboardString, folder: folder)
        runFolder = folder
        let snap = agentSnapshot
        flash(.hint("Starting \(launcher.name)…"), for: 10)
        Task.detached(priority: .userInitiated) {
            do {
                let place = try Agents.launch(launcher, cwd: folder, text: text, snapshot: snap)
                await MainActor.run {
                    self.markPlayed(p, values: values)
                    self.flash(.sent("Started \(launcher.name) in \((folder as NSString).lastPathComponent), in \(place)."), for: 3.5)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self.refreshAgents() }
                }
            } catch {
                await MainActor.run { self.flash(.failed(error.localizedDescription), for: 6) }
            }
        }
    }

    /// The prompt as `agent` receives it: blanks filled, includes expanded, {{@branch}}… read in its folder.
    func payload(_ p: Prompt, values: [String: String], for agent: LiveAgent?) -> String {
        store.payload(p, values: values, includeAttachments: Prefs.includeAttachmentPaths, clipboard: Paster.clipboardString,
                      folder: agent?.cwd ?? lastAgent?.cwd ?? runFolder)
    }

    func markPlayed(_ p: Prompt, values: [String: String]) {
        try? store.markUsed(p.id)
        Prefs.rememberValues(values, for: p.id)
        if let fresh = try? store.prompt(p.id) { current?.useCount = fresh.useCount; current?.lastUsedAt = fresh.lastUsedAt }
        reloadList()
    }

    @ObservationIgnored private var pendingBody: (ID, String)?
    @ObservationIgnored private var saveWork: DispatchWorkItem?
    @ObservationIgnored private var searchWork: DispatchWorkItem?
    @ObservationIgnored private var dirtySinceSnapshot = false
    @ObservationIgnored private let io = DispatchQueue(label: "iterum.io", qos: .userInitiated)

    struct LiveStats: Equatable {
        var characters = 0, words = 0, tokens = 0, variables = 0
        var saved = true
    }

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var isError = false
    }

    struct NamingRequest: Identifiable {
        enum Kind { case newSpace, newProject(spaceID: ID), editSpace(Space), editProject(Project) }
        let id = UUID()
        var kind: Kind
    }

    init() {
        do {
            store = try Store()
            try Seed.installIfEmpty(store)
        } catch {
            fatalError("Iterum could not open its library: \(error)")
        }
        reloadStructure()
        reloadList()
        selectedID = items.first?.id
    }

    // MARK: Loading

    func reloadStructure() {
        spaces = (try? store.spaces()) ?? []
        projects = (try? store.projects()) ?? []
        counts = (try? store.counts()) ?? [:]
    }

    func reloadList() {
        items = (try? store.summaries(scope: scope, sort: sort, query: query)) ?? []
        counts = (try? store.counts()) ?? counts
    }

    private func scheduleSearch() {
        searchWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.reloadList() }
        searchWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: w)
    }

    private func loadSelected(previous: ID?) {
        flushSave()
        if let previous, dirtySinceSnapshot { try? store.snapshot(previous) }
        dirtySinceSnapshot = false
        guard let id = selectedID, let p = try? store.prompt(id) else {
            current = nil; attachments = []; return
        }
        current = p
        activate(project: p.projectID)
        copyStateWork?.cancel(); copyState = .ready; missingWarnedAt = nil
        attachments = (try? store.attachments(id)) ?? []
        fillValues = Prefs.lastValues(for: id)
        refreshApparatus()
        updateStats(p.body)
    }

    func project(_ id: ID) -> Project? { projects.first { $0.id == id } }
    func space(_ id: ID) -> Space? { spaces.first { $0.id == id } }

    // MARK: Editing

    /// Called on every keystroke by the editor. Never triggers a SwiftUI re-render of the editor.
    func bodyDidChange(_ id: ID, _ text: String) {
        pendingBody = (id, text)
        dirtySinceSnapshot = true
        if liveStats.saved { liveStats.saved = false }
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flushSave() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
    }

    func flushSave() {
        saveWork?.cancel()
        guard let (id, text) = pendingBody else { return }
        pendingBody = nil
        let store = self.store
        let autoTitle = current?.id == id && (current?.title == "Untitled prompt")
        io.async {
            try? store.saveBody(id, body: text)
        }
        if current?.id == id {
            current?.body = text
            if autoTitle, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                current?.title = Harvest.title(for: text)
                if let c = current { try? store.updatePrompt(c) }
            }
        }
        if let i = items.firstIndex(where: { $0.id == id }) {
            items[i].snippet = Store.collapse(String(text.prefix(280)))
            items[i].isTemplate = Template.hasPlaceholders(text)
            items[i].length = text.utf16.count
            items[i].updatedAt = Date()
            if let t = current?.title, current?.id == id { items[i].title = t }
        }
        if current?.id == id { refreshApparatus() }
        updateStats(text)
        liveStats.saved = true
    }

    func refreshApparatus() {
        guard let p = current else { blanks = []; includes = []; return }
        blanks = store.variables(p)
        if p.body.contains("{{>") || p.body.contains("{{ >") {
            var seen = Set<String>()
            includes = Template.tokenize(p.body).compactMap { t in
                if case .include(let n) = t, seen.insert(n).inserted { return n }
                return nil
            }
        } else {
            includes = []
        }
    }

    func open(named title: String) {
        guard let p = try? store.prompt(named: title) else { show("No prompt named “\(title)”", error: true); return }
        flushSave()
        if scope != .all, !items.contains(where: { $0.id == p.id }) { scope = .all }
        query = ""
        reloadList()
        selectedID = p.id
    }

    func updateStats(_ text: String) {
        var words = 0
        var inWord = false
        for u in text.unicodeScalars {
            let ws = CharacterSet.whitespacesAndNewlines.contains(u)
            if !ws && !inWord { words += 1 }
            inWord = !ws
        }
        liveStats = LiveStats(characters: text.count, words: words, tokens: Template.estimateTokens(text),
                              variables: blanks.count, saved: pendingBody == nil)
    }

    func update(_ mutate: (inout Prompt) -> Void) {
        guard var p = current else { return }
        mutate(&p)
        p.title = p.title.trimmingCharacters(in: .newlines)
        current = p
        try? store.updatePrompt(p)
        if let fresh = try? store.prompt(p.id) { current?.slug = fresh.slug }
        if let i = items.firstIndex(where: { $0.id == p.id }) {
            items[i].title = p.title.isEmpty ? "Untitled prompt" : p.title
            items[i].color = p.color
            items[i].pinned = p.pinned
        }
    }

    // MARK: Commands

    /// The project you are working in: the last one you opened in the sidebar, picked a prompt from, added
    /// or moved a prompt to. New Prompt (⌘N) always lands here, and the sidebar marks it.
    var activeProjectID: ID? = (UserDefaults.standard.object(forKey: "activeProject") as? NSNumber)?.int64Value {
        didSet { if oldValue != activeProjectID { UserDefaults.standard.set(activeProjectID.map { NSNumber(value: $0) }, forKey: "activeProject") } }
    }
    func activate(project id: ID) { if activeProjectID != id { activeProjectID = id } }

    var scopeTitle: String {
        switch scope {
        case .all: return "All Prompts"
        case .pinned: return "Pinned"
        case .templates: return "Templates"
        case .recent: return "Recently Used"
        case .trash: return "Trash"
        case .project(let id): return project(id)?.name ?? "Project"
        case .space(let id): return space(id)?.name ?? "Space"
        }
    }

    /// Where a new prompt goes. Reading it never changes anything.
    var targetProjectID: ID {
        if case .project(let id) = scope, project(id) != nil { return id }
        if let a = activeProjectID, project(a) != nil { return a }
        if case .space(let sid) = scope, let p = projects.first(where: { $0.spaceID == sid }) { return p.id }
        if let c = current, project(c.projectID) != nil { return c.projectID }
        return (try? store.ensureInbox().id) ?? projects.first?.id ?? 1
    }

    /// "Research › Career": a project with its space, as menus and notes name it.
    func placeName(_ projectID: ID) -> String {
        guard let p = project(projectID) else { return "Inbox" }
        return space(p.spaceID).map { "\($0.name) › \(p.name)" } ?? p.name
    }

    /// A new, untitled prompt in `projectID` (or the project you are working in), opened with its title ready to type.
    func newPrompt(in projectID: ID? = nil, body: String = "", title: String = "Untitled prompt") {
        flushSave()
        let target = projectID.flatMap { project($0) != nil ? $0 : nil } ?? targetProjectID
        guard let p = try? store.createPrompt(projectID: target, title: title, body: body) else { return }
        if scope != .all { scope = .all }
        query = ""
        activeProjectID = p.projectID
        if let sid = project(p.projectID)?.spaceID { foldedSpaces.remove(sid) }
        openProjects.insert(p.projectID)
        reloadStructure()
        reloadList()
        selectedID = p.id
        focusTitle = true
        show("New prompt in \(placeName(p.projectID))")
    }

    func duplicate(_ id: ID) {
        flushSave()
        if let p = try? store.duplicate(id) { reloadList(); selectedID = p.id }
    }

    func togglePin(_ id: ID) {
        guard let p = try? store.prompt(id) else { return }
        try? store.setFlag(id, pinned: !p.pinned)
        if current?.id == id { current?.pinned = !p.pinned }
        reloadList()
    }

    func toggleAgentCommand(_ id: ID) {
        guard let p = try? store.prompt(id) else { return }
        try? store.setFlag(id, exportCommand: !p.exportCommand)
        if current?.id == id { current?.exportCommand = !p.exportCommand }
        syncAgents(silent: false)
    }

    func trash(_ id: ID) {
        flushSave()
        let restoring = scope == .trash
        try? store.setFlag(id, trashed: !restoring)
        if selectedID == id { selectedID = nil }
        reloadList()
        if selectedID == nil { selectedID = items.first?.id }
        show(restoring ? "Restored" : "Moved to Trash")
    }

    func deleteForever(_ id: ID) {
        try? store.deletePrompt(id)
        if selectedID == id { selectedID = nil }
        reloadList()
    }

    func emptyTrash() { try? store.emptyTrash(); reloadList(); selectedID = nil }

    func move(_ id: ID, to projectID: ID) { move([id], to: projectID) }

    /// Moves prompts (from a menu or a drag) and shows them where they landed.
    func move(_ ids: [ID], to projectID: ID) {
        guard project(projectID) != nil else { return }
        let moving = ids.filter { (try? store.prompt($0))?.projectID != projectID }
        guard !moving.isEmpty else { return }
        for id in moving { try? store.move(id, toProject: projectID) }
        if let c = current, moving.contains(c.id) { current?.projectID = projectID; activeProjectID = projectID }
        if let sid = project(projectID)?.spaceID { foldedSpaces.remove(sid) }
        openProjects.insert(projectID)
        reloadList(); reloadStructure()
        let what = moving.count == 1 ? ((try? store.prompt(moving[0]))?.title ?? "Prompt") : "\(moving.count) prompts"
        show("Moved \(what.isEmpty ? "Untitled prompt" : what) to \(placeName(projectID))")
    }

    /// Moves a project into another space (a drag onto the space, or Move to Space).
    func move(project id: ID, toSpace spaceID: ID) {
        guard var p = project(id), p.spaceID != spaceID, space(spaceID) != nil else { return }
        p.spaceID = spaceID
        save(p)
        foldedSpaces.remove(spaceID)
        show("Moved \(p.name) to \(space(spaceID)?.name ?? "space")")
    }

    func setColor(_ id: ID, _ hex: String) {
        if current?.id == id { update { $0.color = hex } }
        else if var p = try? store.prompt(id) { p.color = hex; try? store.updatePrompt(p); reloadList() }
    }

    /// "Use" = the primary action. The open prompt copies with the margin's values;
    /// another template opens the fill sheet; plain prompts copy immediately.
    func use(_ id: ID) {
        flushSave()
        guard let p = try? store.prompt(id) else { return }
        if id == current?.id { copyCurrent(); return }
        if !store.variables(p).isEmpty { fillTarget = p; return }
        copy(p, values: [:])
    }

    func copy(_ p: Prompt, values: [String: String], quiet: Bool = false) {
        let text = payload(p, values: values, for: nil)
        Paster.copy(text, images: Prefs.includeAttachmentPaths ? [] : imageURLs(p.id))
        try? store.markUsed(p.id)
        Prefs.rememberValues(values, for: p.id)
        if !quiet { show("Copied “\(p.title)”, \(Template.estimateTokens(text).formatted()) tokens") }
    }

    func copyRaw(_ id: ID) {
        flushSave()
        guard let p = try? store.prompt(id) else { return }
        Paster.copy(p.body)
        show("Copied the source of “\(p.title)”")
    }

    func imageURLs(_ id: ID) -> [URL] {
        ((try? store.attachments(id)) ?? []).filter { $0.kind == .image }.map { URL(fileURLWithPath: $0.value) }
    }

    // MARK: Attachments

    /// Copies files into the library for the open prompt and returns the references to put in its text.
    @discardableResult
    func attach(files: [URL]) -> [String] {
        guard let id = current?.id else { return [] }
        let added = files.compactMap { try? store.addFile(id, from: $0) }
        attachments = (try? store.attachments(id)) ?? []
        return added.map(InlineAttachments.token(for:))
    }

    @discardableResult
    func attach(imageData: Data, ext: String) -> String? {
        guard let id = current?.id, let a = try? store.addImageData(id, data: imageData, ext: ext) else { return nil }
        attachments = (try? store.attachments(id)) ?? []
        return InlineAttachments.token(for: a)
    }

    /// Add Files… beside the page: the files go into the text at the caret.
    func attachAndInsert(files: [URL]) {
        guard let id = current?.id else { return }
        let tokens = attach(files: files)
        NotificationCenter.default.post(name: .iterumInsertAttachments, object: id, userInfo: ["tokens": tokens])
    }

    /// The file behind a reference in the open prompt (or, for an included prompt's, anywhere in the library).
    func attachmentPath(_ name: String) -> String? {
        attachments.first { $0.kind != .link && $0.name == name }?.value ?? store.attachmentPath(named: name)
    }

    /// Quick Look for a file or image clicked in the text.
    var previewURL: URL?

    func attach(link: String) {
        guard let id = current?.id, !link.isEmpty else { return }
        var url = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.contains("://") { url = "https://" + url }
        _ = try? store.addLink(id, url: url)
        attachments = (try? store.attachments(id)) ?? []
    }

    func remove(_ a: Attachment) {
        try? store.deleteAttachment(a)
        attachments.removeAll { $0.id == a.id }
    }

    // MARK: Structure

    func createSpace(name: String, color: String, icon: String) {
        guard let s = try? store.createSpace(name: name, color: color, icon: icon) else { return }
        let p = try? store.createProject(spaceID: s.id, name: "General", color: Palette.random(near: Palette.hue(color)))
        reloadStructure()
        foldedSpaces.remove(s.id)
        if let p {
            openProjects.insert(p.id)
            activeProjectID = p.id
            renaming = .project(p.id)
        }
    }

    func createProject(spaceID: ID, name: String, color: String) {
        guard let p = try? store.createProject(spaceID: spaceID, name: name, color: color) else { return }
        reloadStructure()
        foldedSpaces.remove(spaceID)
        openProjects.insert(p.id)
        activeProjectID = p.id
    }

    func save(_ s: Space) { try? store.updateSpace(s); reloadStructure() }
    func save(_ p: Project) { try? store.updateProject(p); reloadStructure() }

    /// Where a deleted project's prompts go: another project in the same space if there is one.
    func fallbackProject(excluding ids: Set<ID>, preferSpace: ID?) -> Project? {
        let others = projects.filter { !ids.contains($0.id) }
        return others.first { $0.spaceID == preferSpace } ?? others.first
    }

    func promptCount(in projectIDs: Set<ID>) -> Int {
        ((try? store.allPrompts(includeTrashed: true)) ?? []).filter { projectIDs.contains($0.projectID) }.count
    }

    /// Deleting never deletes prompts: they move to another project first.
    private func rehome(_ ids: Set<ID>, preferSpace: ID?) -> Project? {
        guard let target = fallbackProject(excluding: ids, preferSpace: preferSpace) else { return nil }
        for p in (try? store.allPrompts(includeTrashed: true)) ?? [] where ids.contains(p.projectID) {
            try? store.move(p.id, toProject: target.id)
        }
        return target
    }

    func deleteSpace(_ s: Space) {
        guard spaces.count > 1 else { show("Keep at least one space", error: true); return }
        let ids = Set(projects.filter { $0.spaceID == s.id }.map(\.id))
        guard let target = rehome(ids, preferSpace: nil) else { show("Make another project first", error: true); return }
        try? store.deleteSpace(s.id); scope = .all; reloadStructure(); reloadList()
        if let id = current?.id { current = try? store.prompt(id) }
        show("Deleted “\(s.name)”. Its prompts moved to \(target.name).")
    }

    func deleteProject(_ p: Project) {
        guard projects.count > 1 else { show("Keep at least one project", error: true); return }
        guard let target = rehome([p.id], preferSpace: p.spaceID) else { return }
        try? store.deleteProject(p.id); scope = .all; reloadStructure(); reloadList()
        if let id = current?.id { current = try? store.prompt(id) }
        show("Deleted “\(p.name)”. Its prompts moved to \(target.name).")
    }

    // MARK: Versions

    func restore(_ v: PromptVersion) {
        guard var p = try? store.prompt(v.promptID) else { return }
        try? store.snapshot(p.id)
        p.body = v.body
        try? store.updatePrompt(p)
        historyTarget = nil
        let id = p.id
        selectedID = nil
        selectedID = id
        show("Restored the version from \(v.createdAt.formatted(date: .abbreviated, time: .shortened))")
    }

    // MARK: Agents

    func syncAgents(silent: Bool) {
        do {
            let r = try AgentSync.sync(store: store, targets: Prefs.syncTargets)
            if !silent { show("Agent commands: \(r.summary)") }
        } catch {
            show("Sync failed: \(error.localizedDescription)", error: true)
        }
    }

    func importHarvest(_ candidates: [Harvest.Candidate], projectID: ID) {
        for c in candidates { _ = try? store.createPrompt(projectID: projectID, title: c.suggestedTitle, body: c.text) }
        reloadStructure(); reloadList()
        show("Saved \(candidates.count) harvested prompt\(candidates.count == 1 ? "" : "s")")
    }

    // MARK: Toasts

    func show(_ text: String, error: Bool = false) {
        let t = Toast(text: text, isError: error)
        withAnimation(.easeOut(duration: 0.18)) { toast = t }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            if self?.toast?.id == t.id { withAnimation(.easeOut(duration: 0.3)) { self?.toast = nil } }
        }
    }
}

/// UserDefaults-backed preferences shared by views and non-view code.
enum Prefs {
    static var d: UserDefaults { .standard }

    /// Settings from before the rename (another defaults domain) come along once.
    static func adoptEarlierSettings() {
        guard !d.bool(forKey: "adoptedEarlierSettings") else { return }
        d.set(true, forKey: "adoptedEarlierSettings")
        guard let old = UserDefaults(suiteName: "dev.thekeenest.rep" + "rise")?.persistentDomain(forName: "dev.thekeenest.rep" + "rise") else { return }
        for (k, v) in old where d.object(forKey: k) == nil { d.set(v, forKey: k) }
    }
    static var includeAttachmentPaths: Bool { d.object(forKey: "includeAttachmentPaths") as? Bool ?? true }
    static var autoPaste: Bool { d.object(forKey: "autoPaste") as? Bool ?? true }
    static var syncTargets: [AgentSync.Target] {
        AgentSync.Target.allCases.filter { d.object(forKey: "sync.\($0.rawValue)") as? Bool ?? true }
    }

    static func rememberValues(_ v: [String: String], for id: ID) {
        guard !v.isEmpty else { return }
        d.set(v, forKey: "vars.\(id)")
    }

    static func lastValues(for id: ID) -> [String: String] {
        d.dictionary(forKey: "vars.\(id)") as? [String: String] ?? [:]
    }
}
