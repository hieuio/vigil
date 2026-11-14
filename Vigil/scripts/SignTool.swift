// Key and signature tool for updates and license tokens.
//
//   swift scripts/SignTool.swift keygen
//       → prints a private key (keep secret, e.g. in your CI / license server)
//         and the public key to paste into UpdateChecker.publicKey or LicenseManager.publicKey.
//   swift scripts/SignTool.swift sign-update <private-key> build/Vigil.zip <version> <build> <url> [notes]
//       → prints latest.json for your update feed.
//   swift scripts/SignTool.swift license-token <private-key> <license-key> <deviceID>
//       → prints a token the license server returns from /activate and /check.
import CryptoKit
import Foundation

let args = CommandLine.arguments
func fail(_ msg: String) -> Never { FileHandle.standardError.write(Data((msg + "\n").utf8)); exit(1) }
func key(_ b64: String) -> Curve25519.Signing.PrivateKey {
    guard let d = Data(base64Encoded: b64), let k = try? Curve25519.Signing.PrivateKey(rawRepresentation: d) else {
        fail("Invalid private key")
    }
    return k
}

switch args.dropFirst().first {
case "keygen":
    let k = Curve25519.Signing.PrivateKey()
    print("private: \(k.rawRepresentation.base64EncodedString())")
    print("public:  \(k.publicKey.rawRepresentation.base64EncodedString())")

case "sign-update":
    guard args.count >= 7 else { fail("usage: sign-update <private-key> <zip> <version> <build> <url> [notes]") }
    let data = (try? Data(contentsOf: URL(fileURLWithPath: args[3]))) ?? fail("Can't read \(args[3])")
    let sig = try! key(args[2]).signature(for: data)
    let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    let feed: [String: Any] = [
        "version": args[4], "build": Int(args[5]) ?? 0, "url": args[6],
        "notes": args.count > 7 ? args[7] : "", "sha256": sha, "signature": sig.base64EncodedString(),
    ]
    let json = try! JSONSerialization.data(withJSONObject: feed, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: json, as: UTF8.self))

case "license-token":
    guard args.count >= 5 else { fail("usage: license-token <private-key> <license-key> <deviceID>") }
    let payload = Data("\(args[3])|\(args[4])|\(Int(Date().timeIntervalSince1970))".utf8)
    let sig = try! key(args[2]).signature(for: payload)
    print(payload.base64EncodedString() + "." + sig.base64EncodedString())

default:
    fail("commands: keygen | sign-update | license-token")
}
