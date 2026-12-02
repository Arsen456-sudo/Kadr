import UIKit

/// A fixed circular control: one glass surface and a separately clipped portrait.
final class ChatAvatarButton: UIButton {
    private let glass: UIVisualEffectView
    private let portrait = UIImageView()
    private let diameter: CGFloat = 44
    private let portraitInset: CGFloat = 2

    override init(frame: CGRect) {
        let effect = UIGlassEffect(style: .regular)
        effect.isInteractive = false
        glass = UIVisualEffectView(effect: effect)
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        // No UIButton configuration/background: the glass below is the only surface.
        configuration = nil
        clipsToBounds = true
        layer.cornerCurve = .circular
        glass.isUserInteractionEnabled = false
        glass.cornerConfiguration = .capsule()
        glass.clipsToBounds = true
        addSubview(glass)
        portrait.isUserInteractionEnabled = false
        portrait.isAccessibilityElement = false
        portrait.clipsToBounds = true
        portrait.layer.cornerCurve = .circular
        addSubview(portrait)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: diameter),
            heightAnchor.constraint(equalToConstant: diameter)
        ])
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override var intrinsicContentSize: CGSize { CGSize(width: diameter, height: diameter) }

    func setAvatar(_ image: UIImage?, fallback: String = "person.fill") {
        portrait.contentMode = image == nil ? .center : .scaleAspectFill
        portrait.tintColor = .label
        portrait.image = image ?? AppSymbol.image(fallback, withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .medium))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(bounds.width, bounds.height)
        let circle = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        layer.cornerRadius = side / 2
        glass.frame = circle
        portrait.frame = circle.insetBy(dx: portraitInset, dy: portraitInset)
        portrait.layer.cornerRadius = portrait.bounds.width / 2
    }

    override var isHighlighted: Bool {
        didSet { portrait.alpha = isHighlighted ? 0.82 : 1 }
    }
}
