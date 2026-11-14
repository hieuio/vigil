import AppKit
import CryptoKit
import Foundation
import Security

/// Checks a signed JSON feed at most once a day and installs an update only
/// after the user agrees and the download's Ed25519 signature verifies.
///
/// Feed format (`feedURL`):
///   {"version": "1.2.0", "build": 12, "notes": "…", "url": "https://…/Vigil-1.2.0.zip",
///    "sha256": "<hex>", "signature": "<base64 Ed25519 over the zip bytes>"}
/// The installer also checks the new app's code signature matches ours
/// (same Team ID) before swapping it in.
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    static let feedURL = URL(string: "https://updates.example.com/vigil/latest.json")!
    /// Base64 Ed25519 public key for update archives. Replace with yours.
    static let publicKey = "REPLACE_WITH_BASE64_ED25519_UPDATE_KEY"

    struct Release: Decodable, Equatable {
        let version: String
        let build: Int
        let notes: String
        let url: URL
        let sha256: String
        let signature: String
    }

    enum Status: Equatable {
        case idle, checking, upToDate, available(Release), downloading, readyToRelaunch, failed(String)
    }

    @Published private(set) var status: Status = .idle
    @Published var automaticChecks = UserDefaults.standard.object(forKey: "autoUpdateCheck") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automaticChecks, forKey: "autoUpdateCheck") }
    }

    private var lastCheck: Date? {
        get { UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "lastUpdateCheck") }
    }

    private var currentBuild: Int {
        Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0
    }

    /// Called at launch and hourly; does nothing unless 24 h have passed.
    func checkIfDue() {
        guard automaticChecks else { return }
        if let last = lastCheck, Date().timeIntervalSince(last) < 86_400 { return }
        check()
    }

    func check() {
        status = .checking
        lastCheck = Date()
        URLSession.shared.dataTask(with: Self.feedURL) { data, _, error in
            DispatchQueue.main.async {
                guard let data, error == nil, let release = try? JSONDecoder().decode(Release.self, from: data) else {
                    self.status = .failed(error?.localizedDescription ?? "Couldn't read the update feed.")
                    return
                }
                self.status = release.build > self.currentBuild ? .available(release) : .upToDate
            }
        }.resume()
    }

    /// Only call after the user clicks Install.
    func install(_ release: Release) {
        status = .downloading
        URLSession.shared.downloadTask(with: release.url) { file, _, error in
            func fail(_ msg: String) { DispatchQueue.main.async { self.status = .failed(msg) } }
            guard let file, error == nil, let data = try? Data(contentsOf: file) else {
                return fail(error?.localizedDescription ?? "Download failed.")
            }
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard digest == release.sha256.lowercased() else { return fail("Checksum mismatch. Update not installed.") }
            guard let pkData = Data(base64Encoded: Self.publicKey),
                  let pk = try? Curve25519.Signing.PublicKey(rawRepresentation: pkData),
                  let sig = Data(base64Encoded: release.signature),
                  pk.isValidSignature(sig, for: data) else {
                return fail("Signature check failed. Update not installed.")
            }
            do {
                try self.replaceApp(withZip: file)
                DispatchQueue.main.async { self.status = .readyToRelaunch }
            } catch {
                fail(error.localizedDescription)
            }
        }.resume()
    }

    func relaunch() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"\(path)\""]
        try? p.run()
        NSApp.terminate(nil)
    }

    private func replaceApp(withZip zip: URL) throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("vigil-update-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        guard StartupItemsScanner.runStatus("/usr/bin/ditto", ["-x", "-k", zip.path, staging.path]) == 0,
              let newApp = try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "app" }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // The new bundle must be validly signed by the same team as the running app.
        guard StartupItemsScanner.runStatus("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path]) == 0,
              teamID(of: newApp) == teamID(of: Bundle.main.bundleURL), teamID(of: newApp) != nil else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "The update isn't signed by the same developer."])
        }
        let current = Bundle.main.bundleURL
        _ = try fm.replaceItemAt(current, withItemAt: newApp)
    }

    private func teamID(of app: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }
}
