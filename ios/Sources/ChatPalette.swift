import UIKit
import CoreImage

@MainActor struct ChatPalette {
    let outgoing: UIColor, incoming: UIColor
    let outgoingText: UIColor, incomingText: UIColor
    let tint: UIColor, border: UIColor, backdrop: UIColor, veil: UIColor
    static func make(source: ChatRGB?, traits: UITraitCollection) -> ChatPalette {
        let dark = traits.userInterfaceStyle == .dark
        let sampled = source.map { UIColor(red: CGFloat($0.r), green: CGFloat($0.g), blue: CGFloat($0.b), alpha: 1) } ?? UIColor.kadrPeach.resolvedColor(with: traits)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        sampled.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let chroma: CGFloat = saturation < 0.06 ? 0 : min(0.46, max(0.18, saturation * 0.7))
        func rgb(_ color: UIColor) -> ChatRGB {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0; color.getRed(&r, green: &g, blue: &b, alpha: &a)
            return ChatRGB(r: Double(r), g: Double(g), b: Double(b))
        }
        var outgoing = UIColor(hue: hue, saturation: dark ? chroma : chroma * 0.5, brightness: dark ? 0.40 : 0.94, alpha: 1)
        if let source, source.contrast(with: rgb(outgoing)) < 1.8 {
            let alternatives = [dark ? 0.22 : 0.52, dark ? 0.62 : 0.99].map { value in
                UIColor(hue: hue, saturation: dark ? chroma : chroma * 0.5, brightness: CGFloat(value), alpha: 1)
            }
            outgoing = alternatives.max { source.contrast(with: rgb($0)) < source.contrast(with: rgb($1)) } ?? outgoing
        }
        let incoming = UIColor(hue: hue, saturation: chroma * 0.18, brightness: dark ? 0.16 : 0.99, alpha: 1)
        func ink(for color: UIColor) -> UIColor {
            let value = rgb(color)
            return value.contrast(with: ChatRGB(r: 1, g: 1, b: 1)) >= value.contrast(with: ChatRGB(r: 0, g: 0, b: 0)) ? .white : .black
        }
        return ChatPalette(outgoing: outgoing, incoming: incoming, outgoingText: ink(for: outgoing), incomingText: ink(for: incoming),
                           tint: UIColor(hue: hue, saturation: chroma, brightness: dark ? 0.95 : 0.42, alpha: 1),
                           border: UIColor(hue: hue, saturation: chroma * 0.4, brightness: dark ? 0.9 : 0.15, alpha: traits.accessibilityContrast == .high ? 0.4 : 0.14),
                           backdrop: UIColor(hue: hue, saturation: chroma * 0.12, brightness: dark ? 0.065 : 0.965, alpha: 1),
                           veil: (dark ? UIColor.black : UIColor.white).withAlphaComponent(dark ? 0.13 : 0.22))
    }
}

/// Samples once when wallpaper changes. Scrolling and cell layout never decode pixels.
enum ChatWallpaperSampler {
    private static let queue = DispatchQueue(label: "kadr.chat-palette", qos: .userInitiated)
    private static let context = CIContext(options: [.cacheIntermediates: false])
    static func sample(_ image: UIImage, completion: @escaping @MainActor (ChatRGB?) -> Void) {
        queue.async {
            let result: ChatRGB? = autoreleasepool {
                guard let input = CIImage(image: image), input.extent.width > 0, input.extent.height > 0 else { return nil }
                let small = input.transformed(by: CGAffineTransform(scaleX: 32 / input.extent.width, y: 32 / input.extent.height))
                var pixels = [UInt8](repeating: 0, count: 32 * 32 * 4)
                context.render(small, toBitmap: &pixels, rowBytes: 128, bounds: CGRect(x: 0, y: 0, width: 32, height: 32), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
                var bins = Array(repeating: (r: 0.0, g: 0.0, b: 0.0, weight: 0.0), count: 24)
                for i in stride(from: 0, to: pixels.count, by: 4) {
                    guard pixels[i + 3] > 200 else { continue }
                    let r = Double(pixels[i]) / 255, g = Double(pixels[i + 1]) / 255, b = Double(pixels[i + 2]) / 255
                    let high = max(r, max(g, b)), low = min(r, min(g, b)), delta = high - low
                    let saturation = high > 0 ? delta / high : 0
                    var hue = 0.0
                    if delta > 0.001 {
                        if high == r { hue = (g - b) / delta }
                        else if high == g { hue = 2 + (b - r) / delta }
                        else { hue = 4 + (r - g) / delta }
                        hue = (hue / 6 + 1).truncatingRemainder(dividingBy: 1)
                    }
                    let index = min(23, Int(hue * 24)), weight = 0.2 + saturation * 0.8
                    bins[index].r += r * weight; bins[index].g += g * weight; bins[index].b += b * weight; bins[index].weight += weight
                }
                guard let bin = bins.max(by: { $0.weight < $1.weight }), bin.weight > 0 else { return nil }
                return ChatRGB(r: bin.r / bin.weight, g: bin.g / bin.weight, b: bin.b / bin.weight)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
