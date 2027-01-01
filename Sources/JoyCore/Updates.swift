import CryptoKit
import Foundation

/// Finds and installs new versions from Joy's website. Only updates signed with the developer's secret key are accepted,
/// so someone who gets into the website still can't send people a fake Joy.
public enum Updates {
    /// The other half of the secret key that Tools/sign.swift uses.
    public static let publicKey = "hBI9dxQqAaPsUhVh4ROTlMw+xsTVHAzGW3N8dh3h3Jc="
    public static let site = URL(string: "https://joyap.netlify.app")!

    public struct Release: Codable, Equatable, Sendable {
        public let version: String
        let sha256: String
        let signature: String
    }

    public enum Failure: LocalizedError {
        case download, damaged, place, system(String)
        public var errorDescription: String? {
            switch self {
            case .download: String(localized: "Couldn't download the update. Check your internet and try again.")
            case .damaged: String(localized: "The update didn't pass the safety check, so Joy didn't install it.")
            case .place: String(localized: "Joy can't replace itself here. Move Joy to Applications, open it there and try again.")
            case .system(let version): String(localized: "The new Joy needs macOS \(version) or newer.")
            }
        }
    }

    /// The release on the website, if it's really ours and newer than this one.
    public static func newer(than current: String, site: URL = site, key: String = publicKey) async -> Release? {
        guard let data = try? await get(site.appending(path: "update.json")), let release = verified(data, key: key),
              isNewer(release.version, than: current) else { return nil }
        return release
    }

    static func verified(_ json: Data, key: String) -> Release? {
        guard let release = try? JSONDecoder().decode(Release.self, from: json),
              release.version.range(of: #"^[0-9]+(\.[0-9]+)*$"#, options: .regularExpression) != nil,
              let raw = Data(base64Encoded: key), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              let signature = Data(base64Encoded: release.signature),
              key.isValidSignature(signature, for: Data("Joy update\n\(release.version)\n\(release.sha256)".utf8)) else { return nil }
        return release
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedDescending
    }

    /// Downloads and checks the release, then puts it in place of `app`. The old one stays until the new one is ready.
    public static func install(_ release: Release, over app: URL, site: URL = site) async throws {
        let fm = FileManager.default
        // Opened from the DMG, or from a hidden read-only copy that macOS makes of apps opened in Downloads.
        guard fm.isWritableFile(atPath: app.path), fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else { throw Failure.place }
        guard let dmg = try? await get(site.appending(path: "Joy.dmg")) else { throw Failure.download }
        guard SHA256.hash(data: dmg).map({ String(format: "%02x", $0) }).joined() == release.sha256 else { throw Failure.damaged }

        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? fm.removeItem(at: work) }
        let file = work.appending(path: "Joy.dmg"), disk = work.appending(path: "disk"), new = work.appending(path: "Joy.app")
        try dmg.write(to: file)
        try fm.createDirectory(at: disk, withIntermediateDirectories: true)
        guard run("/usr/bin/hdiutil", "attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", disk.path, file.path) else { throw Failure.damaged }
        let copied = run("/usr/bin/ditto", disk.appending(path: "Joy.app").path, new.path)
        _ = run("/usr/bin/hdiutil", "detach", "-quiet", "-force", disk.path)

        let info = NSDictionary(contentsOf: new.appending(path: "Contents/Info.plist"))
        guard copied, run("/usr/bin/codesign", "--verify", "--strict", new.path),
              info?["CFBundleShortVersionString"] as? String == release.version else { throw Failure.damaged }
        let system = ProcessInfo.processInfo.operatingSystemVersion
        if let needed = info?["LSMinimumSystemVersion"] as? String,
           isNewer(needed, than: "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)") { throw Failure.system(needed) }
        do { _ = try fm.replaceItemAt(app, withItemAt: new) } catch { throw Failure.place }
    }

    private static func run(_ program: String, _ arguments: String...) -> Bool {
        Shell.run(program, arguments, timeout: 60)?.status == 0
    }

    private static func get(_ url: URL) async throws -> Data {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.download }
        return data
    }
}
