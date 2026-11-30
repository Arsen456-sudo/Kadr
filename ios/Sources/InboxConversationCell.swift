import UIKit

/// One shared layout for every conversation, including drafts and pinned chats.
final class InboxConversationCell: UITableViewCell {
    private let avatar = UIImageView()
    private let name = makeLabel(.headline)
    private let time = makeLabel(.caption2, color: .secondaryLabel)
    private let handle = makeLabel(.caption1, color: .secondaryLabel)
    private let preview = makeLabel(.subheadline, color: .secondaryLabel)
    private let pin = UIImageView(image: AppSymbol.image("pin"))
    private let tile = UIVisualEffectView(effect: UIGlassEffect())
    private var avatarTask: Task<Void, Never>?
    private var representedID: UUID?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear; backgroundConfiguration = .clear()
        tile.layer.cornerRadius = 28; tile.layer.cornerCurve = .continuous
        tile.clipsToBounds = true
        tile.layer.borderWidth = 0.5
        tile.layer.borderColor = UIColor.separator.withAlphaComponent(0.18).cgColor
        tile.pin(to: contentView, insets: .init(top: 4, leading: 0, bottom: 4, trailing: 0))
        avatar.contentMode = .scaleAspectFill; avatar.clipsToBounds = true; avatar.layer.cornerRadius = 28
        avatar.tintColor = .label
        avatar.backgroundColor = .tertiarySystemFill
        NSLayoutConstraint.activate([avatar.widthAnchor.constraint(equalToConstant: 56), avatar.heightAnchor.constraint(equalToConstant: 56)])
        name.numberOfLines = 1; preview.numberOfLines = 2; handle.numberOfLines = 1
        time.numberOfLines = 1; time.setContentCompressionResistancePriority(.required, for: .horizontal)
        time.setContentHuggingPriority(.required, for: .horizontal)
        pin.tintColor = .secondaryLabel; pin.contentMode = .scaleAspectFit
        NSLayoutConstraint.activate([pin.widthAnchor.constraint(equalToConstant: 12), pin.heightAnchor.constraint(equalToConstant: 12)])
        let title = UIStackView(arrangedSubviews: [name, pin, time]); title.alignment = .center; title.spacing = 8
        let labels = UIStackView(arrangedSubviews: [title, handle, preview]); labels.axis = .vertical; labels.spacing = 5
        let row = UIStackView(arrangedSubviews: [avatar, labels]); row.spacing = 14; row.alignment = .center
        row.pin(to: tile.contentView, insets: .init(top: 16, leading: 16, bottom: 16, trailing: 16))
        tile.isUserInteractionEnabled = false
        isAccessibilityElement = true; accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError("Use init(style:reuseIdentifier:)") }
    func show(profile: Profile, preview: String, date: Date, pinned: Bool, draft: Bool) {
        avatarTask?.cancel(); representedID = profile.id
        avatar.contentMode = .scaleAspectFill; avatar.backgroundColor = .tertiarySystemFill; avatar.tintColor = .label
        name.text = profile.name; handle.text = "@" + profile.handle
        handle.isHidden = profile.name == profile.handle
        self.preview.text = preview; self.preview.textColor = draft ? .kadrPeach : .secondaryLabel
        time.text = Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(date: .abbreviated, time: .omitted)
        avatar.image = profile.avatar.flatMap { UIImage(data: $0) } ?? AppSymbol.image("person.crop.circle")
        if profile.avatar == nil, let url = profile.avatarRemoteURL {
            avatarTask = Task { [weak self] in
                let image = await PhotoLoader.image(url, maxPixel: 160)
                guard !Task.isCancelled, self?.representedID == profile.id, let image else { return }
                self?.avatar.image = image
            }
        }
        pin.isHidden = !pinned
        accessibilityLabel = profile.name + ", @" + profile.handle + ", " + preview + (pinned ? L(", закріплено") : "")
    }
    func showSaved(profile: Profile, preview: String, date: Date?, draft: Bool) {
        show(profile: profile, preview: preview, date: date ?? Date(), pinned: true, draft: draft)
        avatarTask?.cancel(); avatarTask = nil
        name.text = L("Збережені повідомлення"); handle.text = L("Твій особистий чат"); handle.isHidden = false
        avatar.contentMode = .center; avatar.image = AppSymbol.image("bookmark.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 25, weight: .medium))
        avatar.tintColor = .kadrPeach; avatar.backgroundColor = UIColor.kadrPeach.withAlphaComponent(0.16)
        if date == nil { time.text = nil }
        accessibilityLabel = L("Збережене, особистий чат, ") + preview
    }
    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        let changes = { self.tile.alpha = highlighted ? 0.72 : 1 }
        if animated { UIView.animate(withDuration: 0.18, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: changes) }
        else { changes() }
    }
    override func prepareForReuse() { super.prepareForReuse(); avatarTask?.cancel(); avatarTask = nil; representedID = nil; avatar.image = nil; tile.alpha = 1 }
    deinit { avatarTask?.cancel() }
}
