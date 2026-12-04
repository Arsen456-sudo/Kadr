import UIKit

final class ChatComposerTextView: UITextView {
    private let hint = UILabel()
    private var measuredHeight: NSLayoutConstraint!
    var placeholder: String? { didSet { hint.text = placeholder; updateMetrics() } }
    var isEnabled: Bool { get { isEditable } set { isEditable = newValue } }
    override var text: String! { didSet { updateMetrics() } }
    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        backgroundColor = .clear; textContainerInset = .zero
        self.textContainer.lineFragmentPadding = 0
        isScrollEnabled = false; showsVerticalScrollIndicator = false
        font = .preferredFont(forTextStyle: .body); adjustsFontForContentSizeCategory = true
        hint.font = font; hint.textColor = .placeholderText; hint.isUserInteractionEnabled = false
        hint.translatesAutoresizingMaskIntoConstraints = false; addSubview(hint)
        NSLayoutConstraint.activate([hint.leadingAnchor.constraint(equalTo: leadingAnchor), hint.topAnchor.constraint(equalTo: topAnchor), hint.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor)])
        measuredHeight = heightAnchor.constraint(equalToConstant: 26); measuredHeight.priority = .init(999); measuredHeight.isActive = true
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:textContainer:)") }
    override func layoutSubviews() { super.layoutSubviews(); updateMetrics() }
    @discardableResult func updateMetrics() -> Bool {
        guard measuredHeight != nil else { return false }
        hint.isHidden = !(text ?? "").isEmpty; hint.font = font
        guard bounds.width > 0 else { return false }
        let natural = ceil(sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude)).height)
        let height = min(138, max(26, natural))
        if isScrollEnabled != (natural > 138) { isScrollEnabled = natural > 138 }
        let changed = abs(measuredHeight.constant - height) > 0.5
        if changed { measuredHeight.constant = height }
        return changed || abs(bounds.height - height) > 0.5
    }
}
