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
    private var loadedOwner: UUID?
    private var savedKey = ""
    private var savedSnapshot: [ChatMessage] = []
    private var savedMessages: [ChatMessage] {
        guard let owner = store.active?.id else { return [] }
        let key = "\(owner):\(store.localRevision)"
        if key != savedKey { savedSnapshot = store.messages(with: owner); savedKey = key }
        return savedSnapshot
    }
    private var showSavedChat: Bool {
        guard store.active != nil, !activityMode else { return false }
        let matches = query.isEmpty || L("Збережене Saved Messages Нотатки").localizedCaseInsensitiveContains(query) || savedMessages.contains { $0.text.localizedCaseInsensitiveContains(query) }
        return matches && (chatFilter != 2 || savedMessages.contains { $0.attachmentFile != nil || $0.postID != nil })
    }
    private func isSavedRow(_ indexPath: IndexPath) -> Bool { showSavedChat && indexPath.row == 0 }
    private func conversation(at indexPath: IndexPath) -> ConversationSummary? {
        let index = indexPath.row - (showSavedChat ? 1 : 0)
        return conversations.indices.contains(index) ? conversations[index] : nil
    }
    private var activityMode = false
    private var chatFilter = 0
    private let filterButton = UIButton(configuration: .glass())
    private var headerInsetConfigured = false
    private var conversations: [ConversationSummary] {
        let key = "\(store.localRevision):\(store.active?.id.uuidString ?? "guest"):\(chatFilter):\(query)"
        if key == conversationKey { return conversationSnapshot }
        let owner = store.active?.id
        let mediaPeers = Set((store.state.messages ?? []).filter { ($0.senderID == owner || $0.recipientID == owner) && ($0.attachmentFile != nil || $0.postID != nil) }.map { $0.senderID == owner ? $0.recipientID : $0.senderID })
        conversationSnapshot = rows.filter { row in
        guard row.id != owner else { return false }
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
    var onHeaderChange: (() -> Void)?
    var filterMenu: UIMenu? { filterButton.menu }
    var showingActivity: Bool { activityMode }

    func selectSection(_ index: Int) {
        activityMode = index == 1
        reloadInbox(); onHeaderChange?()
    }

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
        tableView = UITableView(frame: .zero, style: .plain)
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: .kadrMessagesDidChange, object: store)
        // Header controls are hosted once in the shared navigation bar.
        navigationItem.searchController = nil
        tableView.tableHeaderView = nil
        updateFilterMenu()
        tableView.backgroundColor = .systemBackground
        tableView.separatorStyle = .singleLine
        tableView.separatorInset = .init(top: 0, left: 86, bottom: 0, right: 16)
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
    }
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat { .leastNormalMagnitude }
    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat { .leastNormalMagnitude }
    private func updateFilterMenu() {
        filterButton.menu = UIMenu(title: L("Розмови"), options: .singleSelection, children: [L("Усі"), L("Закріплені"), L("З медіа")].enumerated().map { index, title in
            UIAction(title: title, image: AppSymbol.image(["bubble.left.and.bubble.right", "pin", "photo.stack"][index]), state: chatFilter == index ? .on : .off) { [weak self] _ in
                self?.chatFilter = index; self?.updateFilterMenu(); self?.reloadInbox()
            }
        })
        filterButton.showsMenuAsPrimaryAction = true
        onHeaderChange?()
    }
    private func reloadInbox() {
        showEmpty(nil); tableView.reloadData()
        if store.active == nil {
            showEmpty(EmptyStateView(title: L("Твої повідомлення"), message: L("Увійди, щоб почати розмову."), symbol: "bubble.left.and.bubble.right", action: textButton(L("Увійти")) { [weak self] in self?.onAccount?() }))
        } else if activityMode ? activities.isEmpty : (conversations.isEmpty && !showSavedChat) {
            showEmpty(EmptyStateView(title: activityMode ? L("Активності поки немає") : L("Розмов не знайдено"), message: activityMode ? L("Тут зʼявляться підписки, реакції та коментарі.") : L("Спробуй інший запит, зміни фільтр або почни нову розмову."), symbol: activityMode ? "bell" : "bubble.left.and.bubble.right"))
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
            showEmpty(EmptyStateView(title: L("Твої повідомлення"), message: L("Увійди, щоб почати розмову."), symbol: "bubble.left.and.bubble.right",
                action: textButton(L("Увійти")) { [weak self] in self?.onAccount?() }))
            tableView.refreshControl?.endRefreshing()
            return
        }
        let accountID = store.active?.id
        if loadedOwner != accountID { rows = []; loadedOwner = accountID }
        reloadInbox()
        request = Task { [weak self] in
            guard let self else { return }
            defer { self.tableView.refreshControl?.endRefreshing() }
            do {
                let rows = try await self.repository.conversations()
                guard !Task.isCancelled, self.store.active?.id == accountID else { return }
                self.rows = rows
                self.reloadInbox()
            } catch {
                if !Task.isCancelled, self.store.active?.id == accountID {
                    self.rows = self.store.conversations(); self.reloadInbox()
                    if !self.showSavedChat { self.showMessage(error.localizedDescription) }
                }
            }
        }
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { activityMode ? activities.count : conversations.count + (showSavedChat ? 1 : 0) }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if activityMode {
            let entry = activities[indexPath.row]
            if let profile = store.profile(entry.actorID) {
                let cell = tableView.dequeueReusableCell(withIdentifier: "activity") as? InboxConversationCell ?? InboxConversationCell(style: .default, reuseIdentifier: "activity")
                cell.show(profile: profile, preview: entry.kind == "follow" ? L("Підписався на тебе") : entry.kind == "like" ? L("Уподобав публікацію") : L("Залишив коментар"), date: entry.createdAt, pinned: false, draft: false)
                return cell
            }
            let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
            cell.textLabel?.text = "@" + (store.profile(entry.actorID)?.handle ?? L("користувач"))
            cell.detailTextLabel?.text = entry.kind == "follow" ? L("Підписався на тебе") : entry.kind == "like" ? L("Уподобав публікацію") : L("Залишив коментар")
            cell.imageView?.image = AppSymbol.image(entry.kind == "follow" ? "person.badge.plus" : entry.kind == "like" ? "heart" : "bubble.left")
            return cell
        }
        if isSavedRow(indexPath), let profile = store.active {
            let cell = tableView.dequeueReusableCell(withIdentifier: "conversation") as? InboxConversationCell ?? InboxConversationCell(style: .default, reuseIdentifier: "conversation")
            let draft = store.studio.chatDrafts[profile.id.uuidString] ?? ""
            let last = savedMessages.last
            let preview = !draft.isEmpty ? L("Чернетка: ") + draft : last.map { $0.text.isEmpty ? L("Вкладення") : $0.text } ?? L("Нотатки, посилання, фото та файли")
            cell.showSaved(profile: profile, preview: preview, date: last?.createdAt, draft: !draft.isEmpty)
            return cell
        }
        guard let row = conversation(at: indexPath) else { return UITableViewCell() }
        let cell = tableView.dequeueReusableCell(withIdentifier: "conversation") as? InboxConversationCell ?? InboxConversationCell(style: .default, reuseIdentifier: "conversation")
        let pinned = store.studio.pinnedChats.contains(row.id)
        let draft = store.studio.chatDrafts[row.id.uuidString] ?? ""
        let preview = !draft.isEmpty ? L("Чернетка: ") + draft : row.lastMessage.text.isEmpty ? (row.lastMessage.postID != nil ? L("Публікація") : L("Вкладення")) : row.lastMessage.text
        cell.show(profile: row.profile, preview: preview, date: row.lastMessage.createdAt, pinned: pinned, draft: !draft.isEmpty)
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if activityMode {
            let entry = activities[indexPath.row]
            if let post = store.allClips.first(where: { $0.id == entry.postID }) { onPost?(post) } else { onProfile?(entry.actorID) }
        } else if isSavedRow(indexPath), let profile = store.active { onChat?(profile) }
        else if let row = conversation(at: indexPath) { onChat?(row.profile) }
    }
    func updateSearchResults(for searchController: UISearchController) { query = searchController.searchBar.text ?? ""; reloadInbox() }
    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard !activityMode, !isSavedRow(indexPath), let row = conversation(at: indexPath) else { return nil }
        let id = row.id
        let pinned = store.studio.pinnedChats.contains(id)
        let action = UIContextualAction(style: .normal, title: pinned ? L("Відкріпити") : L("Закріпити")) { [weak self] _, _, done in
            guard let self else { done(false); return }
            self.store.changeStudio { account in if pinned { account.pinnedChats.remove(id) } else { account.pinnedChats.insert(id) } }
            self.tableView.reloadData(); done(true)
        }
        action.image = AppSymbol.image(pinned ? "pin.slash" : "pin"); return UISwipeActionsConfiguration(actions: [action])
    }
    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard !activityMode else { return nil }
        if isSavedRow(indexPath), let profile = store.active {
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                UIMenu(children: [UIAction(title: L("Відкрити Збережене"), image: AppSymbol.image("bookmark")) { [weak self] _ in self?.onChat?(profile) }])
            }
        }
        guard let peer = conversation(at: indexPath)?.profile else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [UIAction(title: L("Написати"), image: AppSymbol.image("bubble.left")) { _ in self?.onChat?(peer) }, UIAction(title: L("Відкрити профіль"), image: AppSymbol.image("person.crop.circle")) { _ in self?.onProfile?(peer.id) }])
        }
    }
    deinit { request?.cancel() }

}
