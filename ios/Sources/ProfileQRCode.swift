import UIKit
import CoreImage.CIFilterBuiltins

struct ProfileQRStyle: Codable, Equatable {
    var palette = 0
    var pattern = 0
    var roundedEyes = true
    var gradientStart: String? = nil
    var gradientEnd: String? = nil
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
        super.viewDidLoad(); title = L("QR-код")
        backdrop.pin(to: view); backdrop.apply(style)
        let appearance = UINavigationBarAppearance(); appearance.configureWithTransparentBackground()
        appearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        navigationItem.standardAppearance = appearance; navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance; navigationItem.largeTitleDisplayMode = .never

        preview.contentMode = .scaleAspectFit; preview.backgroundColor = .white
        preview.layer.cornerRadius = 24; preview.layer.cornerCurve = .continuous; preview.clipsToBounds = true
        preview.isAccessibilityElement = true; preview.accessibilityLabel = L("QR-код профілю @%1$@", profile.handle)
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
            dockButton(L("Фон"), symbol: "paintpalette", action: { [weak self] in self?.showBackgroundOptions() }),
            dockButton(L("Код"), symbol: "qrcode", action: { [weak self] in self?.showCodeOptions() }),
            dockButton(L("Поділитися"), symbol: "square.and.arrow.up", action: { [weak self] in self?.showShareOptions() })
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
        page.content.addArrangedSubview(makeLabel(.headline, text: L("Палітра")))
        let grid = UIStackView(); grid.axis = .vertical; grid.spacing = 8
        let columns = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 2 : 3
        let available = ProfileQRStyle.paletteNames.indices.filter { index in
            index < 12 ? AppGovernance.shared.allowed("qr_palette", String(index)) : AppGovernance.shared.allowed("seasonal", ["winter","spring","summer","autumn"][index-12])
        }
        for start in stride(from: 0, to: available.count, by: columns) {
            let row = UIStackView(); row.distribution = .fillEqually; row.spacing = 8
            for slot in start..<min(start + columns, available.count) {
                let index = available[slot]
                let button = textButton(ProfileQRStyle.paletteNames[index]) { }
                button.tag = index; button.isSelected = style.palette == index && style.gradientStart == nil && style.gradientEnd == nil
                button.configuration?.buttonSize = .medium
                button.configuration?.baseBackgroundColor = ProfileQRStyle.palettes[index].start
                button.configuration?.baseForegroundColor = .white
                button.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                    var result = attributes; result.font = .preferredFont(forTextStyle: .footnote); return result
                }
                button.addAction(UIAction { [weak self, weak grid] _ in
                    guard let self else { return }; self.style.palette = index; self.style.gradientStart = nil; self.style.gradientEnd = nil; self.saveStyle()
                    for case let row as UIStackView in grid?.arrangedSubviews ?? [] {
                        for case let choice as UIButton in row.arrangedSubviews { choice.isSelected = choice.tag == index }
                    }
                }, for: .primaryActionTriggered)
                row.addArrangedSubview(button)
            }
            if row.arrangedSubviews.count < columns { row.addArrangedSubview(UIView()) }
            grid.addArrangedSubview(row)
        }
        page.content.addArrangedSubview(grid)
        let colors = UIStackView(arrangedSubviews: [
            textButton(L("Перший колір"), symbol: "circle.lefthalf.filled") { [weak self, weak page] in self?.chooseColor(0, from: page) },
            textButton(L("Другий колір"), symbol: "circle.righthalf.filled") { [weak self, weak page] in self?.chooseColor(1, from: page) }
        ])
        colors.spacing = 10; colors.distribution = .fillEqually; page.content.addArrangedSubview(colors)
        let pattern = textButton(ProfileQRStyle.patternNames[min(max(style.pattern, 0), ProfileQRStyle.patternNames.count - 1)], symbol: "circle.hexagongrid") { }
        pattern.accessibilityLabel = L("Візерунок фону")
        pattern.menu = patternMenu(for: pattern); pattern.showsMenuAsPrimaryAction = true
        page.content.addArrangedSubview(makeLabel(.headline, text: L("Візерунок"))); page.content.addArrangedSubview(pattern)
        showWindow(page, title: L("Фон QR-коду"))
    }
    private func patternMenu(for button: UIButton) -> UIMenu {
        UIMenu(title: L("Візерунок"), options: .singleSelection, children: ProfileQRStyle.patternNames.enumerated().filter { AppGovernance.shared.allowed("qr_pattern", String($0.offset)) }.map { index, name in
            UIAction(title: name, state: style.pattern == index ? .on : .off) { [weak self, weak button] _ in
                guard let self, let button else { return }; self.style.pattern = index; self.saveStyle()
                button.configuration?.title = name; button.menu = self.patternMenu(for: button)
            }
        })
    }
    private func showCodeOptions() {
        let page = FormController(); page.loadViewIfNeeded()
        let markers = UISwitch(); markers.isOn = style.roundedEyes
        markers.accessibilityLabel = L("Заокруглені маркери QR-коду")
        markers.addAction(UIAction { [weak self, weak markers] _ in
            guard let self, let markers else { return }; self.style.roundedEyes = markers.isOn
            self.saveStyle(); self.renderCode()
        }, for: .valueChanged)
        let row = UIStackView(arrangedSubviews: [makeLabel(.body, text: L("Заокруглені маркери")), markers]); row.alignment = .center; row.spacing = 12
        page.content.addArrangedSubview(row)
        page.content.addArrangedSubview(makeLabel(.subheadline, text: L("Код залишається контрастним на білому тлі. Колір та візерунки змінюють фон навколо нього."), color: .secondaryLabel))
        showWindow(page, title: L("Вигляд коду"))
    }
    private func chooseColor(_ index: Int, from presenter: UIViewController?) {
        guard let presenter else { return }; editingColor = index
        let picker = UIColorPickerViewController(); picker.delegate = self; picker.supportsAlpha = false
        picker.selectedColor = style.colors[index]; picker.title = index == 0 ? L("Перший колір") : L("Другий колір")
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
            if image == nil { (self.presentedViewController ?? self).showMessage(L("Не вдалося створити QR-код. Спробуй ще раз.")) }
        }
    }
    private func showShareOptions() {
        let page = ActionListController(L("Поділитися"))
        page.rows = [
            StudioRow(title: L("Надіслати QR-код"), detail: L("Зображення з твоїм оформленням"), icon: "square.and.arrow.up", action: { [weak self, weak page] in
                guard let self, let page, let code = self.preview.image else { return }
                let image = ProfileQRRenderer.image(profile: self.profile, style: self.style, code: code)
                let share = UIActivityViewController(activityItems: [image], applicationActivities: nil)
                share.popoverPresentationController?.sourceView = page.view
                share.popoverPresentationController?.sourceRect = CGRect(x: page.view.bounds.midX, y: page.view.bounds.midY, width: 1, height: 1)
                page.present(share, animated: true)
            }),
            StudioRow(title: L("Скопіювати посилання"), icon: "link", action: { [weak self, weak page] in
                guard let self else { return }; UIPasteboard.general.string = "kadr://profile/\(self.profile.handle)"
                page?.dismiss(animated: true)
                UIAccessibility.post(notification: .announcement, argument: L("Посилання скопійовано"))
            })
        ]
        showWindow(page, title: L("Поділитися"))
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
        let path = QRBackgroundPattern.path(style.pattern, size: bounds.size)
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
            drawPattern(style, in: ctx)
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
    private static func drawPattern(_ style: ProfileQRStyle, in ctx: CGContext) {
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.setStrokeColor(style.textColor.withAlphaComponent(0.10).cgColor); ctx.setLineWidth(900 / 390)
        ctx.addPath(QRBackgroundPattern.path(style.pattern, size: CGSize(width: 900, height: 1600)).cgPath); ctx.strokePath()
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
