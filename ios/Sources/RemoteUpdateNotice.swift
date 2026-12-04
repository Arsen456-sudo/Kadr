import UIKit

@MainActor final class RemoteUpdateNotice {
    static let shared = RemoteUpdateNotice()
    private weak var alert: UIAlertController?
    func check() {
        guard UIApplication.shared.applicationState == .active, alert == nil,
              let policy = AppGovernance.shared.runtime?.policy,
              let text = policy.download_url, let url = URL(string: text), url.scheme == "https",
              let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return }
        let required = AppGovernance.newer(policy.minimum_version, than: version)
        guard required || (policy.prompt_enabled && AppGovernance.newer(policy.latest_version, than: version) && UserDefaults.standard.string(forKey: "kadr.dismissedRemoteUpdate") != policy.latest_version) else { return }
        guard let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
              var presenter = scene.windows.first(where: \.isKeyWindow)?.rootViewController else { return }
        while let next = presenter.presentedViewController { presenter = next }
        guard !(presenter is UIAlertController), presenter.transitionCoordinator == nil else { return }
        let notice = UIAlertController(title: required ? L("Потрібне оновлення") : L("Доступне оновлення"), message: L("Нова версія Кадру") + " · " + policy.latest_version, preferredStyle: .alert)
        notice.addAction(UIAlertAction(title: L("Оновити"), style: .default) { _ in UIApplication.shared.open(url) })
        if !required { notice.addAction(UIAlertAction(title: L("Пізніше"), style: .cancel) { _ in UserDefaults.standard.set(policy.latest_version, forKey: "kadr.dismissedRemoteUpdate") }) }
        alert = notice; presenter.present(notice, animated: true)
    }
}
