// Renders the Iterum app icon with SwiftUI.
// Usage: swift scripts/make-icon.swift <out-dir>
// The mark: an italic serif i, its dot in wine, and the dot again, a step ahead.
import SwiftUI
import AppKit

func hex(_ h: String) -> Color {
    var v: UInt64 = 0; Scanner(string: String(h.dropFirst())).scanHexInt64(&v)
    return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
}

let wine = hex("#C8485E"), ink = hex("#F1EEE7")

struct Icon: View {
    var body: some View {
        ZStack {
            // macOS 26 icon grid: 824pt rounded rect inside a 1024 canvas.
            let tile = RoundedRectangle(cornerRadius: 186, style: .continuous)
            tile.fill(LinearGradient(colors: [hex("#4A4E57"), hex("#23252B"), hex("#1A1B1F")],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(tile.fill(RadialGradient(colors: [wine.opacity(0.35), .clear], center: .bottomLeading, startRadius: 0, endRadius: 700)))
                .overlay(tile.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.35), Color.white.opacity(0.03)],
                                                          startPoint: .top, endPoint: .bottom), lineWidth: 5))
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.28), radius: 24, y: 14)

            // A frosted inner pane.
            let pane = RoundedRectangle(cornerRadius: 120, style: .continuous)
            pane.fill(LinearGradient(colors: [Color.white.opacity(0.2), Color.white.opacity(0.06)], startPoint: .top, endPoint: .bottom))
                .overlay(pane.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.08)],
                                                          startPoint: .top, endPoint: .bottom), lineWidth: 4))
                .frame(width: 600, height: 600)

            // The mark.
            Text("ı").font(.system(size: 640, weight: .semibold, design: .serif).italic())
                .foregroundStyle(ink).offset(x: -14, y: 52)
            Circle().fill(wine.opacity(0.38)).frame(width: 74, height: 74).offset(x: 124, y: -214)
            Circle().fill(wine).frame(width: 100, height: 100).offset(x: 40, y: -172)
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
