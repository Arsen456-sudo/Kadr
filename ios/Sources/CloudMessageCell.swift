import UIKit

final class CloudMessageCell: UITableViewCell {
    var representedID: UUID?
    var mediaTask: Task<Void, Never>?
    private let bubble = UIView()
    private let body = makeLabel(.body)
    private let quote = makeLabel(.caption1, color: .secondaryLabel)
    private let time = makeLabel(.caption2, color: .secondaryLabel)
    private let reactions = makeLabel(.subheadline)
    private let media = UIImageView()
    private let attachment = makeLabel(.subheadline)
    private var incoming: NSLayoutConstraint!
    private var outgoing: NSLayoutConstraint!

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none; backgroundColor = .clear; backgroundConfiguration = .clear()
        contentView.backgroundColor = .clear
        bubble.translatesAutoresizingMaskIntoConstraints = false
        bubble.layer.cornerRadius = 24; bubble.layer.cornerCurve = .continuous
        contentView.addSubview(bubble)
        body.numberOfLines = 0; quote.numberOfLines = 2; attachment.numberOfLines = 2
        time.textAlignment = .natural
        media.contentMode = .scaleAspectFill; media.clipsToBounds = true
        media.layer.cornerRadius = 16; media.layer.cornerCurve = .continuous
        media.backgroundColor = .tertiarySystemFill
        media.tintColor = .secondaryLabel
        let mediaHeight = media.heightAnchor.constraint(equalToConstant: 160); mediaHeight.priority = .init(999)
        let mediaWidth = media.widthAnchor.constraint(equalToConstant: 180); mediaWidth.priority = .init(999)
        NSLayoutConstraint.activate([mediaHeight, mediaWidth])
        let stack = UIStackView(arrangedSubviews: [quote, media, attachment, body, reactions, time])
        stack.axis = .vertical; stack.spacing = 6; stack.alignment = .fill
        stack.pin(to: bubble, insets: .init(top: 10, leading: 14, bottom: 9, trailing: 14))
        incoming = bubble.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16)
        outgoing = bubble.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16)
        incoming.isActive = true
        NSLayoutConstraint.activate([
            bubble.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            bubble.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            bubble.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 16),
            bubble.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -16),
            bubble.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: 0.82),
            bubble.widthAnchor.constraint(greaterThanOrEqualToConstant: 76)
        ])
        isAccessibilityElement = true
    }
    required init?(coder: NSCoder) { fatalError("Use init(style:reuseIdentifier:)") }

    func show(_ message: ChatMessage, mine: Bool, reply: String?, wallpaper: Bool) {
        mediaTask?.cancel(); representedID = message.id
        incoming.isActive = !mine; outgoing.isActive = mine
        bubble.backgroundColor = mine ? UIColor.kadrPeach.withAlphaComponent(wallpaper ? 0.92 : 0.22) : UIColor.secondarySystemGroupedBackground.withAlphaComponent(wallpaper ? 0.94 : 1)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor.kadrPeach.resolvedColor(with: traitCollection).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let brightAccent = red * 0.2126 + green * 0.7152 + blue * 0.0722 > 0.58
        body.textColor = mine && wallpaper ? (brightAccent ? .black : .white) : .label
        body.text = message.text; body.isHidden = message.text.isEmpty
        quote.text = reply.map { "↪ " + $0 }; quote.isHidden = reply == nil
        reactions.text = message.reactions?.values.sorted().joined(separator: " ")
        reactions.isHidden = reactions.text?.isEmpty != false
        time.text = message.createdAt.formatted(date: .omitted, time: .shortened) + (message.edited == true ? L(" · змінено") : "")
        time.textColor = mine && wallpaper ? body.textColor.withAlphaComponent(0.7) : .secondaryLabel
        attachment.textColor = body.textColor
        attachment.text = message.attachmentKind == "audio" ? L("▶ Голосове повідомлення") : message.attachmentKind == "file" ? L("↓ Відкрити файл") : message.postID != nil ? L("▶ Переглянути публікацію") : nil
        attachment.isHidden = attachment.text == nil
        media.isHidden = message.attachmentKind != "photo"
        media.image = nil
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
    func animateArrival() {
        bubble.alpha = 0
        bubble.transform = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(translationX: 0, y: 12).scaledBy(x: 0.97, y: 0.97)
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0.18 : 0.36, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.bubble.alpha = 1; self.bubble.transform = .identity
        }
    }
    override func prepareForReuse() {
        super.prepareForReuse(); mediaTask?.cancel(); mediaTask = nil; representedID = nil
        bubble.layer.removeAllAnimations(); bubble.transform = .identity; bubble.alpha = 1; media.image = nil
    }
    deinit { mediaTask?.cancel() }
}
