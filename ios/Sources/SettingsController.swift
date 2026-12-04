import UIKit
import UniformTypeIdentifiers

final class SettingsController: ActionListController, UISearchResultsUpdating, UIDocumentPickerDelegate {
    let store: LocalStore
    var onRestore: (() -> Void)?
    private var query = ""
    private var backupTask: Task<Void, Never>?
    init(store: LocalStore) { self.store = store; super.init(L("Налаштування")) }
    required init?(coder: NSCoder) { fatalError("Use init(store:)") }
    override func viewDidLoad() {
        super.viewDidLoad()
        let search = UISearchController(); search.searchResultsUpdater = self; search.obscuresBackgroundDuringPresentation = false
        navigationItem.searchController = search
        search.searchBar.placeholder = L("Знайти функцію або налаштування")
        definesPresentationContext = true
        navigationItem.largeTitleDisplayMode = .never
        reloadSections = { [weak self] in self?.catalogSections() ?? [] }
    }
    private func preferenceRows() -> [StudioRow] {
        let preferences = store.studio.preferences
        let rows = [StudioRow(title: L("Акаунт і модерація"), detail: AccountGovernanceController.roleTitle(AppGovernance.shared.role), icon: "person.badge.shield.checkmark", action: { [weak self] in self?.push(AccountGovernanceController()) }), StudioRow(title: L("Синхронізація"), detail: L("Акаунт, з’єднання та завантаження"), icon: "network", action: { [weak self] in guard let self else { return }; self.push(CloudStatusController(store: self.store)) }), StudioRow(title: L("Оновлення"), detail: AppUpdates.current.version, icon: "sparkles", action: { [weak self] in self?.push(UpdatesController()) }), StudioRow(title: L("Тактильні відгуки"), icon: "hand.tap", switchValue: preferences.haptics, onSwitch: { [weak self] value in
            self?.store.changeStudio { $0.preferences.haptics = value }
        }, action: {}), StudioRow(title: L("Автоматичний звук"), icon: "speaker.wave.2", switchValue: preferences.autoSound, onSwitch: { [weak self] value in
            self?.store.changeStudio { $0.preferences.autoSound = value }
        }, action: {}), StudioRow(title: L("Швидкість відео"), detail: "\(preferences.playbackRate.formatted())×", icon: "speedometer", action: { [weak self] in
            self?.options(L("Швидкість"), values: ["0.5", "0.75", "1", "1.25", "1.5", "2"]) { value in self?.store.changeStudio { $0.preferences.playbackRate = Float(value) ?? 1 }; self?.refreshSettings() }
        }), StudioRow(title: L("Хто може починати чат"), detail: StudioLabels.title(preferences.messagePermission), icon: "lock", action: { [weak self] in
            self?.options(L("Повідомлення"), values: ["following", "everyone", "nobody"].map(StudioLabels.title)) { value in self?.store.changeStudio { $0.preferences.messagePermission = StudioLabels.key(value, among: ["following", "everyone", "nobody"]) }; self?.refreshSettings() }
        }), StudioRow(title: L("Заблоковані користувачі"), detail: preferences.blocked.count.formatted(), icon: "person.slash", action: { [weak self] in
            guard let self else { return }; let page = ActionListController(L("Заблоковані"))
            page.reloadRows = { [weak self, weak page] in
                guard let self else { return [] }
                return self.store.profiles.filter { self.store.studio.preferences.blocked.contains($0.id) }.map { profile in
                    StudioRow(title: L("Розблокувати @%1$@", profile.handle), action: { self.store.changeStudio { $0.preferences.blocked.remove(profile.id) }; page?.reload() })
                }
            }; self.push(page)
        }), StudioRow(title: L("Фільтр слів у коментарях"), icon: "text.badge.checkmark", action: { [weak self] in
            guard let self else { return }; self.prompt(L("Слова через кому"), value: self.store.studio.preferences.mutedWords.joined(separator: ", ")) { text in
                self.store.changeStudio { $0.preferences.mutedWords = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty } }; self.refreshSettings()
            }
        }), StudioRow(title: L("Кеш"), detail: ByteCountFormatter.string(fromByteCount: Int64(URLCache.shared.currentDiskUsage), countStyle: .file), icon: "internaldrive", action: { [weak self] in
            PhotoLoader.clearCache(); VideoPoster.clearCache(); URLCache.shared.removeAllCachedResponses(); self?.refreshSettings()
        }), StudioRow(title: L("Резервна копія"), icon: "externaldrive.badge.plus", action: { [weak self] in self?.backup() }),
        StudioRow(title: L("Відновити резервну копію"), icon: "arrow.clockwise", action: { [weak self] in
            guard let self else { return }
            guard !self.store.isCloudEnabled else { self.settingsPresenter.showMessage(L("Серверний акаунт відновлюється через вхід. Архіви локального прототипу доступні лише в локальному режимі.")); return }
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false); picker.delegate = self; self.settingsPresenter.present(picker, animated: true)
        }), StudioRow(title: L("Мова застосунку"), detail: Locale.current.localizedString(forIdentifier: Bundle.main.preferredLocalizations.first ?? "en") ?? "English", icon: "globe", action: {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }), StudioRow(title: L("Доступність"), detail: L("Розмір тексту, VoiceOver, зменшення руху й прозорості — системні налаштування iOS"), icon: "accessibility", action: {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        })]
        return rows
    }
    private struct Category {
        let title: String
        let detail: String
        let icon: String
        let rows: (ActionListController) -> [StudioRow]
    }
    private func categories() -> [Category] {
        let preferences = preferenceRows()
        func selecting(_ titles: [String]) -> [StudioRow] { titles.compactMap { title in preferences.first { $0.title == title } } }
        return [
            Category(title: L("Профіль і оформлення"), detail: L("Стиль, акцент, посилання та QR-код"), icon: "person.crop.rectangle", rows: { [weak self] page in
                guard let self else { return [] }
                return self.appearanceRows(from: page) + [
                    StudioRow(title: L("Мій QR-код"), detail: L("Градієнти, візерунки та поширення"), icon: "qrcode", action: { [weak self] in self?.qr() }),
                    StudioRow(title: L("Сканувати QR-код"), icon: "qrcode.viewfinder", action: { [weak self] in self?.scanProfile() }),
                    StudioRow(title: L("Попередній перегляд профілю"), icon: "eye", action: { [weak self] in
                        guard let self, let me = self.store.active else { return }
                        self.push(ProfileController(store: self.store, profileID: me.id, preview: true))
                    })]
            }),
            Category(title: L("Публікації та аналітика"), detail: L("Публікації, чернетки й статистика"), icon: "square.grid.2x2", rows: { [weak self] _ in
                guard let self else { return [] }
                return [
                    StudioRow(title: L("Мої публікації"), detail: L("Редагування, обкладинки та приватні нотатки"), icon: "play.rectangle", action: { [weak self] in
                        guard let self else { return }; self.postList(L("Мої публікації"), clips: self.store.allClips.filter { $0.authorID == self.store.active?.id && $0.isDraft != true })
                    }),
                    StudioRow(title: L("Чернетки"), detail: self.store.drafts.count.formatted(), icon: "square.and.pencil", action: { [weak self] in self?.drafts() }),
                    StudioRow(title: L("Моя статистика"), detail: L("Дані на цьому пристрої"), icon: "chart.bar", action: { [weak self] in self?.statistics() })]
            }),
            Category(title: L("Бібліотека"), detail: L("Збережене, колекції та історія переглядів"), icon: "square.stack", rows: { [weak self] _ in [
                StudioRow(title: L("Колекції та збережене"), icon: "bookmark", action: { [weak self] in self?.collections() }),
                StudioRow(title: L("Історія переглядів"), icon: "clock", action: { [weak self] in self?.history(false) }),
                StudioRow(title: L("Продовжити перегляд"), icon: "play.circle", action: { [weak self] in self?.history(true) })]
            }),
            Category(title: L("Стрічка й відтворення"), detail: L("Інтереси, звук і швидкість відео"), icon: "play.circle", rows: { [weak self] _ in
                [StudioRow(title: L("Мої інтереси"), icon: "sparkles", action: { [weak self] in self?.interests() })] + selecting([L("Автоматичний звук"), L("Швидкість відео")])
            }),
            Category(title: L("Приватність і спілкування"), detail: L("Повідомлення, блокування та фільтр слів"), icon: "hand.raised", rows: { _ in selecting([L("Хто може починати чат"), L("Заблоковані користувачі"), L("Фільтр слів у коментарях")]) }),
            Category(title: L("Дані й синхронізація"), detail: L("З’єднання, кеш і локальні резервні копії"), icon: "externaldrive", rows: { _ in selecting([L("Синхронізація"), L("Кеш"), L("Резервна копія"), L("Відновити резервну копію")]) }),
            Category(title: L("Застосунок"), detail: L("Тактильні відгуки, доступність та оновлення"), icon: "app.badge", rows: { _ in selecting([L("Мова застосунку"), L("Тактильні відгуки"), L("Доступність"), L("Оновлення")]) })
        ]
    }
    private func catalogSections() -> [SettingsSection] {
        let categories = categories()
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty {
            return categories.compactMap { category in
                let rows = category.rows(self).filter {
                    $0.title.localizedCaseInsensitiveContains(term) || $0.detail.localizedCaseInsensitiveContains(term) || category.title.localizedCaseInsensitiveContains(term)
                }
                return rows.isEmpty ? nil : SettingsSection(title: category.title, rows: rows)
            }
        }
        func row(_ category: Category) -> StudioRow {
            StudioRow(title: category.title, detail: category.detail, icon: category.icon, action: { [weak self] in self?.openCategory(category.title) })
        }
        return [
            SettingsSection(title: L("Твій простір"), rows: categories.prefix(3).map(row)),
            SettingsSection(title: L("Твої вподобання"), rows: categories[3...4].map(row)),
            SettingsSection(title: L("Робота застосунку"), footer: L("Пошук знаходить функції в усіх категоріях."), rows: categories.suffix(2).map(row))
        ]
    }
    func openCategory(_ title: String) {
        let page = ActionListController(title)
        page.reloadSections = { [weak self, weak page] in
            guard let self, let page, let category = self.categories().first(where: { $0.title == title }) else { return [] }
            let rows = category.rows(page)
            func group(_ name: String, _ titles: [String], footer: String? = nil) -> SettingsSection {
                SettingsSection(title: name, footer: footer, rows: titles.compactMap { title in rows.first { $0.title == title } })
            }
            switch title {
            case L("Профіль і оформлення"): return [
                group(L("Вигляд"), [L("Стиль"), L("Акцент")]),
                group(L("Про тебе"), [L("Знайомство з автором"), L("Посилання")]),
                group(L("Вміст профілю"), [L("Кадр початку відеобанера"), L("Закріплені публікації")]),
                group(L("Поділитися профілем"), [L("Мій QR-код"), L("Сканувати QR-код"), L("Попередній перегляд профілю")])
            ].filter { !$0.rows.isEmpty }
            case L("Дані й синхронізація"): return [
                group(L("Підключення та пам’ять"), [L("Синхронізація"), L("Кеш")]),
                group(L("Локальні дані"), [L("Резервна копія"), L("Відновити резервну копію")], footer: L("Копії локального режиму залишаються доступними. Серверний акаунт відновлюється через вхід і синхронізацію."))
            ]
            case L("Публікації та аналітика"): return [
                group(L("Твої матеріали"), [L("Мої публікації"), L("Чернетки")]),
                group(L("Аналітика"), [L("Моя статистика")], footer: L("Статистика на цьому пристрої збережена окремо від серверної аналітики."))
            ]
            case L("Застосунок"): return [group(L("Взаємодія"), [L("Мова застосунку"), L("Тактильні відгуки"), L("Доступність")]), group(L("Про Kadr"), [L("Оновлення")])]
            default: return [SettingsSection(title: category.title, rows: rows)]
            }
        }
        push(page)
    }
    private func scanProfile() {
        let scanner = ProfileScannerController()
        scanner.onCode = { [weak self, weak scanner] text in
            guard let self, let url = URL(string: text), url.scheme == "kadr", url.host == "profile",
                  let handle = url.pathComponents.last,
                  let profile = self.store.profiles.first(where: { $0.handle.caseInsensitiveCompare(handle) == .orderedSame }) else {
                scanner?.showMessage(L("Цей профіль ще недоступний локально.")); return
            }
            scanner?.navigationController?.popViewController(animated: false)
            self.push(ProfileController(store: self.store, profileID: profile.id))
        }
        push(scanner)
    }
    func updateSearchResults(for searchController: UISearchController) { query = searchController.searchBar.text ?? ""; reload() }
    private var settingsPresenter: UIViewController { navigationController?.topViewController ?? self }
    private func refreshSettings() {
        reload()
        if let page = navigationController?.topViewController as? ActionListController, page !== self { page.reload() }
    }
    private func backup() {
        guard !store.isCloudEnabled else { settingsPresenter.showMessage(L("Для серверного акаунта використовуй синхронізацію. Експорт спільного кешу кількох акаунтів вимкнений.")); return }
        guard backupTask == nil else { return }
        let spinner = UIActivityIndicatorView(style: .medium); spinner.startAnimating()
        let presenter = settingsPresenter
        presenter.navigationItem.rightBarButtonItem = UIBarButtonItem(customView: spinner)
        backupTask = Task { [weak self] in
            guard let self else { return }
            defer { self.backupTask = nil; presenter.navigationItem.rightBarButtonItem = nil }
            do {
                try await self.store.flush()
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Kadr-Backup-" + UUID().uuidString)
                try await Task.detached(priority: .utility) { try FileManager.default.copyItem(at: LocalStore.directory, to: folder) }.value
                guard presenter.view.window != nil else { return }
                presenter.present(UIDocumentPickerViewController(forExporting: [folder], asCopy: true), animated: true)
            } catch { self.settingsPresenter.showFailure(error) }
        }
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let source = urls.first else { return }
        let confirmation = UIAlertController(title: L("Відновити локальні дані?"), message: L("Поточні профілі й публікації будуть замінені даними з копії."), preferredStyle: .alert)
        confirmation.addAction(UIAlertAction(title: L("Скасувати"), style: .cancel))
        confirmation.addAction(UIAlertAction(title: L("Відновити"), style: .destructive) { [weak self] _ in
            guard let self else { return }
            Task { [weak self] in
                guard let self else { return }
                let accessed = source.startAccessingSecurityScopedResource(); defer { if accessed { source.stopAccessingSecurityScopedResource() } }
                let spinner = UIActivityIndicatorView(style: .medium); spinner.startAnimating(); self.navigationItem.rightBarButtonItem = UIBarButtonItem(customView: spinner)
                defer { self.navigationItem.rightBarButtonItem = nil }
                do { try await self.store.restoreBackup(source); self.refreshSettings(); self.onRestore?() } catch { self.settingsPresenter.showFailure(error) }
            }
        })
        settingsPresenter.present(confirmation, animated: true)
    }
}

extension LocalStore {
    @MainActor func restoreBackup(_ source: URL) async throws {
        guard !isCloudEnabled else { throw CocoaError(.fileReadNoPermission) }
        guard !isRestoringBackup else { throw CocoaError(.fileWriteFileExists) }
        isRestoringBackup = true; defer { isRestoringBackup = false }
        await cleanupTask?.value
        try await flush()
        let snapshot = try await Task.detached(priority: .utility) { () throws -> State in
            let snapshot = try JSONDecoder().decode(State.self, from: Data(contentsOf: source.appendingPathComponent("state.json")))
            var files = Set(snapshot.clips.flatMap { ($0.media ?? []).map(\.file) })
            snapshot.profiles.compactMap(\.bannerFile).forEach { files.insert($0) }
            snapshot.profiles.compactMap(\.portraitFile).forEach { files.insert($0) }
            snapshot.profiles.compactMap(\.avatarVideoFile).forEach { files.insert($0) }
            snapshot.clips.compactMap { $0.extras?.coverFile }.forEach { files.insert($0) }
            snapshot.messages?.compactMap(\.attachmentFile).forEach { files.insert($0) }
            guard files.allSatisfy({ !$0.isEmpty && URL(fileURLWithPath: $0).lastPathComponent == $0 && !$0.contains("..") }) else { throw CocoaError(.fileReadCorruptFile) }
            for file in files {
                let url = source.appendingPathComponent(file)
                guard FileManager.default.fileExists(atPath: url.path), try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw CocoaError(.fileReadCorruptFile) }
            }
            try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            for file in files {
                let destination = Self.directory.appendingPathComponent(file)
                let temporary = Self.directory.appendingPathComponent("restore-" + UUID().uuidString)
                try FileManager.default.copyItem(at: source.appendingPathComponent(file), to: temporary)
                if FileManager.default.fileExists(atPath: destination.path) { _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary) }
                else { try FileManager.default.moveItem(at: temporary, to: destination) }
            }
            return snapshot
        }.value
        isRestoringBackup = false
        guard acceptRestoredState(snapshot) else { throw CocoaError(.fileWriteUnknown) }
        isRestoringBackup = true
        try await flush()
        NotificationCenter.default.post(name: .kadrMessagesDidChange, object: self)
        NotificationCenter.default.post(name: .kadrProfileDidChange, object: self)
    }

}

final class PostEditController: ActionListController {
    private let store: LocalStore
    private var clip: Clip
    init(store: LocalStore, clip: Clip) { self.store = store; self.clip = clip; super.init(L("Редагування публікації")) }
    required init?(coder: NSCoder) { fatalError("Use init(store:clip:)") }
    override func viewDidLoad() {
        super.viewDidLoad()
        reloadRows = { [weak self] in
            guard let self else { return [] }
            return [StudioRow(title: L("Опис"), detail: self.clip.caption, icon: "text.alignleft", action: {
                self.prompt(L("Опис"), value: self.clip.caption) { text in self.clip.caption = String(text.prefix(2200)); self.save() }
            }), StudioRow(title: L("Коментарі"), icon: "bubble.left", switchValue: self.clip.settings.allowsComments, onSwitch: { [weak self] value in
                guard let self else { return }; var options = self.clip.settings; options.allowsComments = value; self.clip.options = options; self.save(refresh: false)
            }, action: {}), StudioRow(title: L("Приватна публікація"), detail: L("Доступна тільки тобі"), icon: "lock", switchValue: self.clip.settings.onlyMe, onSwitch: { [weak self] value in
                guard let self else { return }; var options = self.clip.settings; options.onlyMe = value; self.clip.options = options; self.save(refresh: false)
            }, action: {}), StudioRow(title: L("Приховати кількість лайків"), icon: "heart.slash", switchValue: self.clip.extras?.hideLikes == true, onSwitch: { [weak self] value in
                guard let self else { return }; var extras = self.clip.extras ?? PostExtras(); extras.hideLikes = value; self.clip.extras = extras; self.save(refresh: false)
            }, action: {}), StudioRow(title: L("Обкладинка"), icon: "photo", action: {
                if self.clip.isPhoto {
                    self.options(L("Номер фото"), values: (self.clip.media ?? []).indices.map { String($0 + 1) }) { number in var options = self.clip.settings; options.coverIndex = max(0, (Int(number) ?? 1) - 1); self.clip.options = options; self.save() }
                } else { self.prompt(L("Кадр у секундах"), value: String(self.clip.extras?.coverTime ?? 0.5)) { text in
                    var extras = self.clip.extras ?? PostExtras(); extras.coverTime = max(0, L10n.decimal(text) ?? 0.5); self.clip.extras = extras; self.save()
                } }
            })]
        }
    }
    private func save(refresh: Bool = true) { store.editPost(clip, caption: clip.caption, options: clip.settings, extras: clip.extras ?? PostExtras()); if refresh { reload() } }
}
