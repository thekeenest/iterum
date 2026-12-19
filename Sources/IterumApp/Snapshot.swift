import AppKit
import SwiftUI

/// Developer aid: `ITERUM_SNAPSHOT=/out/dir Iterum.app/Contents/MacOS/Iterum`
/// renders the main window in every Look plus the Quick Panel to PNGs, then quits.
/// Used to produce README screenshots reproducibly, without Screen Recording permission.
@MainActor
enum Snapshot {
    static var outDir: URL? {
        ProcessInfo.processInfo.environment["ITERUM_SNAPSHOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// ITERUM_DEMO=panel|fill|harvest|new|settings|noinspector|nosidebar|folds|rename|copy|run opens that surface on launch (for recording demos).
    static func demoIfRequested() {
        if let title = ProcessInfo.processInfo.environment["ITERUM_SELECT"],
           let p = try? AppModel.shared.store.prompt(named: title) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                AppModel.shared.selectedID = p.id
            }
        }
        guard let demo = ProcessInfo.processInfo.environment["ITERUM_DEMO"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            let model = AppModel.shared
            switch demo {
            case "panel":
                NSApp.windows.filter { !($0 is QuickPanel) }.forEach { $0.orderOut(nil) }
                QuickPanelController.shared.show()
            case "fill": if let id = model.selectedID { model.use(id) }
            case "harvest": model.showHarvest = true
            case "new": model.newPrompt()
            case "settings": model.openSettingsToken += 1
            case "noinspector": model.showMargin = false
            case "nosidebar": model.showSidebar = false
            case "folds":
                for k in ["fold.files", "fold.agents", "fold.record"] { UserDefaults.standard.set(true, forKey: k) }
            case "copy": model.copyCurrent()
            case "run": model.refreshAgents(); model.showRunPicker = true
            case let d where d.hasPrefix("runto:"):
                // End-to-end check of Run against test agents: ITERUM_DEMO=runto:%0,%1
                let wanted = d.dropFirst(6).split(separator: ",").map(String.init)
                model.refreshAgents()
                @MainActor func attempt(_ n: Int) {
                    let found = wanted.compactMap { w in model.agents.first { $0.address == w } }
                    if found.count == wanted.count { model.run(to: found) }
                    else if n < 40 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { attempt(n + 1) } } }
                }
                attempt(0)
            case let d where d.hasPrefix("pick:"):
                // The picker with these agents already picked: ITERUM_DEMO=pick:%0,%1
                let wanted = d.dropFirst(5).split(separator: ",").map(String.init)
                model.refreshAgents()
                model.demoPicked = wanted.map { "tmux:\($0)" }
                model.showRunPicker = true
            case let d where d.hasPrefix("typetest"):
                // Typing check: ITERUM_DEMO=typetest:<fraction>:<keys> types into the selected prompt
                // with real key events and logs, per key, whether the caret stays on screen and drawn.
                let parts = d.split(separator: ":").dropFirst().compactMap { Double($0) }
                TypeTest.run(at: parts.first ?? 0.45, keys: Int(parts.dropFirst().first ?? 40))
            case let d where d.hasPrefix("caretlab:"):
                // Bisect the caret: ITERUM_DEMO=caretlab:plain|prompt|highlight
                CaretLab.run(String(d.dropFirst(9)))
            case let d where d.hasPrefix("hlcheck"):
                // Incremental restyling must equal a fresh full pass: ITERUM_DEMO=hlcheck:<rounds>
                HighlightCheck.run(rounds: Int(d.split(separator: ":").dropFirst().first ?? "300") ?? 300)
            case "interactcheck": InteractCheck.run()
            case "editlab": EditLab.run()
            case "libcheck": LibCheck.run()
            case "attachcheck": AttachCheck.run()
            case "rename":
                if let pr = model.projects.first { model.renaming = .project(pr.id) }
            default: break
            }
        }
    }

    static func runIfRequested() {
        demoIfRequested()
        guard let out = outDir else { return }
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let original = UserDefaults.standard.string(forKey: "theme")
        var steps: [(String, () -> Void)] = []
        for look in Look.allCases {
            steps.append(("main-\(look.rawValue.lowercased())", { UserDefaults.standard.set(look.rawValue, forKey: "theme") }))
        }
        steps.append(("quick-panel", {
            UserDefaults.standard.set(Look.dark.rawValue, forKey: "theme")
            QuickPanelController.shared.show()
        }))

        func run(_ i: Int) {
            guard i < steps.count else {
                if let original { UserDefaults.standard.set(original, forKey: "theme") }
                NSApp.terminate(nil)
                return
            }
            steps[i].1()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                let name = steps[i].0
                let window: NSWindow? = name == "quick-panel"
                    ? NSApp.windows.first { $0 is QuickPanel }
                    : NSApp.windows.first { $0.isVisible && !($0 is QuickPanel) && $0.canBecomeMain }
                if let window { capture(window, to: out.appendingPathComponent("\(name).png")) }
                run(i + 1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { run(0) }
    }

    static func capture(_ window: NSWindow, to url: URL) {
        guard let view = window.contentView?.superview ?? window.contentView else { return }
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
