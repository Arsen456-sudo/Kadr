import UIKit

struct ProfileDashboardRow: Equatable {
    enum Destination: Equatable { case statistics, community, library, settings, appearance, about, posts, liked, comments }
    let title: String
    let detail: String
    let symbol: String
    let destination: Destination
    var value: String? = nil

    @MainActor static func rows(profile: Profile, store: LocalStore, own: Bool) -> [ProfileDashboardRow] {
        let posts = store.allClips.filter { $0.authorID == profile.id && (own || !$0.settings.onlyMe) }
        var rows = [
            ProfileDashboardRow(title: L("Усі публікації"), detail: L("Фото, відео та фотоісторії"), symbol: "square.grid.2x2", destination: .posts, value: posts.count.formatted()),
            ProfileDashboardRow(title: L("Статистика"), detail: L("%1$@ уподобань", posts.reduce(0) { $0 + store.likes($1) }), symbol: "chart.bar.xaxis", destination: .statistics, value: posts.count.formatted()),
            ProfileDashboardRow(title: L("Підписники"), detail: L("%1$@ підписок", store.people(followedBy: profile.id).count), symbol: "person.2", destination: .community, value: store.people(followersOf: profile.id).count.formatted())
        ]
        if own {
            rows += [
                ProfileDashboardRow(title: L("Твоя бібліотека"), detail: L("%1$@ збережених · %2$@ чернеток", store.feed(.saved).count, store.drafts.count), symbol: "square.stack", destination: .library),
                ProfileDashboardRow(title: L("Уподобання"), detail: L("Кадри, які тобі сподобались"), symbol: "heart", destination: .liked),
                ProfileDashboardRow(title: L("Твої коментарі"), detail: L("Повернися до обговорень"), symbol: "bubble.left.and.bubble.right", destination: .comments),
                ProfileDashboardRow(title: L("Налаштування"), detail: L("Оформлення, бібліотека, приватність і застосунок"), symbol: "gearshape", destination: .settings)
            ]
        } else {
            rows.append(ProfileDashboardRow(title: L("Про автора"), detail: profile.bio.isEmpty ? "@" + profile.handle : profile.bio, symbol: "person.text.rectangle", destination: .about))
        }
        return rows
    }
}

final class ProfileDashboardCell: UICollectionViewCell {
    private let material = UIView()
    private let title = makeLabel(.headline)
    private let detail = makeLabel(.subheadline, color: .secondaryLabel)
    private let icon = UIImageView()
    private let value = makeLabel(.largeTitle)
    private let arrow = UIImageView(image: AppSymbol.image("chevron.right"))
    private let separator = UIView()
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear; contentView.backgroundColor = .clear
        backgroundConfiguration = UIBackgroundConfiguration.clear()
        automaticallyUpdatesBackgroundConfiguration = false
        selectedBackgroundView = UIView()
        material.layer.cornerCurve = .continuous; material.clipsToBounds = true
        material.backgroundColor = .clear
        material.isUserInteractionEnabled = false
        material.pin(to: contentView)
        icon.contentMode = .scaleAspectFit; icon.tintColor = .label
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        let iconBackground = UIView(); iconBackground.backgroundColor = .clear
        iconBackground.layer.cornerRadius = 12
        iconBackground.widthAnchor.constraint(equalToConstant: 40).isActive = true
        iconBackground.heightAnchor.constraint(equalToConstant: 40).isActive = true
        icon.pin(to: iconBackground, insets: .init(top: 10, leading: 10, bottom: 10, trailing: 10))
        title.font = .preferredFont(forTextStyle: .subheadline).withTraits(.traitBold)
        value.font = .preferredFont(forTextStyle: .title2).withTraits(.traitBold)
        value.setContentHuggingPriority(.required, for: .horizontal)
        value.setContentCompressionResistancePriority(.required, for: .horizontal)
        arrow.tintColor = .tertiaryLabel
        arrow.setContentHuggingPriority(.required, for: .horizontal)
        let labels = UIStackView(arrangedSubviews: [title, detail]); labels.axis = .vertical; labels.spacing = 5
        detail.font = .preferredFont(forTextStyle: .footnote)
        let row = UIStackView(arrangedSubviews: [iconBackground, labels, value, arrow]); row.alignment = .center; row.spacing = 14
        row.isUserInteractionEnabled = false
        row.pin(to: contentView, insets: .init(top: 18, leading: 18, bottom: 18, trailing: 18))
        separator.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        separator.translatesAutoresizingMaskIntoConstraints = false; contentView.addSubview(separator)
        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 72),
            separator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            separator.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 0.5)
        ])
        isAccessibilityElement = true; accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    func show(_ row: ProfileDashboardRow, background: UIColor) {
        title.text = row.title; detail.text = row.detail; icon.image = AppSymbol.image(row.symbol)
        value.text = row.value; value.isHidden = row.value == nil; arrow.isHidden = false
        material.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        material.layer.cornerRadius = 20
        separator.isHidden = true
        applyBackground(background)
        accessibilityLabel = row.title + (row.value.map { ", " + $0 } ?? "") + ", " + row.detail
    }

    func applyBackground(_ color: UIColor) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let light = red * 0.2126 + green * 0.7152 + blue * 0.0722 > 0.55
        CATransaction.begin(); CATransaction.setDisableActions(true)
        material.backgroundColor = color
        material.backgroundColor = (light ? UIColor.black : UIColor.white).withAlphaComponent(0.065)
        material.layer.borderWidth = 0
        CATransaction.commit()
    }
}
