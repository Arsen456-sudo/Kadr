import UIKit

final class CloudMessageCell: UITableViewCell {
    private(set) var representedID: UUID?
    var onReaction: ((String) -> Void)?
    var onOpen: (() -> Void)?
    private var quickReactionAvailable = false
    private var dateHeight: NSLayoutConstraint!
    private var mediaTask: Task<Void, Never>?
    private let bubble = UIView()
    private let body = makeLabel(.body)
    private let quote = makeLabel(.caption1)
    private let quoteHost = UIView()
    private let quoteLine = UIView()
    private let time = makeLabel(.caption2)
    private let edited = UIImageView(image: AppSymbol.image("pencil"))
    private let sent = UIImageView(image: AppSymbol.image("checkmark"))
    private let metadata = UIStackView()
    private let metadataHost = UIView()
    private let textFlow = UIStackView()
    private let media = UIImageView()
    private let attachment = makeLabel(.subheadline)
    private let attachmentIcon = UIImageView()
    private let attachmentRow = UIStackView()
    private let content = UIStackView()
    private let reactions = UIStackView()
    private let dateHost = UIView()
    private let dateChip = UIView()
    private let dateText = makeLabel(.caption2)
    private var bubbleWidth: NSLayoutConstraint!
    private var inlineMetadataWidth: NSLayoutConstraint!
    private var mediaHeight: NSLayoutConstraint!
    private var reactionHeight: NSLayoutConstraint!
    private var reactionGap: NSLayoutConstraint!
    private var incoming: NSLayoutConstraint!
    private var outgoing: NSLayoutConstraint!
    private var reactionLeading: NSLayoutConstraint!
    private var reactionTrailing: NSLayoutConstraint!
    private var outerTop: NSLayoutConstraint!
    private var outgoingMessage = false
    private var reactionMaximumWidth: CGFloat = 300
    private var currentPalette: ChatPalette?
    private var sourceID: String?
    private let doubleTap = UITapGestureRecognizer()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none; backgroundColor = .clear; backgroundConfiguration = .clear()
        contentView.backgroundColor = .clear
        bubble.layer.cornerCurve = .continuous; bubble.layer.borderWidth = 1 / max(1, traitCollection.displayScale)
        bubble.translatesAutoresizingMaskIntoConstraints = false
        body.numberOfLines = 0; quote.numberOfLines = 2; attachment.numberOfLines = 2
        body.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        time.setContentCompressionResistancePriority(.required, for: .horizontal)
        metadata.addArrangedSubview(time); metadata.addArrangedSubview(edited); metadata.addArrangedSubview(sent)
        metadata.spacing = 4; metadata.alignment = .center
        metadata.translatesAutoresizingMaskIntoConstraints = false; metadataHost.addSubview(metadata)
        NSLayoutConstraint.activate([metadata.topAnchor.constraint(equalTo: metadataHost.topAnchor), metadata.bottomAnchor.constraint(equalTo: metadataHost.bottomAnchor), metadata.trailingAnchor.constraint(equalTo: metadataHost.trailingAnchor), metadata.leadingAnchor.constraint(greaterThanOrEqualTo: metadataHost.leadingAnchor)])
        inlineMetadataWidth = metadataHost.widthAnchor.constraint(equalTo: metadata.widthAnchor)
        for icon in [edited, sent] {
            icon.contentMode = .scaleAspectFit; icon.translatesAutoresizingMaskIntoConstraints = false
            let width = icon.widthAnchor.constraint(equalToConstant: 11); width.priority = .init(999)
            NSLayoutConstraint.activate([width, icon.heightAnchor.constraint(equalToConstant: 11)])
        }
        textFlow.addArrangedSubview(body); textFlow.addArrangedSubview(metadataHost)
        textFlow.spacing = 4
        quoteHost.layer.cornerRadius = 8; quoteHost.clipsToBounds = true
        quote.pin(to: quoteHost, insets: .init(top: 7, leading: 12, bottom: 7, trailing: 9))
        quoteLine.translatesAutoresizingMaskIntoConstraints = false; quoteHost.addSubview(quoteLine)
        NSLayoutConstraint.activate([quoteLine.leadingAnchor.constraint(equalTo: quoteHost.leadingAnchor), quoteLine.topAnchor.constraint(equalTo: quoteHost.topAnchor), quoteLine.bottomAnchor.constraint(equalTo: quoteHost.bottomAnchor), quoteLine.widthAnchor.constraint(equalToConstant: 3)])
        media.contentMode = .scaleAspectFill; media.clipsToBounds = true
        media.layer.cornerRadius = 10; media.layer.cornerCurve = .continuous
        mediaHeight = media.heightAnchor.constraint(equalToConstant: 176); mediaHeight.priority = .init(999); mediaHeight.isActive = true
        attachmentIcon.translatesAutoresizingMaskIntoConstraints = false; attachmentIcon.contentMode = .scaleAspectFit
        NSLayoutConstraint.activate([attachmentIcon.widthAnchor.constraint(equalToConstant: 26), attachmentIcon.heightAnchor.constraint(equalToConstant: 30)])
        attachmentRow.addArrangedSubview(attachmentIcon); attachmentRow.addArrangedSubview(attachment)
        attachmentRow.spacing = 10; attachmentRow.alignment = .center
        for item in [quoteHost, media, attachmentRow, textFlow] { content.addArrangedSubview(item) }
        content.axis = .vertical; content.spacing = 8; content.alignment = .fill
        content.pin(to: bubble, insets: .init(top: 10, leading: 13, bottom: 10, trailing: 13))
        reactions.axis = .vertical; reactions.spacing = 4; reactions.alignment = .leading; reactions.translatesAutoresizingMaskIntoConstraints = false
        let messageHost = UIView(); messageHost.addSubview(bubble); messageHost.addSubview(reactions)
        bubbleWidth = bubble.widthAnchor.constraint(equalToConstant: 90)
        incoming = bubble.leadingAnchor.constraint(equalTo: messageHost.safeAreaLayoutGuide.leadingAnchor, constant: 16)
        outgoing = bubble.trailingAnchor.constraint(equalTo: messageHost.safeAreaLayoutGuide.trailingAnchor, constant: -16)
        reactionLeading = reactions.leadingAnchor.constraint(equalTo: bubble.leadingAnchor)
        reactionTrailing = reactions.trailingAnchor.constraint(equalTo: bubble.trailingAnchor)
        incoming.isActive = true; reactionLeading.isActive = true
        reactionGap = reactions.topAnchor.constraint(equalTo: bubble.bottomAnchor, constant: 0)
        reactionHeight = reactions.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([bubbleWidth, bubble.topAnchor.constraint(equalTo: messageHost.topAnchor),
            bubble.leadingAnchor.constraint(greaterThanOrEqualTo: messageHost.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            bubble.trailingAnchor.constraint(lessThanOrEqualTo: messageHost.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            reactionGap, reactionHeight, reactions.bottomAnchor.constraint(equalTo: messageHost.bottomAnchor)])
        dateChip.layer.cornerRadius = 10; dateChip.layer.cornerCurve = .continuous
        dateText.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption2).pointSize, weight: .medium)
        dateText.pin(to: dateChip, insets: .init(top: 4, leading: 10, bottom: 4, trailing: 10))
        dateChip.translatesAutoresizingMaskIntoConstraints = false; dateHost.addSubview(dateChip)
        dateHeight = dateHost.heightAnchor.constraint(equalToConstant: 40); dateHeight.priority = .init(999)
        NSLayoutConstraint.activate([dateHeight, dateChip.centerXAnchor.constraint(equalTo: dateHost.centerXAnchor), dateChip.centerYAnchor.constraint(equalTo: dateHost.centerYAnchor)])
        let outer = UIStackView(arrangedSubviews: [dateHost, messageHost]); outer.axis = .vertical; outer.spacing = 0
        outer.translatesAutoresizingMaskIntoConstraints = false; contentView.addSubview(outer)
        outerTop = outer.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8)
        NSLayoutConstraint.activate([outerTop, outer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor), outer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor), outer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -3)])
        doubleTap.numberOfTapsRequired = 2; doubleTap.addTarget(self, action: #selector(quickReaction))
        bubble.addGestureRecognizer(doubleTap)
        let tap = UITapGestureRecognizer(target: self, action: #selector(openBubble)); tap.require(toFail: doubleTap)
        bubble.addGestureRecognizer(tap)
        isAccessibilityElement = true
    }
    required init?(coder: NSCoder) { fatalError("Use init(style:reuseIdentifier:)") }

    func show(_ message: ChatMessage, mine: Bool, reply: String?, palette: ChatPalette, context: ChatRowContext, accountID: UUID?, availableWidth: CGFloat, loadMedia: Bool = true) {
        let sameMessage = representedID == message.id
        representedID = message.id; outgoingMessage = mine
        NSLayoutConstraint.deactivate([incoming, outgoing, reactionLeading, reactionTrailing])
        NSLayoutConstraint.activate(mine ? [outgoing, reactionTrailing] : [incoming, reactionLeading])
        reactions.alignment = mine ? .trailing : .leading
        reactionMaximumWidth = max(70, availableWidth - 32)
        outerTop.constant = context.startsRun ? 9 : 2
        dateHost.isHidden = context.dayTitle == nil; dateText.text = context.dayTitle
        dateText.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption2).pointSize, weight: .medium)
        dateHeight.constant = max(40, (dateText.font?.lineHeight ?? 16) + 16)
        let font = UIFont.preferredFont(forTextStyle: .body)
        body.font = font; body.adjustsFontForContentSizeCategory = true
        time.font = .preferredFont(forTextStyle: .caption2)
        time.text = message.createdAt.formatted(date: .omitted, time: .shortened)
        sent.isHidden = !mine; edited.isHidden = message.edited != true
        quote.text = reply; quoteHost.isHidden = reply == nil
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 2; paragraph.lineBreakMode = .byWordWrapping
        body.attributedText = NSAttributedString(string: message.text, attributes: [.font: font, .paragraphStyle: paragraph])
        body.isHidden = message.text.isEmpty
        attachment.text = message.attachmentKind == "audio" ? L("Голосове повідомлення") : message.attachmentKind == "file" ? L("Відкрити файл") : message.postID != nil ? L("Переглянути публікацію") : nil
        attachmentIcon.image = AppSymbol.image(message.attachmentKind == "audio" ? "waveform" : message.postID != nil ? "play.rectangle" : "doc")
        attachmentRow.isHidden = attachment.text == nil
        media.isHidden = message.attachmentKind != "photo"
        let maximum = max(70, min(420, min(availableWidth - 32, availableWidth * 0.82)))
        let maximumText = maximum - 26
        let footerWidth = ceil(metadata.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width)
        let naturalWidth = ceil((message.text as NSString).size(withAttributes: [.font: font]).width)
        let inline = !message.text.isEmpty && !message.text.contains("\n") && media.isHidden && quoteHost.isHidden && attachmentRow.isHidden && naturalWidth + footerWidth + 8 <= maximumText
        inlineMetadataWidth.isActive = inline
        textFlow.axis = inline ? .horizontal : .vertical
        textFlow.alignment = inline ? .bottom : .fill; textFlow.spacing = inline ? 8 : 4
        let measured = body.attributedText?.boundingRect(with: CGSize(width: maximumText, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).width ?? 0
        var width = inline ? naturalWidth + footerWidth + 8 : max(ceil(measured), footerWidth)
        if !quoteHost.isHidden { width = max(width, min(maximumText, ceil(((quote.text ?? "") as NSString).size(withAttributes: [.font: quote.font ?? font]).width) + 21)) }
        if !media.isHidden { width = max(width, min(240, maximumText)) }
        if !attachmentRow.isHidden { width = max(width, min(220, maximumText)) }
        bubbleWidth.constant = min(maximum, max(70, width + 26))
        body.preferredMaxLayoutWidth = bubbleWidth.constant - 26
        quote.preferredMaxLayoutWidth = max(20, bubbleWidth.constant - 47)
        bubble.layer.cornerRadius = inline ? 18 : 14
        if loadMedia { configureReactions(message, accountID: accountID, palette: palette) }
        else { configureReactionGeometry(message) }
        applyPalette(palette)
        let resource = message.attachmentFile.map { $0 + (message.attachmentRemoteURL?.absoluteString ?? "") }
        if !sameMessage || sourceID != resource {
            mediaTask?.cancel(); sourceID = resource; media.image = nil
            if loadMedia, !media.isHidden, let file = message.attachmentFile {
                let local = LocalStore.directory.appendingPathComponent(file)
                if let url = FileManager.default.fileExists(atPath: local.path) ? local : message.attachmentRemoteURL {
                    mediaTask = Task { [weak self] in
                        let image = await PhotoLoader.image(url, maxPixel: 720)
                        guard !Task.isCancelled, self?.representedID == message.id else { return }; self?.media.image = image
                    }
                }
            }
        }
        quickReactionAvailable = message.attachmentFile == nil && message.postID == nil
        doubleTap.isEnabled = quickReactionAvailable
        let reactionDescription = ChatReactions.groups(message.reactions).map { $0.emoji + " " + String($0.count) }.joined(separator: ", ")
        let accessibilityParts: [String?] = [context.dayTitle, reply.map { L("Відповідь: ") + $0 }, message.text, attachment.text, time.text, message.edited == true ? L(" · змінено") : nil, reactionDescription]
        accessibilityLabel = accessibilityParts.compactMap { $0 }.joined(separator: ", ")
        if loadMedia { accessibilityCustomActions = ChatReactions.primary.map { emoji in UIAccessibilityCustomAction(name: emoji) { [weak self] _ in self?.onReaction?(emoji); return true } } }
        if !sameMessage { bubble.transform = .identity; bubble.alpha = 1 }
    }
    func applyPalette(_ palette: ChatPalette) {
        currentPalette = palette
        let ink = outgoingMessage ? palette.outgoingText : palette.incomingText
        bubble.backgroundColor = outgoingMessage ? palette.outgoing : palette.incoming
        bubble.layer.borderColor = palette.border.cgColor
        body.textColor = ink; time.textColor = ink.withAlphaComponent(traitCollection.accessibilityContrast == .high ? 1 : 0.85)
        sent.tintColor = time.textColor; edited.tintColor = time.textColor
        quote.textColor = ink; quoteHost.backgroundColor = ink.withAlphaComponent(0.065); quoteLine.backgroundColor = ink.withAlphaComponent(0.5)
        attachment.textColor = ink; attachmentIcon.tintColor = ink
        media.backgroundColor = ink.withAlphaComponent(0.08)
        dateChip.backgroundColor = palette.incoming.withAlphaComponent(0.94); dateText.textColor = palette.incomingText
        for case let row as UIStackView in reactions.arrangedSubviews {
            for case let button as UIButton in row.arrangedSubviews { button.configuration?.baseForegroundColor = button.isSelected ? palette.tint : palette.incomingText }
        }
    }
    private func configureReactions(_ message: ChatMessage, accountID: UUID?, palette: ChatPalette) {
        reactions.arrangedSubviews.forEach { reactions.removeArrangedSubview($0); $0.removeFromSuperview() }
        let normalized = ChatReactions.normalized(message.reactions), selected = accountID.flatMap { normalized[$0.uuidString] }
        let rows = reactionRows(message)
        configureReactionGeometry(message)
        for groups in rows {
          let row = UIStackView(); row.spacing = 5; row.alignment = .center
          reactions.addArrangedSubview(row)
          for group in groups {
            var configuration = UIButton.Configuration.glass()
            configuration.title = group.emoji + " " + group.count.formatted(); configuration.cornerStyle = .capsule
            configuration.contentInsets = .init(top: 3, leading: 9, bottom: 3, trailing: 9)
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { value in var value = value; value.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .medium); return value }
            let button = UIButton(configuration: configuration); button.isSelected = selected == group.emoji
            button.accessibilityLabel = group.emoji + " · " + group.count.formatted()
            button.addAction(UIAction { [weak self] _ in self?.onReaction?(group.emoji) }, for: .primaryActionTriggered)
            row.addArrangedSubview(button)
          }
        }
    }
    private func reactionRows(_ message: ChatMessage) -> [[(emoji: String, count: Int)]] {
        let font = UIFont.systemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .medium)
        var rows: [[(emoji: String, count: Int)]] = []; var row: [(emoji: String, count: Int)] = []; var width: CGFloat = 0
        for group in ChatReactions.groups(message.reactions) {
            let label = group.emoji + " " + group.count.formatted()
            let itemWidth = ceil((label as NSString).size(withAttributes: [.font: font]).width) + 18
            if !row.isEmpty && width + 5 + itemWidth > reactionMaximumWidth { rows.append(row); row = []; width = 0 }
            width += (row.isEmpty ? 0 : 5) + itemWidth; row.append(group)
        }
        if !row.isEmpty { rows.append(row) }; return rows
    }
    private func configureReactionGeometry(_ message: ChatMessage) {
        let count = reactionRows(message).count, empty = count == 0
        reactions.isHidden = empty
        let chipHeight = max(29, ceil(UIFont.preferredFont(forTextStyle: .caption1).lineHeight) + 8)
        reactionHeight.constant = empty ? 0 : CGFloat(count) * chipHeight + CGFloat(count - 1) * 4
        reactionGap.constant = empty ? 0 : 4
    }
    func setReactionsEnabled(_ enabled: Bool) {
        for case let row as UIStackView in reactions.arrangedSubviews {
            for case let button as UIButton in row.arrangedSubviews { button.isEnabled = enabled }
        }
        doubleTap.isEnabled = enabled && quickReactionAvailable
    }
    @objc private func openBubble() { onOpen?() }
    override func accessibilityActivate() -> Bool { guard let onOpen else { return false }; onOpen(); return true }
    @objc private func quickReaction() { onReaction?("❤️") }
    func measuredHeight(width: CGFloat) -> CGFloat { ceil(contentView.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height) }
    func contextPreview() -> UITargetedPreview {
        let parameters = UIPreviewParameters(); parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(roundedRect: bubble.bounds, cornerRadius: bubble.layer.cornerRadius)
        return UITargetedPreview(view: bubble, parameters: parameters)
    }
    func animateArrival() {
        bubble.alpha = 0; bubble.transform = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(translationX: outgoingMessage ? 8 : -8, y: 5)
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0.16 : 0.25, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseOut]) { self.bubble.alpha = 1; self.bubble.transform = .identity }
    }
    override func prepareForReuse() {
        super.prepareForReuse(); mediaTask?.cancel(); mediaTask = nil; representedID = nil; sourceID = nil; onReaction = nil; onOpen = nil
        bubble.layer.removeAllAnimations(); bubble.transform = .identity; bubble.alpha = 1; media.image = nil
    }
    deinit { mediaTask?.cancel() }
}
