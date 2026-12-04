import UIKit

/// A small, compositor-driven particle field; no per-frame Swift work.
final class FounderAura: UIView {
    private let glow = CAGradientLayer()
    private let particles = CAEmitterLayer()
    private var playing = false
    override init(frame: CGRect) {
        super.init(frame: frame); isUserInteractionEnabled = false; clipsToBounds = true
        glow.type = .radial
        glow.colors = [UIColor(red: 1, green: 0.78, blue: 0.42, alpha: 0.15).cgColor, UIColor.clear.cgColor]
        glow.startPoint = CGPoint(x: 0.5, y: 0.65); glow.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(glow); layer.addSublayer(particles)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 6, height: 6)).image { _ in
            UIColor.white.setFill(); UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 4, height: 4)).fill()
        }
        let cell = CAEmitterCell(); cell.contents = image.cgImage
        cell.birthRate = 2; cell.lifetime = 8; cell.lifetimeRange = 2
        cell.velocity = 17; cell.velocityRange = 10; cell.emissionLongitude = -.pi / 2; cell.emissionRange = .pi / 3
        cell.scale = 0.55; cell.scaleRange = 0.3; cell.alphaSpeed = -0.1
        cell.color = UIColor(red: 1, green: 0.82, blue: 0.5, alpha: 0.8).cgColor
        particles.emitterCells = [cell]; particles.emitterShape = .line
        NotificationCenter.default.addObserver(self, selector: #selector(updateMotion), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        glow.frame = bounds; particles.frame = bounds
        particles.emitterPosition = CGPoint(x: bounds.midX, y: bounds.height * 0.86)
        particles.emitterSize = CGSize(width: bounds.width * 0.85, height: 1)
        CATransaction.commit()
    }
    func setPlaying(_ value: Bool) { playing = value; updateMotion() }
    @objc private func updateMotion() { particles.isHidden = !playing || UIAccessibility.isReduceMotionEnabled; particles.birthRate = particles.isHidden ? 0 : 1 }
}

@MainActor func founderBadge() -> UIView {
    var configuration = UIButton.Configuration.glass()
    configuration.title = L("Засновник Кадру"); configuration.image = AppSymbol.image("crown.fill")
    configuration.imagePadding = 6; configuration.cornerStyle = .capsule
    configuration.baseForegroundColor = UIColor(red: 1, green: 0.82, blue: 0.5, alpha: 1)
    configuration.contentInsets = .init(top: 6, leading: 12, bottom: 6, trailing: 12)
    let badge = UIButton(configuration: configuration); badge.isUserInteractionEnabled = false
    badge.accessibilityLabel = L("Засновник Кадру")
    let row = UIStackView(arrangedSubviews: [UIView(), badge, UIView()]); row.distribution = .equalCentering
    return row
}
