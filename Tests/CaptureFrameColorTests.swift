import AppKit
import SwiftUI

@main
struct CaptureFrameColorTests {
    @MainActor static func main() {
        _ = NSApplication.shared
        let suite = "Overlook.FrameColorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let key = CaptureFrameColor.preferenceKey
        let preference = AppStorage(wrappedValue: CaptureFrameColor.systemGreen, key, store: defaults)
        let reference = bitmap(Rectangle().strokeBorder(Color.green, lineWidth: 3), store: defaults)
        for value in [-1, -2, Int(UInt32.max) + 1] {
            precondition(CaptureFrameColor(rawValue: value) == .systemGreen)
        }
        let original = bitmap(CaptureFrame(), store: defaults)
        precondition(pixel(original, x: 1) == pixel(reference, x: 1))

        let color = Color(.sRGB, red: 1, green: 0.125, blue: 0.75)
        let custom = CaptureFrameColor(color)!
        precondition(custom.rawValue == 0xFF20BF && custom.label == "#FF20BF · 100% opacity")
        precondition(CaptureFrameColor(custom.color) == custom)
        preference.wrappedValue = custom
        let reopened = UserDefaults(suiteName: suite)!
        precondition(reopened.integer(forKey: key) == 0xFF20BF)
        let changed = bitmap(CaptureFrame(), store: reopened)
        for x in [0, 1, 2, 21, 22, 23] { precondition(pixel(changed, x: x) == [255, 32, 191, 255]) }
        for x in [3, 10, 20] { precondition(pixel(changed, x: x) == [0, 0, 0, 255]) }

        for alpha in [0, 1, 64, 128, 254, 255] {
            let color = Color(.sRGB, red: 1, green: 32.0 / 255, blue: 191.0 / 255, opacity: Double(alpha) / 255)
            let choice = CaptureFrameColor(color)!
            precondition(choice.rawValue == ((255 - alpha) << 24 | 0xFF20BF))
            precondition(CaptureFrameColor(choice.color) == choice)
            preference.wrappedValue = choice
            precondition(reopened.integer(forKey: key) == choice.rawValue)
            let drawn = bitmap(CaptureFrame(), store: reopened)
            let expected = bitmap(Rectangle().strokeBorder(color, lineWidth: 3), store: reopened)
            precondition(pixel(drawn, x: 1) == pixel(expected, x: 1))
            if alpha == 0 { precondition(pixel(drawn, x: 1) == [0, 0, 0, 255]) }
            if alpha == 64 { precondition(choice.label == "#FF20BF · 25% opacity") }
        }
        for color in [0, 0xFFFFFF] {
            let frame = CaptureFrameColor(rawValue: color)
            precondition(CaptureFrameColor(frame.color) == frame)
        }
        preference.wrappedValue = .systemGreen
        let restored = bitmap(CaptureFrame(), store: reopened)
        precondition(pixel(restored, x: 1) == pixel(reference, x: 1))
        print("Capture frame passed default green, custom color persistence, opacity, three-point border and reset.")
    }

    @MainActor private static func bitmap<V: View>(_ border: V, store: UserDefaults) -> CGContext {
        let renderer = ImageRenderer(content: Color.black.overlay { border }
            .frame(width: 24, height: 18).defaultAppStorage(store))
        renderer.scale = 1
        let context = CGContext(data: nil, width: 24, height: 18, bitsPerComponent: 8, bytesPerRow: 24 * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
        context.draw(renderer.cgImage!, in: CGRect(x: 0, y: 0, width: 24, height: 18))
        return context
    }

    private static func pixel(_ bitmap: CGContext, x: Int) -> [UInt8] {
        let start = bitmap.data!.assumingMemoryBound(to: UInt8.self).advanced(by: 9 * bitmap.bytesPerRow + x * 4)
        return Array(UnsafeBufferPointer(start: start, count: 4))
    }
}
