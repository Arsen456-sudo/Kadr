import UIKit
import PhotosUI
import AVFoundation

final class InboxController: LibraryController, UISearchResultsUpdating {
    private let store: LocalStore
    private let repository: any SocialRepository
    private var rows: [ConversationSummary] = [] { didSet { conversationKey = "" } }
    private var conversationKey = ""
    private var conversationSnapshot: [ConversationSummary] = []
    private var query = ""
    private var activityMode = false
    private var chatFilter = 0
    private let filterButton = UIButton(configuration: .glass())
    private let header = UIView()
    private var headerInsetConfigured = false
    private var conversations: [ConversationSummary] {
        let key = "\(store.localRevision):\(store.active?.id.uuidString ?? "guest"):\(chatFilter):\(query)"
        if key == conversationKey { return conversationSnapshot }
        let owner = store.active?.id
        let mediaPeers = Set((store.state.messages ?? []).filter { ($0.senderID == owner || $0.recipientID == owner) && ($0.attachmentFile != nil || $0.postID != nil) }.map { $0.senderID == owner ? $0.recipientID : $0.senderID })
        conversationSnapshot = rows.filter { row in
        let matchesQuery = query.isEmpty || row.profile.handle.localizedCaseInsensitiveContains(query) || row.profile.name.localizedCaseInsensitiveContains(query) || row.lastMessage.text.localizedCaseInsensitiveContains(query)
        let matchesFilter = chatFilter == 0 || (chatFilter == 1 && store.studio.pinnedChats.contains(row.id)) || (chatFilter == 2 && mediaPeers.contains(row.id))
        return matchesQuery && matchesFilter
    }.sorted {
        let a = store.studio.pinnedChats.contains($0.id), b = store.studio.pinnedChats.contains($1.id)
        return a != b ? a : $0.lastMessage.createdAt > $1.lastMessage.createdAt
        }
        conversationKey = key
        return conversationSnapshot
    }
    private var activities: [ActivityEntry] { (store.state.activity ?? []).filter { $0.recipientID == store.active?.id }.sorted { $0.createdAt > $1.createdAt } }
    var onProfile: ((UUID) -> Void)?
    var onPost: ((Clip) -> Void)?
    private var request: Task<Void, Never>?
    var scrollView: UIScrollView { tableView }
    var onSearch: (() -> Void)?
    var onAccount: (() -> Void)?
    var onChat: ((Profile) -> Void)?

    init(store: LocalStore, repository: any SocialRepository) {
        self.store = store
        self.repository = repository
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Use init(store:repository:)") }
    override func showEmpty(_ empty: EmptyStateView?) {
        tableView.isHidden = false
        tableView.backgroundView = empty
    }
    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: .kadrMessagesDidChange, object: store)
        let search = UISearchController(); search.searchResultsUpdater = self; search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = "Імʼя, @нікнейм або повідомлення"
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        let sections = GlassSectionPicker(titles: ["Розмови", "Активність"], symbols: ["bubble.left.and.bubble.right", "bell"], toolbarHosted: true)
        sections.accessibilityIdentifier = "inbox.sections"
        sections.onIndexSelection = { [weak self] index in
            self?.activityMode = index == 1; self?.filterButton.isEnabled = index == 0
            self?.reloadInbox()
        }
        // Match the profile picker: its native toolbar supplies the material.
        // A second glass wrapper produces two overlapping capsules.
        sections.heightAnchor.constraint(equalToConstant: 44).isActive = true
        filterButton.configuration?.image = AppSymbol.image("line.3.horizontal.decrease")
        filterButton.configuration?.cornerStyle = .capsule
        filterButton.accessibilityLabel = "Фільтр розмов"
        filterButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        filterButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        updateFilterMenu()
        let compose = UIButton(configuration: .glass())
        compose.configuration?.image = AppSymbol.image("square.and.pencil"); compose.configuration?.cornerStyle = .capsule
        compose.accessibilityLabel = "Нова розмова"
        compose.widthAnchor.constraint(equalToConstant: 44).isActive = true; compose.heightAnchor.constraint(equalToConstant: 44).isActive = true
        compose.addAction(UIAction { [weak self] _ in self?.onSearch?() }, for: .primaryActionTriggered)
        let stack = UIStackView(arrangedSubviews: [filterButton, sections, compose]); stack.spacing = 8; stack.alignment = .center
        header.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 62)
        stack.pin(to: header, insets: .init(top: 6, leading: 16, bottom: 12, trailing: 16))
        tableView.tableHeaderView = header
        tableView.backgroundColor = .systemBackground
        tableView.rowHeight = UITableView.automaticDimension; tableView.estimatedRowHeight = 88
        tableView.keyboardDismissMode = .onDrag; tableView.topEdgeEffect.style = .soft
        tableView.separatorStyle = .none
        tableView.sectionHeaderTopPadding = 0
        tableView.sectionFooterHeight = 0
        tableView.refreshControl = UIRefreshControl()
        tableView.refreshControl?.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .valueChanged)
        refresh()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The root is full-bleed. Account for the actual shared navigation bar
        // once, instead of stacking a fixed safe-area gap over UIKit's inset.
        if let bar = navigationController?.navigationBar, !bar.isHidden {
            let barBottom = bar.convert(bar.bounds, to: tableView.superview).maxY
            let automaticTop = tableView.adjustedContentInset.top - tableView.contentInset.top
            let top = max(0, barBottom - tableView.frame.minY - automaticTop)
            if abs(tableView.contentInset.top - top) > 0.5 {
                let resting = !headerInsetConfigured || abs(tableView.contentOffset.y + tableView.adjustedContentInset.top) < 1
                tableView.contentInset.top = top
                if resting { tableView.contentOffset.y = -tableView.adjustedContentInset.top }
            }
            headerInsetConfigured = true
        }
        let width = tableView.bounds.width
        let size = header.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        if abs(header.frame.height - size.height) > 0.5 || header.frame.width != width {
            header.frame = CGRect(x: 0, y: 0, width: width, height: size.height); tableView.tableHeaderView = header
        }
    }
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat { .leastNormalMagnitude }
    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat { .leastNormalMagnitude }
    private func updateFilterMenu() {
        filterButton.menu = UIMenu(title: "Розмови", options: .singleSelection, children: ["Усі", "Закріплені", "З медіа"].enumerated().map { index, title in
            UIAction(title: title, image: AppSymbol.image(["bubble.left.and.bubble.right", "pin", "photo.stack"][index]), state: chatFilter == index ? .on : .off) { [weak self] _ in
                self?.chatFilter = index; self?.updateFilterMenu(); self?.reloadInbox()
            }
        })
        filterButton.showsMenuAsPrimaryAction = true
    }
    private func reloadInbox() {
        showEmpty(nil); tableView.reloadData()
        if store.active == nil {
            showEmpty(EmptyStateView(title: "Твої повідомлення", message: "Увійди, щоб почати розмову.", symbol: "bubble.left.and.bubble.right", action: textButton("Увійти") { [weak self] in self?.onAccount?() }))
        } else if activityMode ? activities.isEmpty : conversations.isEmpty {
            showEmpty(EmptyStateView(title: activityMode ? "Активності поки немає" : "Розмов не знайдено", message: activityMode ? "Тут зʼявляться підписки, реакції та коментарі." : "Спробуй інший запит, зміни фільтр або почни нову розмову.", symbol: activityMode ? "bell" : "bubble.left.and.bubble.right"))
        }
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }
    @objc func refresh() {
        guard isViewLoaded else { return }
        request?.cancel()
        guard store.active != nil else {
            rows = []
            tableView.reloadData()
            showEmpty(EmptyStateView(title: "Твої повідомлення", message: "Увійди, щоб почати розмову.", symbol: "bubble.left.and.bubble.right",
                action: textButton("Увійти") { [weak self] in self?.onAccount?() }))
            tableView.refreshControl?.endRefreshing()
            return
        }
        let accountID = store.active?.id
        request = Task { [weak self] in
            guard let self else { return }
            defer { self.tableView.refreshControl?.endRefreshing() }
            do {
                let rows = try await self.repository.conversations()
                guard !Task.isCancelled, self.store.active?.id == accountID else { return }
                self.rows = rows
                self.reloadInbox()
            } catch {
                if !Task.isCancelled { self.showMessage(error.localizedDescription) }
            }
        }
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { activityMode ? activities.count : conversations.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if activityMode {
            let entry = activities[indexPath.row]
            if let profile = store.profile(entry.actorID) {
                let cell = tableView.dequeueReusableCell(withIdentifier: "activity") as? InboxConversationCell ?? InboxConversationCell(style: .default, reuseIdentifier: "activity")
                cell.show(profile: profile, preview: entry.kind == "follow" ? "Підписався на тебе" : entry.kind == "like" ? "Уподобав публікацію" : "Залишив коментар", date: entry.createdAt, pinned: false, draft: false)
                return cell
            }
            let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
            cell.textLabel?.text = "@" + (store.profile(entry.actorID)?.handle ?? "користувач")
            cell.detailTextLabel?.text = entry.kind == "follow" ? "Підписався на тебе" : entry.kind == "like" ? "Уподобав публікацію" : "Залишив коментар"
            cell.imageView?.image = AppSymbol.image(entry.kind == "follow" ? "person.badge.plus" : entry.kind == "like" ? "heart" : "bubble.left")
            return cell
        }
        let row = conversations[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "conversation") as? InboxConversationCell ?? InboxConversationCell(style: .default, reuseIdentifier: "conversation")
        let pinned = store.studio.pinnedChats.contains(row.id)
        let draft = store.studio.chatDrafts[row.id.uuidString] ?? ""
        let preview = !draft.isEmpty ? "Чернетка: " + draft : row.lastMessage.text.isEmpty ? (row.lastMessage.postID != nil ? "Публікація" : "Вкладення") : row.lastMessage.text
        cell.show(profile: row.profile, preview: preview, date: row.lastMessage.createdAt, pinned: pinned, draft: !draft.isEmpty)
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if activityMode {
            let entry = activities[indexPath.row]
            if let post = store.allClips.first(where: { $0.id == entry.postID }) { onPost?(post) } else { onProfile?(entry.actorID) }
        } else { onChat?(conversations[indexPath.row].profile) }
    }
    func updateSearchResults(for searchController: UISearchController) { query = searchController.searchBar.text ?? ""; reloadInbox() }
    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard !activityMode else { return nil }
        let id = conversations[indexPath.row].id
        let pinned = store.studio.pinnedChats.contains(id)
        let action = UIContextualAction(style: .normal, title: pinned ? "Відкріпити" : "Закріпити") { [weak self] _, _, done in
            guard let self else { done(false); return }
            self.store.changeStudio { account in if pinned { account.pinnedChats.remove(id) } else { account.pinnedChats.insert(id) } }
            self.tableView.reloadData(); done(true)
        }
        action.image = AppSymbol.image(pinned ? "pin.slash" : "pin"); return UISwipeActionsConfiguration(actions: [action])
    }
    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard !activityMode else { return nil }; let peer = conversations[indexPath.row].profile
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [UIAction(title: "Написати", image: AppSymbol.image("bubble.left")) { _ in self?.onChat?(peer) }, UIAction(title: "Відкрити профіль", image: AppSymbol.image("person.crop.circle")) { _ in self?.onProfile?(peer.id) }])
        }
    }
    deinit { request?.cancel() }

}
