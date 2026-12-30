import Foundation
import os
import ServiceManagement
import UserNotifications

private let log = Logger(subsystem: "local.joy.app", category: "system")

/// macOS notifications. They only work from Joy.app, not from `swift run`.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private let center: UNUserNotificationCenter? =
        Bundle.main.bundleIdentifier == nil ? nil : .current()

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

    func warn(free: String) async {
        let content = UNMutableNotificationContent()
        content.title = "Only \(free) free"
        content.body = "Click Joy in the menu bar to see what you can clean."
        content.sound = .default
        do {
            try await center?.add(UNNotificationRequest(identifier: "low-space", content: content, trigger: nil))
            log.notice("Low space warning sent")
        } catch {
            log.error("Low space warning: \(error.localizedDescription, privacy: .public)")
        }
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

#if SHARE
/// Counts one install, the first time Joy opens on a Mac. The website tells people about it.
/// It sends only Joy's and macOS's versions: no name, no ID, nothing about files or limits.
enum InstallCount {
    private static let key = "installCounted"

    static func send() async {
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let system = ProcessInfo.processInfo.operatingSystemVersion
        var request = URLRequest(url: URL(string: "https://joyapp.goatcounter.com/count?p=install&t=Joy%20installed&e=true")!)
        request.setValue("Joy/\(version) (Macintosh; macOS \(system.majorVersion).\(system.minorVersion))", forHTTPHeaderField: "User-Agent")
        // Offline or blocked: try again the next time Joy opens.
        guard let (_, response) = try? await URLSession(configuration: .ephemeral).data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return }
        UserDefaults.standard.set(true, forKey: key)
    }
}
#endif
