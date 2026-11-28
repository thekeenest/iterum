// Renders the Iterum app icon with SwiftUI.
// Usage: swift scripts/make-icon.swift <out-dir>
// The mark: the repeat sign from written music (a heavy bar, a thin bar, two dots),
// which tells the player to play the passage again. Iterum is Latin for "again".
import SwiftUI
import AppKit

func hex(_ h: String) -> Color {
    var v: UInt64 = 0; Scanner(string: String(h.dropFirst())).scanHexInt64(&v)
    return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
}

let wine = hex("#C8485E"), ink = hex("#F1EEE7")

/// The repeat sign, drawn on a grid of h (the bar height).
struct Mark: View {
    var h: CGFloat
    var body: some View {
        let thick = h * 0.24, thin = h * 0.08, gap = h * 0.12, dotGap = h * 0.15, d = h * 0.2
        let barFill = LinearGradient(colors: [Color.white, ink, hex("#E4DED3")], startPoint: .top, endPoint: .bottom)
        let dotFill = RadialGradient(colors: [hex("#E0687C"), wine, hex("#A63349")], center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: d * 0.7)
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: h * 0.025, style: .continuous).fill(barFill).frame(width: thick, height: h)
            Spacer().frame(width: gap)
            RoundedRectangle(cornerRadius: h * 0.02, style: .continuous).fill(barFill).frame(width: thin, height: h)
            Spacer().frame(width: dotGap)
            VStack(spacing: h * 0.17) {
                Circle().fill(dotFill).frame(width: d, height: d)
                Circle().fill(dotFill).frame(width: d, height: d)
            }
        }
        .shadow(color: .black.opacity(0.4), radius: h * 0.03, y: h * 0.02)
        .offset(x: h * 0.02) // the bars carry more weight than the dots; nudge right to sit optically centred
    }
}

struct Icon: View {
    var body: some View {
        ZStack {
            // macOS 26 icon grid: 824pt rounded rect inside a 1024 canvas.
            let tile = RoundedRectangle(cornerRadius: 186, style: .continuous)
            tile.fill(LinearGradient(colors: [hex("#474B54"), hex("#25272D"), hex("#18191D")],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(tile.fill(RadialGradient(colors: [wine.opacity(0.26), .clear], center: .bottomLeading, startRadius: 0, endRadius: 720)))
                .overlay(tile.fill(LinearGradient(colors: [Color.white.opacity(0.07), .clear], startPoint: .top, endPoint: .center)))
                .overlay(tile.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.34), Color.white.opacity(0.03)],
                                                          startPoint: .top, endPoint: .bottom), lineWidth: 5))
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.28), radius: 24, y: 14)
            Mark(h: 470)
        }
        .frame(width: 1024, height: 1024)
    }
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

MainActor.assumeIsolated {
    let r = ImageRenderer(content: Icon())
    r.scale = 1
    guard let cg = r.cgImage else { fatalError("render failed") }
    let rep = NSBitmapImageRep(cgImage: cg)
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon-1024.png"))
    print("wrote \(out.path)/icon-1024.png")
}
