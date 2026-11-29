import UIKit
import CoreImage.CIFilterBuiltins

struct ProfileQRStyle: Codable, Equatable {
    var palette = 0
    var pattern = 0
    var roundedEyes = true
    var gradientStart: String? = nil
    var gradientEnd: String? = nil
    static let paletteNames = ["Сутінки", "Океан", "Аврора", "Персик"]
    static let patternNames = ["Чистий", "Орбіти", "Хвилі", "Крапки"]
    private var baseColors: [UIColor] {
        switch palette {
        case 1: return [UIColor(red: 0.03, green: 0.35, blue: 0.48, alpha: 1), UIColor(red: 0.04, green: 0.10, blue: 0.26, alpha: 1)]
        case 2: return [UIColor(red: 0.12, green: 0.43, blue: 0.36, alpha: 1), UIColor(red: 0.12, green: 0.12, blue: 0.32, alpha: 1)]
        case 3: return [UIColor(red: 0.55, green: 0.26, blue: 0.28, alpha: 1), UIColor(red: 0.20, green: 0.10, blue: 0.24, alpha: 1)]
        default: return [UIColor(red: 0.36, green: 0.22, blue: 0.57, alpha: 1), UIColor(red: 0.10, green: 0.12, blue: 0.28, alpha: 1)]
        }
    }
    var colors: [UIColor] {
        [gradientStart.flatMap(Self.color) ?? baseColors[0], gradientEnd.flatMap(Self.color) ?? baseColors[1]]
    }
    private static func color(_ hex: String) -> UIColor? {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return UIColor(red: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }
    static func hex(_ color: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return "202040" }
        return String(format: "%02X%02X%02X", Int(min(1, max(0, r)) * 255), Int(min(1, max(0, g)) * 255), Int(min(1, max(0, b)) * 255))
    }

}

final class ProfileQRController: FormController, UIColorPickerViewControllerDelegate {
    private let profile: Profile
    private let store: LocalStore
    private var style: ProfileQRStyle
    private let preview = UIImageView()
    private let palette = UISegmentedControl(items: ProfileQRStyle.paletteNames)
    private let pattern = UISegmentedControl(items: ProfileQRStyle.patternNames)
    private var renderTask: Task<Void, Never>?
    private var renderedImage: UIImage?
    private var shareButton: UIButton!
    private var editingColor = 0
    init(profile: Profile, store: LocalStore) {
        self.profile = profile; self.store = store
        style = store.state.studio?.accounts[profile.id.uuidString]?.qrAppearance ?? ProfileQRStyle()
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Use init(profile:store:)") }
    override func viewDidLoad() {
        super.viewDidLoad(); title = "QR-код профілю"
        preview.contentMode = .scaleAspectFit
        preview.layer.cornerRadius = 28; preview.layer.cornerCurve = .continuous; preview.clipsToBounds = true
        preview.isAccessibilityElement = true; preview.accessibilityLabel = "QR-код профілю @\(profile.handle)"
        preview.heightAnchor.constraint(equalTo: preview.widthAnchor, multiplier: 1.18).isActive = true
        content.addArrangedSubview(preview)
        let hint = makeLabel(.subheadline, text: "Твій профіль в одному кадрі. Обери оформлення та поділися кодом.", color: .secondaryLabel)
        content.addArrangedSubview(hint)
        palette.selectedSegmentIndex = min(max(style.palette, 0), ProfileQRStyle.paletteNames.count - 1)
        pattern.selectedSegmentIndex = min(max(style.pattern, 0), ProfileQRStyle.patternNames.count - 1)
        content.addArrangedSubview(makeLabel(.headline, text: "Палітра")); content.addArrangedSubview(palette)
        content.addArrangedSubview(makeLabel(.headline, text: "Візерунок")); content.addArrangedSubview(pattern)
        palette.addAction(UIAction { [weak self] _ in self?.changed(resetColors: true) }, for: .valueChanged)
        pattern.addAction(UIAction { [weak self] _ in self?.changed() }, for: .valueChanged)
        palette.accessibilityLabel = "Палітра QR-коду"; pattern.accessibilityLabel = "Візерунок QR-коду"
        let colors = UIStackView(arrangedSubviews: [
            textButton("Перший колір", symbol: "circle.lefthalf.filled") { [weak self] in self?.chooseColor(0) },
            textButton("Другий колір", symbol: "circle.righthalf.filled") { [weak self] in self?.chooseColor(1) }
        ])
        colors.distribution = .fillEqually; colors.spacing = 10; content.addArrangedSubview(colors)
        let eyes = UISwitch(); eyes.isOn = style.roundedEyes
        eyes.addAction(UIAction { [weak self, weak eyes] _ in
            guard let self, let eyes else { return }; self.style.roundedEyes = eyes.isOn; self.changed()
        }, for: .valueChanged)
        let eyeRow = UIStackView(arrangedSubviews: [makeLabel(.body, text: "М’які кути маркерів"), eyes]); eyeRow.alignment = .center; eyeRow.spacing = 12
        content.addArrangedSubview(eyeRow)
        shareButton = textButton("Поділитися QR-кодом", symbol: "square.and.arrow.up", prominent: true) { [weak self] in self?.shareCode() }
        shareButton.isEnabled = false; content.addArrangedSubview(shareButton)
        content.addArrangedSubview(textButton("Скопіювати посилання", symbol: "link") { [weak self] in
            guard let self else { return }; UIPasteboard.general.string = "kadr://profile/\(self.profile.handle)"
            UIAccessibility.post(notification: .announcement, argument: "Посилання скопійовано")
        })
        if store.active?.id != profile.id {
            content.addArrangedSubview(makeLabel(.footnote, text: "Оформлення чужого коду можна змінити для поширення. Профіль автора не змінюється.", color: .secondaryLabel))
        }
        render()
    }
    private func changed(resetColors: Bool = false) {
        if resetColors { style.gradientStart = nil; style.gradientEnd = nil }
        style.palette = palette.selectedSegmentIndex; style.pattern = pattern.selectedSegmentIndex
        if store.active?.id == profile.id { store.changeStudio { $0.qrAppearance = style } }
        render()
    }
    private func chooseColor(_ index: Int) {
        editingColor = index
        let picker = UIColorPickerViewController(); picker.delegate = self; picker.supportsAlpha = false
        picker.selectedColor = style.colors[index]; picker.title = index == 0 ? "Перший колір градієнта" : "Другий колір градієнта"
        present(picker, animated: true)
    }
    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
        let hex = ProfileQRStyle.hex(viewController.selectedColor)
        if editingColor == 0 { style.gradientStart = hex } else { style.gradientEnd = hex }
        changed()
    }
    private func render() {
        renderTask?.cancel(); shareButton.isEnabled = false
        let profile = profile, style = style
        renderTask = Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) { ProfileQRRenderer.image(profile: profile, style: style) }.value
            guard !Task.isCancelled, let self else { return }
            self.renderedImage = image; self.preview.image = image; self.shareButton.isEnabled = image != nil
            if image == nil { self.showMessage("Не вдалося створити QR-код. Спробуй ще раз.") }
        }
    }
    private func shareCode() {
        guard let image = renderedImage else { return }
        let sheet = UIActivityViewController(activityItems: [image, URL(string: "kadr://profile/\(profile.handle)")!], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = shareButton
        sheet.popoverPresentationController?.sourceRect = shareButton.bounds
        present(sheet, animated: true)
    }
    deinit { renderTask?.cancel() }
}

// The QR matrix comes from Core Image; decorations never enter its white quiet zone.
enum ProfileQRRenderer {
    private static let context = CIContext()
    static func image(profile: Profile, style: ProfileQRStyle) -> UIImage? {
        let message = Data("kadr://profile/\(profile.handle)".utf8)
        let qr: UIImage
        if let rounded = CIFilter(name: "CIRoundedQRCodeGenerator") {
            rounded.setDefaults()
            rounded.setValue(message, forKey: "inputMessage")
            rounded.setValue("H", forKey: "inputCorrectionLevel")
            rounded.setValue(12, forKey: "inputScale")
            rounded.setValue(true, forKey: "inputRoundedData")
            rounded.setValue(style.roundedEyes ? 2 : 0, forKey: "inputRoundedMarkers")
            rounded.setValue(CIColor.white, forKey: "inputColor0")
            rounded.setValue(CIColor.black, forKey: "inputColor1")
            guard let output = rounded.outputImage, let cg = context.createCGImage(output, from: output.extent) else { return nil }
            qr = UIImage(cgImage: cg)
        } else {
            guard let fallback = roundedMatrix(message: message, roundedEyes: style.roundedEyes) else { return nil }
            qr = fallback
        }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 900, height: 1062), format: format).image { renderer in
            let ctx = renderer.cgContext
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: style.colors.map(\.cgColor) as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 900, y: 1062), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            drawPattern(style.pattern, in: ctx)
            drawText("KADR", in: CGRect(x: 80, y: 58, width: 740, height: 46), size: 28, weight: .semibold, color: UIColor.white.withAlphaComponent(0.7))
            drawText(profile.name, in: CGRect(x: 60, y: 121, width: 780, height: 64), size: 42, weight: .bold, color: .white)
            drawText("@" + profile.handle, in: CGRect(x: 60, y: 184, width: 780, height: 44), size: 28, weight: .medium, color: UIColor.white.withAlphaComponent(0.8))
            // Four modules of extra quiet space remain even if the filter output is tightly cropped.
            let panel = CGRect(x: 108, y: 270, width: 684, height: 684)
            UIColor.white.setFill(); UIBezierPath(roundedRect: panel, cornerRadius: 40).fill()
            ctx.interpolationQuality = .none
            qr.draw(in: panel.insetBy(dx: 76, dy: 76))
            drawText("Відскануй • відкрий профіль", in: CGRect(x: 60, y: 986, width: 780, height: 40), size: 25, weight: .medium, color: UIColor.white.withAlphaComponent(0.8))
        }
    }
    private static func drawText(_ text: String, in rect: CGRect, size: CGFloat, weight: UIFont.Weight, color: UIColor) {
        let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center; paragraph.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: rect, withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: paragraph])
    }
    private static func drawPattern(_ pattern: Int, in ctx: CGContext) {
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.10).cgColor); ctx.setLineWidth(2)
        switch pattern {
        case 1:
            for index in 0..<7 { let radius = CGFloat(100 + index * 82); ctx.strokeEllipse(in: CGRect(x: -radius, y: 180 - radius, width: radius * 2, height: radius * 2)) }
        case 2:
            for index in 0..<12 {
                let y = CGFloat(index * 105)
                ctx.move(to: CGPoint(x: -60, y: y)); ctx.addCurve(to: CGPoint(x: 960, y: y + 150), control1: CGPoint(x: 300, y: y - 210), control2: CGPoint(x: 540, y: y + 320)); ctx.strokePath()
            }
        case 3:
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.13).cgColor)
            for x in stride(from: 32, to: 900, by: 48) { for y in stride(from: 28, to: 1062, by: 48) { ctx.fillEllipse(in: CGRect(x: CGFloat(x), y: CGFloat(y), width: 4, height: 4)) } }
        default: break
        }
    }
    private static func roundedMatrix(message: Data, roundedEyes: Bool) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator(); filter.message = message; filter.correctionLevel = "H"
        guard let output = filter.outputImage, let cg = context.createCGImage(output, from: output.extent) else { return nil }
        let n = cg.width
        var pixels = [UInt8](repeating: 255, count: n * n * 4)
        let rendered = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let bitmap = CGContext(data: bytes.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            bitmap.translateBy(x: 0, y: CGFloat(n)); bitmap.scaleBy(x: 1, y: -1)
            bitmap.draw(cg, in: CGRect(x: 0, y: 0, width: CGFloat(n), height: CGFloat(n)))
            return true
        }
        guard rendered else { return nil }
        let factor: CGFloat = 16
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: CGFloat(n) * factor, height: CGFloat(n) * factor), format: format).image { _ in
            UIColor.white.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: CGFloat(n) * factor, height: CGFloat(n) * factor))
            UIColor.black.setFill()
            // Core Image includes a one-module border. Keep complete finder patterns intact.
            for y in 0..<n { for x in 0..<n where pixels[(y * n + x) * 4] < 128 {
                let nearLeft = x <= 7, nearRight = x >= n - 8
                let nearTop = y <= 7, nearBottom = y >= n - 8
                let finder = (nearLeft && (nearTop || nearBottom)) || (nearRight && nearTop)
                let radius: CGFloat = finder ? (roundedEyes ? 2 : 0) : 5
                UIBezierPath(roundedRect: CGRect(x: CGFloat(x) * factor, y: CGFloat(y) * factor, width: factor, height: factor), cornerRadius: radius).fill()
            } }
        }
    }
}
