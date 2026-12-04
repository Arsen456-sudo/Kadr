import AVFoundation
import PhotosUI
import UIKit
import UniformTypeIdentifiers

final class ProfileController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate,
                               PHPickerViewControllerDelegate {
    private let store: LocalStore
    private let profileID: UUID?
    private let preview: Bool
    var isPreview: Bool { preview }
    private let appearanceOverride: CreatorAppearance?
    private func appearance(for profile: Profile?) -> CreatorAppearance {
        var value = appearanceOverride ?? profile.flatMap { store.state.studio?.accounts[$0.id.uuidString]?.appearance } ?? CreatorAppearance()
        if appearanceOverride == nil, let profile, AppGovernance.shared.founder(profile) { value.theme = "atmosphere" }
        return value
    }
    private let repository: any SocialRepository
    private var followTask: Task<Void, Never>?
    var onMessage: (() -> Void)?
    private var selectedSection = ProfileSection.posts
    private var sectionIsland = ProfileSectionPicker()
    private var atmosphere = false
    private var dashboard: [ProfileDashboardRow] = []
    private let ambientBackground = GradientView()
    private var paletteColor = UIColor.black
    var sectionControlVerticalOffset: CGFloat { sectionIsland.controlVerticalOffset }
    var sectionInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16) { didSet { updateSectionPosition() } }
    var sectionPinTop: CGFloat? { didSet { updateSectionPosition() } }
    var usesToolbarDock = false
    var onDocked: ((Bool) -> Void)?
    var onSectionChange: ((ProfileSection) -> Void)?
    private weak var sectionToolbarHost: UIView?
    private var islandOverlay: ProfileIslandOverlay?

    private func installIslandOverlay() {
        guard atmosphere, usesToolbarDock, let parent = navigationController?.view else { return }
        if islandOverlay?.superview !== parent {
            islandOverlay?.removeFromSuperview()
            let overlay = ProfileIslandOverlay(frame: parent.bounds)
            overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            parent.addSubview(overlay); islandOverlay = overlay
        }
        islandOverlay?.isHidden = !visible
    }

    func setSectionToolbarHost(_ host: UIView, removing: Bool) {
        if removing {
            guard sectionToolbarHost === host else { return }
            sectionToolbarHost = nil
        } else { sectionToolbarHost = host }
        updateSectionPosition()
    }
    private enum PhotoDestination { case banner, avatar, portrait }
    private var pickerDestination = PhotoDestination.banner
    private lazy var layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
        let width = environment.container.effectiveContentSize.width
        let dashboard = self?.atmosphere == true && self?.selectedSection == .overview
        let modern = self?.atmosphere == true
        let side = modern ? (width - 40) / 2 : (width - 4) / 3
        let group: NSCollectionLayoutGroup
        if modern {
            if dashboard {
                let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(92))
                group = .vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
            } else {
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1)))
                group = .horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute((side * 1.38).rounded())), repeatingSubitem: item, count: 2)
                group.interItemSpacing = .fixed(8)
            }
        } else {
            let size = NSCollectionLayoutSize(widthDimension: .absolute(side), heightDimension: .absolute(side * 1.27))
            let item = NSCollectionLayoutItem(layoutSize: size)
            group = .horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(side * 1.27)), subitems: [item, item, item])
            group.interItemSpacing = .fixed(2)
        }
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = modern ? 8 : 2
        if modern && sectionIndex == 1 {
            section.contentInsets = .init(top: 12, leading: 16, bottom: 24, trailing: 16)
        }
        if sectionIndex == 0, let self, let profile = self.visibleProfile {
            let height = self.heroHeight(for: profile)
            section.boundarySupplementaryItems = [NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)),
                elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)]
        }
        return section
    }
    private let backdrop = ProfileBackdrop()
    private var displayedInboxEnabled = AppFeatureSnapshot.inboxEnabled
    private var cachedHeroHeight: CGFloat?
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private var visibleProfile: Profile?
    private var clips: [Clip] = []
    private var guestView: EmptyStateView?
    private var followState: Bool?
    private var lastSize: CGSize = .zero
    private var lastSafeTop: CGFloat = -1
    private var visible = false
    private var pickerOwner: UUID?
    var edgeScrollView: UIScrollView { grid }
    func updateTopEdgeVisibility() { updateSectionPosition() }
    var onClip: ((Clip) -> Void)?
    var onAccount: (() -> Void)?
    var onChange: (() -> Void)?
    var onSignOut: (() -> Void)?
    var onCompact: ((String?) -> Void)?
    private var compact = false
    private var topEdgeVisible = false
    private var displayedAppearance: CreatorAppearance?
    private var displayedFounder = false
    private var displayedTheme: String?

    init(store: LocalStore, profileID: UUID?, repository: (any SocialRepository)? = nil, preview: Bool = false, appearanceOverride: CreatorAppearance? = nil) {
        self.preview = preview
        self.appearanceOverride = appearanceOverride
        self.repository = repository ?? store.services.social
        self.store = store
        self.profileID = profileID
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Use init(store:profileID:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        ambientBackground.isUserInteractionEnabled = false
        ambientBackground.pin(to: view)
        backdrop.onPalette = { [weak self] color in self?.setAmbientColor(color) }
        backdrop.translatesAutoresizingMaskIntoConstraints = true
        view.addSubview(backdrop)
        grid.backgroundColor = .clear
        grid.alwaysBounceVertical = true
        grid.contentInsetAdjustmentBehavior = .never
        grid.topEdgeEffect.style = .soft
        grid.topEdgeEffect.isHidden = true
        grid.accessibilityIdentifier = "profile.screen"
        NotificationCenter.default.addObserver(self, selector: #selector(contentSizeChanged), name: UIContentSizeCategory.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(localAppearanceChanged), name: .kadrLocalDidChange, object: store)
        NotificationCenter.default.addObserver(self, selector: #selector(featuresChanged), name: .kadrFeaturesDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(founderChanged), name: .kadrGovernanceDidChange, object: nil)
        grid.dataSource = self
        grid.delegate = self
        grid.register(ClipThumbnailCell.self, forCellWithReuseIdentifier: "clip")
        grid.register(ProfileDashboardCell.self, forCellWithReuseIdentifier: "dashboard")
        grid.register(ProfileHero.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                      withReuseIdentifier: "hero")
        grid.pin(to: view)
        sectionIsland.translatesAutoresizingMaskIntoConstraints = true
        sectionIsland.onSelection = { [weak self] section in self?.select(section) }
        view.addSubview(sectionIsland)
        refresh()
    }

    @objc private func contentSizeChanged() {
        cachedHeroHeight = nil; layout.invalidateLayout(); view.setNeedsLayout()
    }

    @objc private func localAppearanceChanged() {
        let profile = profileID.flatMap { store.profile($0) } ?? (profileID == nil ? store.active : nil)
        let appearance = appearance(for: profile)
        guard appearance != displayedAppearance else { return }
        refresh()
        onChange?()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateBackdropPosition()
        updateSectionPosition()
    }

    private func heroHeight(for profile: Profile) -> CGFloat {
        if let height = cachedHeroHeight { return height }
        let height = ProfileHero.height(for: profile, width: view.bounds.width, top: view.safeAreaInsets.top,
                                        showsFollow: followState != nil, appearance: appearance(for: profile), own: profile.id == store.active?.id && (!preview || appearanceOverride != nil))
        cachedHeroHeight = height
        return height
    }

    private func setAmbientColor(_ color: UIColor) {
        paletteColor = color
        view.backgroundColor = color
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ambientBackground.gradient.colors = [color.cgColor, color.cgColor]
        for case let cell as ProfileDashboardCell in grid.visibleCells { cell.applyBackground(color) }
        CATransaction.commit()
    }

    private func updateBackdropPosition() {
        guard let profile = visibleProfile else { return }
        let height = ProfileHero.coverSize(for: profile, width: view.bounds.width, top: view.safeAreaInsets.top, theme: appearance(for: profile).theme) + 100
        let offset = grid.contentOffset.y
        let frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: max(0, height - offset))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if backdrop.frame != frame { backdrop.frame = frame }
        backdrop.setScroll(offset: offset, mediaHeight: height)
        backdrop.layoutIfNeeded(); CATransaction.commit()
    }

    private func updateSectionPosition() {
        guard isViewLoaded, let profile = visibleProfile else {
            sectionIsland.isHidden = true
            if compact {
                compact = false
                if usesToolbarDock { onDocked?(false) }
                onCompact?(nil)
            }
            return
        }
        let headerHeight = heroHeight(for: profile)
        let identityTop = AtmosphereProfile.photoHeight(profile, width: view.bounds.width, top: view.safeAreaInsets.top) - 94 - grid.contentOffset.y
        let edgeThreshold = view.safeAreaInsets.top + 110 + (topEdgeVisible ? 12 : 0)
        let showEdge = !atmosphere || identityTop <= edgeThreshold
        if topEdgeVisible != showEdge {
            topEdgeVisible = showEdge
            grid.topEdgeEffect.isHidden = !showEdge
        }
        if atmosphere {
            (sectionToolbarHost as? ProfileScrollTitle)?.setScrollProgress(0)
            sectionIsland.isHidden = true
            islandOverlay?.isHidden = true
            if compact { compact = false; onDocked?(false) }
            return
        }
        let naturalY = headerHeight - 50 - grid.contentOffset.y
        let pin = sectionPinTop ?? (navigationController == nil ? view.safeAreaInsets.top + 46 : view.safeAreaInsets.top + 2)
        let nowCompact = naturalY <= pin
        let titleProgress = min(1, max(0, (pin + 88 - naturalY) / 88))
        (sectionToolbarHost as? ProfileScrollTitle)?.setScrollProgress(titleProgress)
        if compact != nowCompact {
            compact = nowCompact
            if usesToolbarDock { onDocked?(compact) }
            onCompact?(compact ? "@" + profile.handle : nil)
            if navigationController?.presentingViewController != nil { navigationItem.title = compact ? "@" + profile.handle : L("Профіль") }
        }
        let leading = max(view.safeAreaInsets.left, sectionInsets.leading)
        let trailing = max(view.safeAreaInsets.right, sectionInsets.trailing)
        let fullWidth = max(0, view.bounds.width - leading - trailing)
        let dockWidth = atmosphere ? min(260, max(160, view.bounds.width - 128)) : min(216, max(132, view.bounds.width - 172))
        let dockX = (view.bounds.width - dockWidth) / 2 - (atmosphere ? 0 : 14)
        let fraction = usesToolbarDock ? min(1, max(0, (pin + 96 - naturalY) / 96)) : 0
        let progress = fraction * fraction * (3 - 2 * fraction)
        // The native toolbar carrier has 8pt of internal space at either side.
        let restingInset = AtmosphereProfile.actionOuterInset(width: view.bounds.width) - 8
        let restingWidth = view.bounds.width - 2 * restingInset
        let floatingFrame = CGRect(x: atmosphere ? restingInset : leading + (dockX - leading) * progress, y: max(pin, naturalY),
                                   width: atmosphere ? restingWidth : fullWidth + (dockWidth - fullWidth) * progress, height: 44)
        if atmosphere {
            installIslandOverlay()
            let parent: UIView = islandOverlay ?? view
            if sectionIsland.superview !== parent { sectionIsland.removeFromSuperview(); parent.addSubview(sectionIsland) }
            var frame = parent.convert(floatingFrame, from: view)
            if let host = sectionToolbarHost, host.window != nil, parent !== view {
                let dock = parent.convert(host.bounds, from: host)
                frame.origin.x += (dock.minX - frame.minX) * progress
                frame.size.width += (dock.width - frame.width) * progress
            }
            if sectionIsland.frame != frame { sectionIsland.frame = frame }
            sectionIsland.isHidden = false
            if parent === view, view.subviews.last !== sectionIsland { view.bringSubviewToFront(sectionIsland) }
        } else {
            islandOverlay?.isHidden = true
            if sectionIsland.superview !== view { sectionIsland.removeFromSuperview(); view.addSubview(sectionIsland) }
            sectionIsland.frame = floatingFrame
            sectionIsland.isHidden = usesToolbarDock && nowCompact
            if view.subviews.last !== sectionIsland { view.bringSubviewToFront(sectionIsland) }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if lastSize != view.bounds.size || lastSafeTop != view.safeAreaInsets.top {
            cachedHeroHeight = nil
            lastSafeTop = view.safeAreaInsets.top
            lastSize = view.bounds.size
            if let visibleProfile {
                hero?.setCover(for: visibleProfile, width: lastSize.width, top: lastSafeTop)
                updateBackdropPosition()
            }
            layout.invalidateLayout()
        }
        // The atmosphere profile no longer has a pinned category island. Deriving
        // padding from self-sizing content created a content-size/inset feedback loop.
        let bottomInset = view.safeAreaInsets.bottom
        if abs(grid.contentInset.bottom - bottomInset) > 0.5 { grid.contentInset.bottom = bottomInset }
        grid.verticalScrollIndicatorInsets = view.safeAreaInsets
        updateSectionPosition()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        visible = true
        islandOverlay?.isHidden = !atmosphere
        updateSectionPosition()
        backdrop.setPlaying(true)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        visible = false
        islandOverlay?.isHidden = true
        backdrop.setPlaying(false)
    }

    @objc private func founderChanged() { cachedHeroHeight = nil; refresh() }
    @objc private func featuresChanged() { refresh() }
    func refresh() {
        guard isViewLoaded else { return }
        let changedFeatures = displayedInboxEnabled != AppFeatureSnapshot.inboxEnabled
        displayedInboxEnabled = AppFeatureSnapshot.inboxEnabled
        configureBannerMenu()
        let profile = profileID.flatMap { store.profile($0) } ?? (profileID == nil ? store.active : nil)
        let appearance = appearance(for: profile)
        let founder = profile.map { AppGovernance.shared.founder($0) } ?? false
        let changedFounder = founder != displayedFounder; displayedFounder = founder
        let previousAppearance = displayedAppearance
        let changedAppearance = appearance != previousAppearance
        let changedStart = appearance.bannerStart != previousAppearance?.bannerStart
        displayedAppearance = appearance
        let changedTheme = displayedTheme != appearance.theme
        displayedTheme = appearance.theme
        let newAtmosphere = appearance.theme == "atmosphere"
        if atmosphere != newAtmosphere {
            atmosphere = newAtmosphere
            sectionIsland.removeFromSuperview()
            sectionIsland = ProfileSectionPicker(atmosphere: atmosphere)
            sectionIsland.translatesAutoresizingMaskIntoConstraints = true
            sectionIsland.onSelection = { [weak self] section in self?.select(section) }
            view.addSubview(sectionIsland)
            ambientBackground.isHidden = !atmosphere
            if atmosphere { setAmbientColor(UIColor(white: 0.16, alpha: 1)) }
            else { view.backgroundColor = .systemBackground }
        }
        let changedText = visibleProfile?.name != profile?.name || visibleProfile?.bio != profile?.bio || visibleProfile?.handle != profile?.handle
        let resetScroll = visibleProfile?.id != profile?.id
        let changedBanner = visibleProfile?.bannerFile != profile?.bannerFile || visibleProfile?.portraitFile != profile?.portraitFile || visibleProfile?.bannerRemoteURL != profile?.bannerRemoteURL || visibleProfile?.portraitRemoteURL != profile?.portraitRemoteURL
        let changedAvatar = visibleProfile?.avatar != profile?.avatar || visibleProfile?.avatarRevision != profile?.avatarRevision
        if resetScroll || changedAppearance || changedText || changedBanner || changedAvatar { cachedHeroHeight = nil }
        visibleProfile = profile
        if changedFounder || resetScroll || changedBanner || changedTheme || changedStart || (changedAvatar && appearance.theme == "atmosphere") {
            backdrop.show(profile, start: appearance.bannerStart, theme: appearance.theme)
            backdrop.setPlaying(visible)
        }
        if resetScroll || changedTheme {
            selectedSection = atmosphere ? .overview : .posts
            onSectionChange?(selectedSection)
        }
        let nextDashboard = profile.map { ProfileDashboardRow.rows(profile: $0, store: store, own: !preview && store.active?.id == $0.id) } ?? []
        let changedDashboard = dashboard != nextDashboard
        dashboard = nextDashboard
        updateBackdropPosition()
        backdrop.isHidden = profile == nil
        sectionIsland.select(selectedSection)
        updateSectionPosition()
        if let profile {
            guestView?.removeFromSuperview()
            guestView = nil
            grid.isHidden = false
            title = profileID == nil ? L("Профіль") : "@\(profile.handle)"
            let newClips = posts(for: profile)
            let state: Bool? = store.active?.id != profile.id ? store.follows(profile) : nil
            if changedFounder || changedFeatures || resetScroll || changedBanner || changedAvatar || changedAppearance || changedText || state != followState || clips != newClips || (atmosphere && selectedSection == .overview && changedDashboard) {
                clips = newClips
                followState = state
                cachedHeroHeight = nil
                layout.invalidateLayout()
                grid.reloadData()
                if resetScroll || changedTheme { grid.setContentOffset(.zero, animated: false) }
                updateBackdropPosition()
                updateSectionPosition()
            }
        } else {
            backdrop.setPlaying(false)
            grid.isHidden = true
            clips = []
            followState = nil
            if guestView == nil {
                let action = textButton(L("Увійти або створити акаунт")) { [weak self] in self?.onAccount?() }
                let empty = EmptyStateView(title: L("Твій профіль"), message: L("Створи акаунт, щоб додати фото, нікнейм і власні відео."),
                                           symbol: "person.crop.circle", action: action)
                empty.pin(to: view)
                guestView = empty
            }
            grid.reloadData()
        }
    }

    private var hero: ProfileHero? {
        grid.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader,
                               at: IndexPath(item: 0, section: 0)) as? ProfileHero
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int { atmosphere ? 3 : 1 }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if atmosphere {
            if section == 0 { return 0 }
            if selectedSection == .overview { return section == 1 ? dashboard.count : 0 }
            return section == 1 ? clips.count : 0
        }
        return clips.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if atmosphere && selectedSection == .overview {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "dashboard", for: indexPath) as! ProfileDashboardCell
            cell.show(dashboard[indexPath.item], background: paletteColor); return cell
        }
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "clip", for: indexPath) as! ClipThumbnailCell
        cell.layer.cornerRadius = atmosphere ? 18 : 0; cell.layer.cornerCurve = .continuous
        cell.show(clips[indexPath.item], modern: atmosphere)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        if atmosphere && selectedSection == .overview {
            openDashboard(dashboard[indexPath.item].destination); return
        }
        if let onClip { onClip(clips[indexPath.item]) }
        else { navigationController?.pushViewController(ClipPreviewController(clip: clips[indexPath.item], store: store), animated: true) }
    }

    private func posts(for profile: Profile) -> [Clip] {
        if selectedSection == .posts {
            let pins = store.state.studio?.accounts[profile.id.uuidString]?.appearance.pinnedPosts ?? []
            return store.allClips.filter {
                $0.authorID == profile.id && (!preview || !$0.settings.onlyMe) &&
                (!atmosphere || store.active?.id == profile.id || !$0.settings.onlyMe)
            }.sorted {
                (pins.firstIndex(of: $0.id) ?? Int.max) < (pins.firstIndex(of: $1.id) ?? Int.max)
            }
        }
        guard !preview, store.active?.id == profile.id else { return [] }
        switch selectedSection {
        case .posts, .overview: return []
        case .saved: return store.feed(.saved)
        case .liked: return store.allClips.filter { store.liked($0) }
        case .comments: return store.allClips.filter { clip in store.comments(clip).contains { $0.authorID == profile.id } }
        }
    }

    func select(_ section: ProfileSection) {
        if atmosphere, section != .overview {
            let page = ProfileMediaController(store: store, profileID: visibleProfile?.id, section: section)
            page.onClip = onClip
            showChild(page)
            return
        }
        guard section != selectedSection, let profile = visibleProfile else { return }
        selectedSection = section
        onSectionChange?(section)
        clips = posts(for: profile)
        sectionIsland.select(section)
        layout.invalidateLayout()
        grid.reloadSections(atmosphere ? IndexSet([1, 2]) : IndexSet(integer: 0))
        updateSectionPosition()
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        let view = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "hero",
                                                                   for: indexPath) as! ProfileHero
        guard let profile = visibleProfile else { return view }
        let follow = followState
        view.setCover(for: profile, width: collectionView.bounds.width, top: self.view.safeAreaInsets.top)
        view.show(profile, store: store, appearanceOverride: appearance(for: profile), own: profile.id == store.active?.id && (!preview || appearanceOverride != nil), following: follow, onPeople: { [weak self] followers in
            guard let self else { return }; self.showChild(PeopleListController(store: self.store, profile: profile, followers: followers))
        }, onSettings: { [weak self] in
            guard let self else { return }; self.showChild(SettingsController(store: self.store))
        }, onAvatar: { [weak self] in self?.openAvatar() }, onMessage: { [weak self] in
            guard let self, AppFeatureSnapshot.inboxEnabled else { return }
            if let onMessage = self.onMessage { onMessage(); return }
            guard self.store.active != nil else { self.onAccount?(); return }
            let chat = ChatController(store: self.store, repository: self.repository, peer: profile)
            chat.hidesBottomBarWhenPushed = true
            self.navigationItem.backButtonDisplayMode = .minimal
            self.navigationController?.pushViewController(chat, animated: !UIAccessibility.isReduceMotionEnabled)
        }) { [weak self] in
            guard let self else { return }
            guard self.store.active != nil else { self.onAccount?(); return }
            guard self.followTask == nil else { return }
            let following = !self.store.follows(profile)
            self.followTask = Task { [weak self] in
                guard let self else { return }
                defer { self.followTask = nil }
                do {
                    try await self.repository.setFollowing(following, profileID: profile.id)
                    self.refresh()
                    self.onChange?()
                } catch { self.showFailure(error) }
            }
        }
        return view
    }

    func scrollToPublications() {
        if atmosphere { select(.posts) }
        guard let profile = visibleProfile else { return }
        let pin = sectionPinTop ?? view.safeAreaInsets.top + 46
        grid.setContentOffset(CGPoint(x: 0, y: max(0, heroHeight(for: profile) - 50 - pin)), animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func showChild(_ child: UIViewController) {
        if let navigationController { navigationController.pushViewController(child, animated: true) }
        else {
            child.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak child] _ in child?.dismiss(animated: true) })
            present(UINavigationController(rootViewController: child), animated: true)
        }
    }

    private func openDashboard(_ destination: ProfileDashboardRow.Destination) {
        guard let profile = visibleProfile else { return }
        let own = !preview && store.active?.id == profile.id
        switch destination {
        case .posts: select(.posts)
        case .liked: select(.liked)
        case .comments: select(.comments)
        case .settings:
            if own { showChild(SettingsController(store: store)) }
        case .appearance:
            if own { showChild(SettingsController(store: store)) }
        case .library:
            if own { select(.saved) }
        case .community:
            showChild(PeopleListController(store: store, profile: profile, followers: true))
        case .about:
            let page = ActionListController(L("Про автора"))
            page.rows = [StudioRow(title: profile.name, detail: profile.bio.isEmpty ? "@" + profile.handle : profile.bio, navigates: false, action: {})]
            showChild(page)
        case .statistics:
            showChild(StatisticsController(store: store, profileID: profile.id, includePrivate: own))
        }
    }

    func openQRCode() {
        guard let profile = visibleProfile ?? store.active else { return }
        showChild(ProfileQRController(profile: profile, store: store))
    }

    func profileEditMenu() -> UIMenu {
        UIMenu(children: [
            UIAction(title: L("Змінити фото"), image: AppSymbol.image("photo")) { [weak self] _ in self?.chooseBanner() },
            UIAction(title: L("Редагувати імʼя"), image: AppSymbol.image("person")) { [weak self] _ in self?.editIdentity(handle: false) },
            UIAction(title: L("Редагувати імʼя користувача"), image: AppSymbol.image("at")) { [weak self] _ in self?.editIdentity(handle: true) }
        ])
    }

    private func editIdentity(handle: Bool) {
        guard let profile = store.active, !preview, profileID == nil || profileID == profile.id else { return }
        let alert = UIAlertController(title: handle ? L("Імʼя користувача") : L("Імʼя"), message: handle ? (store.isCloudEnabled ? L("Унікальний @нікнейм: 3–30 латинських літер, цифри, крапка або _.") : L("Унікальний @нікнейм: 3–24 латинські літери, цифри або _.")) : nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.autocapitalizationType = handle ? .none : .words
            field.autocorrectionType = handle ? .no : .default
            field.text = handle ? "@" + profile.handle : profile.name
        }
        alert.addAction(UIAlertAction(title: L("Скасувати"), style: .cancel))
        alert.addAction(UIAlertAction(title: L("Зберегти"), style: .default) { [weak self, weak alert] _ in
            guard let self, self.store.active?.id == profile.id, let value = alert?.textFields?.first?.text else { return }
            if let configuration = CloudConfiguration.current {
                Task { [weak self] in
                    guard let self else { return }
                    do {
                        let transport = CloudTransport(baseURL: configuration.apiURL, token: { try await CloudAuth.shared.accessToken() })
                        var remote = try JSONDecoder().decode(Profile.self, from: try await transport.data("me"))
                        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        if handle { remote.handle = (text.hasPrefix("@") ? String(text.dropFirst()) : text).lowercased() } else { remote.name = text }
                        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(remote)) as! [String: Any]
                        let result = try await transport.data("profiles", method: "POST", object: object)
                        let confirmed = try JSONDecoder().decode(Profile.self, from: result)
                        guard var local = self.store.active, local.id == confirmed.id else { return }
                        local.handle = confirmed.handle; local.name = confirmed.name
                        self.store.acceptCloudProfile(local); self.refresh(); self.onChange?()
                    } catch { self.showFailure(error) }
                }
                return
            }
            let error = self.store.updateIdentity(name: handle ? nil : value, handle: handle ? value : nil)
            if let error { self.showMessage(error) }
            else { self.refresh(); self.onChange?() }
        })
        present(alert, animated: true)
    }

    func signOutFromProfile() {
        guard !preview, visibleProfile?.id == store.active?.id else { return }
        if let onSignOut { onSignOut() }
        else {
            if CloudConfiguration.current != nil { Task { await CloudAuth.shared.signOut() } }
            store.select(nil); refresh(); onChange?()
        }
    }

    private func configureBannerMenu() {
        guard !preview else { return }
        if let profileID, store.active?.id != profileID {
            let blocked = store.studio.preferences.blocked.contains(profileID)
            let handle = store.profile(profileID)?.handle ?? ""
            navigationItem.rightBarButtonItem = UIBarButtonItem(image: AppSymbol.image("ellipsis"), menu: UIMenu(children: [UIAction(title: blocked ? L("Розблокувати @%1$@", handle) : L("Заблокувати"), image: AppSymbol.image(blocked ? "person.crop.circle.badge.checkmark" : "person.slash"), attributes: blocked ? [] : .destructive) { [weak self] _ in
                guard let self else { return }
                self.store.changeStudio { account in
                    if account.preferences.blocked.contains(profileID) { account.preferences.blocked.remove(profileID) }
                    else { account.preferences.blocked.insert(profileID) }
                }
                self.refresh(); self.onChange?()
            }, UIAction(title: L("Поскаржитися"), image: AppSymbol.image("flag")) { [weak self] _ in self?.reportContent(type: "account", id: profileID.uuidString.lowercased()) }]))
            return
        }
        guard let profileID, store.active?.id == profileID else { return }
        let portrait = store.studio.appearance.theme == "atmosphere"
        if portrait {
            navigationItem.leftBarButtonItem = UIBarButtonItem(image: AppSymbol.image("qrcode"), primaryAction: UIAction { [weak self] _ in self?.openQRCode() })
            navigationItem.rightBarButtonItem = UIBarButtonItem(image: AppSymbol.image("pencil"), menu: profileEditMenu())
            navigationItem.leftItemsSupplementBackButton = true
            return
        }
        var actions = [UIAction(title: portrait ? L("Вибрати фото профілю") : L("Вибрати фото або відео"), image: AppSymbol.image( "photo.on.rectangle")) { [weak self] _ in
            self?.chooseBanner()
        }]
        if !portrait, store.active?.bannerURL != nil {
            actions.append(UIAction(title: L("Прибрати банер"), image: AppSymbol.image( "trash"), attributes: .destructive) { [weak self] _ in
                self?.removeBanner()
            })
        }
        let button = UIBarButtonItem(title: nil, image: AppSymbol.image( "photo.on.rectangle"),
                                     primaryAction: nil, menu: UIMenu(children: actions))
        button.accessibilityLabel = portrait ? L("Змінити фото профілю") : L("Змінити банер")
        navigationItem.leftItemsSupplementBackButton = true
        navigationItem.leftBarButtonItem = button
    }

    func chooseBanner() {
        guard let profile = store.active, profileID == nil || profile.id == profileID else { return }
        if store.studio.appearance.theme == "atmosphere" { openPortraitPicker(for: profile.id) }
        else { openBannerPicker(for: profile.id) }
    }

    func removeBanner() {
        guard let profile = store.active, profileID == nil || profile.id == profileID else { return }
        if store.setBanner(nil, extension: "", for: profile.id) {
            refresh()
            onChange?()
        } else { showStorageErrorIfNeeded() }
    }

    private func openBannerPicker(for id: UUID) {
        pickerOwner = id
        pickerDestination = .banner
        var configuration = PHPickerConfiguration()
        configuration.filter = .any(of: [.images, .videos])
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func openPortraitPicker(for id: UUID) {
        pickerOwner = id; pickerDestination = .portrait
        var configuration = PHPickerConfiguration()
        configuration.filter = .any(of: [.images, .videos]); configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self; present(picker, animated: true)
    }

    private func openAvatar() {
        guard let profile = visibleProfile else { return }
        if store.state.studio?.accounts[profile.id.uuidString]?.appearance.theme == "atmosphere",
           !preview, store.active?.id == profile.id { openPortraitPicker(for: profile.id); return }
        let menu = AvatarMenuController(data: profile.avatar, editable: !preview && store.active?.id == profile.id, videoFile: profile.avatarVideoFile, videoURL: profile.avatarVideoURL)
        menu.onChoose = { [weak self] in
            guard let self, self.store.active?.id == profile.id else { return }
            self.pickerOwner = profile.id
            self.pickerDestination = .avatar
            var configuration = PHPickerConfiguration()
            configuration.filter = .any(of: [.images, .videos])
            configuration.preferredAssetRepresentationMode = .current
            let picker = PHPickerViewController(configuration: configuration)
            picker.delegate = self
            self.present(picker, animated: true)
        }
        let navigation = UINavigationController(rootViewController: menu)
        navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        let owner = pickerOwner
        let destination = pickerDestination
        pickerOwner = nil
        picker.dismiss(animated: true) { [weak self] in
            guard let owner, let provider = results.first?.itemProvider else { return }
            self?.importMedia(provider, owner: owner, destination: destination)
        }
    }

    private func importMedia(_ provider: NSItemProvider, owner id: UUID, destination: PhotoDestination) {
        if let format = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .movie) == true }) {
            provider.loadFileRepresentation(forTypeIdentifier: format) { [weak self] url, _ in
                guard let url else {
                    DispatchQueue.main.async { self?.showMessage(L("Не вдалося відкрити відео для банера.")) }
                    return
                }
                let suffix = UTType(format)?.preferredFilenameExtension ?? "mov"
                let temporary = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
                do {
                    try FileManager.default.copyItem(at: url, to: temporary)
                } catch {
                    DispatchQueue.main.async { self?.showMessage(L("Не вдалося відкрити відео для банера.")) }
                    return
                }
                Task { @MainActor [weak self] in
                    defer { try? FileManager.default.removeItem(at: temporary) }
                    let asset = AVURLAsset(url: temporary)
                    guard (try? await asset.load(.isPlayable)) == true,
                          let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty else {
                        self?.showMessage(L("Це відео не можна відтворити."))
                        return
                    }
                    if destination == .banner { self?.saveBanner(temporary, suffix: suffix, owner: id) }
                    else {
                        guard let self, self.store.active?.id == id,
                              let poster = await VideoPoster.image(for: temporary, at: 0),
                              let data = UIImage(cgImage: poster).jpegData(compressionQuality: 0.95) else { self?.showMessage(L("Не вдалося створити превʼю відео.")); return }
                        if self.store.setAvatarVideo(temporary, suffix: suffix, poster: data, portrait: destination == .portrait, for: id) { self.refresh(); self.onChange?() }
                        else { self.showStorageErrorIfNeeded() }
                    }
                }
            }
        } else {
            provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                DispatchQueue.main.async {
                    guard let self, let owner = self.store.profile(id), self.store.active?.id == id,
                          let image = object as? UIImage, image.size.width > 0, image.size.height > 0 else {
                        self?.showMessage(L("Не вдалося відкрити фотографію."))
                        return
                    }
                    let height = destination == .portrait
                        ? AtmosphereProfile.photoHeight(owner, width: self.view.bounds.width, top: self.view.safeAreaInsets.top) + 100
                        : ProfileHero.bannerSize(width: self.view.bounds.width, top: self.view.safeAreaInsets.top) + 100
                    let shape: PhotoCropController.Shape = destination == .avatar ? .avatar : .banner(self.view.bounds.width / height)
                    let crop = PhotoCropController(image: image, shape: shape)
                    crop.onCrop = { [weak self] image in
                        guard let self, self.store.active?.id == id,
                              let data = image.jpegData(compressionQuality: 0.97) else { return }
                        if destination == .avatar {
                            if self.store.setAvatar(data, for: id) {
                                self.refresh()
                                self.onChange?()
                            } else { self.showStorageErrorIfNeeded() }
                        } else if destination == .portrait {
                            let edge = min(image.size.width, image.size.height)
                            let format = UIGraphicsImageRendererFormat(); format.scale = 1
                            let thumbnail = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format).image { _ in
                                image.draw(in: CGRect(x: (512 - image.size.width * 512 / edge) / 2,
                                                      y: (512 - image.size.height * 512 / edge) / 2,
                                                      width: image.size.width * 512 / edge, height: image.size.height * 512 / edge))
                            }
                            guard let avatar = thumbnail.jpegData(compressionQuality: 0.95) else { return }
                            if self.store.setPortrait(data, avatar: avatar, for: id) { self.refresh(); self.onChange?() }
                            else { self.showStorageErrorIfNeeded() }
                        } else {
                            let temporary = FileManager.default.temporaryDirectory
                                .appendingPathComponent(UUID().uuidString).appendingPathExtension("jpg")
                            defer { try? FileManager.default.removeItem(at: temporary) }
                            do {
                                try data.write(to: temporary, options: .atomic)
                                self.saveBanner(temporary, suffix: "jpg", owner: id)
                            } catch { self.showMessage(L("Не вдалося записати фото для банера.")) }
                        }
                    }
                    let navigation = UINavigationController(rootViewController: crop)
                    navigation.modalPresentationStyle = .fullScreen
                    self.present(navigation, animated: true)
                }
            }
        }
    }

    private func saveBanner(_ url: URL, suffix: String, owner: UUID) {
        guard store.active?.id == owner else { return }
        if store.setBanner(url, extension: suffix, for: owner) {
            refresh()
            onChange?()
        } else {
            showStorageErrorIfNeeded()
        }
    }

    private func showStorageErrorIfNeeded() {
        if let error = store.errorMessage {
            store.errorMessage = nil
            showMessage(error)
        }
    }
}

final class ProfileHero: UICollectionReusableView {
    private let content = UIStackView()
    private var cover: NSLayoutConstraint?
    private var appearance = CreatorAppearance()
    private var width: CGFloat = 390
    private var top: CGFloat = 0
    override init(frame: CGRect) {
        super.init(frame: frame)
        content.axis = .vertical; content.spacing = 12
        content.pin(to: self)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    static func coverSize(for profile: Profile, width: CGFloat, top: CGFloat, theme: String = "minimal") -> CGFloat {
        if theme == "atmosphere" { return AtmosphereProfile.photoHeight(profile, width: width, top: top) }
        if profile.bannerURL == nil { return theme == "cinema" ? top + 150 : top + 90 }
        switch theme {
        case "cinema": return max(top + 220, min(420, width * 0.95))
        case "vivid": return max(top + 120, min(230, width * 0.52))
        default: return max(top + 140, min(270, width * 0.62))
        }
    }
    static func bannerSize(width: CGFloat, top: CGFloat) -> CGFloat { max(top + 140, min(270, width * 0.62)) }
    func setCover(for profile: Profile, width: CGFloat, top: CGFloat) {
        self.width = width; self.top = top
        cover?.constant = max(0, Self.coverSize(for: profile, width: width, top: top, theme: appearance.theme) - (appearance.theme == "atmosphere" ? 110 : 56))
    }
    static func height(for profile: Profile, width: CGFloat, top: CGFloat, showsFollow: Bool, appearance: CreatorAppearance = CreatorAppearance(), own: Bool = false) -> CGFloat {
        let stack = makeContent(profile, width: width, top: top, appearance: appearance, own: own, following: showsFollow ? false : nil,
                                counts: (0,0,0), onAvatar: {}, onPeople: { _ in }, onSettings: {}, onMessage: {}, onFollow: {}, onShare: {})
        return ceil(stack.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height)
    }
    func show(_ profile: Profile, store: LocalStore, appearanceOverride: CreatorAppearance? = nil, own: Bool, following: Bool?, onPeople: @escaping (Bool) -> Void, onSettings: @escaping () -> Void,
              onAvatar: @escaping () -> Void, onMessage: @escaping () -> Void, onFollow: @escaping () -> Void) {
        appearance = appearanceOverride ?? store.state.studio?.accounts[profile.id.uuidString]?.appearance ?? CreatorAppearance()
        content.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let counts = (store.allClips.filter { $0.authorID == profile.id }.count, store.people(followersOf: profile.id).count, store.people(followedBy: profile.id).count)
        let stack = Self.makeContent(profile, width: width, top: top, appearance: appearance, own: own, following: following, counts: counts,
            onAvatar: onAvatar, onPeople: onPeople, onSettings: onSettings, onMessage: onMessage, onFollow: onFollow, onShare: {
                guard let controller = self.nearestController else { return }
                controller.present(UIActivityViewController(activityItems: [URL(string: "kadr://profile/" + profile.handle)!], applicationActivities: nil), animated: true)
            })
        for child in Array(stack.arrangedSubviews) { child.removeFromSuperview(); content.addArrangedSubview(child) }
        cover = content.arrangedSubviews.first?.constraints.first { $0.firstAttribute == .height }
    }
    private static func makeContent(_ profile: Profile, width: CGFloat, top: CGFloat, appearance: CreatorAppearance, own: Bool, following: Bool?, counts: (Int,Int,Int),
                                    onAvatar: @escaping () -> Void, onPeople: @escaping (Bool) -> Void, onSettings: @escaping () -> Void,
                                    onMessage: @escaping () -> Void, onFollow: @escaping () -> Void, onShare: @escaping () -> Void) -> UIStackView {
        if appearance.theme == "atmosphere" {
            return AtmosphereProfile.header(profile, width: width, top: top, appearance: appearance, own: own,
                following: following, counts: counts, onPhoto: onAvatar, onPeople: onPeople,
                onSettings: onSettings, onMessage: onMessage, onFollow: onFollow, onShare: onShare)
        }
        return LegacyProfileDesign.header(profile, width: width, top: top, appearance: appearance, own: own,
            following: following, counts: counts, onAvatar: onAvatar, onPeople: onPeople, onSettings: onSettings,
            onMessage: onMessage, onFollow: onFollow, onShare: onShare)
    }
    private static func accent(_ value: String) -> UIColor {
        switch value { case "mint": return .systemMint; case "violet": return .systemPurple; case "blue": return .systemBlue; case "rose": return .systemPink; default: return .kadrPeach }
    }
}

private extension UIView {
    var nearestController: UIViewController? {
        var candidate: UIResponder? = self
        while let next = candidate?.next { if let controller = next as? UIViewController { return controller }; candidate = next }
        return nil
    }
}

private final class ProfileBackdrop: UIView {
    var onPalette: ((UIColor) -> Void)?
    private let artwork = UIImageView()
    private let founderAura = FounderAura(frame: .zero)
    private var founder = false
    private let blurredBackdrop = UIImageView()
    private let blurMask = CAGradientLayer()
    private let edgeMask = CAGradientLayer()
    private let video = VideoSurface(frame: .zero)
    private let shade = GradientView()
    private var isVideo = false
    private var scrollOffset: CGFloat = 0
    private var mediaHeight: CGFloat = 260
    private var artworkTask: Task<Void, Never>?
    private var artworkRevision = UUID()
    private var portrait = false
    private var renderedMediaKey: String?
    private var renderedOwnerID: UUID?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        edgeMask.colors = [1, 1, 0.98, 0.88, 0.62, 0.22, 0].map { UIColor.black.withAlphaComponent(CGFloat($0)).cgColor }
        edgeMask.locations = [0, 0.56, 0.66, 0.76, 0.85, 0.94, 1]
        artwork.contentMode = .scaleAspectFill
        artwork.clipsToBounds = true
        addSubview(artwork)
        addSubview(video)
        blurredBackdrop.contentMode = .scaleAspectFill; blurredBackdrop.clipsToBounds = true
        blurMask.colors = [UIColor.clear.cgColor, UIColor.clear.cgColor,
                           UIColor.black.withAlphaComponent(0.25).cgColor, UIColor.black.cgColor, UIColor.black.cgColor]
        blurMask.locations = [0, 0.55, 0.65, 0.78, 1]
        blurredBackdrop.layer.mask = blurMask; addSubview(blurredBackdrop)
        let background = UIColor.systemBackground.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        let alphas: [CGFloat] = [0, 0, 0.03, 0.10, 0.22, 0.38, 0.56, 0.73, 0.87, 0.96, 1]
        shade.gradient.colors = alphas.map { background.withAlphaComponent($0).cgColor }
        shade.gradient.locations = [0, 0.33, 0.43, 0.51, 0.59, 0.67, 0.74, 0.81, 0.88, 0.94, 1]
        addSubview(shade); addSubview(founderAura); founderAura.isHidden = true
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func setScroll(offset: CGFloat, mediaHeight: CGFloat) {
        guard scrollOffset != offset || self.mediaHeight != mediaHeight else { return }
        scrollOffset = offset
        self.mediaHeight = mediaHeight
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let stretch = max(0, -scrollOffset)
        let height = mediaHeight + stretch
        let y = -max(0, scrollOffset)
        founderAura.frame = CGRect(x: 0, y: portrait ? y : 0, width: bounds.width, height: height)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        artwork.frame = CGRect(x: 0, y: portrait ? y : 0, width: bounds.width, height: height)
        video.frame = artwork.frame; blurredBackdrop.frame = artwork.frame
        // The blur mask is local to its image. Applying the scroll offset again
        // caused the blur boundary to slide across unrelated pixels of the photo.
        blurMask.frame = CGRect(x: 0, y: portrait ? -3 : 0, width: bounds.width, height: height)
        edgeMask.frame = CGRect(x: 0, y: y, width: bounds.width, height: height)
        shade.frame = CGRect(x: 0, y: y, width: bounds.width, height: height)
        CATransaction.commit()
    }

    func show(_ profile: Profile?, start: Double = 0, theme: String = "minimal") {
        founder = profile.map { AppGovernance.shared.founder($0) } ?? false
        founderAura.isHidden = !founder
        blurMask.locations = founder ? [0, 0.40, 0.57, 0.80, 1] : [0, 0.55, 0.65, 0.78, 1]
        let portrait = theme == "atmosphere"
        let url = portrait ? profile?.portraitURL : profile?.bannerURL
        let key = "\(profile?.id.uuidString ?? "guest")|\(url?.absoluteString ?? "avatar")|\(profile?.avatarRevision?.uuidString ?? "")|\(profile?.avatar?.hashValue ?? 0)|\(theme)|\(start)"
        guard key != renderedMediaKey else { return }
        let changedOwner = renderedOwnerID != profile?.id
        renderedMediaKey = key; renderedOwnerID = profile?.id
        artworkTask?.cancel(); artworkRevision = UUID(); let revision = artworkRevision
        self.portrait = portrait; layer.mask = portrait ? edgeMask : nil
        isVideo = url.flatMap { UTType(filenameExtension: $0.pathExtension) }?.conforms(to: .movie) == true
        if changedOwner || profile == nil { artwork.image = nil; blurredBackdrop.image = nil }
        blurredBackdrop.isHidden = !portrait
        if changedOwner || artwork.image == nil { updateShade(color: portrait ? UIColor(white: 0.16, alpha: 1) : .systemBackground, portrait: portrait) }
        if !isVideo {
            let fallback = portrait ? profile?.avatar : nil
            artworkTask = Task { [weak self] in
                let image: UIImage?
                if let url {
                    let loaded = await PhotoLoader.image(url, maxPixel: 1920)
                    if loaded == nil, let fallback { image = await Task.detached { UIImage(data: fallback) }.value }
                    else { image = loaded }
                }
                else if let fallback { image = await Task.detached { UIImage(data: fallback) }.value }
                else { image = nil }
                guard !Task.isCancelled, let self, self.artworkRevision == revision else { return }
                self.artwork.image = image
                if let image {
                    ProfilePhotoRenderer.render(image, includeBlur: portrait) { [weak self] rendered, color in
                        guard let self, self.artworkRevision == revision else { return }
                        if let rendered { self.blurredBackdrop.image = rendered }
                        self.updateShade(color: color, portrait: portrait)
                        self.onPalette?(color)
                    }
                }
            }
        }
        video.isHidden = !isVideo; video.load(isVideo ? url : nil)
        if isVideo, portrait, let url {
            artworkTask = Task { [weak self] in
                guard let poster = await VideoPoster.image(for: url, at: 0), !Task.isCancelled,
                      let self, self.artworkRevision == revision else { return }
                let image = UIImage(cgImage: poster)
                ProfilePhotoRenderer.render(image) { [weak self] rendered, color in
                    guard let self, self.artworkRevision == revision else { return }
                    self.blurredBackdrop.image = rendered; self.updateShade(color: color, portrait: true); self.onPalette?(color)
                }
            }
        }
        if isVideo { video.seek(to: max(0, start)) }
        setNeedsLayout()
    }

    func setPlaying(_ playing: Bool) { video.setPlaying(playing && isVideo, muted: true); founderAura.setPlaying(playing && founder) }

    private func updateShade(color: UIColor, portrait: Bool) {
        let background = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        let alphas: [CGFloat] = portrait ? [0, 0, 0.015, 0.06, 0.16, 0.32, 0.52, 0.72, 0.88, 0.97, 1] : [0, 0, 0.03, 0.10, 0.22, 0.38, 0.56, 0.73, 0.87, 0.96, 1]
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shade.gradient.colors = alphas.map { background.withAlphaComponent($0).cgColor }
        shade.gradient.locations = portrait ? [0, 0.46, 0.54, 0.60, 0.66, 0.72, 0.78, 0.84, 0.90, 0.96, 1] : [0, 0.33, 0.43, 0.51, 0.59, 0.67, 0.74, 0.81, 0.88, 0.94, 1]
        CATransaction.commit()
    }
}

final class ClipThumbnailCell: UICollectionViewCell {
    private let image = UIImageView()
    private let play = UIImageView(image: AppSymbol.image( "play.fill"))
    private let caption = UILabel()
    private let albumCount = UILabel()
    private var task: Task<Void, Never>?
    private var representedID: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        contentView.backgroundColor = .secondarySystemBackground
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        image.pin(to: contentView)
        play.contentMode = .scaleAspectFit
        play.tintColor = .white
        play.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        play.layer.shadowColor = UIColor.black.cgColor
        play.layer.shadowOpacity = 0.8
        play.layer.shadowRadius = 3
        play.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(play)
        NSLayoutConstraint.activate([
            play.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            play.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8)
        ])
        caption.font = .preferredFont(forTextStyle: .caption1); caption.textColor = .white
        caption.layer.shadowColor = UIColor.black.cgColor; caption.layer.shadowOpacity = 0.8; caption.layer.shadowRadius = 3
        caption.translatesAutoresizingMaskIntoConstraints = false; contentView.addSubview(caption)
        albumCount.font = .preferredFont(forTextStyle: .caption2); albumCount.textColor = .white
        albumCount.textAlignment = .center; albumCount.backgroundColor = UIColor.black.withAlphaComponent(0.4)
        albumCount.layer.cornerRadius = 10; albumCount.clipsToBounds = true
        albumCount.translatesAutoresizingMaskIntoConstraints = false; contentView.addSubview(albumCount)
        NSLayoutConstraint.activate([
            caption.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 28),
            caption.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            caption.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
            albumCount.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            albumCount.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            albumCount.widthAnchor.constraint(greaterThanOrEqualToConstant: 28),
            albumCount.heightAnchor.constraint(equalToConstant: 22)
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func prepareForReuse() {
        super.prepareForReuse()
        task?.cancel()
        representedID = nil
        image.image = nil
    }

    func show(_ clip: Clip, modern: Bool = false) {
        task?.cancel()
        caption.isHidden = !modern; caption.text = clip.caption
        let count = clip.media?.count ?? 1
        albumCount.isHidden = !modern || count < 2; albumCount.text = " \(count) "
        representedID = clip.id
        accessibilityLabel = (clip.isPhoto ? L("Фото. ") : L("Відео. ")) + (clip.caption.isEmpty ? L("Публікація") : clip.caption)
        image.image = nil
        play.image = AppSymbol.image( clip.isPhoto ? "square.on.square" : "play.fill")
        guard let url = clip.coverURL else { return }
        if clip.isPhoto {
            task = Task { [weak self] in
                let poster = await PhotoLoader.image(url, maxPixel: 480)
                guard !Task.isCancelled, self?.representedID == clip.id else { return }
                self?.image.image = poster
            }
            return
        }
        task = Task { [weak self] in
            guard let poster = await VideoPoster.image(for: url, at: clip.extras?.coverTime ?? 0.5), !Task.isCancelled,
                  let self, self.representedID == clip.id else { return }
            self.image.image = UIImage(cgImage: poster)
        }
    }
}
