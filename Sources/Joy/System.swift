import AppKit
import Foundation
import JoyCore
import os
import ServiceManagement
import UserNotifications

private let log = Logger(subsystem: "local.joy.app", category: "system")

/// macOS notifications. They only work from Joy.app, not from `swift run`.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let center: UNUserNotificationCenter? =
        Bundle.main.bundleIdentifier == nil ? nil : .current()

    /// Called when someone clicks a notification. True means it was about a caught tool.
    var onClick: (Bool) -> Void = { _ in }

    override init() {
        super.init()
        center?.delegate = self
    }

    /// Asks once; later calls return the user's earlier answer.
    func isAllowed() async -> Bool {
        guard let center else { return false }
        do {
            let allowed = try await center.requestAuthorization(options: [.alert, .sound])
            log.notice("Notifications allowed: \(allowed)")
            return allowed
        } catch {
            log.error("Notification permission: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func warn(free: String, culprit: String?) async {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Only \(free) free")
        content.body = (culprit.map { $0 + ". " } ?? "") + String(localized: "Click Joy in the menu bar to see what you can clean.")
        content.sound = .default
        do {
            try await center?.add(UNNotificationRequest(identifier: "low-space", content: content, trigger: nil))
            log.notice("Low space warning sent")
        } catch {
            log.error("Low space warning: \(error.localizedDescription, privacy: .public)")
        }
    }

    func tell(_ found: Case) async {
        let content = UNMutableNotificationContent()
        content.title = found.headline
        content.body = found.crime + ". " + String(localized: "Click to see the poster.")
        content.sound = .default
        do {
            try await center?.add(UNNotificationRequest(identifier: "caught", content: content, trigger: nil))
            log.notice("Caught message sent")
        } catch {
            log.error("Caught message: \(error.localizedDescription, privacy: .public)")
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let caught = response.notification.request.identifier == "caught"
        await MainActor.run { onClick(caught) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}

/// Joy follows the Mac's language, or the one chosen in Settings. macOS reads this when Joy opens.
enum Language {
    static let all: [(code: String, name: String)] = [
        ("", String(localized: "Same as this Mac")), ("en", "English"), ("ru", "Русский"), ("uz", "O‘zbekcha"),
    ]

    static var current: String {
        get { UserDefaults.standard.string(forKey: "language") ?? "" }
        set {
            UserDefaults.standard.set(newValue, forKey: "language")
            if newValue.isEmpty { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
            else { UserDefaults.standard.set([newValue], forKey: "AppleLanguages") }
        }
    }
}

/// This copy of Joy.
enum App {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    /// Only the build from the website updates itself and counts. The developer's own build does neither.
    #if SHARE
    static let isShared = true
    #else
    static let isShared = false
    #endif

    static var site: URL {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["JOY_SITE"].flatMap(URL.init(string:)) { return test }
        #endif
        return Updates.site
    }

    /// Opens Joy again after this copy has quit.
    @MainActor static func restart() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", #"while kill -0 "$0" 2>/dev/null; do sleep 0.2; done; open "$1""#,
                             String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        guard (try? process.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}

/// Anonymous counts, which the website tells people about: one when Joy is installed, and one a day while it's used.
/// They contain only Joy's and macOS's versions: no name, no ID, nothing about files or limits.
enum Count {
    static func installOnce() async {
        guard App.isShared, !UserDefaults.standard.bool(forKey: "installCounted") else { return }
        // Offline or blocked: try again the next time Joy opens.
        if await send("install", "Joy installed") { UserDefaults.standard.set(true, forKey: "installCounted") }
    }

    @MainActor private static var triedActiveAt = Date.distantPast

    /// Once each calendar day, also when Joy is restarted. Without internet it tries again an hour later.
    @MainActor static func activeOnceToday() async {
        let last = Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: "activeCountedAt"))
        guard App.isShared, App.site == Updates.site, !Calendar.current.isDateInToday(last),
              abs(triedActiveAt.timeIntervalSinceNow) > 3600 else { return }
        triedActiveAt = .now
        if await send("active", "Joy used today") { UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "activeCountedAt") }
    }

    private static func send(_ name: String, _ title: String) async -> Bool {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        var url = URLComponents(string: "https://joyapp.goatcounter.com/count")!
        url.queryItems = [.init(name: "p", value: name), .init(name: "t", value: title), .init(name: "e", value: "true")]
        var request = URLRequest(url: url.url!)
        request.setValue("Joy/\(App.version) (Macintosh; macOS \(system.majorVersion).\(system.minorVersion))", forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await URLSession(configuration: .ephemeral).data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}
