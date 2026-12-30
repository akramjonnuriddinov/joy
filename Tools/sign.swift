// Signs a release, so Joy can check that an update really comes from you.
//   swift Tools/sign.swift --new-key                    once: makes the secret key and prints the public one
//   swift Tools/sign.swift docs/Joy.dmg 0.3             prints docs/update.json (build.sh does this)
// The secret key stays outside the project. Keep a backup: without it, installed copies of Joy can't be updated.
import CryptoKit
import Foundation

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}

let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/joy/update-key")
let arguments = CommandLine.arguments.dropFirst()

if arguments.first == "--new-key" {
    if FileManager.default.fileExists(atPath: file.path) { fail("You already have a key: \(file.path)") }
    let key = Curve25519.Signing.PrivateKey()
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard FileManager.default.createFile(atPath: file.path, contents: Data(key.rawRepresentation.base64EncodedString().utf8),
                                         attributes: [.posixPermissions: 0o600]) else { fail("Couldn't save the key") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
    exit(0)
}

guard arguments.count == 2, let path = arguments.first, let version = arguments.last else { fail("Usage: sign.swift <dmg> <version>") }
guard let text = try? String(contentsOf: file, encoding: .utf8),
      let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { fail("The update key is missing: \(file.path). Restore it from your backup.") }
guard try String(contentsOfFile: "Sources/JoyCore/Updates.swift", encoding: .utf8).contains(key.publicKey.rawRepresentation.base64EncodedString())
else { fail("This key doesn't belong to the public key in Updates.swift") }

let hash = SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: path))).map { String(format: "%02x", $0) }.joined()
let signature = try key.signature(for: Data("Joy update\n\(version)\n\(hash)".utf8)).base64EncodedString()
print("{\"version\": \"\(version)\", \"sha256\": \"\(hash)\", \"signature\": \"\(signature)\"}")
