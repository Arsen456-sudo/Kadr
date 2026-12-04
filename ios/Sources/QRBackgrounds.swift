import UIKit

struct QRBackgroundPalette {
    let name: String
    let start: UIColor
    let end: UIColor
    init(_ name: String, _ start: UInt32, _ end: UInt32) {
        self.name = name
        func color(_ rgb: UInt32) -> UIColor { UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1) }
        self.start = color(start); self.end = color(end)
    }
}
extension ProfileQRStyle {
    // Keep the first four indices stable for existing saved designs.
    static let palettes = [
        QRBackgroundPalette(L("Сутінки"), 0x5C3891, 0x1A1F47), QRBackgroundPalette(L("Океан"), 0x08597A, 0x0A1A42),
        QRBackgroundPalette(L("Аврора"), 0x1F6E5C, 0x1F1F52), QRBackgroundPalette(L("Персик"), 0x8C4247, 0x331A3D),
        QRBackgroundPalette(L("Сапфір"), 0x214BA8, 0x141E50), QRBackgroundPalette(L("Лаванда"), 0x6955A6, 0x34325F),
        QRBackgroundPalette(L("Манго"), 0xA7632A, 0x51263E), QRBackgroundPalette(L("М’ята"), 0x286F69, 0x153E50),
        QRBackgroundPalette(L("Графіт"), 0x434C5B, 0x151C2B), QRBackgroundPalette(L("Рубін"), 0x943A57, 0x3E1D40),
        QRBackgroundPalette(L("Світанок"), 0xA45A70, 0x5B3A6C), QRBackgroundPalette(L("Північ"), 0x174653, 0x101D37),
        QRBackgroundPalette(L("Зима"), 0x537A9E, 0x172A50), QRBackgroundPalette(L("Весна"), 0x7D527C, 0x284F42),
        QRBackgroundPalette(L("Літо"), 0xB36C3C, 0x6B3157), QRBackgroundPalette(L("Осінь"), 0x9C5632, 0x39293E)
    ]
    static var paletteNames: [String] { palettes.map { $0.name } }
    static let patternNames = [L("Чистий"), L("Орбіти"), L("Хвилі"), L("Крапки"), L("Сітка"), L("Діагоналі"), L("Кільця"), L("Сузір’я"), L("Промені"), L("Пелюстки"), L("Мозаїка"), L("Контури")]
    var baseColors: [UIColor] {
        let palette = Self.palettes[min(max(self.palette, 0), Self.palettes.count - 1)]
        return [palette.start, palette.end]
    }
}

// Both the live background and exported image use the same resolution-independent geometry.
enum QRBackgroundPattern {
    static func path(_ pattern: Int, size: CGSize) -> UIBezierPath {
        let path = UIBezierPath(), w = size.width, h = size.height
        guard w > 0, h > 0 else { return path }
        let u = w / 390
        switch pattern {
        case 1:
            for i in 1...8 { let r = CGFloat(i) * w * 0.22; path.append(UIBezierPath(ovalIn: CGRect(x: -r, y: h * 0.25 - r, width: r * 2, height: r * 2))) }
        case 2:
            for i in 0..<12 { let y = CGFloat(i) * h / 10
                path.move(to: CGPoint(x: -20 * u, y: y)); path.addCurve(to: CGPoint(x: w + 20 * u, y: y + 100 * u), controlPoint1: CGPoint(x: w * 0.3, y: y - 100 * u), controlPoint2: CGPoint(x: w * 0.7, y: y + 150 * u))
            }
        case 3:
            for x in stride(from: 14 * u, to: w, by: 26 * u) { for y in stride(from: 14 * u, to: h, by: 26 * u) { path.append(UIBezierPath(ovalIn: CGRect(x: x, y: y, width: 2 * u, height: 2 * u))) } }
        case 4:
            for x in stride(from: CGFloat.zero, through: w, by: 44 * u) { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: h)) }
            for y in stride(from: CGFloat.zero, through: h, by: 44 * u) { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: w, y: y)) }
        case 5:
            for x in stride(from: -h, through: w, by: 40 * u) { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x + h, y: h)) }
        case 6:
            for i in 1...10 { let r = CGFloat(i) * 32 * u; path.append(UIBezierPath(ovalIn: CGRect(x: w * 0.7 - r, y: h * 0.36 - r, width: r * 2, height: r * 2))) }
        case 7:
            var nodes: [CGPoint] = []
            nodes.reserveCapacity(24)
            for index in 0..<24 {
                let horizontalSeed: Int = (index * 73 + 13) % 101
                let verticalSeed: Int = (index * 37 + 7) % 101
                let x: CGFloat = CGFloat(horizontalSeed) * w / 100
                let y: CGFloat = CGFloat(verticalSeed) * h / 100
                nodes.append(CGPoint(x: x, y: y))
            }
            for (i, node) in nodes.enumerated() {
                path.append(UIBezierPath(ovalIn: CGRect(x: node.x, y: node.y, width: 3 * u, height: 3 * u)))
                if i % 3 != 0 { path.move(to: nodes[i - 1]); path.addLine(to: node) }
            }
        case 8:
            let center = CGPoint(x: w * 0.8, y: h * 0.18), radius = hypot(w, h)
            for i in 0..<28 { let angle = CGFloat(i) * .pi / 14; path.move(to: center); path.addLine(to: CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)) }
        case 9:
            for i in 0..<10 {
                let petal = UIBezierPath(ovalIn: CGRect(x: -25 * u, y: -w * 0.4, width: 50 * u, height: w * 0.8))
                petal.apply(CGAffineTransform(rotationAngle: CGFloat(i) * .pi / 10)); petal.apply(CGAffineTransform(translationX: w * 0.5, y: h * 0.45)); path.append(petal)
            }
        case 10:
            let radius = 27 * u
            for row in 0...Int(h / (radius * 1.5)) + 1 { for column in 0...Int(w / (radius * 1.73)) + 1 {
                let center = CGPoint(x: CGFloat(column) * radius * 1.73 + (row % 2 == 0 ? 0 : radius * 0.865), y: CGFloat(row) * radius * 1.5)
                for side in 0..<6 { let angle = CGFloat(side) * .pi / 3 + .pi / 6; let p = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius); if side == 0 { path.move(to: p) } else { path.addLine(to: p) } }; path.close()
            } }
        case 11:
            for i in 1...14 { let r = CGFloat(i) * 23 * u; path.append(UIBezierPath(ovalIn: CGRect(x: w * 0.55 - r, y: h * 0.5 - r * 1.6, width: r * 2, height: r * 3.2))) }
        default: break
        }
        return path
    }
}
