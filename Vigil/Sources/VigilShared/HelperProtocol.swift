import Foundation

/// XPC contract between the app and the root helper. Every method validates its
/// input in the helper; the helper also checks the caller's code signature.
@objc public protocol VigilHelperProtocol {
    /// JSON-encoded `[ProcessRow]` sampled as root (includes other users' processes).
    func sampleProcesses(reply: @escaping (Data?) -> Void)
    func sendSignal(_ signal: Int32, to pid: Int32, reply: @escaping (Int32) -> Void)
    func setPriority(_ nice: Int32, for pid: Int32, reply: @escaping (Int32) -> Void)
    /// `launchctl enable|disable system/<label>` for system launch daemons.
    func setLaunchDaemon(_ label: String, enabled: Bool, reply: @escaping (Int32) -> Void)
    /// Restarts mDNSResponder and flushes the directory services cache.
    func flushDNS(reply: @escaping (Int32) -> Void)
    func version(reply: @escaping (String) -> Void)
}

public enum HelperConstants {
    public static let machService = "com.hieu4km.vigil.helper"
    public static let daemonPlist = "com.hieu4km.vigil.helper.plist"
    public static let version = "1"
    /// Code-signing requirement the helper enforces on incoming connections.
    /// Replace TEAMID with your Developer ID team identifier.
    public static let clientRequirement =
        "identifier \"com.hieu4km.vigil\" and anchor apple generic and certificate leaf[subject.OU] = \"6D7CNSVVNP\""
}
