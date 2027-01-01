import Foundation

/// IntelliJ, PhpStorm, WebStorm, Android Studio… Each version has its own cache folder.
struct JetBrains {
    let name: String
    let folders: [URL]

    /// Only what the app makes or downloads again. Not "LocalHistory", which holds older versions of your code,
    /// and not "caches", because the app throws Local History away when that folder is missing.
    private static let safe = ["index", "vcs-log", "full-line", "jcef_cache", "jcef_cache_temp", "splash"]

    static func products(home: URL) -> [JetBrains] {
        let fm = FileManager.default
        return ["JetBrains", "Google"].flatMap { company -> [JetBrains] in
            let root = home.appending(path: "Library/Caches/" + company)
            return ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted().compactMap { folder in
                // "PhpStorm2026.2" or "AndroidStudio2025.3.2"
                guard let match = folder.wholeMatch(of: #/([A-Za-z]+)(\d{4}\.\d[\d.]*)/#), company != "Google" || match.1 == "AndroidStudio" else { return nil }
                let found = safe.map { root.appending(path: folder).appending(path: $0) }.filter {
                    (try? fm.attributesOfItem(atPath: $0.path)[.type]) as? FileAttributeType == .typeDirectory
                }
                let name = match.1 == "AndroidStudio" ? "Android Studio" : String(match.1)
                return found.isEmpty ? nil : JetBrains(name: "\(name) \(match.2)", folders: found)
            }
        }
    }
}
