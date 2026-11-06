import AppKit
import UserNotifications

/// Native macOS notifications (replaces the bundled Growl binary of the original app).
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onClick: (() -> Void)?

    /// `UNUserNotificationCenter` only works inside an .app bundle; when running the bare
    /// executable (e.g. `swift run`) we fall back to a sound.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    func configure() {
        center?.delegate = self
    }

    func requestAuthorization() {
        center?.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func send(body: String, sound: Bool) {
        if sound { NSSound(named: "Hero")?.play() }
        guard let center else {
            if !sound { NSSound.beep() }
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "MacTimeLog"
        content.body = body
        let request = UNNotificationRequest(identifier: "mactimelog.reminder", content: content, trigger: nil)
        center.add(request)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in self.onClick?() }
        completionHandler()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}
