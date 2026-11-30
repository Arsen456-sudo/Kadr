import UIKit

final class CloudStatusController: ActionListController {
    private let store: LocalStore
    private var available: Bool?
    private var mediaReady = false
    private var task: Task<Void, Never>?
    init(store: LocalStore) { self.store = store; super.init(L("Синхронізація")) }
    required init?(coder: NSCoder) { fatalError("Use init(store:)") }
    override func viewDidLoad() {
        super.viewDidLoad()
        reloadRows = { [weak self] in self?.statusRows() ?? [] }
        checkConnection()
    }
    private func statusRows() -> [StudioRow] {
        var rows = [
            StudioRow(title: L("Акаунт"), detail: store.active.map { "@" + $0.handle } ?? L("Перегляд без входу"), icon: "person.crop.circle", navigates: false, action: {}),
            StudioRow(title: L("З’єднання"), detail: available.map { $0 ? L("Сервер доступний") : L("Немає з’єднання") } ?? L("Перевіряємо…"), icon: "network", navigates: false, action: {}),
            StudioRow(title: L("Медіафайли"), detail: mediaReady ? L("Завантаження доступне") : L("Сховище тимчасово недоступне"), icon: "photo.stack", navigates: false, action: {}),
            StudioRow(title: L("Остання синхронізація"), detail: store.cloudLastSync?.formatted(date: .abbreviated, time: .shortened) ?? L("Ще не завершена"), icon: "arrow.triangle.2.circlepath", navigates: false, action: {})
        ]
        if let owner = store.active?.id, store.state.cloudDirtyOwners?.contains(owner) == true {
            rows.append(StudioRow(title: L("Є незавершені зміни"), detail: L("Вони залишаються на пристрої до успішної синхронізації."), icon: "clock", navigates: false, action: {}))
        }
        if let error = store.cloudLastError { rows.append(StudioRow(title: L("Не вдалося завершити"), detail: error, icon: "exclamationmark.circle", navigates: false, action: {})) }
        rows.append(StudioRow(title: L("Повторити синхронізацію"), icon: "arrow.clockwise", action: { [weak self] in self?.synchronize() }))
        return rows
    }
    private func checkConnection() {
        guard let configuration = CloudConfiguration.current else { available = false; reload(); return }
        task = Task { [weak self] in
            guard let self else { return }; defer { self.task = nil }
            do {
                let (data, response) = try await URLSession.shared.data(from: configuration.apiURL.appending(path: "health"))
                self.available = (response as? HTTPURLResponse)?.statusCode == 200
                let value = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                self.mediaReady = value?["storageConfigured"] as? Bool == true
            } catch { self.available = false }
            self.reload()
        }
    }
    private func synchronize() {
        guard task == nil else { return }
        task = Task { [weak self] in
            guard let self else { return }; defer { self.task = nil }
            do {
                guard let engine = self.store.services.sync else { throw SocialError.unavailable }
                try await engine.synchronize(); self.store.cloudLastSync = Date(); self.store.cloudLastError = nil
                NotificationCenter.default.post(name: .kadrCloudDidChange, object: self.store)
                NotificationCenter.default.post(name: .kadrMessagesDidChange, object: self.store)
            } catch { self.store.cloudLastError = error.localizedDescription; self.showMessage(error.localizedDescription) }
            self.reload()
        }
    }
    deinit { task?.cancel() }
}
