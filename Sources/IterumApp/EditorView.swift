import SwiftUI
import AppKit
import QuickLook
import IterumCore
import UniformTypeIdentifiers

/// The page: the prompt's title, its apparatus line, and the TextKit 2 editor on a reading measure.
/// Every design embeds it; none of them puts anything else on the page.
struct PageEditor: View {
    @Environment(AppModel.self) private var model
    let prompt: Prompt
    var inset: CGFloat = 44
    var topPadding: CGFloat = 26
    @AppStorage("editorFontChoice") private var fontChoice = ""
    @AppStorage("editorSizeChoice") private var sizeChoice: Double = 0
    private var editorFont: EditorFont { EditorFont.resolve(fontChoice) }
    private var editorSize: Double { sizeChoice > 0 ? sizeChoice : Folio.style.editorSize }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(prompt: prompt, measure: measure)
                .padding(.horizontal, inset)
                .padding(.top, topPadding)
                .padding(.bottom, 14)
            if model.finder.visible {
                FindBar()
                    .frame(maxWidth: measure + 12, alignment: .leading)
                    .padding(.leading, inset - 6)
                    .padding(.trailing, 20)
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }
            MarkdownEditor(
                promptID: prompt.id,
                initialText: prompt.body,
                font: editorFont,
                fontSize: editorSize,
                inset: inset,
                measure: measure,
                onChange: { model.bodyDidChange(prompt.id, $0) },
                onPasteImage: { data, ext in model.attach(imageData: data, ext: ext) },
                onDropFiles: { model.attach(files: $0) },
                resolveAttachment: { model.attachmentPath($0) },
                onOpenAttachment: { name in model.attachmentPath(name).map { model.previewURL = URL(fileURLWithPath: $0) } },
                finder: model.finder
            )
            .id(prompt.id)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .quickLookPreview(Binding(get: { model.previewURL }, set: { model.previewURL = $0 }))
    }

    private var measure: CGFloat { CGFloat(editorSize) * (editorFont == .mono ? 50 : 44) }
}

struct EmptyPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            IterumMark(size: 34)
            Text("Select a prompt, or start a new one.")
                .font(.text(20))
                .foregroundStyle(Folio.ink)
            VStack(alignment: .leading, spacing: 7) {
                hint("⌘N", "New prompt")
                hint("⌥⌘P", "Quick Panel from any app")
                hint("⇧⌘H", "Harvest prompts from Claude Code and Codex")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(44)
        .padding(.top, 40)
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            KeyCap(key: key).frame(width: 44, alignment: .leading)
            Text(text).font(.system(size: 12.5)).foregroundStyle(Folio.slate)
        }
    }
}

// MARK: Header

/// Title, then one working line: where the prompt lives (a menu) on the left, and its size and
/// save state on the right. No ornament.
struct PageHeader: View {
    @Environment(AppModel.self) private var model
    let prompt: Prompt
    let measure: CGFloat
    @State private var title = ""
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Name this prompt", text: $title, axis: .horizontal)
                .textFieldStyle(.plain)
                .font(.title)
                .tracking(Folio.style.titleTracking)
                .foregroundStyle(Folio.ink)
                .focused($titleFocused)
                .onSubmit { commitTitle() }
                .onChange(of: titleFocused) { _, f in if !f { commitTitle() } }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    ProjectLine(prompt: prompt)
                    Spacer(minLength: 12)
                    StatsLine()
                }
                VStack(alignment: .leading, spacing: 6) {
                    ProjectLine(prompt: prompt)
                    StatsLine()
                }
            }
            .frame(maxWidth: measure, alignment: .leading)
        }
        .onAppear { title = prompt.title; if model.focusTitle { titleFocused = true; model.focusTitle = false } }
        .onChange(of: prompt.id) { title = prompt.title }
        .onChange(of: prompt.title) { _, t in if !titleFocused { title = t } }
        .onChange(of: model.focusTitle) { _, f in if f { titleFocused = true; model.focusTitle = false } }
    }

    private func commitTitle() {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // Names are required: an empty name falls back to the first line of the prompt.
        let final = t.isEmpty ? Harvest.title(for: prompt.body.isEmpty ? "Untitled prompt" : prompt.body) : t
        if final != prompt.title { model.update { $0.title = final } }
        title = final
    }
}

/// "● Engineering / Daily Agent Work ⌄": where the prompt lives, in its project's color. A menu
/// of every space and project, plus New Project and New Space, so the set is never fixed.
struct ProjectLine: View {
    @Environment(AppModel.self) private var model
    let prompt: Prompt
    @State private var hovering = false

    var body: some View {
        let project = model.project(prompt.projectID)
        let space = project.flatMap { model.space($0.spaceID) }
        Menu {
            ProjectChoices(current: prompt.projectID) { model.move(prompt.id, to: $0) }
        } label: {
            HStack(spacing: 7) {
                if let project { ColorKey(hex: project.color, size: 8) }
                Text([space?.name, project?.name].compactMap { $0 }.joined(separator: " / "))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(hovering ? Folio.ink : Folio.slate)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Folio.slate)
                    .opacity(hovering ? 1 : 0.6)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Folio.ink.opacity(hovering ? 0.07 : 0)))
            .padding(.horizontal, -7)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .help("Move to another project, or make a new project or space")
    }
}

/// "84 tokens · saved". "editing" is wine while a save is pending.
struct StatsLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let s = model.liveStats
        HStack(spacing: 0) {
            Text("\(s.tokens.formatted()) tokens")
                .foregroundStyle(Folio.slate)
                .help("Approximate tokens in this page's text, before blanks are filled and includes expanded")
            Text("  ·  ").foregroundStyle(Folio.ash)
            Text(s.saved ? "saved" : "editing")
                .foregroundStyle(s.saved ? Folio.slate : Folio.rubric)
        }
        .font(.system(size: 11.5).monospacedDigit())
        .fixedSize()
        .contentTransition(.opacity)
    }
}

// MARK: Details

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

struct IncludesSection: View {
    @Environment(AppModel.self) private var model
    let names: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(names, id: \.self) { n in
                Button { model.open(named: n) } label: {
                    HStack(spacing: 6) {
                        Text(n).font(.text(13.5)).foregroundStyle(Folio.ink).lineLimit(1)
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .medium)).foregroundStyle(Folio.slate)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open “\(n)”. Edits there change every prompt that includes it.")
            }
        }
    }
}

struct FilesSection: View {
    @Environment(AppModel.self) private var model
    let attachments: [Attachment]
    @State private var importing = false
    @State private var showLink = false
    @State private var link = ""
    @State private var preview: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if attachments.isEmpty {
                Text("Paste or drop images and files onto the page, where you want them in the text.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Folio.slate)
                    .fixedSize(horizontal: false, vertical: true)
                    .help("Copy and Run replace each one with its file's path, which Claude Code, Codex and other agents open.")
            } else {
                ForEach(attachments) { a in
                    AttachmentRow(attachment: a)
                        .onTapGesture {
                            if a.kind == .link, let u = URL(string: a.value) { NSWorkspace.shared.open(u) }
                            else { preview = URL(fileURLWithPath: a.value) }
                        }
                        .contextMenu {
                            Button("Copy Path or URL", systemImage: "doc.on.clipboard") { Paster.copy(a.value) }
                            if a.kind == .image, let img = NSImage(contentsOfFile: a.value) {
                                Button("Copy Image", systemImage: "photo") {
                                    NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([img])
                                }
                            }
                            if a.kind != .link {
                                Button("Reveal in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: a.value)]) }
                            }
                            Divider()
                            Button("Remove", systemImage: "trash", role: .destructive) { model.remove(a) }
                        }
                }
            }
        }
        HStack(spacing: 6) {
            Button("Add Files…") { importing = true }
            Button("Add Link…") { showLink = true }
                .popover(isPresented: $showLink) {
                    HStack {
                        TextField("https://…", text: $link).frame(width: 260).onSubmit(addLink)
                        Button("Add", action: addLink).buttonStyle(FilledButtonStyle(height: 26))
                    }.padding(12)
                }
        }
        .buttonStyle(GhostButtonStyle(height: 24))
        .font(.system(size: 11.5))
        .padding(.top, 4)
        .quickLookPreview($preview)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r {
                let granted = urls.filter { $0.startAccessingSecurityScopedResource() || true }
                model.attachAndInsert(files: granted)
            }
        }
    }

    private func addLink() { model.attach(link: link); link = ""; showLink = false }
}

struct AttachmentRow: View {
    let attachment: Attachment
    @State private var thumb: NSImage?

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if attachment.kind == .image {
                    Group {
                        if let thumb { Image(nsImage: thumb).resizable().scaledToFill() } else { Folio.wash }
                    }
                    .frame(width: 34, height: 26)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: min(Folio.radius, 4)))
                    .overlay(RoundedRectangle(cornerRadius: min(Folio.radius, 4)).strokeBorder(Folio.rule, lineWidth: Hairline.px))
                    .task(id: attachment.id) { thumb = await Thumbs.load(attachment.value, max: 80) }
                } else {
                    Image(systemName: attachment.kind == .link ? "link" : "doc")
                        .font(.system(size: 11))
                        .foregroundStyle(Folio.slate)
                        .frame(width: 34, height: 26)
                        .overlay(RoundedRectangle(cornerRadius: min(Folio.radius, 4)).strokeBorder(Folio.rule, lineWidth: Hairline.px))
                }
            }
            Text(attachment.name)
                .font(.system(size: 12))
                .foregroundStyle(Folio.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .help(attachment.value)
        .onDrag {
            attachment.kind == .link
                ? NSItemProvider(object: (URL(string: attachment.value) ?? URL(fileURLWithPath: "/")) as NSURL)
                : (NSItemProvider(contentsOf: URL(fileURLWithPath: attachment.value)) ?? NSItemProvider())
        }
    }
}

/// The switch lives on the Agents fold line; here are the commands it publishes.
struct PublishSection: View {
    @Environment(AppModel.self) private var model
    let prompt: Prompt

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !prompt.exportCommand {
                Text("Switch on to publish this prompt as a slash command:")
                    .font(.system(size: 11.5)).foregroundStyle(Folio.slate)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 5) {
                row("Claude Code", "/\(prompt.slug)")
                row("Codex", "/prompts:\(prompt.slug)")
            }
            .opacity(prompt.exportCommand ? 1 : 0.6)
            Text("Agents can also search and save prompts over MCP: Settings → Agents.")
                .font(.system(size: 11)).foregroundStyle(Folio.ash)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .help("Writes ~/.claude/commands/\(prompt.slug).md and ~/.codex/prompts/\(prompt.slug).md (⇧⌘T)")
    }

    private func row(_ agent: String, _ command: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(agent).font(.system(size: 11)).foregroundStyle(Folio.slate).fixedSize()
            Spacer(minLength: 8)
            Text(command)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Folio.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }
}

struct RecordSection: View {
    @Environment(AppModel.self) private var model
    let prompt: Prompt

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            line("Written", prompt.createdAt.formatted(date: .abbreviated, time: .omitted))
            line("Edited", prompt.updatedAt.formatted(date: .abbreviated, time: .shortened))
            if let last = prompt.lastUsedAt { line("Last played", "\(last.relative) ago") }
            Button {
                model.flushSave(); try? model.store.snapshot(prompt.id); model.historyTarget = prompt
            } label: {
                Text("Earlier versions…").underline(color: Folio.rule).foregroundStyle(Folio.ink)
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .padding(.top, 2)
        }
    }

    private func line(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).font(.system(size: 11)).foregroundStyle(Folio.slate)
            Spacer()
            Text(v).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Folio.slate)
        }
    }
}

/// Downsampled thumbnails via ImageIO. It never decodes a full 40 MP screenshot just to show 34 px.
enum Thumbs {
    static let cache = NSCache<NSString, NSImage>()

    static func load(_ path: String, max: Int) async -> NSImage? {
        if let c = cache.object(forKey: path as NSString) { return c }
        let img: NSImage? = await Task.detached(priority: .utility) {
            guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceThumbnailMaxPixelSize: max * 2,
                                         kCGImageSourceCreateThumbnailWithTransform: true]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: .zero)
        }.value
        if let img { cache.setObject(img, forKey: path as NSString) }
        return img
    }
}
