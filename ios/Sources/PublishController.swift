import AVFoundation
import AVKit
import PhotosUI
import UIKit
import UniformTypeIdentifiers

final class PublishController: UITableViewController, PHPickerViewControllerDelegate, UITextViewDelegate {
    private let store: LocalStore
    private let editingDraft: Clip?
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var media: [(URL, MediaKind)] = []
    private var options = PostOptions()
    private var extras = PostExtras()
    private var draftID: String?
    private var autosaveTask: Task<Void, Never>?
    private var loading = true
    private var importedFiles = Set<String>()
    private let caption = UITextView()
    private let tags = UITextField()
    private let location = UITextField()
    private let comments = UISwitch()
    private let privacy = UISwitch()
    private var coverTask: Task<Void, Never>?
    private var importing = false
    private var isFinishing = false
    private var importTask: Task<Void, Never>?
    var onPublish: ((Clip) -> Void)?
    var onClose: (() -> Void)?

    init(store: LocalStore, draft: Clip? = nil) {
        editingDraft = draft
        self.store = store
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError("Use init(store:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = L("Нова публікація")
        navigationItem.largeTitleDisplayMode = .never
        navigationController?.navigationBar.prefersLargeTitles = false
        tableView.contentInset = .init(top: 8, left: 0, bottom: 24, right: 0)
        tableView.topEdgeEffect.style = .soft
        tableView.bottomEdgeEffect.style = .soft
        setContentScrollView(tableView, for: .all)
        tableView.keyboardDismissMode = .interactive
        tableView.register(MediaEditCell.self, forCellReuseIdentifier: "media")
        tableView.allowsSelectionDuringEditing = true
        caption.delegate = self
        caption.font = .preferredFont(forTextStyle: .body)
        caption.backgroundColor = .clear
        caption.accessibilityLabel = L("Опис публікації")
        tags.placeholder = L("#подорожі #натхнення")
        location.placeholder = L("Додати місце")
        for field in [tags, location] {
            field.font = .preferredFont(forTextStyle: .body)
            field.autocorrectionType = .no
        }
        comments.isOn = true
        let pushed = navigationController.map { $0.viewControllers.first !== self } ?? false
        // Keep UIKit's own Back item and interactive edge-swipe in a stack.
        navigationItem.hidesBackButton = false
        navigationItem.leftBarButtonItem = pushed ? nil : UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.close() })
        navigationItem.leftBarButtonItem?.accessibilityLabel = L("Закрити публікацію")
        let drafts = UIBarButtonItem(image: AppSymbol.image("doc.on.doc"), primaryAction: UIAction { [weak self] _ in self?.chooseDraft() })
        drafts.accessibilityLabel = L("Чернетки")
        let arrange = UIBarButtonItem(image: AppSymbol.image("arrow.up.arrow.down"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }; self.setEditing(!self.isEditing, animated: true)
        })
        arrange.accessibilityLabel = L("Змінити порядок або видалити медіа")
        navigationItem.rightBarButtonItems = [drafts, arrange]
        tableView.dragInteractionEnabled = true
        if let draft = editingDraft ?? store.draft {
            media = (draft.media ?? []).map { ($0.url, $0.kind) }
            options = draft.settings
            extras = draft.extras ?? PostExtras()
            draftID = draft.id
            caption.text = draft.caption
            tags.text = options.tags
            location.text = options.location
            comments.isOn = options.allowsComments
            privacy.isOn = options.onlyMe
        }
        isModalInPresentation = !media.isEmpty
        navigationController?.isModalInPresentation = isModalInPresentation
        for field in [tags, location] { field.addAction(UIAction { [weak self] _ in self?.scheduleAutosave() }, for: .editingChanged) }
        for toggle in [comments, privacy] { toggle.addAction(UIAction { [weak self] _ in self?.scheduleAutosave() }, for: .valueChanged) }
        NotificationCenter.default.addObserver(self, selector: #selector(saveOnBackground), name: UIApplication.willResignActiveNotification, object: nil)
        loading = false
        reloadEditor()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Native back/swipe navigation must retain edits newer than the debounce.
        if isMovingFromParent, !isFinishing, !loading, !importing, caption.text.count <= 2200 {
            autosaveTask?.cancel(); save(draft: true, silently: true)
        }
    }

    func textViewDidChange(_ textView: UITextView) { scheduleAutosave() }
    private func scheduleAutosave() {
        guard !loading, !importing, !media.isEmpty else { return }
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            self?.save(draft: true, silently: true)
        }
    }
    @objc private func saveOnBackground() { autosaveTask?.cancel(); save(draft: true, silently: true) }

    override func numberOfSections(in tableView: UITableView) -> Int { 5 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0: return 2
        case 1: return media.count
        case 2: return 3
        case 3: return 3
        default: return 2
        }
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return L("Створи свою історію")
        case 1: return media.isEmpty ? nil : L("Медіа · %1$@", media.count)
        case 2: return L("Про публікацію")
        case 3: return L("Налаштування")
        default: return nil
        }
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if section == 1 && !media.isEmpty {
            return L("Натисни, щоб переглянути. Змахни рядок ліворуч для вибору обкладинки або видалення. «Редагувати» змінює порядок фото.")
        }
        if section == 3 { return L("Публікації та чернетки поки зберігаються на цьому iPhone.") }
        return nil
    }
    override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        if indexPath.section == 1 { return 92 }
        if indexPath.section == 2 && indexPath.row == 0 { return max(140, UIFont.preferredFont(forTextStyle: .body).lineHeight * 4 + 28) }
        return max(56, UIFont.preferredFont(forTextStyle: .body).lineHeight + 24)
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 1 {
            let cell = tableView.dequeueReusableCell(withIdentifier: "media", for: indexPath) as! MediaEditCell
            cell.show(media[indexPath.row], number: indexPath.row + 1, cover: indexPath.row == options.coverIndex)
            return cell
        }
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        cell.selectionStyle = .none
        switch indexPath.section {
        case 0:
            content.text = importing ? L("Завантаження…") : indexPath.row == 0 ? L("Додати фотографії") : L("Вибрати відео")
            content.image = AppSymbol.image( indexPath.row == 0 ? "photo.on.rectangle.angled" : "video")
            content.textProperties.font = .preferredFont(forTextStyle: .headline)
            content.imageProperties.tintColor = .kadrPeach
            cell.accessoryType = .disclosureIndicator
        case 2:
            let field: UIView = indexPath.row == 0 ? caption : indexPath.row == 1 ? tags : location
            field.pin(to: cell.contentView, insets: .init(top: 10, leading: 16, bottom: 10, trailing: 16))
            if indexPath.row == 0 && caption.text.isEmpty { caption.accessibilityHint = L("Додай опис своєї публікації") }
            return cell
        case 3:
            if indexPath.row == 2 {
                content.text = L("Інструменти, підписи та оформлення"); content.image = AppSymbol.image("slider.horizontal.3")
                cell.contentConfiguration = content; cell.accessoryType = .disclosureIndicator; return cell
            }
            content.text = indexPath.row == 0 ? L("Дозволити коментарі") : L("Бачу тільки я")
            content.image = AppSymbol.image( indexPath.row == 0 ? "bubble.left" : "lock")
            cell.accessoryView = indexPath.row == 0 ? comments : privacy
        default:
            content.text = indexPath.row == 0 ? L("Опублікувати") : L("Зберегти чернетку")
            content.image = AppSymbol.image( indexPath.row == 0 ? "arrow.up.circle.fill" : "square.and.pencil")
            content.textProperties.font = .preferredFont(forTextStyle: .headline)
            content.textProperties.color = media.isEmpty || importing ? .tertiaryLabel : .kadrPeach
        }
        cell.contentConfiguration = content
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard !importing else { return }
        view.endEditing(true)
        switch indexPath.section {
        case 0: pick(photos: indexPath.row == 0)
        case 1: preview(indexPath.row)
        case 3:
            if indexPath.row == 2 {
                let tools = EditorToolsController(media: media, extras: extras)
                tools.onChange = { [weak self] extras in self?.extras = extras; self?.reloadEditor() }
                tools.onCollage = { [weak self] url in
                    guard let self else { return }
                    let target = LocalStore.directory.appendingPathComponent(url.lastPathComponent)
                    do {
                        try FileManager.default.createDirectory(at: LocalStore.directory, withIntermediateDirectories: true)
                        try FileManager.default.moveItem(at: url, to: target); self.importedFiles.insert(target.lastPathComponent)
                        self.extras.photoCaptions = Dictionary(uniqueKeysWithValues: self.extras.photoCaptions.compactMap { key, value in Int(key).map { (String($0 + 1), value) } })
                        self.media.insert((target, .photo), at: 0); self.options.coverIndex = 0; self.reloadEditor()
                    } catch { self.showMessage(error.localizedDescription) }
                }
                navigationController?.pushViewController(tools, animated: true)
            }
        case 4: save(draft: indexPath.row == 1)
        default: break
        }
    }

    private func chooseDraft() {
        guard !importing else { return }
        autosaveTask?.cancel()
        if !media.isEmpty { save(draft: true, silently: true) }
        let menu = UIAlertController(title: L("Чернетки"), message: nil, preferredStyle: .actionSheet)
        menu.addAction(UIAlertAction(title: L("Нова публікація"), style: .default) { [weak self] _ in
            guard let self else { return }
            self.media = []; self.options = PostOptions(); self.extras = PostExtras(); self.draftID = nil
            self.caption.text = ""; self.tags.text = ""; self.location.text = ""; self.comments.isOn = true; self.privacy.isOn = false
            self.reloadEditor()
        })
        for draft in store.drafts {
            menu.addAction(UIAlertAction(title: draft.caption.isEmpty ? L("Чернетка · ") + String(draft.id.prefix(6)) : String(draft.caption.prefix(50)), style: .default) { [weak self] _ in
                guard let self else { return }; self.media = (draft.media ?? []).map { ($0.url, $0.kind) }; self.options = draft.settings
                self.extras = draft.extras ?? PostExtras(); self.draftID = draft.id; self.caption.text = draft.caption
                self.tags.text = draft.settings.tags; self.location.text = draft.settings.location; self.comments.isOn = draft.settings.allowsComments; self.privacy.isOn = draft.settings.onlyMe
                self.reloadEditor()
            })
        }
        menu.addAction(UIAlertAction(title: L("Скасувати"), style: .cancel)); menu.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItems?.last
        present(menu, animated: true)
    }

    private func reloadEditor() {
        scheduleAutosave()
        coverTask?.cancel()
        let container = UIView(frame: CGRect(x: 0, y: 0, width: tableView.bounds.width, height: 248))
        let artwork = UIImageView()
        artwork.contentMode = .scaleAspectFill
        artwork.clipsToBounds = true
        artwork.layer.cornerRadius = 24
        artwork.backgroundColor = .secondarySystemGroupedBackground
        artwork.pin(to: container, insets: .init(top: 16, leading: 20, bottom: 8, trailing: 20))
        let button = textButton(media.isEmpty ? L("Обрати фотографії") : L("Переглянути"),
                                symbol: media.isEmpty ? "photo.badge.plus" : "arrow.up.left.and.arrow.down.right") { [weak self] in
            guard let self, !self.importing else { return }
            if self.media.isEmpty { self.pick(photos: true) }
            else { self.preview(self.options.coverIndex) }
        }
        button.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        tableView.tableHeaderView = container
        if media.indices.contains(options.coverIndex) {
            let item = media[options.coverIndex]
            coverTask = Task { [weak artwork] in
                let image: UIImage?
                if item.1 == .photo { image = await PhotoLoader.image(item.0, maxPixel: 1200) }
                else { image = await VideoPoster.image(for: item.0, at: extras.coverTime).map { UIImage(cgImage: $0) } }
                guard !Task.isCancelled else { return }
                artwork?.image = image
            }
        }
        tableView.reloadData()
    }

    private func pick(photos: Bool) {
        var configuration = PHPickerConfiguration()
        configuration.filter = photos ? .images : .videos
        configuration.selectionLimit = photos ? 0 : 1
        configuration.selection = .ordered
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard !results.isEmpty else { return }
        importing = true
        isModalInPresentation = true
        navigationController?.isModalInPresentation = true
        reloadEditor()
        importTask = Task { [weak self] in
            guard let self else { return }
            var imported: [(URL, MediaKind)] = []
            var failed = 0
            for result in results {
                do {
                    let item = try await Self.importMedia(result.itemProvider, into: LocalStore.directory)
                    if item.1 == .video {
                        let asset = AVURLAsset(url: item.0)
                        guard (try? await asset.load(.isPlayable)) == true else {
                            try? FileManager.default.removeItem(at: item.0)
                            failed += 1
                            continue
                        }
                    }
                    imported.append(item)
                    self.importedFiles.insert(item.0.lastPathComponent)
                } catch { failed += 1 }
            }
            if let first = imported.first {
                if first.1 == .video || self.media.first?.1 == .video {
                    self.media = imported
                    self.options.coverIndex = 0
                } else { self.media.append(contentsOf: imported) }
            }
            self.importing = false
            self.isModalInPresentation = !self.media.isEmpty
            self.navigationController?.isModalInPresentation = self.isModalInPresentation
            self.reloadEditor()
            if failed > 0 { self.showMessage(L("Не вдалося імпортувати файлів: %1$@. Решту додано.", failed)) }
        }
    }

    private static func importMedia(_ provider: NSItemProvider, into directory: URL) async throws -> (URL, MediaKind) {
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        guard let type = types.first(where: { $0.conforms(to: .movie) || $0.conforms(to: .image) }) else {
            throw CocoaError(.fileReadUnknown)
        }
        let kind: MediaKind = type.conforms(to: .movie) ? .video : .photo
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                guard let url else {
                    continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                    return
                }
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let suffix = url.pathExtension.isEmpty ? (type.preferredFilenameExtension ?? "dat") : url.pathExtension
                    let target = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
                    try FileManager.default.copyItem(at: url, to: target)
                    continuation.resume(returning: (target, kind))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    private func preview(_ index: Int) {
        let post = Clip(id: UUID().uuidString, authorID: store.active?.id, caption: L("Перегляд"),
                        file: media[index].0.lastPathComponent, credit: "",
                        media: media.map { PostMedia(id: UUID(), kind: $0.1, file: "", remoteURL: $0.0) })
        if post.isPhoto {
            let album = PhotoAlbumController(media: post.media ?? [], index: index)
            navigationController?.pushViewController(album, animated: true)
        } else {
            let player = AVPlayerViewController()
            player.player = AVPlayer(url: media[index].0)
            present(player, animated: true) { player.player?.play() }
        }
    }

    override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool { indexPath.section == 1 && !importing }
    override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool { indexPath.section == 1 && media.count > 1 && !importing }
    override func tableView(_ tableView: UITableView, targetIndexPathForMoveFromRowAt source: IndexPath,
                            toProposedIndexPath proposed: IndexPath) -> IndexPath {
        proposed.section == 1 ? proposed : source
    }
    override func tableView(_ tableView: UITableView, moveRowAt source: IndexPath, to destination: IndexPath) {
        let cover = media.indices.contains(options.coverIndex) ? media[options.coverIndex].0 : nil
        var captions = media.indices.map { extras.photoCaptions[String($0)] ?? "" }
        let movedCaption = captions.remove(at: source.row); captions.insert(movedCaption, at: destination.row)
        extras.photoCaptions = Dictionary(uniqueKeysWithValues: captions.enumerated().map { (String($0.offset), $0.element) })
        let item = media.remove(at: source.row)
        media.insert(item, at: destination.row)
        options.coverIndex = media.firstIndex { $0.0 == cover } ?? 0
        reloadEditor()
    }
    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete else { return }
        remove(indexPath.row)
    }
    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard indexPath.section == 1, !importing else { return nil }
        let delete = UIContextualAction(style: .destructive, title: L("Видалити")) { [weak self] _, _, done in
            self?.remove(indexPath.row)
            done(true)
        }
        let cover = UIContextualAction(style: .normal, title: L("Обкладинка")) { [weak self] _, _, done in
            self?.options.coverIndex = indexPath.row
            self?.reloadEditor()
            done(true)
        }
        return UISwipeActionsConfiguration(actions: media.first?.1 == .photo ? [delete, cover] : [delete])
    }
    private func remove(_ index: Int) {
        let cover = media.indices.contains(options.coverIndex) ? media[options.coverIndex].0 : nil
        var captions = media.indices.map { extras.photoCaptions[String($0)] ?? "" }; captions.remove(at: index)
        extras.photoCaptions = Dictionary(uniqueKeysWithValues: captions.enumerated().map { (String($0.offset), $0.element) })
        media.remove(at: index)
        options.coverIndex = media.firstIndex { $0.0 == cover } ?? 0
        isModalInPresentation = !media.isEmpty
        navigationController?.isModalInPresentation = isModalInPresentation
        reloadEditor()
    }

    private func save(draft: Bool, silently: Bool = false) {
        guard !media.isEmpty, !importing else { return }
        let text = caption.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 2200 else { showMessage(L("Опис може містити до 2200 символів.")); return }
        options.tags = tags.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        options.location = location.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        options.allowsComments = comments.isOn
        options.onlyMe = privacy.isOn
        guard let post = store.savePost(sources: media, caption: text, options: options, asDraft: draft, extras: extras, draftID: draftID) else {
            showMessage(store.errorMessage ?? L("Не вдалося зберегти публікацію."))
            store.errorMessage = nil
            return
        }
        media = (post.media ?? []).map { ($0.url, $0.kind) }
        draftID = post.id
        if silently { return }
        isFinishing = true
        autosaveTask?.cancel()
        if store.studio.preferences.haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        if draft { onClose?() } else { onPublish?(post) }
    }
    private func close() {
        guard !importing else { return }
        guard !media.isEmpty else { onClose?(); return }
        let alert = UIAlertController(title: L("Зберегти публікацію?"), message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: L("Зберегти чернетку"), style: .default) { [weak self] _ in self?.save(draft: true) })
        alert.addAction(UIAlertAction(title: L("Закрити редактор"), style: .destructive) { [weak self] _ in self?.isFinishing = true; self?.onClose?() })
        alert.addAction(UIAlertAction(title: L("Продовжити"), style: .cancel))
        alert.popoverPresentationController?.barButtonItem = navigationItem.leftBarButtonItem
        present(alert, animated: true)
    }
    deinit {
        store.cleanUnreferenced(importedFiles)
        autosaveTask?.cancel()
        coverTask?.cancel()
        importTask?.cancel()
        try? FileManager.default.removeItem(at: directory)
    }
}

private final class MediaEditCell: UITableViewCell {
    private var task: Task<Void, Never>?
    override func prepareForReuse() {
        super.prepareForReuse()
        task?.cancel()
    }
    func show(_ media: (URL, MediaKind), number: Int, cover: Bool) {
        task?.cancel()
        var configuration = defaultContentConfiguration()
        configuration.text = media.1 == .photo ? L("Фото %1$@", number) : L("Відео")
        configuration.secondaryText = cover ? L("Обкладинка") : nil
        configuration.image = AppSymbol.image( media.1 == .photo ? "photo" : "video")
        configuration.imageProperties.maximumSize = CGSize(width: 64, height: 72)
        configuration.imageProperties.cornerRadius = 10
        contentConfiguration = configuration
        accessoryType = .disclosureIndicator
        task = Task { [weak self] in
            let image: UIImage?
            if media.1 == .photo { image = await PhotoLoader.image(media.0, maxPixel: 240) }
            else { image = await VideoPoster.image(for: media.0).map { UIImage(cgImage: $0) } }
            guard !Task.isCancelled else { return }
            configuration.image = image ?? configuration.image
            self?.contentConfiguration = configuration
        }
    }
}
