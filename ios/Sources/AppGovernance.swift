import UIKit

struct RuntimeConfiguration: Decodable {
    struct Policy: Decodable {
        let latest_version: String
        let minimum_version: String
        let download_url: String?
        let prompt_enabled: Bool
    }
    struct Item: Decodable { let kind: String; let key: String }
    let platform: String
    let policy: Policy
    let releases: [UpdateEntry]
    let appearance: [Item]
}

@MainActor final class AppGovernance {
    static let shared = AppGovernance()
    private(set) var runtime: RuntimeConfiguration?
    private(set) var role = "user"
    private(set) var userID: UUID?
    private var refreshing = false
    private init() {
        if let data = UserDefaults.standard.data(forKey: "kadr.runtime.ios") { runtime = try? JSONDecoder().decode(RuntimeConfiguration.self, from: data) }
    }
    func allowed(_ kind: String, _ key: String) -> Bool {
        guard let runtime else { return kind != "seasonal" }
        return runtime.appearance.contains { $0.kind == kind && $0.key == key }
    }
    func founder(_ profile: Profile) -> Bool {
        if profile.id == userID { return role == "owner" }
        return profile.accountRole == "owner"
    }
    func refresh() async {
        guard !refreshing, let configuration = CloudConfiguration.current else { return }
        refreshing = true; defer { refreshing = false }
        let previousRole = role, previousUser = userID
        var changed = false
        let owner = await CloudAuth.shared.userID
        if userID != owner { userID = owner; role = "user" }
        do {
            let transport = CloudTransport(baseURL: configuration.apiURL, token: { "" })
            let data = try await transport.data("runtime")
            let value = try JSONDecoder().decode(RuntimeConfiguration.self, from: data)
            guard value.platform == "ios" else { return }
            let old = UserDefaults.standard.data(forKey: "kadr.runtime.ios").flatMap { try? JSONSerialization.jsonObject(with: $0) } as? NSDictionary
            let next = try JSONSerialization.jsonObject(with: data) as? NSDictionary
            changed = old != next
            runtime = value
            if changed { UserDefaults.standard.set(data, forKey: "kadr.runtime.ios") }
        } catch { /* Retain the last known public catalog while offline. */ }
        if let owner {
            do {
                let data = try await CloudTransport(baseURL: configuration.apiURL, token: { try await CloudAuth.shared.accessToken() }).data("account/access")
                let value = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                if await CloudAuth.shared.userID == owner, value?["userID"] as? String == owner.uuidString.lowercased() { role = value?["role"] as? String ?? "user" }
            } catch { /* Role display never grants permissions; every command is checked in Postgres. */ }
        }
        if changed || previousRole != role || previousUser != userID { NotificationCenter.default.post(name: .kadrGovernanceDidChange, object: self) }
        RemoteUpdateNotice.shared.check()
    }
    func command(_ value: [String: Any]) async throws -> [String: Any] {
        guard let configuration = CloudConfiguration.current else { throw SocialError.unavailable }
        let data = try await CloudTransport(baseURL: configuration.apiURL, token: { try await CloudAuth.shared.accessToken() }).data("governance", method: "POST", object: value)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
    static func newer(_ lhs: String, than rhs: String) -> Bool {
        rhs.split(separator: ".").map { Int($0) ?? 0 }.lexicographicallyPrecedes(lhs.split(separator: ".").map { Int($0) ?? 0 })
    }
}
extension Notification.Name { static let kadrGovernanceDidChange = Notification.Name("Kadr.governanceDidChange") }

extension UIViewController {
    func reportContent(type: String, id: String) {
        let alert = UIAlertController(title: L("Поскаржитися"), message: L("Опиши причину скарги"), preferredStyle: .alert)
        alert.addTextField { $0.placeholder = L("Причина") }
        alert.addAction(UIAlertAction(title: L("Скасувати"), style: .cancel))
        alert.addAction(UIAlertAction(title: L("Надіслати"), style: .default) { [weak self, weak alert] _ in
            let reason = alert?.textFields?.first?.text ?? ""
            Task { @MainActor in
                do { _ = try await AppGovernance.shared.command(["op":"report","targetType":type,"targetID":id,"reason":reason]); self?.showMessage(L("Скаргу надіслано")) }
                catch { self?.showFailure(error) }
            }
        })
        present(alert, animated: true)
    }
}

final class AccountGovernanceController: ActionListController {
    private var data: [String: Any] = [:]
    init() { super.init(L("Акаунт і модерація")) }
    required init?(coder: NSCoder) { fatalError("Use init()") }
    override func viewDidLoad() { super.viewDidLoad(); refresh() }
    private func refresh() {
        Task { [weak self] in
            do {
                await AppGovernance.shared.refresh()
                self?.data = try await AppGovernance.shared.command(["op":"my_moderation"])
                self?.render()
            } catch { self?.showFailure(error) }
        }
    }
    private func render() {
        let governance = AppGovernance.shared
        var result = [StudioRow(title: L("Роль акаунта"), detail: Self.roleTitle(governance.role), icon: governance.role == "owner" ? "crown.fill" : "person.badge.shield.checkmark", action: {})]
        if let id = governance.userID {
            result.append(StudioRow(title: L("ID акаунта"), detail: id.uuidString.lowercased(), icon: "doc.on.doc", action: { UIPasteboard.general.string = id.uuidString.lowercased() }))
        }
        if governance.role == "owner" {
            result.append(StudioRow(title: L("Призначити роль"), icon: "person.badge.key", action: { [weak self] in self?.assignRole() }))
        }
        if ["owner","admin","moderator"].contains(governance.role) { result.append(StudioRow(title: L("Керування Кадром"), icon: "slider.horizontal.3", action: { [weak self] in self?.navigationController?.pushViewController(OperatorController(), animated: true) })) }
        for item in data["restrictions"] as? [[String: Any]] ?? [] {
            let active = item["revoked_at"] is NSNull || item["revoked_at"] == nil
            result.append(StudioRow(title: item["scope"] as? String ?? L("Обмеження"), detail: item["reason"] as? String ?? "", icon: "shield", action: { [weak self] in
                guard active else { return }; self?.appeal(["restrictionID": item["id"] ?? ""])
            }))
        }
        for item in data["posts"] as? [[String: Any]] ?? [] {
            result.append(StudioRow(title: L("Прихована публікація"), detail: item["reason"] as? String ?? "", icon: "eye.slash", action: { [weak self] in self?.appeal(["postID": item["post_id"] ?? ""]) }))
        }
        for item in data["appeals"] as? [[String: Any]] ?? [] {
            result.append(StudioRow(title: L("Оскарження"), detail: [item["status"] as? String, item["response"] as? String].compactMap { $0 }.joined(separator: " · "), icon: "text.bubble", action: {}))
        }
        for item in data["reports"] as? [[String: Any]] ?? [] {
            result.append(StudioRow(title: L("Моя скарга"), detail: item["status"] as? String ?? "", icon: "flag", action: {}))
        }
        rows = result; reload()
    }
    static func roleTitle(_ role: String) -> String {
        switch role { case "owner": return L("Засновник"); case "admin": return L("Адміністратор"); case "moderator": return L("Модератор"); default: return L("Користувач") }
    }
    private func assignRole() {
        prompt(L("ID або підтверджена пошта"), value: "") { [weak self] identifier in
            guard let self else { return }
            let choices = UIAlertController(title: L("Призначити роль"), message: nil, preferredStyle: .alert)
            for role in ["user","moderator","admin","owner"] {
                choices.addAction(UIAlertAction(title: Self.roleTitle(role), style: .default) { [weak self] _ in self?.submit(["op":"set_role","identifier":identifier,"role":role]) })
            }
            choices.addAction(UIAlertAction(title: L("Скасувати"), style: .cancel)); self.present(choices, animated: true)
        }
    }
    private func appeal(_ target: [String: Any]) {
        prompt(L("Причина оскарження"), value: "") { [weak self] reason in
            self?.submit(target.merging(["op":"appeal","reason":reason]) { _, new in new })
        }
    }
    private func submit(_ command: [String: Any]) {
        Task { [weak self] in
            do {
                let result = try await AppGovernance.shared.command(command); self?.refresh()
                if command["op"] as? String == "set_role" { self?.showMessage(result["pending"] as? Bool == true ? L("Запрошення збережено") : L("Роль змінено")) }
            } catch { self?.showFailure(error) }
        }
    }
}
