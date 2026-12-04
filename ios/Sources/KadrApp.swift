import SwiftUI
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var tabs: KadrTabs?
    private var accentCoordinator: AppAccentCoordinator?
    private var updateCoordinator: UpdateAnnouncementCoordinator?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .dark
        window.tintColor = .kadrPeach
        let tabs = KadrTabs()
        self.tabs = tabs
        window.rootViewController = UIHostingController(rootView: KadrNavigationShell(tabs: tabs, state: tabs.toolbarState))
        self.window = window
        window.makeKeyAndVisible()
        accentCoordinator = AppAccentCoordinator(store: tabs.store, window: window)
        updateCoordinator = UpdateAnnouncementCoordinator(window: window, store: tabs.store)
        if let url = options.urlContexts.first?.url { DispatchQueue.main.async { tabs.open(link: url) } }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        if let url = URLContexts.first?.url { tabs?.open(link: url) }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        tabs?.sceneActive = true
    }

    func sceneWillResignActive(_ scene: UIScene) {
        tabs?.sceneActive = false
        tabs?.saveForBackground()
    }
}

extension UIColor {
    static let kadrPeach = UIColor { _ in AppAccent.current }
}

final class KadrTabs: UITabBarController, UITabBarControllerDelegate, UISheetPresentationControllerDelegate {
    let store = LocalStore()
    private lazy var feed = FeedController(store: store)
    private lazy var profile = ProfileController(store: store, profileID: nil)
    let toolbarState = KadrToolbarState()
    private var immersive = false

    override var prefersStatusBarHidden: Bool { immersive }
    override var childForStatusBarHidden: UIViewController? { nil }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var prefersHomeIndicatorAutoHidden: Bool { immersive }
    private let topEdge = UIScrollEdgeElementContainerInteraction()
    private let bottomEdge = UIScrollEdgeElementContainerInteraction()
    private weak var observedScroll: UIScrollView?
    private var observedImmersive = false
    private let addTab = UIViewController()
    private var appliedInboxEnabled = AppFeatureSnapshot.inboxEnabled
    private lazy var services = store.services
    private var social: any SocialRepository { services.social }
    private lazy var inbox = InboxController(store: store, repository: social)
    private var keepsFeedPlaying = false
    private weak var selectedScreen: UIViewController?
    private var welcomePresented = false
    private var nativeHeaderContext: KadrToolbarState.Context?
    private weak var nativeHeaderItem: UINavigationItem?
    private var nativeLeading: UIBarButtonItem?
    private var nativeTrailing: UIBarButtonItem?
    private var syncTask: Task<Void, Never>?
    private var syncRetry: Task<Void, Never>?
    private var syncFailures = 0
    private let connectivity = ConnectionWatcher()
    private var syncRequested = false
    private var cloudBootstrap: Task<Void, Never>?
    private let realtime = CloudRealtime()
    var sceneActive = false { didSet { AppFeatures.shared.setActive(sceneActive); updatePlayback(); if sceneActive { synchronizeIfConfigured(); realtime.start() } else { realtime.stop(); syncRetry?.cancel(); syncRetry = nil } } }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        delegate = self
        connectivity.onReconnect = { [weak self] in
            guard let self, self.sceneActive else { return }
            self.realtime.reconnect(); self.services.sync?.cancel(); self.syncTask?.cancel(); self.synchronizeIfConfigured()
            Task { await AppFeatures.shared.refresh() }
        }
        configureCloudConnection()
        AppFeatures.shared.setActive(true)
        NotificationCenter.default.addObserver(self, selector: #selector(featuresChanged), name: .kadrFeaturesDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(synchronizeIfConfigured), name: .kadrLocalDidChange, object: store)
        NotificationCenter.default.addObserver(self, selector: #selector(accentDidChange), name: .kadrAccentDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(cloudSessionChanged), name: .kadrCloudSessionChanged, object: nil)
        tabBar.tintColor = .kadrPeach
        feed.tabBarItem = UITabBarItem(title: L("Стрічка"), image: AppSymbol.image( "house"),
                                       selectedImage: AppSymbol.image( "house.fill"))
        profile.tabBarItem = UITabBarItem(title: L("Профіль"), image: AppSymbol.image( "person"),
                                          selectedImage: AppSymbol.image( "person.fill"))
        addTab.tabBarItem = UITabBarItem(title: L("Додати"), image: AppSymbol.image( "plus.circle.fill"), selectedImage: nil)
        inbox.tabBarItem = UITabBarItem(title: L("Вхідні"), image: AppSymbol.image( "tray"),
                                         selectedImage: AppSymbol.image( "tray.fill"))
        setViewControllers(AppFeatureSnapshot.inboxEnabled ? [feed, addTab, inbox, profile] : [feed, addTab, profile], animated: false)
        selectedScreen = feed
        configureActions()
        configureChrome()
        refresh(animated: false)
    }

    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); observedScroll = nil }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); topEdge.view?.removeInteraction(topEdge) }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        view.setNeedsLayout()
        updateChrome(for: selectedViewController, animated: false)
        updatePlayback()
        guard !welcomePresented else { return }
        welcomePresented = true
        let welcomeKey = CloudConfiguration.current == nil ? "hasSeenWelcome" : "hasSeenCloudWelcome"
        if store.active == nil && !UserDefaults.standard.bool(forKey: welcomeKey) {
            UserDefaults.standard.set(true, forKey: welcomeKey)
            openAccount()
        } else {
            showStoreError()
        }
    }

    private func configureActions() {
        feed.onReaction = { [weak self] clip, bookmark in self?.react(to: clip, bookmark: bookmark) }
        feed.onAuthor = { [weak self] id in self?.openAuthor(id) }
        feed.onComments = { [weak self] clip in self?.openComments(clip) }
        inbox.onSearch = { [weak self] in self?.openSearch() }
        inbox.onAccount = { [weak self] in self?.openAccount() }
        inbox.onProfile = { [weak self] id in self?.openAuthor(id) }
        inbox.onPost = { [weak self] clip in self?.openClip(clip) }
        inbox.onChat = { [weak self] peer in self?.openChat(peer) }
        inbox.onHeaderChange = { [weak self] in self?.updateSystemHeader(animated: false) }
        toolbarState.onInboxSection = { [weak self] index in
            guard let self else { return }
            self.toolbarState.inboxSection = index
            self.inbox.selectSection(index)
        }
        feed.onDescription = { [weak self] clip in
            guard let self else { return }
            self.showSheet(PostDescriptionController(clip: clip, store: self.store), detents: [.medium(), .large()], continuePlayback: true)
        }
        profile.onClip = { [weak self] clip in self?.openClip(clip) }
        profile.onAccount = { [weak self] in self?.openAccount() }
        profile.onCompact = { [weak self] title in self?.toolbarState.compactTitle = title }
        profile.onChange = { [weak self] in self?.refresh() }
        profile.onSignOut = { [weak self] in self?.signOut() }
        profile.usesToolbarDock = true
        profile.onDocked = { [weak self] docked in
            guard let self, self.toolbarState.profileDocked != docked else { return }
            self.toolbarState.profileDocked = docked
        }
        profile.onSectionChange = { [weak self] section in self?.toolbarState.profileSection = section }
        toolbarState.onProfileSection = { [weak self] section in self?.profile.select(section) }
        toolbarState.onProfileSectionHost = { [weak self] host, removing in
            self?.profile.setSectionToolbarHost(host, removing: removing)
        }

        toolbarState.onSettings = { [weak self] in
            guard let self else { return }; self.showSheet(SettingsController(store: self.store))
        }
        toolbarState.onSearch = { [weak self] in self?.openSearch() }
        toolbarState.onSignOut = { [weak self] in self?.signOut() }
        toolbarState.onChooseBanner = { [weak self] in self?.profile.chooseBanner() }
        toolbarState.onRemoveBanner = { [weak self] in self?.profile.removeBanner() }
        toolbarState.onImmersive = { [weak self] in
            guard let self else { return }
            self.setImmersive(!self.immersive)
        }

        toolbarState.onOverview = { [weak self] in
            guard let self else { return }
            self.toolbarState.overview = true
            self.feed.setOverview(true)
        }
        toolbarState.onSection = { [weak self] section in
            guard let self else { return }
            if section == .following && self.store.active == nil {
                self.openAccount()
                return
            }
            self.toolbarState.overview = false
            self.feed.setOverview(false)
            self.feed.selectSection(section)
            if self.toolbarState.feedSection != section { self.toolbarState.feedSection = section }
        }
    }

    private func configureChrome() {
        topEdge.edge = .top
        bottomEdge.edge = .bottom
        tabBar.addInteraction(bottomEdge)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateSystemHeader(animated: false)
        // Keep the existing full-bleed UIKit screens anchored to the window's top safe area.
        if let window = view.window {
            let inheritedTop = view.safeAreaInsets.top - additionalSafeAreaInsets.top
            let adjustment = window.safeAreaInsets.top - inheritedTop
            if abs(additionalSafeAreaInsets.top - adjustment) > 0.25 {
                additionalSafeAreaInsets.top = adjustment
            }
        }
        guard ownsVisibleNavigationBar else { return }
        updateEdgeEffects(for: selectedViewController)
        guard let header = navigationController?.navigationBar else { return }
        if topEdge.view !== header { header.addInteraction(topEdge) }
        if profile.isViewLoaded, selectedViewController === profile, store.active != nil {
            let glassFrame = navigationGlassFrame(in: header, relativeTo: profile.view)
            let bottom = glassFrame?.maxY ?? profile.view.convert(header.bounds, from: header).maxY
            if let frame = glassFrame, frame.width > profile.view.bounds.width / 2 {
                let leading = max(0, frame.minX)
                let trailing = max(0, profile.view.bounds.width - frame.maxX)
                if abs(profile.sectionInsets.leading - leading) > 0.25 || abs(profile.sectionInsets.trailing - trailing) > 0.25 {
                    profile.sectionInsets = .init(top: 0, leading: leading, bottom: 0, trailing: trailing)
                }
            }
            let barFrame = profile.view.convert(header.bounds, from: header)
            let buttonCenter = glassFrame?.midY ?? barFrame.midY
            let top = toolbarState.usesPortrait ? buttonCenter - 22 - profile.sectionControlVerticalOffset : (profile.usesToolbarDock ? buttonCenter - 22 : bottom + 2)
            if profile.sectionPinTop != top { profile.sectionPinTop = top }
        }
    }

    private func navigationGlassFrame(in container: UIView, relativeTo target: UIView) -> CGRect? {
        var frame: CGRect?
        if let effect = container as? UIVisualEffectView, effect.effect is UIGlassEffect,
           container.bounds.height >= 28, container.bounds.height <= 60,
           container.bounds.width <= target.bounds.width * 0.6 {
            frame = container.convert(container.bounds, to: target)
        }
        for child in container.subviews {
            if let rect = navigationGlassFrame(in: child, relativeTo: target) { frame = frame.map { $0.union(rect) } ?? rect }
        }
        return frame
    }

    private func setImmersive(_ enabled: Bool) {
        immersive = enabled
        feed.immersive = enabled
        toolbarState.immersive = enabled
        setTabBarHidden(enabled, animated: !UIAccessibility.isReduceMotionEnabled)
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect controller: UIViewController) -> Bool {
        if controller === addTab {
            openPublisher()
            return false
        }
        showHeader(for: controller, animated: true)
        return true
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        let changed = viewController !== selectedScreen
        selectedScreen = viewController
        refresh(animated: changed)
        if changed { UIAccessibility.post(notification: .screenChanged, argument: nil) }
    }

    private func refresh(animated: Bool = true) {
        if selectedViewController === inbox { inbox.refresh(); updateSystemHeader(animated: false) }
        if selectedViewController === profile { profile.refresh() }
        if selectedViewController === feed { feed.refresh() }
        updateChrome(for: selectedViewController, animated: animated)
        updatePlayback()
    }

    private func updateChrome(for controller: UIViewController?, animated: Bool) {
        guard ownsVisibleNavigationBar else { return }
        let isFeed = controller === feed
        if !isFeed && immersive { setImmersive(false) }
        if toolbarState.feedSection != feed.section { toolbarState.feedSection = feed.section }
        updateEdgeEffects(for: controller)
        showHeader(for: controller, animated: animated)
    }

    private var ownsVisibleNavigationBar: Bool {
        guard let navigationController else { return true }
        var root: UIViewController = self
        while let parent = root.parent, !(parent is UINavigationController) { root = parent }
        return navigationController.topViewController === root
    }
    private func updateEdgeEffects(for controller: UIViewController?) {
        guard ownsVisibleNavigationBar else { return }
        let isFeed = controller === feed
        let scroll: UIScrollView? = isFeed ? feed.edgeScrollView
            : controller === profile ? profile.edgeScrollView : controller === inbox ? inbox.scrollView : nil
        let changed = observedScroll !== scroll
        let hidden = isFeed && immersive
        if changed {
            observedScroll = scroll
            setContentScrollView(scroll, for: .all)
            var ancestor = parent
            while let controller = ancestor, !(controller is UINavigationController) {
                controller.setContentScrollView(scroll, for: .all)
                ancestor = controller.parent
            }
            bottomEdge.scrollView = scroll
            topEdge.scrollView = scroll
        }
        if changed || observedImmersive != hidden {
            observedImmersive = hidden
            scroll?.topEdgeEffect.style = .soft
            scroll?.bottomEdgeEffect.style = .soft
            scroll?.topEdgeEffect.isHidden = hidden
            if controller === profile { profile.updateTopEdgeVisibility() }
            scroll?.bottomEdgeEffect.isHidden = hidden
        }
    }

    private func showHeader(for controller: UIViewController?, animated: Bool) {
        let screen: KadrToolbarState.Screen
        if controller === profile { screen = .profile }
        else if controller === inbox { screen = .inbox }
        else { screen = .feed }
        let canSignOut = screen == .profile && store.active != nil
        let context = KadrToolbarState.Context(screen: screen, canSignOut: canSignOut,
                                               hasBanner: canSignOut && store.active?.bannerURL != nil,
                                               usesPortrait: canSignOut && store.studio.appearance.theme == "atmosphere")
        guard toolbarState.context != context else { return }
        // Only publish the toolbar context in the transaction. The UIKit content
        // representable has a no-op update, so video and grid layout do not animate.
        if animated && !UIAccessibility.isReduceMotionEnabled {
            withAnimation(.smooth(duration: 0.28)) { toolbarState.context = context }
        } else { toolbarState.context = context }
        updateSystemHeader(animated: animated)
        view.setNeedsLayout()
    }

    private func updateSystemHeader(animated: Bool) {
        guard !immersive, let navigationController else { return }
        var root: UIViewController = self
        while let parent = root.parent, !(parent is UINavigationController) { root = parent }
        // A pushed screen keeps its own navigation item and native back transition.
        guard navigationController.topViewController === root else { return }
        let item = root.navigationItem
        let context = toolbarState.context
        let changed = nativeHeaderContext != context || nativeHeaderItem !== item
        if changed {
            nativeHeaderContext = context; nativeHeaderItem = item
            if context.screen == .inbox {
                nativeTrailing = UIBarButtonItem(image: AppSymbol.image("square.and.pencil"), primaryAction: UIAction { [weak self] _ in self?.inbox.onSearch?() })
            } else if context.canSignOut && context.usesPortrait {
                nativeTrailing = UIBarButtonItem(image: AppSymbol.image("pencil"), menu: profile.profileEditMenu())
            } else if context.canSignOut {
                let action = UIAction { [weak self] _ in self?.toolbarState.onSignOut?() }
                nativeTrailing = context.usesPortrait
                    ? UIBarButtonItem(image: AppSymbol.image("rectangle.portrait.and.arrow.right"), primaryAction: action)
                    : UIBarButtonItem(title: L("Вийти"), primaryAction: action)
            } else {
                nativeTrailing = UIBarButtonItem(image: AppSymbol.image("magnifyingglass"), primaryAction: UIAction { [weak self] _ in self?.toolbarState.onSearch?() })
            }
            nativeTrailing?.accessibilityLabel = context.screen == .inbox ? L("Нова розмова") : context.canSignOut ? (context.usesPortrait ? L("Редагувати профіль") : L("Вийти")) : L("Пошук")
            nativeTrailing?.accessibilityIdentifier = "header.action"
            if context.screen == .inbox {
                nativeLeading = UIBarButtonItem(image: AppSymbol.image("line.3.horizontal.decrease"), menu: inbox.filterMenu ?? UIMenu(children: []))
                nativeLeading?.accessibilityLabel = L("Фільтр розмов")
            } else if context.screen == .feed {
                nativeLeading = UIBarButtonItem(image: AppSymbol.image("arrow.up.left.and.arrow.down.right"), primaryAction: UIAction { [weak self] _ in self?.toolbarState.onImmersive?() })
                nativeLeading?.accessibilityLabel = L("Безкінечний екран")
                nativeLeading?.accessibilityIdentifier = "feed.immersive"
            } else if context.canSignOut && context.usesPortrait {
                nativeLeading = UIBarButtonItem(image: AppSymbol.image("qrcode"), primaryAction: UIAction { [weak self] _ in self?.profile.openQRCode() })
                nativeLeading?.accessibilityLabel = L("QR-код профілю")
            } else if context.canSignOut {
                var actions = [
                    UIAction(title: L("Налаштування"), image: AppSymbol.image("gearshape")) { [weak self] _ in self?.toolbarState.onSettings?() },
                    UIAction(title: context.usesPortrait ? L("Вибрати фото профілю") : L("Вибрати фото або відео"), image: AppSymbol.image("photo.on.rectangle")) { [weak self] _ in self?.toolbarState.onChooseBanner?() }
                ]
                if context.hasBanner && !context.usesPortrait {
                    actions.append(UIAction(title: L("Прибрати банер"), image: AppSymbol.image("trash"), attributes: .destructive) { [weak self] _ in self?.toolbarState.onRemoveBanner?() })
                }
                nativeLeading = UIBarButtonItem(image: AppSymbol.image("photo.on.rectangle"), menu: UIMenu(children: actions))
                nativeLeading?.accessibilityLabel = context.usesPortrait ? L("Змінити фото профілю") : L("Змінити банер")
            } else { nativeLeading = nil }
        }
        if context.screen == .inbox { nativeLeading?.menu = inbox.filterMenu; nativeLeading?.isEnabled = !inbox.showingActivity }
        let animate = changed && animated && !UIAccessibility.isReduceMotionEnabled
        if changed || item.leftBarButtonItems?.first !== nativeLeading {
            item.setLeftBarButtonItems(nativeLeading.map { [$0] } ?? [], animated: animate)
        }
        if changed || item.rightBarButtonItems?.first !== nativeTrailing {
            item.setRightBarButtonItems(nativeTrailing.map { [$0] } ?? [], animated: animate)
        }
    }

    @objc private func accentDidChange() { toolbarState.accentRevision += 1; tabBar.tintColor = .kadrPeach }
    @objc private func cloudSessionChanged() { realtime.stop(); configureCloudConnection() }

    private func configureCloudConnection() {
        guard let configuration = CloudConfiguration.current else { return }
        store.isCloudEnabled = true
        realtime.onMessagesChanged = { [weak self] in
            guard let self else { return }
            NotificationCenter.default.post(name: .kadrMessagesDidChange, object: self.store)
        }
        realtime.onChange = { [weak self] in
            guard let self else { return }
            self.synchronizeIfConfigured()
            NotificationCenter.default.post(name: .kadrMessagesDidChange, object: self.store)
        }
        cloudBootstrap?.cancel()
        cloudBootstrap = Task { [weak self] in
            guard let self else { return }
            let owner = await CloudAuth.shared.userID
            self.bindCloudServices(owner: owner)
            if let owner, self.store.profile(owner) != nil { self.selectCloudProfile(owner) }
            else { self.selectCloudProfile(nil) }
            if owner != nil {
                do {
                    let transport = CloudTransport(baseURL: configuration.apiURL, token: { try await CloudAuth.shared.accessToken() })
                    let data = try await transport.data("me")
                    let profile = try JSONDecoder().decode(Profile.self, from: data)
                    guard profile.id == owner, !Task.isCancelled else { return }
                    if self.store.state.cloudDirtyOwners?.contains(profile.id) != true { self.store.acceptCloudProfile(profile) }
                    self.selectCloudProfile(profile.id)
                } catch { /* Keep an already authenticated cache available offline. */ }
            }
            self.refresh(animated: false); self.synchronizeIfConfigured()
            if self.sceneActive { self.realtime.start() }
        }
    }
    private func bindCloudServices(owner: UUID?) {
        guard let configuration = CloudConfiguration.current else { return }
        services.configureCloud(serverURL: configuration.apiURL, token: {
            guard await CloudAuth.shared.userID == owner else { throw CancellationError() }
            return try await CloudAuth.shared.accessToken()
        })
    }
    private func selectCloudProfile(_ id: UUID?) {
        guard store.state.activeID != id else { return }
        let previous = store.isApplyingRemote; store.isApplyingRemote = true; store.select(id); store.isApplyingRemote = previous
        NotificationCenter.default.post(name: .kadrCloudDidChange, object: store)
    }

    @objc private func synchronizeIfConfigured() {
        syncRetry?.cancel(); syncRetry = nil
        guard let engine = services.sync else { return }
        syncRequested = true
        guard syncTask == nil else { return }
        syncRequested = false
        syncTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.syncTask = nil
                if self.syncRequested && self.syncRetry == nil { self.synchronizeIfConfigured() }
            }
            do {
                try await Task.sleep(for: .milliseconds(600))
                try await engine.synchronize()
                self.syncFailures = 0
                self.store.cloudLastError = nil; self.store.cloudLastSync = Date()
                self.refresh(animated: false)
                if self.store.isCloudEnabled {
                    NotificationCenter.default.post(name: .kadrMessagesDidChange, object: self.store)
                    NotificationCenter.default.post(name: .kadrCloudDidChange, object: self.store)
                }
            } catch {
                if !(error is CancellationError), !Task.isCancelled {
                    let failure = KadrFailure.wrap(error, operation: "sync.exchange")
                    self.store.cloudLastError = failure.report
                    if failure.retryable && self.sceneActive {
                        self.syncFailures = min(5, self.syncFailures + 1)
                        let seconds = min(30, 1 << self.syncFailures)
                        self.syncRetry = Task { [weak self] in
                            do { try await Task.sleep(for: .milliseconds(seconds * 1000 + Int.random(in: 0...250))) } catch { return }
                            guard let self, self.sceneActive else { return }; self.synchronizeIfConfigured()
                        }
                    } else { self.syncRequested = false }
                    self.refresh(animated: false)
                    NotificationCenter.default.post(name: .kadrCloudDidChange, object: self.store)
                }
            }
        }
    }

    private func updatePlayback() {
        guard isViewLoaded else { return }
        feed.playbackEnabled = sceneActive && selectedViewController === feed && (presentedViewController == nil || keepsFeedPlaying)
    }

    func saveForBackground() { store.flushForBackground() }

    private func signOut() {
        if CloudConfiguration.current != nil {
            Task { [weak self] in
                await CloudAuth.shared.signOut()
                guard let self else { return }; self.selectCloudProfile(nil); self.bindCloudServices(owner: nil)
                self.realtime.stop(); if self.sceneActive { self.realtime.start() }; self.refresh(); self.synchronizeIfConfigured()
            }
            return
        }
        store.select(nil)
        if store.active == nil { feed.selectSection(.recommended) }
        refresh()
        showStoreError()
    }

    func open(link: URL) {
        guard link.scheme == "kadr" else { return }
        let key = link.lastPathComponent
        let action: () -> Void = { [weak self] in
            guard let self else { return }
            if link.host == "profile", let profile = self.store.profiles.first(where: { $0.handle == key }) { self.openAuthor(profile.id) }
            else if link.host == "post", let clip = self.store.allClips.first(where: { $0.id == key }) { self.openClip(clip) }
            else { self.showMessage(L("Цей матеріал ще недоступний локально.")) }
        }
        if presentedViewController != nil { closeSheet(completion: action) } else { action() }
    }

    private func openSearch() {
        let search = SearchController(store: store, repository: social)
        search.onAccount = { [weak self] in self?.closeSheet { self?.openAccount() } }
        search.onChange = { [weak self] in self?.refresh() }
        search.onClip = { [weak self, weak search] clip in
            self?.openClip(clip, from: search?.navigationController)
        }
        showSheet(search)
    }

    private func react(to clip: Clip, bookmark: Bool) {
        guard store.active != nil else { openAccount(); return }
        let previous = bookmark ? store.bookmarked(clip) : store.liked(clip)
        store.toggleReaction(clip, bookmark: bookmark)
        if showStoreError() { return }
        let selected = bookmark ? store.bookmarked(clip) : store.liked(clip)
        if selected != previous {
            if store.studio.preferences.haptics { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
            feed.updateReactions(bounce: bookmark ? .bookmark : .like)
        }
    }

    private func openAccount(afterAuthentication: (() -> Void)? = nil) {
        if CloudConfiguration.current != nil {
            let account = CloudAccountController(store: store)
            account.onGuest = { [weak self] in self?.closeSheet() }
            account.onAuthenticated = { [weak self] profile in
                guard let self else { return }
                self.store.acceptCloudProfile(profile); self.selectCloudProfile(profile.id); self.bindCloudServices(owner: profile.id)
                self.realtime.stop(); if self.sceneActive { self.realtime.start() }
                self.closeSheet { [weak self] in self?.refresh(); self?.synchronizeIfConfigured(); afterAuthentication?() }
            }
            showSheet(account); return
        }
        let account = AccountController(store: store)
        account.onGuest = { [weak self] in self?.closeSheet() }
        account.onAuthenticated = { [weak self] in
            self?.closeSheet {
                self?.feed.selectSection(.recommended)
                self?.refresh()
                if let afterAuthentication { afterAuthentication() }
                else if let self, self.store.studio.appearance.interests.isEmpty {
                    let interests = InterestPickerController(store: self.store)
                    interests.onComplete = { [weak self] in self?.closeSheet() }
                    self.showSheet(interests)
                }
            }
        }
        showSheet(account)
    }

    private func openComments(_ clip: Clip) {
        guard clip.settings.allowsComments else { return }
        let comments = CommentsController(store: store, clip: clip)
        comments.onAccount = { [weak self] in
            self?.closeSheet {
                self?.openAccount(afterAuthentication: { [weak self] in self?.openComments(clip) })
            }
        }
        comments.onComment = { [weak self] in self?.feed.updateReactions() }
        showSheet(comments, detents: [.medium(), .large()], continuePlayback: true)
    }

    private func openPublisher() {
        guard store.active != nil else { openAccount(); return }
        let publisher = PublishController(store: store)
        publisher.onClose = { [weak self, weak publisher] in
            guard let publisher else { return }; self?.closePublisher(publisher)
        }
        publisher.onPublish = { [weak self, weak publisher] clip in
            guard let publisher else { return }
            self?.closePublisher(publisher) {
                guard let self else { return }
                self.selectedViewController = self.feed
                self.selectedScreen = self.feed
                self.feed.selectSection(.recommended, preferredID: clip.id)
                self.refresh()
            }
        }
        if let navigationController {
            feed.playbackEnabled = false
            publisher.hidesBottomBarWhenPushed = true
            navigationController.topViewController?.navigationItem.backButtonDisplayMode = .minimal
            navigationController.pushViewController(publisher, animated: !UIAccessibility.isReduceMotionEnabled)
        } else { showFullScreen(publisher) }
    }

    private func closePublisher(_ publisher: PublishController, completion: (() -> Void)? = nil) {
        guard let navigation = publisher.navigationController else { return }
        if navigation.viewControllers.first === publisher {
            closeSheet(completion: completion)
        } else {
            navigation.popViewController(animated: !UIAccessibility.isReduceMotionEnabled)
            if let transition = navigation.transitionCoordinator {
                transition.animate(alongsideTransition: nil) { _ in completion?() }
            } else { completion?() }
        }
    }

    private func openAuthor(_ id: UUID) {
        guard store.profile(id) != nil else { return }
        if store.active?.id == id {
            selectedViewController = profile
            selectedScreen = profile
            refresh()
            return
        }
        let author = ProfileController(store: store, profileID: id)
        author.onClip = { [weak self, weak author] clip in
            self?.openClip(clip, from: author?.navigationController)
        }
        author.onChange = { [weak self] in self?.feed.refresh() }
        author.onAccount = { [weak self] in self?.closeSheet { self?.openAccount() } }
        showSheet(author)
    }

    @objc private func featuresChanged() {
        guard appliedInboxEnabled != AppFeatureSnapshot.inboxEnabled else { return }
        if let transition = navigationController?.transitionCoordinator {
            let scheduled = transition.animate(alongsideTransition: nil) { [weak self] _ in
                DispatchQueue.main.async { self?.featuresChanged() }
            }
            if scheduled { return }
        }
        services.sync?.cancel(); syncTask?.cancel()
        let enabled = AppFeatureSnapshot.inboxEnabled
        appliedInboxEnabled = enabled
        let previous = selectedViewController
        if !enabled, previous === inbox { selectedViewController = feed; selectedScreen = feed }
        setViewControllers(enabled ? [feed, addTab, inbox, profile] : [feed, addTab, profile], animated: !UIAccessibility.isReduceMotionEnabled)
        if previous !== inbox, let previous, viewControllers?.contains(where: { $0 === previous }) == true { selectedViewController = previous }
        if !enabled, let navigation = navigationController,
           let index = navigation.viewControllers.firstIndex(where: { $0 is ChatController }) {
            if index > 0 {
                navigation.topViewController?.dismiss(animated: false)
                navigation.setViewControllers(Array(navigation.viewControllers.prefix(index)), animated: !UIAccessibility.isReduceMotionEnabled)
            }
        }
        if !enabled, let modal = presentedViewController as? UINavigationController,
           let index = modal.viewControllers.firstIndex(where: { $0 is ChatController }) {
            if index > 0 { modal.setViewControllers(Array(modal.viewControllers.prefix(index)), animated: true) }
            else { modal.dismiss(animated: true) }
        }
        profile.refresh(); refresh()
        if enabled { inbox.refresh() }; synchronizeIfConfigured()
    }

    private func openChat(_ peer: Profile) {
        guard AppFeatureSnapshot.inboxEnabled else { return }
        guard store.active != nil else { openAccount(); return }
        let chat = ChatController(store: store, repository: social, peer: peer)
        chat.hidesBottomBarWhenPushed = true
        if let navigationController {
            feed.playbackEnabled = false
            navigationController.topViewController?.navigationItem.backButtonDisplayMode = .minimal
            navigationController.pushViewController(chat, animated: !UIAccessibility.isReduceMotionEnabled)
        } else { showFullScreen(chat) }
    }

    private func openClip(_ clip: Clip, from presenter: UIViewController? = nil) {
        let player = ClipPreviewController(clip: clip, store: store)
        if let presenter {
            player.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak player] _ in
                player?.dismiss(animated: true)
            })
            presenter.present(UINavigationController(rootViewController: player), animated: true)
        } else {
            showSheet(player)
        }
    }

    private func showFullScreen(_ controller: UIViewController) {
        guard presentedViewController == nil else { return }
        feed.playbackEnabled = false
        let navigation = UINavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: true)
    }

    private func showSheet(_ controller: UIViewController,
                           detents: [UISheetPresentationController.Detent] = [.large()],
                           continuePlayback: Bool = false) {
        guard presentedViewController == nil else { return }
        keepsFeedPlaying = continuePlayback
        if !continuePlayback { feed.playbackEnabled = false }
        let close = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.closeSheet()
        })
        close.accessibilityIdentifier = "sheet.close"
        controller.navigationItem.leftBarButtonItem = close
        let navigation = UINavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = detents
            sheet.prefersGrabberVisible = true
            sheet.delegate = self
        }
        present(navigation, animated: true)
    }

    private func closeSheet(completion: (() -> Void)? = nil) {
        dismiss(animated: true) { [weak self] in
            self?.keepsFeedPlaying = false
            self?.refresh()
            completion?()
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        keepsFeedPlaying = false
        refresh()
    }

    @discardableResult
    private func showStoreError() -> Bool {
        guard let error = store.errorMessage, presentedViewController == nil else { return false }
        store.errorMessage = nil
        showMessage(error)
        return true
    }
}

