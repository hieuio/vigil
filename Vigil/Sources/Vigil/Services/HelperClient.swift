import Foundation
import ServiceManagement
import VigilShared

/// Installs and talks to the optional root helper. Every call falls back to
/// "not available" so the app keeps working without it.
final class HelperClient: ObservableObject {
    static let shared = HelperClient()

    enum Status: Equatable { case notInstalled, needsApproval, enabled, unavailable(String) }

    @Published private(set) var status: Status = .notInstalled
    private var connection: NSXPCConnection?
    private let service = SMAppService.daemon(plistName: HelperConstants.daemonPlist)

    init() { refreshStatus() }

    var isEnabled: Bool { status == .enabled }

    func refreshStatus() {
        switch service.status {
        case .enabled: status = .enabled
        case .requiresApproval: status = .needsApproval
        case .notFound: status = .unavailable("Run the app from the bundle built by scripts/bundle.sh.")
        default: status = .notInstalled
        }
    }

    func install() {
        do {
            try service.register()
        } catch {
            status = .unavailable(error.localizedDescription)
            return
        }
        refreshStatus()
        if status == .needsApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    func uninstall() {
        connection?.invalidate()
        connection = nil
        try? service.unregister()
        refreshStatus()
    }

    private func proxy(_ onError: @escaping () -> Void) -> VigilHelperProtocol? {
        guard isEnabled else { onError(); return nil }
        if connection == nil {
            let c = NSXPCConnection(machServiceName: HelperConstants.machService, options: .privileged)
            c.remoteObjectInterface = NSXPCInterface(with: VigilHelperProtocol.self)
            c.invalidationHandler = { [weak self] in DispatchQueue.main.async { self?.connection = nil } }
            c.resume()
            connection = c
        }
        return connection?.remoteObjectProxyWithErrorHandler { _ in onError() } as? VigilHelperProtocol
    }

    /// Blocking; call from the sampler queue only.
    func sampleProcesses(timeout: TimeInterval = 2) -> [ProcessRow]? {
        let sem = DispatchSemaphore(value: 0)
        var result: [ProcessRow]?
        guard let p = proxy({ sem.signal() }) else { return nil }
        p.sampleProcesses { data in
            result = data.flatMap { try? JSONDecoder().decode([ProcessRow].self, from: $0) }
            sem.signal()
        }
        return sem.wait(timeout: .now() + timeout) == .success ? result : nil
    }

    func sendSignal(_ signal: Int32, to pid: pid_t, completion: ((Bool) -> Void)? = nil) {
        proxy({ completion?(false) })?.sendSignal(signal, to: pid) { completion?($0 == 0) }
    }

    func setPriority(_ nice: Int32, for pid: pid_t, completion: ((Bool) -> Void)? = nil) {
        proxy({ completion?(false) })?.setPriority(nice, for: pid) { completion?($0 == 0) }
    }

    func setLaunchDaemon(_ label: String, enabled: Bool, completion: @escaping (Bool) -> Void) {
        proxy({ completion(false) })?.setLaunchDaemon(label, enabled: enabled) { completion($0 == 0) }
    }

    func flushDNS(completion: @escaping (Bool) -> Void) {
        proxy({ completion(false) })?.flushDNS { completion($0 == 0) }
    }
}
