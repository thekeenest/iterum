import SwiftUI
import AppKit
import IterumCore

@main
struct IterumApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared
    @LookSetting private var look

    var body: some Scene {
        WindowGroup("Iterum", id: "main") {
            ContentView()
                .environment(model)
                .preferredColorScheme(look.scheme)
                .frame(minWidth: 1060, minHeight: 600)
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .defaultSize(width: 1440, height: 880)
        .commands { IterumCommands(model: model) }

        Settings {
            SettingsView()
                .environment(model)
                .preferredColorScheme(look.scheme)
        }

        MenuBarExtra {
            MenuBarContent().environment(model)
        } label: {
            Image(nsImage: IterumMark.menuBarImage)
        }
        .menuBarExtraStyle(.menu)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        QuickPanelController.shared.registerHotKey()
        NSApp.activate(ignoringOtherApps: true)
        MainActor.assumeIsolated { Snapshot.runIfRequested() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppModel.shared.flushSave() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { true }
}

struct IterumCommands: Commands {
    let model: AppModel
    @LookSetting private var look

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Prompt") { model.newPrompt() }.keyboardShortcut("n")
            Button("New Project…") {
                let sid = model.project(model.targetProjectID)?.spaceID ?? model.spaces.first?.id ?? 1
                model.namingRequest = .init(kind: .newProject(spaceID: sid))
            }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("New Space…") { model.namingRequest = .init(kind: .newSpace) }.keyboardShortcut("n", modifiers: [.command, .option])
            Divider()
            Button("Harvest from Agent History…") { model.showHarvest = true }.keyboardShortcut("h", modifiers: [.command, .shift])
            Button("Import Markdown Files…") { importFiles() }.keyboardShortcut("i", modifiers: [.command, .shift])
            Button("Export Library as Markdown…") { exportLibrary() }.keyboardShortcut("e", modifiers: [.command, .shift])
        }
        CommandMenu("Prompt") {
            Button("Copy Prompt") {
                if model.current != nil { model.copyCurrent() } else if let id = model.selectedID { model.use(id) }
            }.keyboardShortcut(.return, modifiers: .command)
            Button("Fill Blanks") { model.focusFirstBlank() }.keyboardShortcut("j")
            Button("Run in Agent…") {
                guard model.current != nil else { return }
                if !model.showMargin { model.showMargin = true }
                model.refreshAgents()
                model.showRunPicker = true
            }.keyboardShortcut("r")
            Button(model.lastAgent.map { "Run Again in \($0.harness) · \($0.title ?? $0.folder)" } ?? "Run Again") { model.runAgain() }
                .keyboardShortcut(.return, modifiers: [.command, .option])
                .disabled(model.current == nil)
            Button("Search") {
                if !model.showSidebar { model.showSidebar = true }
                model.focusSearchToken += 1
            }.keyboardShortcut("k")
            Divider()
            Button("Copy Template Source") { if let id = model.selectedID { model.copyRaw(id) } }.keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Pin / Unpin") { if let id = model.selectedID { model.togglePin(id) } }.keyboardShortcut("p", modifiers: [.command, .shift])
            Button("Duplicate") { if let id = model.selectedID { model.duplicate(id) } }.keyboardShortcut("d")
            Button("Toggle Agent Command") { if let id = model.selectedID { model.toggleAgentCommand(id) } }.keyboardShortcut("t", modifiers: [.command, .shift])
            Button("Show or Hide Inspector") { model.showMargin.toggle() }.keyboardShortcut("0", modifiers: [.command, .option])
            Divider()
            Button("Sync Agent Commands Now") { model.syncAgents(silent: false) }
            Divider()
            Button("Move to Trash") { if let id = model.selectedID { model.trash(id) } }
        }
        CommandMenu("Format") {
            // Sent to the editor: wraps the selected lines in a fence, or starts an empty code block.
            Button("Code Block") { NSApp.sendAction(#selector(PromptTextView.insertCodeBlock(_:)), to: nil, from: nil) }
                .keyboardShortcut("c", modifiers: [.command, .option])
        }
        CommandGroup(replacing: .textEditing) {
            Menu("Find") {
                Button("Find in Prompt…") { model.finder.open(fallback: model.query) }.keyboardShortcut("f")
                Button("Find and Replace…") { model.finder.open(replace: true, fallback: model.query) }
                    .keyboardShortcut("f", modifiers: [.command, .option])
                Button("Find Next") { model.finder.next() }.keyboardShortcut("g")
                Button("Find Previous") { model.finder.previous() }.keyboardShortcut("g", modifiers: [.command, .shift])
                Button("Use Selection for Find") { model.finder.useSelection() }.keyboardShortcut("e")
            }
            .disabled(model.current == nil)
            Menu("Transformations") {
                Button("Make Upper Case") { NSApp.sendAction(#selector(NSResponder.uppercaseWord(_:)), to: nil, from: nil) }
                Button("Make Lower Case") { NSApp.sendAction(#selector(NSResponder.lowercaseWord(_:)), to: nil, from: nil) }
                Button("Capitalize") { NSApp.sendAction(#selector(NSResponder.capitalizeWord(_:)), to: nil, from: nil) }
            }
        }
        CommandGroup(replacing: .printItem) {}
        CommandGroup(after: .toolbar) {
            Picker("Finish", selection: Binding(get: { Variant.finish }, set: { Variant.set(finish: $0) })) {
                ForEach(Finish.allCases) { Text($0.rawValue).tag($0) }
            }
            Picker("Appearance", selection: $look) {
                ForEach(Look.allCases) { Text($0.name).tag($0) }
            }
            Button("Show or Hide Sidebar") { model.showSidebar.toggle() }.keyboardShortcut("s", modifiers: [.command, .control])
            Button("Next Appearance") {
                let all = Look.allCases
                look = all[(all.firstIndex(of: look)! + 1) % all.count]
            }.keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Quick Panel") { QuickPanelController.shared.toggle() }
        }
    }

    @MainActor private func importFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.plainText, .init(filenameExtension: "md")!]
        guard panel.runModal() == .OK else { return }
        let sid = model.project(model.targetProjectID)?.spaceID ?? model.spaces.first?.id ?? 1
        let n = (try? MarkdownIO.importFiles(panel.urls, store: model.store, spaceID: sid)) ?? 0
        model.reloadStructure(); model.reloadList()
        model.show("Imported \(n) prompts")
    }

    @MainActor private func exportLibrary() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let n = (try? MarkdownIO.export(store: model.store, to: url.appendingPathComponent("Iterum Library"))) ?? 0
        model.show("Exported \(n) prompts as Markdown")
        NSWorkspace.shared.activateFileViewerSelecting([url.appendingPathComponent("Iterum Library")])
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @LookSetting private var look
    /// The drawn finish. Changing it rebuilds the window under a short crossfade.
    @State private var signature = Variant.signature
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var model = model
        MainView()
        .overlay(alignment: .bottom) {
            if let t = model.toast {
                ToastView(toast: t)
                    .padding(.bottom, 22)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .sheet(item: $model.fillTarget) { FillSheet(prompt: $0) }
        .sheet(item: $model.historyTarget) { HistorySheet(prompt: $0) }
        .sheet(item: $model.namingRequest) { NamingSheet(request: $0) }
        .sheet(isPresented: $model.showHarvest) { HarvestView() }
        .alert(item: $model.confirmDelete) { d in
            switch d {
            case .space(let sp):
                let ids = Set(model.projects.filter { $0.spaceID == sp.id }.map(\.id))
                let n = model.promptCount(in: ids)
                let to = model.fallbackProject(excluding: ids, preferSpace: nil)?.name ?? "another project"
                return Alert(title: Text("Delete the space “\(sp.name)”?"),
                             message: Text("Its \(ids.count) project\(ids.count == 1 ? "" : "s") will be removed. \(n == 0 ? "It has no prompts." : "Its \(n) prompt\(n == 1 ? "" : "s") move to \(to); nothing is deleted.")"),
                             primaryButton: .destructive(Text("Delete Space")) { model.deleteSpace(sp) },
                             secondaryButton: .cancel())
            case .project(let pr):
                let n = model.promptCount(in: [pr.id])
                let to = model.fallbackProject(excluding: [pr.id], preferSpace: pr.spaceID)?.name ?? "another project"
                return Alert(title: Text("Delete the project “\(pr.name)”?"),
                             message: Text(n == 0 ? "It has no prompts." : "Its \(n) prompt\(n == 1 ? "" : "s") move to \(to); nothing is deleted."),
                             primaryButton: .destructive(Text("Delete Project")) { model.deleteProject(pr) },
                             secondaryButton: .cancel())
            }
        }
        .id(signature)
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.25), value: signature)
        .tint(Folio.rubric)
        .onChange(of: model.openSettingsToken) { openSettings() }
        .onReceive(NotificationCenter.default.publisher(for: .variantDidChange)) { _ in signature = Variant.signature }
        // Reduce Transparency draws Glass as Solid, live, without changing the stored choice.
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)) { _ in
            signature = Variant.signature
        }
    }
}

/// A printed slip: paper, hairline border, small text. No color unless something went wrong.
struct ToastView: View {
    let toast: AppModel.Toast
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.triangle" : "checkmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(toast.isError ? Folio.rubric : Folio.slate)
            Text(toast.text)
                .font(.system(size: 12.5))
                .foregroundStyle(Folio.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Folio.raised, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(Folio.rule, lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
    }
}

/// The repeat sign from written music: a heavy bar, a thin bar, two dots. "Play it again."
/// Same proportions as the app icon (scripts/make-icon.swift).
struct IterumMark: View {
    var size: CGFloat = 32
    var ink: Color = Folio.ink
    var dot: Color = Folio.rubric
    var body: some View {
        let h = size * 0.84
        let thick = h * 0.24, thin = h * 0.08, gap = h * 0.12, dotGap = h * 0.15, d = h * 0.2
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: h * 0.025, style: .continuous).fill(ink).frame(width: thick, height: h)
            Spacer().frame(width: gap)
            RoundedRectangle(cornerRadius: h * 0.02, style: .continuous).fill(ink).frame(width: thin, height: h)
            Spacer().frame(width: dotGap)
            VStack(spacing: h * 0.17) {
                Circle().fill(dot).frame(width: d, height: d)
                Circle().fill(dot).frame(width: d, height: d)
            }
        }
        .offset(x: h * 0.02)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// A monochrome template of the mark for the menu bar.
    @MainActor static let menuBarImage: NSImage = {
        let r = ImageRenderer(content: IterumMark(size: 18, ink: .black, dot: .black))
        r.scale = 2
        let img = r.nsImage ?? NSImage(systemSymbolName: "text.cursor", accessibilityDescription: nil)!
        img.isTemplate = true
        img.accessibilityDescription = "Iterum"
        return img
    }()
}

struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button("Quick Panel") { QuickPanelController.shared.show() }
        Divider()
        let pinned = (try? model.store.summaries(scope: .pinned, sort: .used, limit: 15)) ?? []
        if !pinned.isEmpty {
            Section("Pinned") {
                ForEach(pinned) { p in
                    Button(p.title + (p.isTemplate ? " …" : "")) {
                        if p.isTemplate { QuickPanelController.shared.show() }
                        else if let full = try? model.store.prompt(p.id) { model.copy(full, values: [:]) }
                    }
                }
            }
            Divider()
        }
        Button("Open Iterum") {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        }
        Button("Harvest…") { NSApp.activate(ignoringOtherApps: true); model.showHarvest = true }
        Divider()
        Button("Quit Iterum") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
