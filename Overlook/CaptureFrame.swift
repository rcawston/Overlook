import AppKit
import SwiftUI

struct CaptureFrameColor: RawRepresentable, Equatable {
    static let preferenceKey = "overlook.captureFrameColor"
    static let systemGreen = Self(rawValue: -1)

    // The high byte stores transparency. Existing 24-bit sRGB preferences stay fully opaque.
    // -1 continues to mean the adaptive system green.
    let rawValue: Int

    init(rawValue: Int) {
        self.rawValue = (0...Int(UInt32.max)).contains(rawValue) ? rawValue : -1
    }

    init?(_ color: Color) {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        func byte(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        let transparency = 255 - byte(rgb.alphaComponent)
        let rgbValue = byte(rgb.redComponent) << 16 | byte(rgb.greenComponent) << 8 | byte(rgb.blueComponent)
        self.init(rawValue: transparency << 24 | rgbValue)
    }

    private var opacity: Double { Double(255 - (rawValue >> 24)) / 255 }

    var color: Color {
        guard self != .systemGreen else { return .green }
        return Color(.sRGB, red: Double((rawValue >> 16) & 255) / 255,
                     green: Double((rawValue >> 8) & 255) / 255,
                     blue: Double(rawValue & 255) / 255, opacity: opacity)
    }

    var label: String {
        guard self != .systemGreen else { return "Default green" }
        let hex = String(format: "#%06X", rawValue & 0xFFFFFF)
        return "\(hex) · \(Int((opacity * 100).rounded()))% opacity"
    }
}

/// Both the captured video and its Settings preview draw this same frame.
struct CaptureFrame: View {
    @AppStorage(CaptureFrameColor.preferenceKey) private var selection = CaptureFrameColor.systemGreen

    var body: some View {
        Rectangle()
            .strokeBorder(selection.color, lineWidth: 3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct CaptureFrameColorControl: View {
    @AppStorage(CaptureFrameColor.preferenceKey) private var selection = CaptureFrameColor.systemGreen

    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                if selection != .systemGreen {
                    Button("Reset to Green") { selection = .systemGreen }
                        .controlSize(.small)
                }
                ColorPicker("Capture frame color", selection: Binding(
                    get: { selection.color },
                    set: { if let choice = CaptureFrameColor($0) { selection = choice } }
                ), supportsOpacity: true)
                .labelsHidden()
                .accessibilityLabel("Capture frame color")
                .accessibilityValue(selection.label)
                .help("Choose the color and opacity of the keyboard capture frame")
            }
        } label: {
            HStack(spacing: 10) {
                HStack(spacing: 0) { Color(white: 0.17); Color(white: 0.83) }
                    .frame(width: 44, height: 26)
                    .overlay { CaptureFrame() }
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Capture frame color")
                    Text(selection.label).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
