import Foundation
import Network

@MainActor
final class ConnectionWatcher {
    private let monitor = NWPathMonitor()
    private var connected = false
    private var seen = false
    var onReconnect: (() -> Void)?
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let reconnected = self.seen && !self.connected && available
                self.connected = available; self.seen = true
                if reconnected { self.onReconnect?() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "app.kadr.connectivity"))
    }
    deinit { monitor.cancel() }
}
