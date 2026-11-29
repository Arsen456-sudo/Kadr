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
    var usesLightText: Bool {
        let luminance = colors.reduce(CGFloat.zero) { total, color in
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            return total + red * 0.2126 + green * 0.7152 + blue * 0.0722
        } / CGFloat(colors.count)
        return luminance < 0.55
    }
    var textColor: UIColor { usesLightText ? .white : .black }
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

final class ProfileQRController: UIViewController, UIColorPickerViewControllerDelegate {
    private let profile: Profile
    private let store: LocalStore
    private var style: ProfileQRStyle
    private let backdrop = QRBackdropView()
    private let preview = UIImageView()
    private let name = makeLabel(.title2)
    private let handle = makeLabel(.subheadline)
    private let dock = glassIsland(interactive: false)
    private var renderTask: Task<Void, Never>?
    private var shareButton: UIButton!
    private var editingColor = 0
    init(profile: Profile, store: LocalStore) {
        self.profile = profile; self.store = store
        style = store.state.studio?.accounts[profile.id.uuidString]?.qrAppearance ?? ProfileQRStyle()
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Use init(profile:store:)") }
    override func viewDidLoad() {
        super.viewDidLoad(); title = "QR-код"
        backdrop.pin(to: view); backdrop.apply(style)
        let appearance = UINavigationBarAppearance(); appearance.configureWithTransparentBackground()
        appearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        navigationItem.standardAppearance = appearance; navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance; navigationItem.largeTitleDisplayMode = .never

        preview.contentMode = .scaleAspectFit; preview.backgroundColor = .white
        preview.layer.cornerRadius = 24; preview.layer.cornerCurve = .continuous; preview.clipsToBounds = true
        preview.isAccessibilityElement = true; preview.accessibilityLabel = "QR-код профілю @\(profile.handle)"
        preview.accessibilityIdentifier = "profile.qr.code"
        name.text = profile.name
        name.font = .preferredFont(forTextStyle: .title2).withTraits(.traitBold)
        name.textAlignment = .center; name.numberOfLines = 2
        handle.text = "@" + profile.handle
        handle.textAlignment = .center; handle.numberOfLines = 1; handle.lineBreakMode = .byTruncatingMiddle
        let identity = UIStackView(arrangedSubviews: [name, handle]); identity.axis = .vertical; identity.spacing = 5
        let hero = UIStackView(arrangedSubviews: [preview, identity]); hero.axis = .vertical; hero.spacing = 20
        hero.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(hero)
        view.addSubview(dock)
        let buttons = UIStackView(arrangedSubviews: [
            dockButton("Фон", symbol: "paintpalette", action: { [weak self] in self?.showBackgroundOptions() }),
            dockButton("Код", symbol: "qrcode", action: { [weak self] in self?.showCodeOptions() }),
            dockButton("Поділитися", symbol: "square.and.arrow.up", action: { [weak self] in self?.showShareOptions() })
        ])
        shareButton = buttons.arrangedSubviews.last as? UIButton; shareButton.isEnabled = false
        buttons.distribution = .fillEqually; buttons.spacing = 4
        buttons.pin(to: dock.contentView, insets: .init(top: 5, leading: 8, bottom: 5, trailing: 8))
        let preferredWidth = hero.widthAnchor.constraint(equalTo: view.safeAreaLayoutGuide.widthAnchor, constant: -48)
        preferredWidth.priority = UILayoutPriority(999)
        let centered = preview.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        centered.priority = .defaultHigh
        NSLayoutConstraint.activate([
            hero.centerXAnchor.constraint(equalTo: view.centerXAnchor), preferredWidth, centered,
            hero.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            hero.widthAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.widthAnchor, constant: -40),
            hero.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            hero.bottomAnchor.constraint(lessThanOrEqualTo: dock.topAnchor, constant: -24),
            preview.heightAnchor.constraint(equalTo: preview.widthAnchor),
            dock.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            dock.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            dock.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            dock.heightAnchor.constraint(greaterThanOrEqualToConstant: 64)
        ])
        updateBackdrop(); renderCode()
    }
    private func dockButton(_ title: String, symbol: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title; configuration.image = AppSymbol.image(symbol)
        configuration.imagePlacement = .top; configuration.imagePadding = 4
        configuration.baseForegroundColor = .white
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 21, weight: .medium)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var result = attributes; result.font = .preferredFont(forTextStyle: .caption1); return result
        }
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.accessibilityIdentifier = "profile.qr." + symbol
        return button
    }
    private func saveStyle() {
        if store.active?.id == profile.id { store.changeStudio { $0.qrAppearance = style } }
        updateBackdrop()
    }
    private func updateBackdrop() {
        backdrop.apply(style)
        name.textColor = style.textColor; handle.textColor = style.textColor.withAlphaComponent(0.8)
        dock.overrideUserInterfaceStyle = style.usesLightText ? .dark : .light
        dock.contentView.tintColor = style.textColor
        let appearance = UINavigationBarAppearance(); appearance.configureWithTransparentBackground()
        appearance.titleTextAttributes = [.foregroundColor: style.textColor]
        navigationItem.standardAppearance = appearance; navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance
        if let buttons = dock.contentView.subviews.first as? UIStackView {
            for case let button as UIButton in buttons.arrangedSubviews {
                var configuration = button.configuration; configuration?.baseForegroundColor = style.textColor
                button.configuration = configuration
            }
        }
    }
    private func showWindow(_ controller: UIViewController, title: String) {
        controller.title = title
        let navigation = UINavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]; sheet.prefersGrabberVisible = true
            sheet.selectedDetentIdentifier = .medium
            sheet.largestUndimmedDetentIdentifier = .medium
            sheet.preferredCornerRadius = 28
        }
        controller.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak navigation] _ in navigation?.dismiss(animated: true) })
        present(navigation, animated: true)
    }
    private func showBackgroundOptions() {
        let page = FormController(); page.loadViewIfNeeded()
        let palette = UISegmentedControl(items: ProfileQRStyle.paletteNames)
        palette.selectedSegmentIndex = min(max(style.palette, 0), ProfileQRStyle.paletteNames.count - 1)
        palette.accessibilityLabel = "Палітра фону"
        palette.addAction(UIAction { [weak self, weak palette] _ in
            guard let self, let palette else { return }
            self.style.palette = palette.selectedSegmentIndex
            self.style.gradientStart = nil; self.style.gradientEnd = nil; self.saveStyle()
        }, for: .valueChanged)
        page.content.addArrangedSubview(makeLabel(.headline, text: "Градієнт")); page.content.addArrangedSubview(palette)
        let colors = UIStackView(arrangedSubviews: [
            textButton("Перший колір", symbol: "circle.lefthalf.filled") { [weak self, weak page] in self?.chooseColor(0, from: page) },
            textButton("Другий колір", symbol: "circle.righthalf.filled") { [weak self, weak page] in self?.chooseColor(1, from: page) }
        ])
        colors.spacing = 10; colors.distribution = .fillEqually; page.content.addArrangedSubview(colors)
        let pattern = UISegmentedControl(items: ProfileQRStyle.patternNames)
        pattern.selectedSegmentIndex = min(max(style.pattern, 0), ProfileQRStyle.patternNames.count - 1)
        pattern.accessibilityLabel = "Візерунок фону"
        pattern.addAction(UIAction { [weak self, weak pattern] _ in
            guard let self, let pattern else { return }; self.style.pattern = pattern.selectedSegmentIndex; self.saveStyle()
        }, for: .valueChanged)
        page.content.addArrangedSubview(makeLabel(.headline, text: "Візерунок")); page.content.addArrangedSubview(pattern)
        showWindow(page, title: "Фон QR-коду")
    }
    private func showCodeOptions() {
        let page = FormController(); page.loadViewIfNeeded()
        let markers = UISwitch(); markers.isOn = style.roundedEyes
        markers.accessibilityLabel = "Заокруглені маркери QR-коду"
        markers.addAction(UIAction { [weak self, weak markers] _ in
            guard let self, let markers else { return }; self.style.roundedEyes = markers.isOn
            self.saveStyle(); self.renderCode()
        }, for: .valueChanged)
        let row = UIStackView(arrangedSubviews: [makeLabel(.body, text: "Заокруглені маркери"), markers]); row.alignment = .center; row.spacing = 12
        page.content.addArrangedSubview(row)
        page.content.addArrangedSubview(makeLabel(.subheadline, text: "Код залишається контрастним на білому тлі. Колір та візерунки змінюють фон навколо нього.", color: .secondaryLabel))
        showWindow(page, title: "Вигляд коду")
    }
    private func chooseColor(_ index: Int, from presenter: UIViewController?) {
        guard let presenter else { return }; editingColor = index
        let picker = UIColorPickerViewController(); picker.delegate = self; picker.supportsAlpha = false
        picker.selectedColor = style.colors[index]; picker.title = index == 0 ? "Перший колір" : "Другий колір"
        presenter.present(picker, animated: true)
    }
    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
        let hex = ProfileQRStyle.hex(viewController.selectedColor)
        if editingColor == 0 { style.gradientStart = hex } else { style.gradientEnd = hex }
        saveStyle()
    }
    private func renderCode() {
        renderTask?.cancel(); shareButton.isEnabled = false
        let profile = profile, style = style
        renderTask = Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) { ProfileQRRenderer.code(profile: profile, style: style) }.value
            guard !Task.isCancelled, let self else { return }
            self.preview.image = image; self.shareButton.isEnabled = image != nil
            if image == nil { (self.presentedViewController ?? self).showMessage("Не вдалося створити QR-код. Спробуй ще раз.") }
        }
    }
    private func showShareOptions() {
        let page = ActionListController("Поділитися")
        page.rows = [
            StudioRow(title: "Надіслати QR-код", detail: "Зображення з твоїм оформленням", icon: "square.and.arrow.up", action: { [weak self, weak page] in
                guard let self, let page, let code = self.preview.image else { return }
                let image = ProfileQRRenderer.image(profile: self.profile, style: self.style, code: code)
                let share = UIActivityViewController(activityItems: [image], applicationActivities: nil)
                share.popoverPresentationController?.sourceView = page.view
                share.popoverPresentationController?.sourceRect = CGRect(x: page.view.bounds.midX, y: page.view.bounds.midY, width: 1, height: 1)
                page.present(share, animated: true)
            }),
            StudioRow(title: "Скопіювати посилання", icon: "link", action: { [weak self, weak page] in
                guard let self else { return }; UIPasteboard.general.string = "kadr://profile/\(self.profile.handle)"
                page?.dismiss(animated: true)
                UIAccessibility.post(notification: .announcement, argument: "Посилання скопійовано")
            })
        ]
        showWindow(page, title: "Поділитися")
    }
    deinit { renderTask?.cancel() }
}

private final class QRBackdropView: UIView {
    private let gradient = CAGradientLayer()
    private let pattern = CAShapeLayer()
    private var style = ProfileQRStyle()
    override init(frame: CGRect) {
        super.init(frame: frame); isUserInteractionEnabled = false
        gradient.startPoint = .zero; gradient.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(gradient); layer.addSublayer(pattern)
        pattern.fillColor = nil; pattern.strokeColor = UIColor.white.withAlphaComponent(0.09).cgColor; pattern.lineWidth = 1
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    func apply(_ style: ProfileQRStyle) {
        self.style = style
        CATransaction.begin(); CATransaction.setDisableActions(true)
        gradient.colors = style.colors.map(\.cgColor)
        pattern.strokeColor = style.textColor.withAlphaComponent(0.09).cgColor; updatePattern()
        CATransaction.commit()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        gradient.frame = bounds; pattern.frame = bounds; updatePattern()
        CATransaction.commit()
    }
    private func updatePattern() {
        let path = UIBezierPath(); let width = bounds.width, height = bounds.height
        guard width > 0, height > 0 else { return }
        switch style.pattern {
        case 1:
            for index in 1...8 { let radius = CGFloat(index) * width * 0.22; path.append(UIBezierPath(ovalIn: CGRect(x: -radius, y: height * 0.25 - radius, width: radius * 2, height: radius * 2))) }
        case 2:
            for index in 0..<12 {
                let y = CGFloat(index) * height / 10
                path.move(to: CGPoint(x: -20, y: y)); path.addCurve(to: CGPoint(x: width + 20, y: y + 100), controlPoint1: CGPoint(x: width * 0.3, y: y - 100), controlPoint2: CGPoint(x: width * 0.7, y: y + 150))
            }
        case 3:
            for x in stride(from: CGFloat(14), to: width, by: 26) { for y in stride(from: CGFloat(14), to: height, by: 26) { path.append(UIBezierPath(ovalIn: CGRect(x: x, y: y, width: 2, height: 2))) } }
        default: break
        }
        pattern.path = path.cgPath
    }
}

// The QR matrix comes from Core Image; decorations never enter its white quiet zone.
enum ProfileQRRenderer {
    private static let context = CIContext()
    static func code(profile: Profile, style: ProfileQRStyle) -> UIImage? {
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
        return UIGraphicsImageRenderer(size: CGSize(width: 900, height: 900), format: format).image { renderer in
            UIColor.white.setFill(); renderer.fill(CGRect(x: 0, y: 0, width: 900, height: 900))
            renderer.cgContext.interpolationQuality = .none
            qr.draw(in: CGRect(x: 90, y: 90, width: 720, height: 720))
        }
    }
    static func image(profile: Profile, style: ProfileQRStyle, code: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 900, height: 1600), format: format).image { renderer in
            let ctx = renderer.cgContext
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: style.colors.map(\.cgColor) as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 900, y: 1600), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            drawPattern(style.pattern, in: ctx)
            let panel = CGRect(x: 70, y: 420, width: 760, height: 760)
            ctx.saveGState(); UIBezierPath(roundedRect: panel, cornerRadius: 50).addClip()
            ctx.interpolationQuality = .none; code.draw(in: panel); ctx.restoreGState()
            drawText(profile.name, in: CGRect(x: 60, y: 1230, width: 780, height: 64), size: 42, weight: .bold, color: style.textColor)
            drawText("@" + profile.handle, in: CGRect(x: 60, y: 1304, width: 780, height: 44), size: 28, weight: .medium, color: style.textColor.withAlphaComponent(0.8))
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
