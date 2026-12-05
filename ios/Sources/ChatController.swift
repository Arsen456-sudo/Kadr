import UIKit
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers
import QuickLook

final class ChatController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextViewDelegate, UISearchResultsUpdating, PHPickerViewControllerDelegate, UIDocumentPickerDelegate, QLPreviewControllerDataSource {
    private let store: LocalStore
    private let repository: any SocialRepository
    private let peer: Profile
    private let accountID: UUID?
    private var isSaved: Bool { accountID == peer.id }
    private let table = UITableView()
    private var query = ""
    private var replyTo: UUID?
    private var audioPlayer: AVAudioPlayer?
    private var attachment: URL?
    private var attachmentKind: String?
    private var sharedPost: String?
    private var visibleRows: [ChatMessage] { query.isEmpty ? rows : rows.filter { $0.text.localizedCaseInsensitiveContains(query) } }
    private let field = ChatComposerTextView(frame: .zero, textContainer: nil)
    private let replyBanner = UIStackView()
    private let replyPreview = makeLabel(.caption1)
    private var attachmentButton: UIButton?
    private var palette = ChatPalette.make(source: nil, traits: .current)
    private var wallpaperColor: ChatRGB?
    private var paletteRevision = UUID()
    private var contextMenuActive = false
    private var pendingMenuAction: (() -> Void)?
    private var contexts: [UUID: ChatRowContext] = [:]
    private let attachmentPreview = UIImageView()
    private let previewRow = UIView()
    private let removeAttachment = UIButton(configuration: .glass())
    private var composerGroup: UIVisualEffectView?
    private let composerEdge = UIScrollEdgeElementContainerInteraction()
    private var attachmentTask: Task<Void, Never>?
    private var canCompose: Bool {
        AppFeatureSnapshot.inboxEnabled && accountID != nil && accountID == store.active?.id && (isSaved || !store.studio.preferences.blocked.contains(peer.id))
    }
    private let send = UIButton(configuration: .glass())
    private var rows: [ChatMessage] = []
    private var loadTask: Task<Void, Never>?
    private var loadAgain = false
    private var chatVisible = false
    private var refreshTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?
    private var retryID: UUID?
    private var retryText: String?
    private let wallpaper = UIImageView()
    private let wallpaperShade = UIView()
    private let portraitImageView = UIImageView()
    private var displayedAvatar: UIImage?
    private var pickingWallpaper = false
    private var hasLoaded = false
    private var animatedIDs = Set<UUID>()
    private var followsLatest = true
    private var isAnimatingToLatest = false
    private var adjustingViewport = false
    private var updatingRows = false
    private let sizingCell = CloudMessageCell(style: .default, reuseIdentifier: nil)
    private struct RowSize { let message: ChatMessage; let reply: String?; let context: ChatRowContext; let height: CGFloat }
    private var rowSizes: [UUID: RowSize] = [:]
    private var measuredWidth: CGFloat = 0
    private var measuredFont: CGFloat = 0
    private var messageWidth: CGFloat { max(80, table.bounds.width - table.safeAreaInsets.left - table.safeAreaInsets.right) }
    private var mediaOpenTask: Task<Void, Never>?
    private var avatarTask: Task<Void, Never>?
    private var previewFile: URL?
    private var wallpaperTask: Task<Void, Never>?
    private var wallpaperKey: String { "kadr.chat.wallpaper." + (accountID?.uuidString ?? "guest") + "." + peer.id.uuidString }

    init(store: LocalStore, repository: any SocialRepository, peer: Profile) {
        self.store = store
        self.repository = repository
        self.peer = peer
        accountID = store.active?.id
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Use init(store:repository:peer:)") }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = isSaved ? L("Збережені повідомлення") : "@\(peer.handle)"
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.backButtonDisplayMode = .minimal
        if navigationController?.viewControllers.first === self {
            navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
            navigationItem.leftBarButtonItem?.accessibilityLabel = L("Назад до розмов")
        }
        view.backgroundColor = .systemBackground
        wallpaper.contentMode = .scaleAspectFill; wallpaper.clipsToBounds = true
        wallpaper.pin(to: view)
        wallpaperShade.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.22)
        wallpaperShade.isUserInteractionEnabled = false; wallpaperShade.pin(to: view)
        restoreWallpaper()
        table.dataSource = self
        table.delegate = self
        navigationItem.searchController = nil
        navigationItem.hidesSearchBarWhenScrolling = true
        let portrait = UIButton(type: .custom)
        portrait.translatesAutoresizingMaskIntoConstraints = false
        portrait.widthAnchor.constraint(equalToConstant: 44).isActive = true
        portrait.heightAnchor.constraint(equalToConstant: 44).isActive = true
        let glass = glassIsland()
        glass.isUserInteractionEnabled = false
        glass.cornerConfiguration = .capsule()
        glass.pin(to: portrait)
        portraitImageView.contentMode = .scaleAspectFill
        portraitImageView.layer.cornerRadius = 18
        portraitImageView.clipsToBounds = true
        portraitImageView.pin(to: glass.contentView, insets: .init(top: 4, leading: 4, bottom: 4, trailing: 4))
        portrait.accessibilityLabel = isSaved ? L("Про Збережене") : L("Відкрити профіль @") + peer.handle
        portrait.addAction(UIAction { [weak self] _ in self?.openProfile() }, for: .primaryActionTriggered)
        let avatar = UIBarButtonItem(customView: portrait)
        avatar.hidesSharedBackground = true
        navigationItem.rightBarButtonItem = avatar
        setAvatarImage(peer.avatar.flatMap { UIImage(data: $0) })
        if !isSaved, peer.avatar == nil, let url = peer.avatarRemoteURL {
            avatarTask = Task { [weak self] in
                let image = await PhotoLoader.image(url, maxPixel: 100)
                guard !Task.isCancelled, let self, let image else { return }
                if let transition = self.transitionCoordinator {
                    transition.animate(alongsideTransition: nil) { [weak self] _ in self?.setAvatarImage(image) }
                } else { self.setAvatarImage(image) }
            }
        }
        table.rowHeight = UITableView.automaticDimension; table.estimatedRowHeight = 88
        table.separatorStyle = .none
        table.backgroundColor = .clear
        table.contentInset = .init(top: 12, left: 0, bottom: 12, right: 0)
        table.topEdgeEffect.style = .soft; table.bottomEdgeEffect.style = .soft
        setContentScrollView(table, for: .all)
        table.keyboardDismissMode = .interactive
        table.contentInsetAdjustmentBehavior = .never
        table.allowsSelection = false
        table.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(table)
        field.text = store.studio.chatDrafts[peer.id.uuidString]
        field.placeholder = L("Повідомлення")
        field.returnKeyType = .send
        field.font = .preferredFont(forTextStyle: .body); field.adjustsFontForContentSizeCategory = true
        field.textColor = .label
        field.delegate = self
        field.accessibilityLabel = L("Текст повідомлення")
        let island = glassIsland()
        island.cornerConfiguration = .capsule(maximumRadius: 26)
        attachmentPreview.contentMode = .scaleAspectFill; attachmentPreview.clipsToBounds = true
        attachmentPreview.layer.cornerRadius = 16; attachmentPreview.layer.cornerCurve = .continuous
        attachmentPreview.translatesAutoresizingMaskIntoConstraints = false
        previewRow.addSubview(attachmentPreview)
        removeAttachment.configuration?.image = AppSymbol.image("xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
        removeAttachment.accessibilityLabel = L("Скасувати")
        removeAttachment.configuration?.cornerStyle = .capsule
        removeAttachment.translatesAutoresizingMaskIntoConstraints = false
        previewRow.addSubview(removeAttachment)
        removeAttachment.addAction(UIAction { [weak self] _ in self?.clearAttachment() }, for: .primaryActionTriggered)
        let previewHeight = previewRow.heightAnchor.constraint(equalToConstant: 84); previewHeight.priority = .init(999)
        NSLayoutConstraint.activate([
            previewHeight,
            attachmentPreview.leadingAnchor.constraint(equalTo: previewRow.leadingAnchor), attachmentPreview.topAnchor.constraint(equalTo: previewRow.topAnchor),
            attachmentPreview.widthAnchor.constraint(equalToConstant: 84), attachmentPreview.heightAnchor.constraint(equalToConstant: 84),
            removeAttachment.trailingAnchor.constraint(equalTo: attachmentPreview.trailingAnchor, constant: -4), removeAttachment.topAnchor.constraint(equalTo: attachmentPreview.topAnchor, constant: 4),
            removeAttachment.widthAnchor.constraint(equalToConstant: 24), removeAttachment.heightAnchor.constraint(equalToConstant: 24),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 24), island.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        ])
        previewRow.isHidden = true
        let cancelReply = UIButton(configuration: .plain())
        cancelReply.configuration?.image = AppSymbol.image("xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        cancelReply.accessibilityLabel = L("Скасувати")
        cancelReply.addAction(UIAction { [weak self] _ in self?.setReply(nil) }, for: .primaryActionTriggered)
        replyPreview.numberOfLines = 2
        replyBanner.addArrangedSubview(replyPreview); replyBanner.addArrangedSubview(cancelReply)
        replyBanner.spacing = 8; replyBanner.alignment = .center; replyBanner.isHidden = true
        let input = UIStackView(arrangedSubviews: [replyBanner, previewRow]); input.axis = .vertical; input.spacing = 4
        input.pin(to: island.contentView, insets: .init(top: 5, leading: 5, bottom: 5, trailing: 5))
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        send.configuration?.image = AppSymbol.image("arrow.up", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold))
        send.configuration?.cornerStyle = .capsule
        send.accessibilityLabel = L("Надіслати повідомлення")
        send.widthAnchor.constraint(equalToConstant: 38).isActive = true
        send.heightAnchor.constraint(equalToConstant: 38).isActive = true
        send.addAction(UIAction { [weak self] _ in self?.sendMessage() }, for: .primaryActionTriggered)
        let attach = UIButton(configuration: .glass()); attachmentButton = attach
        attach.configuration?.image = AppSymbol.image("plus")
        attach.accessibilityLabel = L("Додати вкладення")
        attach.widthAnchor.constraint(equalToConstant: 38).isActive = true
        attach.heightAnchor.constraint(equalToConstant: 38).isActive = true
        attach.configuration?.cornerStyle = .capsule
        attach.menu = UIMenu(children: [UIAction(title: L("Фотографія"), image: AppSymbol.image("photo")) { [weak self] _ in
            guard let self else { return }; var configuration = PHPickerConfiguration(); configuration.filter = .images; configuration.selectionLimit = 1
            let picker = PHPickerViewController(configuration: configuration); picker.delegate = self; self.present(picker, animated: true)
        }, UIAction(title: L("Голосове повідомлення"), image: AppSymbol.image("mic")) { [weak self] _ in
            guard let self else { return }; let recorder = VoiceRecorderController()
            recorder.onSend = { [weak self, weak recorder] url in
                let retained = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("m4a")
                do { try FileManager.default.copyItem(at: url, to: retained) } catch { self?.showFailure(error); return }
                self?.attachment = retained; self?.attachmentKind = "audio"; self?.field.text = L("Голосове повідомлення")
                self?.sendMessage(); recorder?.navigationController?.popViewController(animated: true)
            }; self.navigationController?.pushViewController(recorder, animated: true)
        }, UIAction(title: L("Публікація"), image: AppSymbol.image("play.rectangle")) { [weak self] _ in
            guard let self else { return }; let page = ActionListController(L("Надіслати публікацію"))
            page.rows = self.store.allClips.map { clip in StudioRow(title: clip.caption, icon: "play", action: { [weak self, weak page] in
                self?.sharedPost = clip.id; self?.field.text = clip.caption.isEmpty ? L("Публікація") : clip.caption
                self?.sendMessage(); page?.navigationController?.popViewController(animated: true)
            }) }; self.navigationController?.pushViewController(page, animated: true)
        }, UIAction(title: L("Файл"), image: AppSymbol.image("doc")) { [weak self] _ in
            guard let self else { return }
            let types: [UTType] = [UTType.item]
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
            picker.delegate = self; self.present(picker, animated: true)
        }, UIAction(title: L("Шпалери з фото"), image: AppSymbol.image("photo.artframe")) { [weak self] _ in
            guard let self else { return }; self.pickingWallpaper = true
            var configuration = PHPickerConfiguration(); configuration.filter = .images; configuration.selectionLimit = 1
            let picker = PHPickerViewController(configuration: configuration); picker.delegate = self; self.present(picker, animated: true)
        }, UIAction(title: L("Прибрати шпалери"), image: AppSymbol.image("rectangle")) { [weak self] _ in self?.removeWallpaper() },
        UIAction(title: L("Закріпити / відкріпити розмову"), image: AppSymbol.image("pin")) { [weak self] _ in
            guard let self else { return }; self.store.changeStudio { account in
                if account.pinnedChats.remove(self.peer.id) == nil { account.pinnedChats.insert(self.peer.id) }
            }
        }])
        if let choices = attach.menu?.children {
            let media = UIMenu(options: .displayInline, children: Array(choices.prefix(4)))
            let appearance = UIMenu(title: L("Шпалери чату"), image: AppSymbol.image("photo.artframe"), children: Array(choices.dropFirst(4).prefix(2)))
            let conversation = UIMenu(options: .displayInline, children: Array(choices.dropFirst(6)))
            attach.menu = UIMenu(children: [media, appearance, conversation])
        }
        attach.showsMenuAsPrimaryAction = true
        let typingRow = UIStackView(arrangedSubviews: [attach, field, send])
        typingRow.spacing = 8
        typingRow.alignment = .center
        attach.configuration = .plain()
        attach.configuration?.image = AppSymbol.image("plus")
        send.configuration = .filled()
        send.configuration?.cornerStyle = .capsule
        send.configuration?.image = AppSymbol.image("arrow.up")
        input.addArrangedSubview(typingRow)
        let group = island
        composerGroup = island
        view.addSubview(island)
        island.translatesAutoresizingMaskIntoConstraints = false
        composerEdge.scrollView = table
        composerEdge.edge = .bottom
        island.addInteraction(composerEdge)
        NSLayoutConstraint.activate([
            table.topAnchor.constraint(equalTo: view.topAnchor),
            table.leadingAnchor.constraint(equalTo: view.leadingAnchor), table.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            group.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            group.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            group.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -8)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(messagesChanged(_:)), name: .kadrMessagesDidChange, object: store)
        NotificationCenter.default.addObserver(self, selector: #selector(permissionsChanged), name: .kadrLocalDidChange, object: store)
        NotificationCenter.default.addObserver(self, selector: #selector(permissionsChanged), name: .kadrFeaturesDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(textSizeChanged), name: UIContentSizeCategory.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(textSizeChanged), name: UIAccessibility.boldTextStatusDidChangeNotification, object: nil)
        updateSend(); applyPalette()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (controller: ChatController, _: UITraitCollection) in controller.applyPalette(); controller.setAvatarImage(controller.displayedAvatar) }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateViewport()
    }
    private var latestOffset: CGFloat {
        max(-table.adjustedContentInset.top, table.contentSize.height + table.adjustedContentInset.bottom - table.bounds.height)
    }
    private var isNearLatest: Bool { latestOffset - table.contentOffset.y <= 32 }
    private func updateViewport() {
        guard !adjustingViewport, !updatingRows, let group = composerGroup, table.bounds.height > 0 else { return }
        adjustingViewport = true; defer { adjustingViewport = false }
        let bar = navigationController?.navigationBar
        let top = (bar.map { $0.convert($0.bounds, to: view).maxY } ?? view.safeAreaInsets.top) + 8
        let bottom = max(12, view.bounds.maxY - group.frame.minY + 8)
        let changed = abs(table.contentInset.bottom - bottom) > 0.5 || abs(table.contentInset.top - top) > 0.5
        let previousOffset = table.contentOffset
        if changed {
            isAnimatingToLatest = false
            table.contentInset = .init(top: top, left: 0, bottom: bottom, right: 0)
            table.verticalScrollIndicatorInsets = table.contentInset
            if !followsLatest, !table.isDragging, !table.isDecelerating { table.contentOffset = previousOffset }
        }
        if followsLatest, !isAnimatingToLatest, !table.isDragging, !table.isDecelerating {
            let target = latestOffset
            if abs(table.contentOffset.y - target) > 0.5 { table.setContentOffset(CGPoint(x: 0, y: target), animated: false) }
        }
    }
    private func scrollToLatest(animated: Bool) {
        guard table.bounds.height > 0 else { view.setNeedsLayout(); return }
        let target = latestOffset
        guard abs(table.contentOffset.y - target) > 0.5 else { return }
        isAnimatingToLatest = animated
        table.setContentOffset(CGPoint(x: 0, y: target), animated: animated)
    }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        guard scrollView === table else { return }
        isAnimatingToLatest = false; followsLatest = false
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === table else { return }
        if !adjustingViewport, scrollView.isDragging || scrollView.isDecelerating { followsLatest = isNearLatest }
    }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === table else { return }
        if !decelerate { followsLatest = isNearLatest }
    }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { if scrollView === table { followsLatest = isNearLatest } }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { if scrollView === table { isAnimatingToLatest = false } }
    func textViewDidBeginEditing(_ textView: UITextView) {
        followsLatest = true; isAnimatingToLatest = false
        view.setNeedsLayout()
    }
    @objc private func permissionsChanged() {
        if !canCompose { sendTask?.cancel() }
        updateSend()
        for case let cell as CloudMessageCell in table.visibleCells { cell.setReactionsEnabled(canCompose) }
    }
    private func clearAttachment() {
        attachmentTask?.cancel(); attachmentTask = nil
        if let source = attachment, source.deletingLastPathComponent().standardizedFileURL == FileManager.default.temporaryDirectory.standardizedFileURL { try? FileManager.default.removeItem(at: source) }
        attachment = nil; attachmentKind = nil; attachmentPreview.image = nil; previewRow.isHidden = true
        updateSend(); animateComposerLayout()
    }
    private func animateComposerLayout() {
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.view.layoutIfNeeded() }
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        chatVisible = true
        updateSend()
        let cached = store.messages(with: peer.id); if !cached.isEmpty { applyMessages(cached) }; loadMessages()
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                guard let self else { return }
                if self.view.window?.windowScene?.activationState == .foregroundActive { self.loadMessages() }
            }
        }
    }
    @objc private func messagesChanged(_ notification: Notification) {
        guard chatVisible else { return }
        applyMessages(store.messages(with: peer.id))
        if notification.userInfo?["cacheOnly"] as? Bool != true { loadMessages() }
    }
    private func loadMessages() {
        guard chatVisible else { return }
        if loadTask != nil { loadAgain = true; return }
        guard accountID != nil, accountID == store.active?.id else { field.isEnabled = false; send.isEnabled = false; return }
        loadTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.loadTask = nil
                if self.loadAgain && self.chatVisible { self.loadAgain = false; self.loadMessages() }
            }
            do {
                let messages = try await self.repository.messages(with: self.peer.id)
                guard !Task.isCancelled, self.store.active?.id == self.accountID else { return }
                self.applyMessages(messages)
            } catch {
                if !Task.isCancelled, !self.hasLoaded { self.showFailure(error) }
            }
        }
    }
    @objc private func textSizeChanged() {
        rowSizes.removeAll(); measuredFont = 0
        applyMessages(rows, force: true); field.updateMetrics(); view.setNeedsLayout()
    }
    private func applyMessages(_ messages: [ChatMessage], force: Bool = false) {
        // Cache notifications and the subsequent HTTP response often carry the
        // same rows. Do not restart layout or scrolling for an identical snapshot.
        let nextContexts = Dictionary(messages.indices.map { (messages[$0].id, rowContext(at: $0, in: messages)) }, uniquingKeysWith: { _, value in value })
        guard force || !hasLoaded || rows != messages || contexts != nextContexts else { return }
        let previousContexts = contexts
        let previousRows = rows
        let oldIDs = Set(previousRows.map(\.id))
        let previousText = Dictionary(previousRows.map { ($0.id, String($0.text.prefix(80))) }, uniquingKeysWith: { _, value in value })
        let nextText = Dictionary(messages.map { ($0.id, String($0.text.prefix(80))) }, uniquingKeysWith: { _, value in value })
        let first = !hasLoaded
        let following = first || (followsLatest && !table.isDragging && !table.isDecelerating)
        let anchor = table.indexPathsForVisibleRows?.first
        let anchorID = anchor.flatMap { visibleRows.indices.contains($0.row) ? visibleRows[$0.row].id : nil }
        let anchorDelta = anchor.map { table.rectForRow(at: $0).minY - table.contentOffset.y } ?? 0
        if !first, following { animatedIDs.formUnion(messages.map(\.id).filter { !oldIDs.contains($0) }) }
        rows = messages; contexts = nextContexts; hasLoaded = true
        let currentIDs = Set(messages.map(\.id))
        rowSizes = rowSizes.filter { currentIDs.contains($0.key) }
        let appending = !force && !first && query.isEmpty && !previousRows.isEmpty && messages.count >= previousRows.count && Array(messages.prefix(previousRows.count).map(\.id)) == previousRows.map(\.id)
        updatingRows = true
        UIView.performWithoutAnimation {
            if appending {
                let added = (previousRows.count..<messages.count).map { IndexPath(row: $0, section: 0) }
                let changed = previousRows.indices.filter { index in
                    let previous = previousRows[index], current = messages[index]
                    let oldReply = previous.replyTo.flatMap { previousText[$0] }
                    let newReply = current.replyTo.flatMap { nextText[$0] }
                    return previous != current || previousContexts[current.id] != contexts[current.id] || oldReply != newReply
                }.map { IndexPath(row: $0, section: 0) }
                table.performBatchUpdates {
                    if !added.isEmpty { table.insertRows(at: added, with: .none) }
                    if !changed.isEmpty { table.reloadRows(at: changed, with: .none) }
                }
            } else { table.reloadData() }
            table.layoutIfNeeded()
            if !following, let anchorID, let index = visibleRows.firstIndex(where: { $0.id == anchorID }) {
                let target = table.rectForRow(at: IndexPath(row: index, section: 0)).minY - anchorDelta
                let clamped = max(-table.adjustedContentInset.top, min(latestOffset, target))
                if abs(table.contentOffset.y - clamped) > 0.5 { table.setContentOffset(CGPoint(x: 0, y: clamped), animated: false) }
            }
        }
        updatingRows = false
        if following {
            followsLatest = true
            scrollToLatest(animated: !first && appending && messages.count > previousRows.count && !UIAccessibility.isReduceMotionEnabled)
        }
        if messages.isEmpty {
            let empty = makeLabel(.body, text: isSaved ? L("Зберігай тут нотатки, посилання, фото та файли. Вони залишаться після перезапуску.") : L("Почни розмову з @") + peer.handle, color: .secondaryLabel)
            empty.textAlignment = .center; empty.numberOfLines = 0; table.backgroundView = empty
        } else { table.backgroundView = nil }
    }
    private func rowContext(at index: Int, in messages: [ChatMessage]) -> ChatRowContext {
        let message = messages[index], calendar = Calendar.current
        let previous = index > 0 ? messages[index - 1] : nil
        let newDay = previous.map { !calendar.isDate($0.createdAt, inSameDayAs: message.createdAt) } ?? true
        let starts = newDay || previous?.senderID != message.senderID || (previous.map { message.createdAt.timeIntervalSince($0.createdAt) > 240 } ?? true)
        let title: String?
        if !newDay { title = nil }
        else if calendar.isDateInToday(message.createdAt) { title = L("Сьогодні") }
        else if calendar.isDateInYesterday(message.createdAt) { title = L("Вчора") }
        else { title = message.createdAt.formatted(date: .abbreviated, time: .omitted) }
        return ChatRowContext(startsRun: starts, dayTitle: title)
    }
    private func setAvatarImage(_ image: UIImage?) {
        displayedAvatar = image
        portraitImageView.image = ChatAvatarArtwork.image(image, fallback: isSaved ? "bookmark.fill" : "person.fill", traits: traitCollection)
    }
    private func installWallpaper(_ image: UIImage?) {
        let revision = UUID(); paletteRevision = revision
        guard let image else { wallpaper.image = nil; wallpaperColor = nil; applyPalette(); return }
        ChatWallpaperSampler.sample(image) { [weak self] color in
            guard let self, self.paletteRevision == revision else { return }
            self.wallpaper.image = image; self.wallpaperColor = color; self.applyPalette()
        }
    }
    private func applyPalette() {
        palette = ChatPalette.make(source: wallpaperColor, traits: traitCollection)
        view.backgroundColor = palette.backdrop
        wallpaperShade.backgroundColor = wallpaper.image == nil ? .clear : palette.veil
        field.textColor = .label; field.tintColor = palette.tint; replyPreview.textColor = palette.tint
        send.configuration?.baseBackgroundColor = palette.outgoing
        send.configuration?.baseForegroundColor = palette.outgoingText
        attachmentButton?.configuration?.baseForegroundColor = palette.tint
        for case let cell as CloudMessageCell in table.visibleCells { cell.applyPalette(palette) }
    }
    private func setReply(_ message: ChatMessage?) {
        replyTo = message?.id; replyPreview.text = message.map { L("Відповідь: ") + String($0.text.prefix(100)) }
        replyBanner.isHidden = message == nil; field.placeholder = L("Повідомлення")
        animateComposerLayout()
    }
    private func react(to id: UUID, emoji: String) {
        guard canCompose, let message = store.messages(with: peer.id).first(where: { $0.id == id }) else { return }
        store.reactToMessage(message, emoji: emoji)
    }
    private func afterContextMenu(_ action: @escaping () -> Void) {
        if contextMenuActive { pendingMenuAction = action } else { action() }
    }
    private func updateSend() {
        let text = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        field.isEnabled = canCompose
        removeAttachment.isEnabled = sendTask == nil
        send.isEnabled = canCompose && sendTask == nil && (!text.isEmpty || attachment != nil) && text.count <= 4000
    }
    private func sendMessage() {
        guard canCompose, sendTask == nil else { return }
        var text = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty, attachment != nil { text = attachmentKind == "photo" ? L("Фотографія") : L("Вкладення") }
        guard !text.isEmpty, text.count <= 4000 else { return }
        let retryKey = [text, attachment?.absoluteString ?? "", attachmentKind ?? "", replyTo?.uuidString ?? "", sharedPost ?? ""].joined(separator: "\n")
        let id = retryText == retryKey ? (retryID ?? UUID()) : UUID()
        retryID = id
        retryText = retryKey
        followsLatest = true
        send.isEnabled = false
        if !UIAccessibility.isReduceMotionEnabled { send.imageView?.addSymbolEffect(.bounce) }
        let source = attachment, kind = attachmentKind, reply = replyTo, post = sharedPost
        sendTask = Task { [weak self] in
            guard let self else { return }
            defer { self.sendTask = nil; self.field.isEnabled = true; self.updateSend() }
            do {
                let message = try await self.store.prepareMessage(text, to: self.peer.id, id: id, source: source, kind: kind, reply: reply, postID: post)
                _ = try await self.repository.send(message: message)
                guard self.store.active?.id == self.accountID else { throw CancellationError() }
                try await self.store.flush()
                self.clearAttachment(); self.sharedPost = nil; self.setReply(nil)
                self.field.placeholder = L("Повідомлення")
                self.field.text = ""
                self.store.changeStudio { $0.chatDrafts[self.peer.id.uuidString] = nil }
                self.retryID = nil
                self.retryText = nil
                self.applyMessages(self.store.messages(with: self.peer.id))
            } catch { if !Task.isCancelled { self.showFailure(error) } }
        }
    }
    func textViewDidChange(_ textView: UITextView) { let resized = field.updateMetrics(); updateSend(); if resized { animateComposerLayout() } }
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard sendTask == nil, canCompose else { return false }
        if text == "\n", textView.markedTextRange == nil { sendMessage(); return false }
        return true
    }
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { visibleRows.count }
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let message = visibleRows[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "message") as? CloudMessageCell ?? CloudMessageCell(style: .default, reuseIdentifier: "message")
        let reply = message.replyTo.flatMap { id in rows.first { $0.id == id } }.map { String($0.text.prefix(80)) }
        cell.show(message, mine: message.senderID == accountID, reply: reply, palette: palette, context: contexts[message.id] ?? rowContext(at: indexPath.row, in: visibleRows), accountID: accountID, availableWidth: messageWidth)
        cell.onReaction = { [weak self] emoji in self?.react(to: message.id, emoji: emoji) }
        cell.setReactionsEnabled(canCompose)
        cell.onOpen = { [weak self] in
            guard let self, let current = self.store.messages(with: self.peer.id).first(where: { $0.id == message.id }) else { return }
            if current.attachmentFile == nil && current.postID == nil { self.field.resignFirstResponder() }
            else { self.openMessage(current) }
        }
        return cell
    }
    private func rowHeight(at indexPath: IndexPath) -> CGFloat {
        let width = messageWidth
        let font = UIFont.preferredFont(forTextStyle: .body).pointSize
        if abs(measuredWidth - width) > 0.5 || measuredFont != font {
            rowSizes.removeAll(keepingCapacity: true); measuredWidth = width; measuredFont = font
        }
        let message = visibleRows[indexPath.row]
        let reply = message.replyTo.flatMap { id in rows.first { $0.id == id } }.map { String($0.text.prefix(80)) }
        let context = contexts[message.id] ?? rowContext(at: indexPath.row, in: visibleRows)
        if let cached = rowSizes[message.id], cached.message == message, cached.reply == reply, cached.context == context { return cached.height }
        sizingCell.show(message, mine: message.senderID == accountID, reply: reply, palette: palette, context: context, accountID: accountID, availableWidth: width, loadMedia: false)
        let height = max(32, sizingCell.measuredHeight(width: table.bounds.width))
        rowSizes[message.id] = RowSize(message: message, reply: reply, context: context, height: height)
        return height
    }
    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat { rowHeight(at: indexPath) }
    func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat { rowHeight(at: indexPath) }
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard visibleRows.indices.contains(indexPath.row) else { return }
        let id = visibleRows[indexPath.row].id
        if animatedIDs.remove(id) != nil, let bubble = cell as? CloudMessageCell {
            DispatchQueue.main.async { [weak bubble] in
                guard bubble?.representedID == id else { return }; bubble?.animateArrival()
            }
        }
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        chatVisible = false; refreshTask?.cancel(); refreshTask = nil; loadAgain = false; loadTask?.cancel()
        if accountID == store.active?.id { store.changeStudio { $0.chatDrafts[peer.id.uuidString] = field.text } }
        audioPlayer?.stop()
        if isMovingFromParent || navigationController?.isBeingDismissed == true { loadTask?.cancel(); mediaOpenTask?.cancel() }
    }
    func updateSearchResults(for searchController: UISearchController) { query = searchController.searchBar.text ?? ""; table.reloadData() }
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) { openMessage(visibleRows[indexPath.row]) }
    private func openMessage(_ message: ChatMessage) {
        if message.attachmentKind == "file" { openFile(message); return }
        if let postID = message.postID, let clip = store.allClips.first(where: { $0.id == postID }) { navigationController?.pushViewController(ClipPreviewController(clip: clip, store: store), animated: true) }
        if let file = message.attachmentFile, message.attachmentKind == "audio" {
            Task { [weak self] in
                guard let self else { return }
                do {
                    var local = LocalStore.directory.appendingPathComponent(file)
                    if !FileManager.default.fileExists(atPath: local.path), let configuration = CloudConfiguration.current {
                        local = try await CloudTransport(baseURL: configuration.apiURL, token: { try await CloudAuth.shared.accessToken() }).download(name: file)
                    }
                    guard self.store.active?.id == self.accountID else { return }
                    self.audioPlayer = try AVAudioPlayer(contentsOf: local); self.audioPlayer?.play()
                } catch { self.showFailure(error) }
            }
        }
        if let file = message.attachmentFile, message.attachmentKind == "photo" {
            let album = PhotoAlbumController(media: [PostMedia(id: UUID(), kind: .photo, file: file, remoteURL: message.attachmentRemoteURL)])
            navigationController?.pushViewController(album, animated: true)
        }
    }
    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        let message = visibleRows[indexPath.row]
        return UIContextMenuConfiguration(identifier: message.id.uuidString as NSString, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            let selected = self.accountID.flatMap { ChatReactions.normalized(message.reactions)[$0.uuidString] }
            @MainActor func choices(_ emojis: [String]) -> [UIAction] {
                emojis.map { emoji in UIAction(title: emoji, image: ChatReactionArtwork.image(emoji), attributes: self.canCompose ? [] : .disabled, state: selected == emoji ? .on : .off) { [weak self] _ in
                    self?.afterContextMenu { [weak self] in self?.react(to: message.id, emoji: emoji) }
                } }
            }
            let palette = UIMenu(title: "", options: [.displayInline, .displayAsPalette, .singleSelection], preferredElementSize: .medium, children: choices(ChatReactions.primary))
            let extraPalette = UIMenu(title: "", options: [.displayInline, .displayAsPalette, .singleSelection], preferredElementSize: .medium, children: choices(ChatReactions.additional))
            let more = UIMenu(title: L("Ще реакції"), image: AppSymbol.image("face.smiling"), children: [extraPalette])
            var actions: [UIMenuElement] = [UIAction(title: L("Відповісти"), image: AppSymbol.image("arrowshape.turn.up.left"), attributes: self.canCompose ? [] : .disabled) { [weak self] _ in
                self?.afterContextMenu { [weak self] in self?.setReply(message); self?.field.becomeFirstResponder() }
            }, UIAction(title: L("Копіювати"), image: AppSymbol.image("doc.on.doc")) { _ in UIPasteboard.general.string = message.text }]
            if message.senderID == self.accountID {
                actions.append(UIAction(title: L("Редагувати"), image: AppSymbol.image("pencil"), attributes: self.canCompose ? [] : .disabled) { [weak self] _ in
                    self?.afterContextMenu { [weak self] in
                        guard let self else { return }
                        let alert = UIAlertController(title: L("Повідомлення"), message: nil, preferredStyle: .alert)
                        alert.addTextField { $0.text = message.text }
                        alert.addAction(UIAlertAction(title: L("Зберегти"), style: .default) { [weak self, weak alert] _ in self?.store.editMessage(message, text: alert?.textFields?.first?.text ?? "") })
                        alert.addAction(UIAlertAction(title: L("Скасувати"), style: .cancel)); self.present(alert, animated: true)
                    }
                })
                actions.append(UIAction(title: L("Видалити"), image: AppSymbol.image("trash"), attributes: .destructive) { [weak self] _ in
                    self?.afterContextMenu { [weak self] in self?.store.deleteMessage(message) }
                })
            }
            return UIMenu(children: [palette, more, UIMenu(options: .displayInline, children: actions)])
        }
    }
    func tableView(_ tableView: UITableView, willDisplayContextMenu configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) { contextMenuActive = true }
    func tableView(_ tableView: UITableView, willEndContextMenuInteraction configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        let finish = { [weak self] in
            guard let self else { return }; self.contextMenuActive = false
            let action = self.pendingMenuAction; self.pendingMenuAction = nil; action?()
        }
        if let animator { animator.addCompletion(finish) } else { finish() }
    }
    private func contextPreview(_ configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard let value = configuration.identifier as? String, let id = UUID(uuidString: value) else { return nil }
        return table.visibleCells.compactMap { $0 as? CloudMessageCell }.first(where: { $0.representedID == id })?.contextPreview()
    }
    func tableView(_ tableView: UITableView, previewForHighlightingContextMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? { contextPreview(configuration) }
    func tableView(_ tableView: UITableView, previewForDismissingContextMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? { contextPreview(configuration) }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        let isWallpaper = pickingWallpaper; pickingWallpaper = false
        picker.dismiss(animated: true) { [weak self] in
            guard let provider = results.first?.itemProvider else { return }
            if !isWallpaper {
                let type = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true } ?? UTType.image.identifier
                provider.loadFileRepresentation(forTypeIdentifier: type) { [weak self] url, error in
                    guard let url else { Task { @MainActor [weak self] in self?.showMessage(error?.localizedDescription ?? L("Не вдалося відкрити фото.")) }; return }
                    let suffix = UTType(type)?.preferredFilenameExtension ?? (url.pathExtension.isEmpty ? "jpg" : url.pathExtension)
                    let retained = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
                    do { try FileManager.default.copyItem(at: url, to: retained) }
                    catch { Task { @MainActor [weak self] in self?.showFailure(error) }; return }
                    Task { @MainActor [weak self] in
                        guard let self, self.canCompose else { try? FileManager.default.removeItem(at: retained); return }
                        self.clearAttachment(); self.attachment = retained; self.attachmentKind = "photo"
                        self.attachmentTask = Task { [weak self] in
                            let image = await PhotoLoader.image(retained, maxPixel: 240)
                            guard !Task.isCancelled, let self, self.attachment == retained else { return }
                            self.attachmentPreview.image = image; self.previewRow.isHidden = false
                            self.updateSend(); self.animateComposerLayout()
                        }
                        self.updateSend()
                    }
                }
                return
            }
            provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                guard let image = object as? UIImage else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.store.active?.id == self.accountID else { return }
                    self.saveWallpaper(image)
                }
            }
        }
    }
    private func openProfile() {
        if isSaved { showMessage(store.isCloudEnabled ? L("Твій особистий чат для нотаток, посилань і файлів. Повідомлення зберігаються на сервері й синхронізуються між твоїми пристроями.") : L("Твій особистий чат для нотаток, посилань і вкладень. Зараз він зберігається на цьому пристрої окремо для твого акаунта."), title: L("Збережені повідомлення")); return }
        let profile = ProfileController(store: store, profileID: peer.id)
        profile.onMessage = { [weak self] in self?.navigationController?.popViewController(animated: true) }
        profile.onClip = { [weak self] clip in
            guard let self else { return }
            self.navigationController?.pushViewController(ClipPreviewController(clip: clip, store: self.store), animated: true)
        }
        navigationController?.pushViewController(profile, animated: true)
    }
    private func restoreWallpaper() {
        guard let file = UserDefaults.standard.string(forKey: wallpaperKey), file.hasPrefix("chat-wallpaper-"), URL(fileURLWithPath: file).lastPathComponent == file else { return }
        let url = LocalStore.directory.appendingPathComponent(file)
        wallpaperTask = Task { [weak self] in
            let image = await PhotoLoader.image(url, maxPixel: 2000)
            guard !Task.isCancelled else { return }
            self?.installWallpaper(image)
        }
    }
    private func saveWallpaper(_ image: UIImage) {
        wallpaperTask?.cancel()
        let key = wallpaperKey
        wallpaperTask = Task { [weak self] in
            guard let self else { return }
            do {
                let name = "chat-wallpaper-" + UUID().uuidString + ".jpg"
                let url = LocalStore.directory.appendingPathComponent(name)
                try await Task.detached(priority: .utility) {
                    guard let data = image.jpegData(compressionQuality: 0.9) else { throw CocoaError(.fileWriteUnknown) }
                    try FileManager.default.createDirectory(at: LocalStore.directory, withIntermediateDirectories: true)
                    try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                }.value
                guard !Task.isCancelled, self.store.active?.id == self.accountID else { try? FileManager.default.removeItem(at: url); return }
                let old = UserDefaults.standard.string(forKey: key)
                UserDefaults.standard.set(name, forKey: key)
                let displayImage = await PhotoLoader.image(url, maxPixel: 2000)
                guard !Task.isCancelled else { return }; self.installWallpaper(displayImage)
                self.deleteWallpaperFile(old)
            } catch { self.showFailure(error) }
        }
    }
    private func removeWallpaper() {
        wallpaperTask?.cancel()
        let old = UserDefaults.standard.string(forKey: wallpaperKey)
        UserDefaults.standard.removeObject(forKey: wallpaperKey)
        installWallpaper(nil); deleteWallpaperFile(old)
    }
    private func deleteWallpaperFile(_ name: String?) {
        guard let name, name.hasPrefix("chat-wallpaper-"), URL(fileURLWithPath: name).lastPathComponent == name, !name.contains("..") else { return }
        try? FileManager.default.removeItem(at: LocalStore.directory.appendingPathComponent(name))
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first, store.active?.id == accountID else { return }
        mediaOpenTask?.cancel()
        mediaOpenTask = Task { [weak self] in
            guard let self else { return }
            let accessed = url.startAccessingSecurityScopedResource(); defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let suffix = String(url.pathExtension.prefix(12)).filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            let retained = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix.isEmpty ? "bin" : suffix)
            do {
                try await Task.detached(priority: .utility) { try FileManager.default.copyItem(at: url, to: retained) }.value
                guard !Task.isCancelled, self.store.active?.id == self.accountID else { try? FileManager.default.removeItem(at: retained); return }
                self.attachment = retained; self.attachmentKind = "file"; self.field.text = url.lastPathComponent; self.sendMessage()
            } catch { self.showFailure(error) }
        }
    }
    private func openFile(_ message: ChatMessage) {
        guard let file = message.attachmentFile else { return }
        mediaOpenTask?.cancel()
        mediaOpenTask = Task { [weak self] in
            guard let self else { return }
            do {
                var url = LocalStore.directory.appendingPathComponent(file)
                if !FileManager.default.fileExists(atPath: url.path), let configuration = CloudConfiguration.current {
                    url = try await CloudTransport(baseURL: configuration.apiURL, token: { try await CloudAuth.shared.accessToken() }).download(name: file)
                }
                guard !Task.isCancelled, self.store.active?.id == self.accountID else { return }
                self.previewFile = url
                let preview = QLPreviewController(); preview.dataSource = self
                self.navigationController?.pushViewController(preview, animated: true)
            } catch { self.showFailure(error) }
        }
    }
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { previewFile == nil ? 0 : 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { previewFile! as NSURL }
    deinit { refreshTask?.cancel(); attachmentTask?.cancel(); loadTask?.cancel(); sendTask?.cancel(); avatarTask?.cancel(); wallpaperTask?.cancel(); mediaOpenTask?.cancel() }
}
