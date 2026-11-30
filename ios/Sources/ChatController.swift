import UIKit
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers
import QuickLook

final class ChatController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, UISearchResultsUpdating, PHPickerViewControllerDelegate, UIDocumentPickerDelegate, QLPreviewControllerDataSource {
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
    private var visibleRows: [ChatMessage] { rows.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) } }
    private let field = UITextField()
    private let send = UIButton(configuration: .glass())
    private var rows: [ChatMessage] = []
    private var loadTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?
    private var retryID: UUID?
    private var retryText: String?
    private let wallpaper = UIImageView()
    private let wallpaperShade = UIView()
    private let avatarButton = UIButton(configuration: .glass())
    private var pickingWallpaper = false
    private var hasLoaded = false
    private var animatedIDs = Set<UUID>()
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
        navigationController?.navigationBar.prefersLargeTitles = false
        navigationItem.leftBarButtonItem = UIBarButtonItem(image: AppSymbol.image("chevron.backward"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            if self.navigationController?.viewControllers.first === self { self.dismiss(animated: true) }
            else { self.navigationController?.popViewController(animated: true) }
        })
        navigationItem.leftBarButtonItem?.accessibilityLabel = L("Назад до розмов")
        view.backgroundColor = .systemBackground
        wallpaper.contentMode = .scaleAspectFill; wallpaper.clipsToBounds = true
        wallpaper.pin(to: view)
        wallpaperShade.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.22)
        wallpaperShade.isUserInteractionEnabled = false; wallpaperShade.pin(to: view)
        restoreWallpaper()
        table.dataSource = self
        table.delegate = self
        let search = UISearchController(); search.searchResultsUpdater = self; search.obscuresBackgroundDuringPresentation = false
        navigationItem.searchController = search
        avatarButton.configuration?.image = peer.avatar.flatMap { UIImage(data: $0)?.preparingThumbnail(of: CGSize(width: 30, height: 30)) }?.withRenderingMode(.alwaysOriginal) ?? AppSymbol.image("person.fill")
        avatarButton.configuration?.cornerStyle = .capsule
        avatarButton.configuration?.contentInsets = .init(top: 7, leading: 7, bottom: 7, trailing: 7)
        avatarButton.imageView?.layer.cornerRadius = 15; avatarButton.imageView?.clipsToBounds = true
        avatarButton.accessibilityLabel = L("Відкрити профіль @") + peer.handle
        NSLayoutConstraint.activate([avatarButton.widthAnchor.constraint(equalToConstant: 44), avatarButton.heightAnchor.constraint(equalToConstant: 44)])
        if isSaved { avatarButton.configuration?.image = AppSymbol.image("bookmark.fill"); avatarButton.accessibilityLabel = L("Про Збережене") }
        avatarButton.addAction(UIAction { [weak self] _ in self?.openProfile() }, for: .primaryActionTriggered)
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: avatarButton)
        if !isSaved, peer.avatar == nil, let url = peer.avatarRemoteURL {
            avatarTask = Task { [weak self] in
                let image = await PhotoLoader.image(url, maxPixel: 100)
                guard !Task.isCancelled, let image else { return }
                self?.avatarButton.configuration?.image = image.preparingThumbnail(of: CGSize(width: 30, height: 30))?.withRenderingMode(.alwaysOriginal)
            }
        }
        table.rowHeight = UITableView.automaticDimension; table.estimatedRowHeight = 88
        table.separatorStyle = .none
        table.backgroundColor = .clear
        table.contentInset = .init(top: 12, left: 0, bottom: 12, right: 0)
        table.topEdgeEffect.style = .soft; table.bottomEdgeEffect.style = .soft
        setContentScrollView(table, for: .all)
        table.keyboardDismissMode = .interactive
        table.allowsSelection = true
        table.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(table)
        field.text = store.studio.chatDrafts[peer.id.uuidString]
        field.placeholder = L("Повідомлення")
        field.returnKeyType = .send
        field.font = .preferredFont(forTextStyle: .body); field.adjustsFontForContentSizeCategory = true
        field.textColor = .label; field.borderStyle = .none
        field.delegate = self
        field.accessibilityLabel = L("Текст повідомлення")
        field.addAction(UIAction { [weak self] _ in self?.updateSend() }, for: .editingChanged)
        let island = glassIsland()
        field.pin(to: island.contentView, insets: .init(top: 0, leading: 16, bottom: 0, trailing: 16))
        island.heightAnchor.constraint(equalToConstant: 48).isActive = true
        send.configuration?.image = AppSymbol.image("arrow.up", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold))
        send.configuration?.cornerStyle = .capsule
        send.accessibilityLabel = L("Надіслати повідомлення")
        send.widthAnchor.constraint(equalToConstant: 48).isActive = true
        send.heightAnchor.constraint(equalToConstant: 48).isActive = true
        send.addAction(UIAction { [weak self] _ in self?.sendMessage() }, for: .primaryActionTriggered)
        let attach = UIButton(configuration: .glass())
        attach.configuration?.image = AppSymbol.image("plus")
        attach.accessibilityLabel = L("Додати вкладення")
        attach.widthAnchor.constraint(equalToConstant: 48).isActive = true
        attach.heightAnchor.constraint(equalToConstant: 48).isActive = true
        attach.configuration?.cornerStyle = .capsule
        attach.menu = UIMenu(children: [UIAction(title: L("Фотографія"), image: AppSymbol.image("photo")) { [weak self] _ in
            guard let self else { return }; var configuration = PHPickerConfiguration(); configuration.filter = .images; configuration.selectionLimit = 1
            let picker = PHPickerViewController(configuration: configuration); picker.delegate = self; self.present(picker, animated: true)
        }, UIAction(title: L("Голосове повідомлення"), image: AppSymbol.image("mic")) { [weak self] _ in
            guard let self else { return }; let recorder = VoiceRecorderController()
            recorder.onSend = { [weak self, weak recorder] url in
                let retained = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("m4a")
                do { try FileManager.default.copyItem(at: url, to: retained) } catch { self?.showMessage(error.localizedDescription); return }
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
        attach.showsMenuAsPrimaryAction = true
        let composer = UIStackView(arrangedSubviews: [attach, island, send])
        composer.spacing = 10; composer.alignment = .center
        composer.translatesAutoresizingMaskIntoConstraints = false
        let group = glassGroup(spacing: 10); view.addSubview(group)
        group.contentView.addSubview(composer)
        NSLayoutConstraint.activate([
            composer.leadingAnchor.constraint(equalTo: group.contentView.leadingAnchor), composer.trailingAnchor.constraint(equalTo: group.contentView.trailingAnchor),
            composer.topAnchor.constraint(equalTo: group.contentView.topAnchor), composer.bottomAnchor.constraint(equalTo: group.contentView.bottomAnchor)
        ])
        NSLayoutConstraint.activate([
            table.topAnchor.constraint(equalTo: view.topAnchor),
            table.leadingAnchor.constraint(equalTo: view.leadingAnchor), table.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.bottomAnchor.constraint(equalTo: group.topAnchor, constant: -8),
            group.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            group.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            group.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -8)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(loadMessages), name: .kadrMessagesDidChange, object: store)
        updateSend()
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        loadMessages()
    }
    @objc private func loadMessages() {
        loadTask?.cancel()
        guard accountID != nil, accountID == store.active?.id else { field.isEnabled = false; send.isEnabled = false; return }
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .milliseconds(120))
                let messages = try await self.repository.messages(with: self.peer.id)
                guard !Task.isCancelled, self.store.active?.id == self.accountID else { return }
                let oldIDs = Set(self.rows.map(\.id))
                let nearBottom = self.table.contentSize.height - self.table.contentOffset.y - self.table.bounds.height < 140
                let anchor = self.table.indexPathsForVisibleRows?.first
                let anchorID = anchor.flatMap { self.visibleRows.indices.contains($0.row) ? self.visibleRows[$0.row].id : nil }
                let anchorDelta = anchor.map { self.table.rectForRow(at: $0).minY - self.table.contentOffset.y } ?? 0
                let first = !self.hasLoaded
                if !first { self.animatedIDs.formUnion(messages.map(\.id).filter { !oldIDs.contains($0) }) }
                self.rows = messages; self.hasLoaded = true
                UIView.performWithoutAnimation { self.table.reloadData(); self.table.layoutIfNeeded() }
                if !first, !nearBottom, let anchorID, let index = self.visibleRows.firstIndex(where: { $0.id == anchorID }) {
                    let offset = self.table.rectForRow(at: IndexPath(row: index, section: 0)).minY - anchorDelta
                    self.table.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
                }
                if !self.visibleRows.isEmpty, first || nearBottom {
                    self.table.scrollToRow(at: IndexPath(row: self.visibleRows.count - 1, section: 0), at: .bottom, animated: !first && !UIAccessibility.isReduceMotionEnabled)
                }
                if messages.isEmpty {
                    let empty = makeLabel(.body, text: self.isSaved ? L("Зберігай тут нотатки, посилання, фото та файли. Вони залишаться після перезапуску.") : L("Почни розмову з @") + self.peer.handle, color: .secondaryLabel)
                    empty.textAlignment = .center; empty.numberOfLines = 0; self.table.backgroundView = empty
                } else { self.table.backgroundView = nil }
            } catch {
                if !Task.isCancelled, !self.hasLoaded { self.showMessage(error.localizedDescription) }
            }
        }
    }
    private func updateSend() {
        let text = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        send.isEnabled = sendTask == nil && !text.isEmpty && text.count <= 4000 && accountID == store.active?.id && (isSaved || !store.studio.preferences.blocked.contains(peer.id))
    }
    private func sendMessage() {
        guard sendTask == nil, accountID != nil, accountID == store.active?.id else { return }
        let text = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4000 else { return }
        let retryKey = [text, attachment?.absoluteString ?? "", attachmentKind ?? "", replyTo?.uuidString ?? "", sharedPost ?? ""].joined(separator: "\n")
        let id = retryText == retryKey ? (retryID ?? UUID()) : UUID()
        retryID = id
        retryText = retryKey
        field.isEnabled = false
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
                self.attachment = nil; self.attachmentKind = nil; self.sharedPost = nil; self.replyTo = nil
                self.field.placeholder = L("Повідомлення")
                self.field.text = ""
                self.store.changeStudio { $0.chatDrafts[self.peer.id.uuidString] = nil }
                self.retryID = nil
                self.retryText = nil
                self.loadMessages()
            } catch { self.showMessage(error.localizedDescription) }
        }
    }
    func textFieldShouldReturn(_ textField: UITextField) -> Bool { sendMessage(); return false }
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { visibleRows.count }
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let message = visibleRows[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "message") as? CloudMessageCell ?? CloudMessageCell(style: .default, reuseIdentifier: "message")
        let reply = message.replyTo.flatMap { id in rows.first { $0.id == id } }.map { String($0.text.prefix(80)) }
        cell.show(message, mine: message.senderID == accountID, reply: reply, wallpaper: wallpaper.image != nil)
        return cell
    }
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
        if accountID == store.active?.id { store.changeStudio { $0.chatDrafts[peer.id.uuidString] = field.text } }
        audioPlayer?.stop()
        if isMovingFromParent || navigationController?.isBeingDismissed == true { loadTask?.cancel(); mediaOpenTask?.cancel() }
    }
    func updateSearchResults(for searchController: UISearchController) { query = searchController.searchBar.text ?? ""; table.reloadData() }
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let message = visibleRows[indexPath.row]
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
                } catch { self.showMessage(error.localizedDescription) }
            }
        }
        if let file = message.attachmentFile, message.attachmentKind == "photo" {
            let album = PhotoAlbumController(media: [PostMedia(id: UUID(), kind: .photo, file: file, remoteURL: message.attachmentRemoteURL)])
            navigationController?.pushViewController(album, animated: true)
        }
    }
    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        let message = visibleRows[indexPath.row]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            var actions = [UIAction(title: L("Відповісти"), image: AppSymbol.image("arrowshape.turn.up.left")) { [weak self] _ in
                self?.replyTo = message.id; self?.field.placeholder = L("Відповідь на: ") + String(message.text.prefix(32)); self?.field.becomeFirstResponder()
            }]
            actions += ["❤️", "👍", "😂", "🔥"].map { emoji in UIAction(title: emoji) { [weak self] _ in self?.store.reactToMessage(message, emoji: emoji) } }
            if message.senderID == self.accountID {
                actions.append(UIAction(title: L("Редагувати"), image: AppSymbol.image("pencil")) { [weak self] _ in
                    guard let self else { return }; let alert = UIAlertController(title: L("Повідомлення"), message: nil, preferredStyle: .alert)
                    alert.addTextField { $0.text = message.text }
                    alert.addAction(UIAlertAction(title: L("Зберегти"), style: .default) { [weak self] _ in self?.store.editMessage(message, text: alert.textFields?.first?.text ?? "") })
                    alert.addAction(UIAlertAction(title: L("Скасувати"), style: .cancel)); self.present(alert, animated: true)
                })
                actions.append(UIAction(title: L("Видалити"), image: AppSymbol.image("trash"), attributes: .destructive) { [weak self] _ in self?.store.deleteMessage(message) })
            }
            return UIMenu(children: actions)
        }
    }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        let isWallpaper = pickingWallpaper; pickingWallpaper = false
        picker.dismiss(animated: true) { [weak self] in
            guard let provider = results.first?.itemProvider else { return }
            provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                guard let image = object as? UIImage else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.store.active?.id == self.accountID else { return }
                    if isWallpaper { self.saveWallpaper(image); return }
                    guard let data = image.jpegData(compressionQuality: 0.95) else { return }
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("jpg")
                    do {
                        try await Task.detached(priority: .utility) { try data.write(to: url, options: .atomic) }.value
                        self.attachment = url; self.attachmentKind = "photo"; self.field.text = L("Фотографія"); self.sendMessage()
                    } catch { self.showMessage(error.localizedDescription) }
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
            self?.wallpaper.image = image; self?.table.reloadData()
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
                self.wallpaper.image = await PhotoLoader.image(url, maxPixel: 2000)
                self.table.reloadData()
                self.deleteWallpaperFile(old)
            } catch { self.showMessage(error.localizedDescription) }
        }
    }
    private func removeWallpaper() {
        wallpaperTask?.cancel()
        let old = UserDefaults.standard.string(forKey: wallpaperKey)
        UserDefaults.standard.removeObject(forKey: wallpaperKey)
        wallpaper.image = nil; table.reloadData(); deleteWallpaperFile(old)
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
            } catch { self.showMessage(error.localizedDescription) }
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
            } catch { self.showMessage(error.localizedDescription) }
        }
    }
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { previewFile == nil ? 0 : 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { previewFile! as NSURL }
    deinit { loadTask?.cancel(); sendTask?.cancel(); avatarTask?.cancel(); wallpaperTask?.cancel(); mediaOpenTask?.cancel() }
}
