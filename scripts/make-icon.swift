// Zeichnet das App-Icon von MacCortex und erzeugt daraus Resources/AppIcon.icns
// sowie docs/images/icon.png (256 px, für das README).
//
//   swift scripts/make-icon.swift
//
// Nur nötig, wenn sich das Icon ändert – die .icns liegt im Repo, build-app.sh kopiert sie ins Bundle.
// Raster wie bei macOS-Icons seit Big Sur: 1024er Fläche, Körper 824 × 824 mit durchgehend gerundeten Ecken.
// Motiv: ein Blatt Papier mit Gehirn – Wissen aus den eigenen Dateien. Bis 32 Pixel eine vereinfachte Fassung.

import AppKit
import SwiftUI

private let corner: CGFloat = 185.4

private enum Palette {
    static let top = Color(red: 0.99, green: 0.66, blue: 0.36)
    static let bottom = Color(red: 0.88, green: 0.29, blue: 0.43)
    static let ink = Color(red: 0.86, green: 0.29, blue: 0.42)
}

/// Gehirn in Seitenansicht (Stirn links): Umriss, Stamm und vier Furchen.
private struct Brain: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        p.move(to: pt(0.20, 0.72))
        p.addCurve(to: pt(0.06, 0.40), control1: pt(0.08, 0.66), control2: pt(0.02, 0.52))
        p.addCurve(to: pt(0.40, 0.06), control1: pt(0.10, 0.20), control2: pt(0.24, 0.06))
        p.addCurve(to: pt(0.82, 0.12), control1: pt(0.56, 0.02), control2: pt(0.72, 0.04))
        p.addCurve(to: pt(0.96, 0.52), control1: pt(0.96, 0.22), control2: pt(1.00, 0.40))
        p.addCurve(to: pt(0.74, 0.74), control1: pt(0.92, 0.66), control2: pt(0.84, 0.74))
        p.addCurve(to: pt(0.42, 0.76), control1: pt(0.62, 0.76), control2: pt(0.52, 0.80))
        p.addCurve(to: pt(0.20, 0.72), control1: pt(0.34, 0.73), control2: pt(0.27, 0.77))
        // Stamm
        p.move(to: pt(0.64, 0.75))
        p.addCurve(to: pt(0.70, 0.96), control1: pt(0.64, 0.84), control2: pt(0.68, 0.90))
        // Seitliche Furche: steigt von vorn unten nach hinten an
        p.move(to: pt(0.26, 0.60))
        p.addCurve(to: pt(0.66, 0.40), control1: pt(0.40, 0.56), control2: pt(0.54, 0.50))
        // Zentralfurche
        p.move(to: pt(0.56, 0.06))
        p.addCurve(to: pt(0.44, 0.40), control1: pt(0.50, 0.18), control2: pt(0.52, 0.30))
        // Stirnwindung
        p.move(to: pt(0.30, 0.14))
        p.addCurve(to: pt(0.20, 0.44), control1: pt(0.30, 0.26), control2: pt(0.18, 0.32))
        // Hinterhaupt
        p.move(to: pt(0.80, 0.18))
        p.addCurve(to: pt(0.82, 0.48), control1: pt(0.74, 0.30), control2: pt(0.90, 0.38))
        // Schläfenlappen
        p.move(to: pt(0.42, 0.70))
        p.addCurve(to: pt(0.78, 0.62), control1: pt(0.54, 0.64), control2: pt(0.66, 0.68))
        return p
    }
}

private struct AppIcon: View {
    /// Vereinfachte Fassung für 16 und 32 Pixel: ein Blatt, großes Gehirn, keine Textzeilen.
    var simple = false

    var body: some View {
        ZStack {
            Color.clear
            ZStack {
                LinearGradient(colors: [Palette.top, Palette.bottom], startPoint: .top, endPoint: .bottom)
                LinearGradient(colors: [.white.opacity(0.18), .clear], startPoint: .top, endPoint: .center)
                if simple { simpleMark } else { detailMark }
            }
            .frame(width: 824, height: 824)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 12, y: 10)
        }
        .frame(width: 1024, height: 1024)
    }

    private var detailMark: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 40, style: .continuous)
                .fill(.white.opacity(0.5))
                .frame(width: 470, height: 580)
                .rotationEffect(.degrees(-9))
                .offset(x: -46, y: 14)
            RoundedRectangle(cornerRadius: 40, style: .continuous)
                .fill(.white)
                .frame(width: 470, height: 580)
                .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
                .overlay(alignment: .top) {
                    Brain()
                        .stroke(Palette.ink, style: StrokeStyle(lineWidth: 24, lineCap: .round, lineJoin: .round))
                        .frame(width: 360, height: 300)
                        .padding(.top, 58)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 26) {
                        Capsule().fill(Color(white: 0.84)).frame(width: 350, height: 22)
                        Capsule().fill(Color(white: 0.84)).frame(width: 230, height: 22)
                    }
                    .padding(.leading, 60)
                    .padding(.bottom, 64)
                }
                .offset(x: 26, y: -8)
        }
    }

    private var simpleMark: some View {
        RoundedRectangle(cornerRadius: 48, style: .continuous)
            .fill(.white)
            .frame(width: 540, height: 620)
            .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
            .overlay {
                Brain()
                    .stroke(Palette.ink, style: StrokeStyle(lineWidth: 46, lineCap: .round, lineJoin: .round))
                    .frame(width: 420, height: 380)
                    .offset(y: 10)
            }
    }
}

@MainActor
private func writePNG(pixels: Int, to url: URL) throws {
    let renderer = ImageRenderer(content: AppIcon(simple: pixels <= 32))
    renderer.scale = CGFloat(pixels) / 1024
    guard let image = renderer.cgImage,
          let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    try data.write(to: url)
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
let output = root.appendingPathComponent("Resources/AppIcon.icns")
let readmeIcon = root.appendingPathComponent("docs/images/icon.png")

try MainActor.assumeIsolated {
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        try writePNG(pixels: points, to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
        try writePNG(pixels: points * 2, to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
    }
    try FileManager.default.createDirectory(at: readmeIcon.deletingLastPathComponent(), withIntermediateDirectories: true)
    try writePNG(pixels: 256, to: readmeIcon)
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try iconutil.run()
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard iconutil.terminationStatus == 0 else { fatalError("iconutil fehlgeschlagen") }
print("✓ \(output.path)")
print("✓ \(readmeIcon.path)")
