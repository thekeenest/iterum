import SwiftUI
import AppKit
import RepriseCore

/// The one structure: the outline on the left, the page in the middle with the most room,
/// a quiet inspector on the right. Solid draws it as flat regions with hairlines; Glass floats
/// the side panes over the blurred desktop and keeps the page a calm, near-opaque sheet.
struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let glass = Variant.glass
        HStack(spacing: glass ? 8 : 0) {
            if model.showSidebar {
                LibrarySidebar()
                    .frame(width: 286)
                    .background(PaneBackground(tone: .deep))
                    .transition(.move(edge: .leading).combined(with: .opacity))
                divider
            }
            EditorPane(leadingInset: model.showSidebar ? 0 : (glass ? 64 : 72))
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                .background(PaneBackground(tone: .page))
            if model.showMargin, let p = model.current {
                divider
                InspectorView(prompt: p)
                    .frame(width: 286)
                    .background(PaneBackground(tone: .deep))
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(glass ? 8 : 0)
        .ignoresSafeArea(.container, edges: .top)
        .background(WindowGround().ignoresSafeArea())
        .background(WindowChrome())
        .animation(.easeOut(duration: 0.2), value: model.showSidebar)
        .animation(.easeOut(duration: 0.2), value: model.showMargin)
        .onChange(of: model.selectedID) { _, _ in revealCurrent() }
        .onAppear { revealCurrent() }
    }

    /// The outline always shows where the open prompt lives.
    private func revealCurrent() {
        guard let p = model.current else { return }
        model.openProjects.insert(p.projectID)
        if let sid = model.project(p.projectID)?.spaceID { model.foldedSpaces.remove(sid) }
    }

    @ViewBuilder private var divider: some View {
        if !Variant.glass { Hairline(vertical: true) }
    }
}

struct EditorPane: View {
    @Environment(AppModel.self) private var model
    var leadingInset: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if !model.showSidebar {
                    Button { withAnimation(.easeOut(duration: 0.2)) { model.showSidebar = true } } label: {
                        Image(systemName: "sidebar.left")
                    }
                    .buttonStyle(IconButtonStyle(size: 26))
                    .help("Show the sidebar (⌃⌘S)")
                    .accessibilityLabel("Show the sidebar")
                }
                Spacer()
                if let p = model.current {
                    if !model.showMargin {
                        CopyButton()
                        RunButton(height: 32).padding(.trailing, 4)
                    }
                    ActionsButton(prompt: p)
                }
                NewPromptButton().padding(.leading, 4)
                if !model.showMargin && model.current != nil {
                    Button { model.showMargin = true } label: { Image(systemName: "sidebar.right") }
                        .buttonStyle(IconButtonStyle(size: 26))
                        .help("Show the inspector: blanks, files, agents (⌥⌘0)")
                        .accessibilityLabel("Show the inspector")
                }
            }
            .padding(.leading, 12 + leadingInset)
            .padding(.trailing, 12)
            .frame(height: Folio.bandHeight)

            if let p = model.current {
                PageEditor(prompt: p, inset: 48, topPadding: Variant.glass ? 26 : 10)
            } else {
                StartHere()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// Window chrome. An empty unified toolbar gives the title bar a 52 pt band, so the window
/// buttons sit centered in it: level with every pane's top controls in Solid, and well inside
/// the sidebar pane's rounded corner in Glass instead of on top of it.
struct WindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ChromeView() }
    func updateNSView(_ v: NSView, context: Context) { (v as? ChromeView)?.apply() }

    final class ChromeView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            guard let w = window else { return }
            if w.toolbar == nil {
                let t = NSToolbar(identifier: "reprise.main")
                t.allowsUserCustomization = false
                t.displayMode = .iconOnly
                w.toolbar = t
            }
            w.toolbarStyle = .unified
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.titlebarSeparatorStyle = .none
        }
    }
}
