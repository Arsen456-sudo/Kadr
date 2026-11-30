import UIKit

enum OverviewMetrics {
    static var author: CGFloat { max(48, UIFont.preferredFont(forTextStyle: .body).lineHeight + 20) }
    static var actions: CGFloat { max(44, UIFont.preferredFont(forTextStyle: .body).lineHeight + 16) }
    static var caption: CGFloat { max(32, UIFont.preferredFont(forTextStyle: .subheadline).lineHeight + 10) }
}

final class OverviewPostCell: FeedMediaCell {
    let mediaContainer = UIView()
    override var mediaHost: UIView { mediaContainer }
    private let author = UIButton(configuration: .plain())
    private let like = UIButton(configuration: .plain())
    private let comments = UIButton(configuration: .plain())
    private let bookmark = UIButton(configuration: .plain())
    private let sound = UIButton(configuration: .plain())
    private let descriptionRow = InlineCaptionView()
    private var descriptionHeight: NSLayoutConstraint!
    private var avatarKey: String?
    var onAuthor: (() -> Void)?
    var onLike: (() -> Void)?
    var onComments: (() -> Void)?
    var onBookmark: (() -> Void)?
    var onSound: (() -> Void)?
    var onDescription: (() -> Void)?
    private var mediaHeight: NSLayoutConstraint!
    private var authorHeight: NSLayoutConstraint!
    private var actionsHeight: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .systemBackground
        let spacer = UIView()
        let actions = UIStackView(arrangedSubviews: [like, comments, spacer, sound, bookmark])
        actions.spacing = 8
        let stack = UIStackView(arrangedSubviews: [author, mediaContainer, actions, descriptionRow])
        stack.axis = .vertical
        stack.spacing = 0
        stack.pin(to: contentView)
        mediaHeight = mediaContainer.heightAnchor.constraint(equalToConstant: 300)
        mediaHeight.isActive = true
        authorHeight = author.heightAnchor.constraint(equalToConstant: OverviewMetrics.author); authorHeight.isActive = true
        actionsHeight = actions.heightAnchor.constraint(equalToConstant: OverviewMetrics.actions); actionsHeight.isActive = true
        descriptionHeight = descriptionRow.heightAnchor.constraint(equalToConstant: 32)
        descriptionHeight.isActive = true
        author.contentHorizontalAlignment = .leading
        author.addAction(UIAction { [weak self] _ in self?.onAuthor?() }, for: .primaryActionTriggered)
        like.addAction(UIAction { [weak self] _ in self?.onLike?() }, for: .primaryActionTriggered)
        comments.addAction(UIAction { [weak self] _ in self?.onComments?() }, for: .primaryActionTriggered)
        sound.addAction(UIAction { [weak self] _ in self?.onSound?() }, for: .primaryActionTriggered)
        bookmark.addAction(UIAction { [weak self] _ in self?.onBookmark?() }, for: .primaryActionTriggered)
        descriptionRow.onMore = { [weak self] in self?.onDescription?() }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func show(_ clip: Clip, store: LocalStore, mediaHeight height: CGFloat, muted: Bool) {
        mediaHeight.constant = height
        authorHeight.constant = OverviewMetrics.author; actionsHeight.constant = OverviewMetrics.actions
        var heading = author.configuration!
        heading.title = store.profile(clip.authorID).map { "@\($0.handle)" } ?? clip.credit
        let profile = store.profile(clip.authorID)
        let key = (profile?.id.uuidString ?? "sample") + (profile?.avatarRevision?.uuidString ?? "")
        if key != avatarKey {
            avatarKey = key
            let image = profile?.avatar.flatMap { UIImage(data: $0) }
            heading.image = image?.preparingThumbnail(of: CGSize(width: 30, height: 30)) ?? AppSymbol.image( "person.crop.circle")
        }
        heading.imagePadding = 8
        heading.baseForegroundColor = .label
        author.configuration = heading
        author.imageView?.layer.cornerRadius = 15
        author.imageView?.clipsToBounds = true
        author.isEnabled = clip.authorID != nil
        like.configuration?.image = AppSymbol.image( store.liked(clip) ? "heart.fill" : "heart")
        like.configuration?.title = clip.extras?.hideLikes == true ? nil : String(store.likes(clip))
        like.configuration?.baseForegroundColor = store.liked(clip) ? .kadrPeach : .label
        like.accessibilityLabel = L("Подобається")
        like.accessibilityValue = String(store.likes(clip))
        comments.configuration?.image = AppSymbol.image( "bubble")
        comments.configuration?.title = String(store.comments(clip).count)
        comments.isHidden = !clip.settings.allowsComments
        comments.accessibilityLabel = L("Коментарі")
        bookmark.configuration?.image = AppSymbol.image( store.bookmarked(clip) ? "bookmark.fill" : "bookmark")
        bookmark.accessibilityLabel = L("Зберегти")
        sound.isHidden = clip.isPhoto
        sound.configuration?.image = AppSymbol.image( muted ? "speaker.slash" : "speaker.wave.2")
        sound.accessibilityLabel = muted ? L("Увімкнути звук") : L("Вимкнути звук")
        let hasDescription = !clip.caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        descriptionHeight.constant = hasDescription ? OverviewMetrics.caption : 0
        descriptionRow.show(clip.caption)
    }
}

final class PostDescriptionController: UIViewController {
    private let clip: Clip
    private let store: LocalStore
    init(clip: Clip, store: LocalStore) {
        self.clip = clip
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Use init(clip:store:)") }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = L("Опис публікації")
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: AppSymbol.image("ellipsis"), menu: postMenu(clip, store: store))
        view.backgroundColor = .systemBackground
        let scroll = UIScrollView()
        scroll.pin(to: view)
        let author = makeLabel(.headline, text: store.profile(clip.authorID).map { "@\($0.handle)" } ?? clip.credit)
        let text = makeLabel(.body, text: clip.caption.isEmpty ? L("Без опису") : clip.caption)
        let tags = UIStackView(); tags.axis = .vertical; tags.spacing = 6
        for tag in clip.settings.tags.split(whereSeparator: { $0.isWhitespace || $0 == "#" }).map(String.init) {
            tags.addArrangedSubview(textButton("#" + tag, symbol: "number") { [weak self] in
                guard let self else { return }; let page = ActionListController("#" + tag)
                page.rows = self.store.allClips.filter { $0.settings.tags.localizedCaseInsensitiveContains(tag) }.map { post in StudioRow(title: post.caption, icon: "play.rectangle", action: { [weak page] in page?.push(ClipPreviewController(clip: post, store: self.store)) }) }
                self.navigationController?.pushViewController(page, animated: true)
            })
        }
        let location = makeLabel(.subheadline, text: clip.settings.location, color: .secondaryLabel)
        let stack = UIStackView(arrangedSubviews: [author, text, tags, location])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        ])
    }
}
