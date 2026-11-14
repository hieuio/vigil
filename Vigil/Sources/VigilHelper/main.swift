import Foundation
import VigilShared

/// Root daemon registered by the app with SMAppService.daemon.
final class Helper: NSObject, VigilHelperProtocol, NSXPCListenerDelegate {
    private let sampler = ProcessSampler()
    private let queue = DispatchQueue(label: "vigil.helper")

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // Only the signed Vigil app may talk to us (macOS 13+).
        connection.setCodeSigningRequirement(HelperConstants.clientRequirement)
        connection.exportedInterface = NSXPCInterface(with: VigilHelperProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func sampleProcesses(reply: @escaping (Data?) -> Void) {
        queue.async { reply(try? JSONEncoder().encode(self.sampler.sample())) }
    }

    func sendSignal(_ signal: Int32, to pid: Int32, reply: @escaping (Int32) -> Void) {
        // Never signal launchd or the kernel, and only allow ordinary signals.
        let allowed: Set<Int32> = [SIGHUP, SIGINT, SIGTERM, SIGKILL, SIGSTOP, SIGCONT, SIGUSR1, SIGUSR2]
        guard pid > 1, allowed.contains(signal) else { return reply(EPERM) }
        reply(kill(pid, signal) == 0 ? 0 : errno)
    }

    func setPriority(_ nice: Int32, for pid: Int32, reply: @escaping (Int32) -> Void) {
        guard pid > 1, (-20...20).contains(nice) else { return reply(EINVAL) }
        reply(setpriority(PRIO_PROCESS, id_t(pid), nice) == 0 ? 0 : errno)
    }

    func setLaunchDaemon(_ label: String, enabled: Bool, reply: @escaping (Int32) -> Void) {
        // Labels are reverse-DNS; refuse anything else and never touch Apple's own.
        let valid = label.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil
        guard valid, !label.hasPrefix("com.apple.") else { return reply(EINVAL) }
        reply(run("/bin/launchctl", [enabled ? "enable" : "disable", "system/\(label)"]))
    }

    func flushDNS(reply: @escaping (Int32) -> Void) {
        _ = run("/usr/bin/dscacheutil", ["-flushcache"])
        reply(run("/usr/bin/killall", ["-HUP", "mDNSResponder"]))
    }

    func version(reply: @escaping (String) -> Void) { reply(HelperConstants.version) }

    private func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        do { try p.run(); p.waitUntilExit(); return p.terminationStatus } catch { return -1 }
    }
}

let helper = Helper()
let listener = NSXPCListener(machServiceName: HelperConstants.machService)
listener.delegate = helper
listener.resume()
RunLoop.main.run()
