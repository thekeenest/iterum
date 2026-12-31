import SwiftUI
import AppKit
import IterumCore

// MARK: Finish

/// Iterum has one structure and two finishes. Settings switches them live; Glass is the default.
enum Finish: String, CaseIterable, Identifiable {
    /// Floating panes over the blurred desktop; the page stays a calm, near-opaque sheet.
    case glass = "Glass"
    /// Opaque warm-iron surfaces separated by hairlines.
    case solid = "Solid"
    var id: String { rawValue }
    var blurb: String {
        self == .glass ? "Panes float over your desktop. The page stays calm and opaque." : "Opaque surfaces with hairline dividers."
    }
}

/// The burgundy accent: a deep fill under white labels, a lighter wine for text on dark grounds.
enum Wine {
    static let text = Style.Pair(light: "#8E1F38", dark: "#DC6A7D")
    static let fill = Style.Pair(light: "#7D1A2E", dark: "#8E2236")
}

enum Variant {
    private(set) static var finish: Finish = {
        if let raw = UserDefaults.standard.string(forKey: "finish"), let f = Finish(rawValue: raw) { return f }
        return .glass
    }()

    /// Glass as drawn: the chosen finish, unless macOS is set to Reduce Transparency.
    static var glass: Bool { finish == .glass && !reduceTransparency }
    static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }

    @MainActor static func set(finish f: Finish) {
        guard f != finish else { return }
        AppModel.shared.flushSave()
        finish = f
        UserDefaults.standard.set(f.rawValue, forKey: "finish")
        changed()
    }

    /// Changes whenever the drawn finish changes; the window rebuilds on it.
    static var signature: String { glass ? "glass" : "solid" }

    static func changed() { NotificationCenter.default.post(name: .variantDidChange, object: nil) }
}

extension Notification.Name {
    static let variantDidChange = Notification.Name("iterum.variantDidChange")
}

/// Everything about surface. Views never hard-code a color, face or radius.
struct Style {
    struct Pair { var light: String; var dark: String }

    var paper, paperMid, paperDeep, raised, ink, slate, ash: Pair
    var onFill: Pair
    var ruleAlpha: (light: CGFloat, dark: CGFloat)
    var washAlpha: (light: CGFloat, dark: CGFloat)

    var textDesign: Font.Design = .serif
    var titleSize: CGFloat = 28
    var titleWeight: Font.Weight = .regular
    var titleTracking: CGFloat = 0
    var entryWeight: Font.Weight = .regular
    var labelTracking: CGFloat = 0.8
    var labelWeight: Font.Weight = .medium
    var radius: CGFloat = 8
    var editorFont: EditorFont = .serif
    var editorSize: Double = 15
    var lineHeight: CGFloat = 1.45

    /// Warm iron and bone, New York for the page and titles, SF for controls.
    static let base = Style(
        paper: .init(light: "#F7F5F0", dark: "#161514"),
        paperMid: .init(light: "#F1EEE8", dark: "#131211"),
        paperDeep: .init(light: "#EAE7E0", dark: "#0F0E0D"),
        raised: .init(light: "#FFFFFF", dark: "#1F1E1C"),
        ink: .init(light: "#1B1A18", dark: "#ECE9E1"),
        slate: .init(light: "#5F5D57", dark: "#A6A39B"),
        ash: .init(light: "#77746D", dark: "#7D7A72"),
        onFill: .init(light: "#FFFFFF", dark: "#FFFFFF"),
        ruleAlpha: (0.13, 0.12), washAlpha: (0.045, 0.055))
}

/// The appearance setting, independent of the finish. Dark is the default.
enum Look: String, CaseIterable, Identifiable {
    case dark = "Dark"
    case light = "Light"
    case system = "System"
    var id: String { rawValue }

    var name: String { self == .system ? "Match System" : rawValue }

    var scheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }

    static func stored(_ raw: String?) -> Look { raw.flatMap(Look.init(rawValue:)) ?? .dark }
}

// MARK: Tokens

/// Design tokens, resolved against the current variant and the view's appearance at draw time.
enum Folio {
    private static func dyn(_ pick: @escaping () -> Style.Pair, alpha: (CGFloat, CGFloat)? = nil) -> NSColor {
        NSColor(name: nil) { ap in
            let dark = ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let p = pick()
            return NSColor(hex: dark ? p.dark : p.light).withAlphaComponent(alpha.map { dark ? $0.1 : $0.0 } ?? 1)
        }
    }
    private static var s: Style { .base }

    static let nsPaper = dyn { s.paper }
    static let nsPaperMid = dyn { s.paperMid }
    static let nsPaperDeep = dyn { s.paperDeep }
    static let nsRaised = dyn { s.raised }
    static let nsFill = dyn { Wine.fill }
    static let nsOnFill = dyn { s.onFill }
    static let nsInk = dyn { s.ink }
    static let nsSlate = dyn { s.slate }
    static let nsAsh = dyn { s.ash }
    static let nsRule = dyn({ s.ink }, alpha: (s.ruleAlpha.light, s.ruleAlpha.dark))
    static let nsRubric = dyn { Wine.text }
    static let nsWash = dyn({ s.ink }, alpha: (s.washAlpha.light, s.washAlpha.dark))
    static let nsSelection = dyn({ Wine.text }, alpha: (0.16, 0.28))
    /// Find in prompt: every match gets a neutral mark, the current one the accent.
    static let nsFindMatch = dyn({ s.ink }, alpha: (0.11, 0.16))
    static let nsFindCurrent = dyn({ Wine.text }, alpha: (0.24, 0.38))
    /// Code blocks: one quiet panel, and four muted inks for syntax. Rubric stays reserved for blanks.
    static let nsCodePanel = dyn({ s.ink }, alpha: (0.035, 0.045))
    static let nsCodeHeader = dyn({ s.ink }, alpha: (0.04, 0.05))
    static let nsCodeKeyword = dyn { Style.Pair(light: "#7A3B8F", dark: "#C4A2DA") }
    static let nsCodeType = dyn { Style.Pair(light: "#2B6872", dark: "#88BFC7") }
    static let nsCodeString = dyn { Style.Pair(light: "#4A6E2F", dark: "#AACA90") }
    static let nsCodeNumber = dyn { Style.Pair(light: "#995915", dark: "#DEAF72") }

    static let paper = Color(nsColor: nsPaper)
    static let paperMid = Color(nsColor: nsPaperMid)
    static let paperDeep = Color(nsColor: nsPaperDeep)
    /// Surfaces that sit above the ground: fields, menus, cards.
    static let raised = Color(nsColor: nsRaised)
    static let fill = Color(nsColor: nsFill)
    static let onFill = Color(nsColor: nsOnFill)
    static let ink = Color(nsColor: nsInk)
    static let slate = Color(nsColor: nsSlate)
    static let ash = Color(nsColor: nsAsh)
    static let rule = Color(nsColor: nsRule)
    /// The one accent. Only for blanks, the caret, the primary buttons and the current selection.
    static let rubric = Color(nsColor: nsRubric)
    static let wash = Color(nsColor: nsWash)

    static var style: Style { .base }
    /// One corner family per finish: controls, rows and fields.
    static var radius: CGFloat { Variant.glass ? 10 : style.radius }
    static var rowRadius: CGFloat { Variant.glass ? 9 : 7 }
    static var fieldRadius: CGFloat { Variant.glass ? 10 : 7 }
    /// Height of the band that holds the window buttons and every pane's top controls.
    static var bandHeight: CGFloat { Variant.glass ? 36 : 52 }
}

extension Font {
    /// The caption voice: SF small caps, tracked.
    static func apparatus(_ size: CGFloat = 10.5, weight: Font.Weight? = nil) -> Font {
        Font.system(size: size, weight: weight ?? Folio.style.labelWeight).lowercaseSmallCaps()
    }
    /// The text voice: New York.
    static func text(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: Folio.style.textDesign)
    }
    static var title: Font {
        let s = Folio.style
        return .system(size: s.titleSize, weight: s.titleWeight, design: s.textDesign)
    }
}

// MARK: Components

/// A caption for the margin and headers.
struct Caps: View {
    var text: String
    var color: Color = Folio.slate
    var size: CGFloat = 10.5
    init(_ text: String, color: Color = Folio.slate, size: CGFloat = 10.5) {
        self.text = text; self.color = color; self.size = size
    }
    var body: some View {
        Text(text.lowercased())
            .font(.apparatus(size))
            .tracking(Folio.style.labelTracking)
            .foregroundStyle(color)
    }
}

/// A one-pixel rule, the only divider in the system.
struct Hairline: View {
    /// One device pixel.
    static var px: CGFloat { 1 / (NSScreen.main?.backingScaleFactor ?? 2) }
    var vertical = false
    var color: Color = Folio.rule
    var body: some View {
        Rectangle()
            .fill(color)
            .frame(width: vertical ? Hairline.px : nil, height: vertical ? nil : Hairline.px)
    }
}

/// Selection for list rows: a soft rounded fill, accent-tinted while the list has focus.
struct SelectionBackground: View {
    var selected: Bool
    var active: Bool
    var hovering: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Folio.radius, style: .continuous)
        Group {
            if selected {
                shape.fill(Folio.ink.opacity(active ? 0.1 : 0.07))
            } else if hovering {
                shape.fill(Folio.wash)
            }
        }
        .padding(.horizontal, 6)
    }
}

/// Project and prompt identity: a small square key. Never a gradient, never a glow.
struct ColorKey: View {
    var hex: String
    var size: CGFloat = 7
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(Color(hex: hex))
            .frame(width: size, height: size)
    }
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        // Stay glass while another app is in front: beside a terminal, that is most of the day.
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

/// A surface region of the window. Solid: a flat ground. Glass: the side panes float as
/// glass over the blurred desktop; the page is a near-opaque sheet, because text is content.
struct PaneBackground: View {
    enum Tone { case deep, mid, page }
    var tone: Tone
    var body: some View {
        if Variant.glass {
            GlassPane(page: tone == .page)
        } else {
            switch tone {
            case .deep: Folio.paperDeep
            case .mid: Folio.paperMid
            case .page: Folio.paper
            }
        }
    }
}

struct GlassPane: View {
    /// The reading surface: paper at high opacity instead of glass.
    var page = false
    var radius: CGFloat = 18
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if page {
                shape.fill(Folio.paper.opacity(dark ? 0.9 : 0.88))
            } else {
                shape.fill(LinearGradient(colors: dark
                                          ? [.white.opacity(0.055), .white.opacity(0.025)]
                                          : [.white.opacity(0.5), .white.opacity(0.34)],
                                          startPoint: .top, endPoint: .bottom))
            }
        }
        .overlay(shape.strokeBorder(LinearGradient(colors: dark
                                                   ? [.white.opacity(0.2), .white.opacity(0.05)]
                                                   : [.white.opacity(0.9), .white.opacity(0.4)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .shadow(color: .black.opacity(dark ? 0.25 : 0.07), radius: 16, y: 6)
    }
}

/// The window ground. Solid: the deepest paper. Glass: the desktop, blurred and lightly toned.
/// No glows: color in Iterum only marks identity or state.
struct WindowGround: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if Variant.glass {
            ZStack {
                VisualEffect(material: scheme == .dark ? .hudWindow : .underWindowBackground)
                LinearGradient(colors: scheme == .dark
                               ? [Color.black.opacity(0.3), Color.black.opacity(0.44)]
                               : [Color.white.opacity(0.08), Color.white.opacity(0.22)],
                               startPoint: .top, endPoint: .bottom)
            }
        } else {
            Folio.paperDeep
        }
    }
}

/// A bordered key cap for shortcut hints.
struct KeyCap: View {
    var key: String
    var body: some View {
        Text(key)
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(Folio.ink)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 17)
            .overlay(RoundedRectangle(cornerRadius: 4.5, style: .continuous).strokeBorder(Folio.rule, lineWidth: 1))
    }
}

enum EditorFont: String, CaseIterable, Identifiable {
    case serif = "Serif", sans = "Sans", mono = "Mono"
    var id: String { rawValue }

    func nsFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        switch self {
        case .mono: return .monospacedSystemFont(ofSize: size, weight: weight)
        case .sans: return .systemFont(ofSize: size, weight: weight)
        case .serif:
            let base = NSFont.systemFont(ofSize: size, weight: weight)
            if let d = base.fontDescriptor.withDesign(.serif), let f = NSFont(descriptor: d, size: size) { return f }
            return base
        }
    }

    /// "Auto" (empty) is New York.
    static func resolve(_ raw: String) -> EditorFont { EditorFont(rawValue: raw) ?? Folio.style.editorFont }
}

extension Color {
    init(hex: String) {
        let c = Palette.rgb(hex)
        self.init(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1)
    }

    var hexString: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#888888" }
        return Palette.hex(.init(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent)))
    }
}

extension NSColor {
    convenience init(hex: String) {
        let c = Palette.rgb(hex)
        self.init(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
    }
}

extension Date {
    var relative: String {
        let s = -timeIntervalSinceNow
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60)) min" }
        if s < 86400 { return "\(Int(s / 3600)) h" }
        if s < 86400 * 7 { return "\(Int(s / 86400)) d" }
        let f = DateFormatter(); f.dateFormat = "MMM d"
        return f.string(from: self)
    }
}

/// `@AppStorage("theme")`. Dark unless the person chose otherwise.
@propertyWrapper
struct LookSetting: DynamicProperty {
    @AppStorage("theme") private var raw: String = Look.dark.rawValue
    var wrappedValue: Look {
        get { Look.stored(raw) }
        nonmutating set { raw = newValue.rawValue }
    }
    var projectedValue: Binding<Look> {
        Binding(get: { Look.stored(raw) }, set: { raw = $0.rawValue })
    }
}
