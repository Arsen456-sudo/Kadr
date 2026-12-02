import UIKit

final class CloudMessageCell: UITableViewCell {
    var representedID: UUID?
    var mediaTask: Task<Void, Never>?
    private let bubble = UIView()
    private let shape = CAShapeLayer()
    private var isOutgoing = false
    private let body = makeLabel(.body)
    private let quote = makeLabel(.caption1, color: .secondaryLabel)
    private let time = makeLabel(.caption2, color: .secondaryLabel)
    private let reactions = makeLabel(.subheadline)
    private let media = UIImageView()
    private let attachment = makeLabel(.subheadline)
    private let sent = UIImageView(image: AppSymbol.image("checkmark"))
    private let textAndTime = UIStackView()
    private let metadata = UIStackView()
    private var incoming: NSLayoutConstraint!
    private var outgoing: NSLayoutConstraint!

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none; backgroundColor = .clear; backgroundConfiguration = .clear()
        contentView.backgroundColor = .clear
        bubble.translatesAutoresizingMaskIntoConstraints = false
        bubble.layer.addSublayer(shape)
        contentView.addSubview(bubble)
        body.numberOfLines = 0; quote.numberOfLines = 2; attachment.numberOfLines = 2
        body.font = .preferredFont(forTextStyle: .body)
        time.font = .preferredFont(forTextStyle: .caption2); time.numberOfLines = 1; time.textAlignment = .right
        time.setContentCompressionResistancePriority(.required, for: .horizontal)
        sent.contentMode = .scaleAspectFit
        sent.translatesAutoresizingMaskIntoConstraints = false
        let sentWidth = sent.widthAnchor.constraint(equalToConstant: 12); sentWidth.priority = .init(999)
        NSLayoutConstraint.activate([sentWidth, sent.heightAnchor.constraint(equalToConstant: 12)])
        metadata.addArrangedSubview(time); metadata.addArrangedSubview(sent)
        metadata.spacing = 3; metadata.alignment = .center
        metadata.setContentHuggingPriority(.required, for: .horizontal)
        textAndTime.addArrangedSubview(body); textAndTime.addArrangedSubview(metadata)
        textAndTime.spacing = 8; textAndTime.alignment = .bottom
        media.contentMode = .scaleAspectFill; media.clipsToBounds = true
        media.layer.cornerRadius = 16; media.layer.cornerCurve = .continuous
        media.backgroundColor = .tertiarySystemFill
        media.tintColor = .secondaryLabel
        let mediaHeight = media.heightAnchor.constraint(equalToConstant: 160); mediaHeight.priority = .init(999)
        let mediaWidth = media.widthAnchor.constraint(equalToConstant: 180); mediaWidth.priority = .init(999)
        NSLayoutConstraint.activate([mediaHeight, mediaWidth])
        let stack = UIStackView(arrangedSubviews: [quote, media, attachment, textAndTime, reactions])
        stack.axis = .vertical; stack.spacing = 6; stack.alignment = .fill
        stack.pin(to: bubble, insets: .init(top: 10, leading: 14, bottom: 10, trailing: 18))
        incoming = bubble.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12)
        outgoing = bubble.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12)
        incoming.isActive = true
        NSLayoutConstraint.activate([
            bubble.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 3),
            bubble.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -3),
            bubble.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 12),
            bubble.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -12),
            bubble.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: 0.82),
            bubble.widthAnchor.constraint(greaterThanOrEqualToConstant: 76)
        ])
        isAccessibilityElement = true
    }
    required init?(coder: NSCoder) { fatalError("Use init(style:reuseIdentifier:)") }

    func show(_ message: ChatMessage, mine: Bool, reply: String?, wallpaper: Bool) {
        mediaTask?.cancel(); representedID = message.id
        incoming.isActive = !mine; outgoing.isActive = mine
        isOutgoing = mine
        bubble.backgroundColor = .clear
        shape.fillColor = (mine ? UIColor.kadrPeach : UIColor.secondarySystemGroupedBackground).resolvedColor(with: traitCollection).cgColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor.kadrPeach.resolvedColor(with: traitCollection).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let brightAccent = red * 0.2126 + green * 0.7152 + blue * 0.0722 > 0.58
        body.textColor = mine ? (brightAccent ? .black : .white) : .label
        body.text = message.text; body.isHidden = message.text.isEmpty
        quote.text = reply.map { "↪ " + $0 }; quote.isHidden = reply == nil
        reactions.text = message.reactions?.values.sorted().joined(separator: " ")
        reactions.isHidden = reactions.text?.isEmpty != false
        time.text = message.createdAt.formatted(date: .omitted, time: .shortened) + (message.edited == true ? L(" · змінено") : "")
        time.textColor = mine ? body.textColor.withAlphaComponent(0.68) : .secondaryLabel
        sent.isHidden = !mine; sent.tintColor = time.textColor
        quote.textColor = time.textColor
        attachment.textColor = body.textColor
        attachment.text = message.attachmentKind == "audio" ? L("▶ Голосове повідомлення") : message.attachmentKind == "file" ? L("↓ Відкрити файл") : message.postID != nil ? L("▶ Переглянути публікацію") : nil
        attachment.isHidden = attachment.text == nil
        media.isHidden = message.attachmentKind != "photo"
        media.image = nil
        let available = (window?.bounds.width ?? UIScreen.main.bounds.width) * 0.82 - 32
        let textWidth = (message.text as NSString).size(withAttributes: [.font: body.font ?? UIFont.preferredFont(forTextStyle: .body)]).width
        let timeWidth = ((time.text ?? "") as NSString).size(withAttributes: [.font: time.font ?? UIFont.preferredFont(forTextStyle: .caption2)]).width + (mine ? 15 : 0)
        let inline = !message.text.contains("\n") && textWidth + timeWidth + 8 <= available
        textAndTime.axis = inline ? .horizontal : .vertical
        textAndTime.alignment = inline ? .bottom : .trailing
        body.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setNeedsLayout()
        if message.attachmentKind == "photo", let file = message.attachmentFile {
            let local = LocalStore.directory.appendingPathComponent(file)
            let url = FileManager.default.fileExists(atPath: local.path) ? local : message.attachmentRemoteURL
            if let url {
                mediaTask = Task { [weak self] in
                    let image = await PhotoLoader.image(url, maxPixel: 600)
                    guard !Task.isCancelled, self?.representedID == message.id else { return }
                    self?.media.image = image
                }
            }
        }
        accessibilityLabel = [reply.map { L("Відповідь: ") + $0 }, message.text, attachment.text, reactions.text, time.text].compactMap { $0 }.joined(separator: ", ")
        bubble.transform = .identity; bubble.alpha = 1
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bubble.bounds.width, height = bubble.bounds.height
        guard width > 8, height > 8 else { return }
        let path = UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: width - 6, height: height), cornerRadius: min(23, height / 2))
        let tail = UIBezierPath()
        tail.move(to: CGPoint(x: width - 17, y: height - 19))
        tail.addCurve(to: CGPoint(x: width, y: height - 1), controlPoint1: CGPoint(x: width - 8, y: height - 12), controlPoint2: CGPoint(x: width - 10, y: height - 5))
        tail.addQuadCurve(to: CGPoint(x: width - 24, y: height - 5), controlPoint: CGPoint(x: width - 10, y: height + 1))
        tail.close(); path.append(tail)
        if !isOutgoing { path.apply(CGAffineTransform(translationX: width, y: 0).scaledBy(x: -1, y: 1)) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shape.frame = bubble.bounds; shape.path = path.cgPath
        CATransaction.commit()
    }
    func animateArrival() {
        bubble.alpha = 0
        bubble.transform = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(translationX: 0, y: 16).scaledBy(x: 0.94, y: 0.94)
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0.18 : 0.4, delay: 0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.bubble.alpha = 1; self.bubble.transform = .identity
        }
    }
    override func prepareForReuse() {
        super.prepareForReuse(); mediaTask?.cancel(); mediaTask = nil; representedID = nil
        bubble.layer.removeAllAnimations(); bubble.transform = .identity; bubble.alpha = 1; media.image = nil
    }
    deinit { mediaTask?.cancel() }
}
