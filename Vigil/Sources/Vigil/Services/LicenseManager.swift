import CryptoKit
import Foundation
import IOKit
import Security

/// Per-Mac seat licensing against your own license server (commercial builds only).
///
/// Open-source builds leave `seatLicensingEnabled` false: every page is unlocked and
/// activate/check/deactivate do not call the network. Compile with `-DVIGIL_COMMERCIAL`
/// to enable seat licensing.
///
/// Server contract (JSON over HTTPS), all POST to `LicenseManager.serverURL`:
///   /activate   {key, deviceID, deviceName} → {ok, seatsUsed, seatsTotal, token, error?}
///   /check      {key, deviceID}             → {ok, token, error?}
///   /deactivate {key, deviceID}             → {ok}
/// `token` is an Ed25519-signed `key|deviceID|issuedAtUnix`, verified with
/// `publicKey`, so a stale check can't be forged by editing local files.
/// Re-activating the same deviceID must not consume another seat (server side).
final class LicenseManager: ObservableObject {
    static let shared = LicenseManager()

    #if VIGIL_COMMERCIAL
    static let seatLicensingEnabled = true
    #else
    static let seatLicensingEnabled = false
    #endif

    static let serverURL = URL(string: "https://license.example.com/v1")!
    /// Base64 Ed25519 public key that signs tokens. Replace with yours.
    static let publicKey = "REPLACE_WITH_BASE64_ED25519_PUBLIC_KEY"
    static let gracePeriod: TimeInterval = 30 * 86_400
    static let trialLength: TimeInterval = 14 * 86_400

    enum State: Equatable {
        case trial(daysLeft: Int)
        case licensed(key: String, lastCheck: Date)
        case offlineGrace(daysLeft: Int)
        case expired
    }

    @Published private(set) var state: State = .expired
    @Published private(set) var lastError: String?
    @Published private(set) var busy = false

    private let keychainService = "com.hieu4km.vigil.license"
    private let defaults = UserDefaults.standard

    init() {
        if !Self.seatLicensingEnabled {
            state = .licensed(key: "OPEN_SOURCE", lastCheck: Date())
            return
        }
        if defaults.object(forKey: "firstLaunch") == nil { defaults.set(Date(), forKey: "firstLaunch") }
        recompute()
    }

    var isUnlocked: Bool {
        if !Self.seatLicensingEnabled { return true }
        switch state { case .expired: return false; default: return true }
    }

    // MARK: Actions

    func activate(key: String) {
        guard Self.seatLicensingEnabled else { return }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        post("activate", ["key": trimmed, "deviceID": Self.deviceID, "deviceName": Host.current().localizedName ?? "Mac"]) { result in
            switch result {
            case .success(let json) where json["ok"] as? Bool == true:
                self.store(key: trimmed, token: json["token"] as? String)
            case .success(let json):
                self.lastError = json["error"] as? String ?? "Activation failed. Every seat may be in use."
            case .failure(let e):
                self.lastError = e.localizedDescription
            }
            self.recompute()
        }
    }

    /// Called at launch and then daily. Failure just keeps the grace clock running.
    func check() {
        guard Self.seatLicensingEnabled else { return }
        guard let key = readKeychain("key") else { return recompute() }
        post("check", ["key": key, "deviceID": Self.deviceID]) { result in
            if case .success(let json) = result, json["ok"] as? Bool == true {
                self.store(key: key, token: json["token"] as? String)
            } else if case .success(let json) = result, json["ok"] as? Bool == false {
                // Server says the seat is gone (deactivated elsewhere or refunded).
                self.clear()
            }
            self.recompute()
        }
    }

    /// Frees this Mac's seat immediately.
    func deactivate() {
        guard Self.seatLicensingEnabled else { return }
        guard let key = readKeychain("key") else { return }
        post("deactivate", ["key": key, "deviceID": Self.deviceID]) { _ in
            self.clear()
            self.recompute()
        }
    }

    // MARK: State

    private func recompute() {
        if !Self.seatLicensingEnabled {
            state = .licensed(key: "OPEN_SOURCE", lastCheck: Date())
            return
        }
        if let key = readKeychain("key"), let token = readKeychain("token"), let issued = verify(token: token, key: key) {
            let age = Date().timeIntervalSince(issued)
            if age < 86_400 * 2 { state = .licensed(key: key, lastCheck: issued) }
            else if age < Self.gracePeriod { state = .offlineGrace(daysLeft: Int((Self.gracePeriod - age) / 86_400)) }
            else { state = .expired }
            return
        }
        let first = defaults.object(forKey: "firstLaunch") as? Date ?? Date()
        let left = Self.trialLength - Date().timeIntervalSince(first)
        state = left > 0 ? .trial(daysLeft: Int(ceil(left / 86_400))) : .expired
    }

    /// Returns the issue date if the token is a valid signature over key|deviceID|time.
    private func verify(token: String, key: String) -> Date? {
        let parts = token.split(separator: ".")
        guard parts.count == 2,
              let payload = Data(base64Encoded: String(parts[0])),
              let sig = Data(base64Encoded: String(parts[1])),
              let pkData = Data(base64Encoded: Self.publicKey),
              let pk = try? Curve25519.Signing.PublicKey(rawRepresentation: pkData),
              pk.isValidSignature(sig, for: payload) else { return nil }
        let fields = String(decoding: payload, as: UTF8.self).split(separator: "|")
        guard fields.count == 3, fields[0] == key, fields[1] == Self.deviceID,
              let t = TimeInterval(fields[2]) else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    private func store(key: String, token: String?) {
        writeKeychain("key", key)
        if let token { writeKeychain("token", token) }
        lastError = nil
    }

    private func clear() {
        deleteKeychain("key")
        deleteKeychain("token")
    }

    // MARK: Network

    private func post(_ path: String, _ body: [String: String], completion: @escaping (Result<[String: Any], Error>) -> Void) {
        var req = URLRequest(url: Self.serverURL.appendingPathComponent(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = 15
        busy = true
        URLSession.shared.dataTask(with: req) { data, _, error in
            DispatchQueue.main.async {
                self.busy = false
                if let error { return completion(.failure(error)) }
                let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                completion(.success(json))
            }
        }.resume()
    }

    // MARK: Device identity

    /// Hardware UUID, hashed so the server never sees the raw value.
    static let deviceID: String = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        let uuid = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String ?? UUID().uuidString
        return SHA256.hash(data: Data(("vigil:" + uuid).utf8)).map { String(format: "%02x", $0) }.joined()
    }()

    // MARK: Keychain

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
         kSecAttrAccount as String: account]
    }

    private func writeKeychain(_ account: String, _ value: String) {
        deleteKeychain(account)
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }

    private func readKeychain(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func deleteKeychain(_ account: String) { SecItemDelete(query(account) as CFDictionary) }
}
