import UIKit

final class OperatorController: ActionListController {
    private var state: [String: Any] = [:]
    init() { super.init(L("Керування Кадром")) }
    required init?(coder: NSCoder) { fatalError("Use init()") }
    override func viewDidLoad() { super.viewDidLoad(); load() }
    private func load() {
        Task { [weak self] in
            do {
                guard let config = CloudConfiguration.current else { throw SocialError.unavailable }
                let data = try await CloudTransport(baseURL: config.apiURL, token: { try await CloudAuth.shared.accessToken() }).data("operator/state")
                self?.state = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]; self?.render()
            } catch { self?.showFailure(error) }
        }
    }
    private func submit(_ value: [String: Any]) {
        Task { [weak self] in do { _ = try await AppGovernance.shared.command(value); await AppGovernance.shared.refresh(); self?.load() } catch { self?.showFailure(error) } }
    }
    private func render() {
        var output: [SettingsSection] = []
        let policies = state["policies"] as? [[String: Any]] ?? []
        if !policies.isEmpty {
            output.append(SettingsSection(title: L("Оновлення"), rows: policies.map { policy in
                StudioRow(title: (policy["platform"] as? String ?? "").uppercased(), detail: policy["latest_version"] as? String ?? "", icon: "arrow.down.circle", action: { [weak self] in self?.editPolicy(policy) })
            }))
            output.append(SettingsSection(title: L("Доступність оформлень"), rows: [StudioRow(title: L("Стилі та палітри"), icon: "paintpalette", action: { [weak self] in self?.openCatalog() })]))
        }
        let queue = state["queue"] as? [String: Any] ?? [:]
        output.append(SettingsSection(title: L("Скарги на розгляд"), rows: (queue["reports"] as? [[String: Any]] ?? []).map { item in
            StudioRow(title: item["reason"] as? String ?? "", detail: item["target_id"] as? String ?? "", icon: "flag", action: { [weak self] in self?.reviewReport(item) })
        }))
        output.append(SettingsSection(title: L("Оскарження"), rows: (queue["appeals"] as? [[String: Any]] ?? []).map { item in
            StudioRow(title: item["reason"] as? String ?? "", icon: "text.bubble", action: { [weak self] in self?.reviewAppeal(item) })
        }))
        let roles = state["roles"] as? [[String: Any]] ?? []
        if !roles.isEmpty { output.append(SettingsSection(title: L("Ролі акаунтів"), rows: roles.map { item in
            StudioRow(title: AccountGovernanceController.roleTitle(item["role"] as? String ?? "user"), detail: item["user_id"] as? String ?? "", icon: "person.badge.shield.checkmark", action: { UIPasteboard.general.string = item["user_id"] as? String })
        })) }
        sections = output; reload()
    }
    private func editPolicy(_ policy: [String: Any]) {
        let alert = UIAlertController(title: L("Оновлення"), message: (policy["platform"] as? String ?? "").uppercased(), preferredStyle: .alert)
        for (key, placeholder) in [("latest_version", L("Остання версія")),("minimum_version", L("Мінімальна версія")),("download_url", L("Посилання на оновлення"))] {
            alert.addTextField { $0.placeholder = placeholder; $0.text = policy[key] as? String; $0.autocorrectionType = .no; $0.autocapitalizationType = .none }
        }
        alert.addAction(UIAlertAction(title: L("Скасувати"), style: .cancel))
        alert.addAction(UIAlertAction(title: L("Зберегти"), style: .default) { [weak self, weak alert] _ in
            self?.submit(["op":"release_policy","platform":policy["platform"] ?? "ios","latestVersion":alert?.textFields?[0].text ?? "","minimumVersion":alert?.textFields?[1].text ?? "0.0.0","downloadURL":alert?.textFields?[2].text ?? "","promptEnabled":true])
        })
        present(alert, animated: true)
    }
    private func openCatalog() {
        let page = ActionListController(L("Доступність оформлень"))
        page.rows = (state["appearance"] as? [[String: Any]] ?? []).map { item in
            let enabled = item["enabled"] as? Bool ?? true
            return StudioRow(title: [item["platform"] as? String, item["kind"] as? String, item["key"] as? String].compactMap { $0 }.joined(separator: " · "), icon: "paintpalette", switchValue: enabled, onSwitch: { [weak self] value in
                self?.submit(["op":"appearance","platform":item["platform"] ?? "ios","kind":item["kind"] ?? "profile","key":item["key"] ?? "","enabled":value,"startsAt":item["starts_at"] ?? NSNull(),"endsAt":item["ends_at"] ?? NSNull(),"configuration":item["configuration"] ?? [:]])
            }, action: {})
        }
        navigationController?.pushViewController(page, animated: true)
    }
    private func reviewReport(_ item: [String: Any]) {
        let alert = UIAlertController(title: L("Розгляд скарги"), message: item["reason"] as? String, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L("Відхилити скаргу"), style: .default) { [weak self] _ in self?.submit(["op":"resolve_report","id":item["id"] ?? "","status":"dismissed"]) })
        alert.addAction(UIAlertAction(title: L("Вжити заходів"), style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.prompt(L("Причина рішення"), value: item["reason"] as? String ?? "") { [weak self] reason in
                var command: [String: Any] = ["reason":reason]
                if item["target_type"] as? String == "post" { command["op"] = "hide_post"; command["postID"] = item["target_id"] }
                else { command["op"] = "restrict"; command["userID"] = item["target_id"]; command["scope"] = "account"; command["expiresAt"] = ISO8601DateFormatter().string(from: Date().addingTimeInterval(86400)) }
                Task { @MainActor [weak self] in
                    do { _ = try await AppGovernance.shared.command(command); self?.submit(["op":"resolve_report","id":item["id"] ?? "","status":"resolved"]) }
                    catch { self?.showFailure(error) }
                }
            }
        })
        alert.addAction(UIAlertAction(title: L("Скасувати"), style: .cancel)); present(alert, animated: true)
    }
    private func reviewAppeal(_ item: [String: Any]) {
        let alert = UIAlertController(title: L("Оскарження"), message: item["reason"] as? String, preferredStyle: .alert)
        alert.addTextField { $0.placeholder = L("Пояснення рішення") }
        for (status, title) in [("accepted", L("Прийняти оскарження")),("rejected", L("Відхилити оскарження"))] {
            alert.addAction(UIAlertAction(title: title, style: .default) { [weak self, weak alert] _ in self?.submit(["op":"resolve_appeal","id":item["id"] ?? "","status":status,"response":alert?.textFields?.first?.text ?? ""]) })
        }
        alert.addAction(UIAlertAction(title: L("Скасувати"), style: .cancel)); present(alert, animated: true)
    }
}
