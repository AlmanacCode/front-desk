// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import UserNotifications

/// The one macOS notification Front Desk posts: an ask the person has left unanswered, only when
/// they turned it on ("Tell me when an agent needs me", off until they do). Ordinary priority, so
/// Focus wins; no sound; one per ask, grouped by agent, and withdrawn the moment the ask ends, so
/// Notification Center never holds a stale request. Its buttons answer the ask like the tile's.
@MainActor
final class AskNotices: NSObject, UNUserNotificationCenterDelegate {
    /// The setting's key; false (or absent) means no notifications.
    static let settingKey = "AskNotifications"
    /// The person answered from a notification: the primary button (or a click on it), or Not now.
    var answer: @MainActor (_ ask: String, _ yes: Bool) -> Void = { _, _ in }
    private var posted: Set<String> = []
    /// Nil outside a real app bundle (tests), where there is no notification center to use.
    private let center: UNUserNotificationCenter?

    private static let primaryAction = "primary"
    private static let notNowAction = "not-now"

    override init() {
        center = Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
        super.init()
        center?.delegate = self
        center?.setNotificationCategories(
            Set(
                ["Sign in", "Show me", "Open app"].map { primary in
                    UNNotificationCategory(
                        identifier: Self.category(primary),
                        actions: [
                            UNNotificationAction(identifier: Self.primaryAction, title: primary),
                            UNNotificationAction(identifier: Self.notNowAction, title: "Not now"),
                        ], intentIdentifiers: [])
                }))
    }

    static var enabled: Bool { UserDefaults.standard.bool(forKey: settingKey) }

    /// The person turned the setting on: macOS asks them once whether Front Desk may notify.
    func requestPermission() {
        center?.requestAuthorization(options: [.alert]) { granted, error in
            if let error { Log.ui.error("Notifications were not allowed: \(error, privacy: .public)") }
            Log.ui.info("Ask notifications allowed: \(granted, privacy: .public)")
        }
    }

    func post(_ ask: Ask) {
        guard Self.enabled, let center, posted.insert(ask.id).inserted else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(ask.nameTag) needs you"
        content.body = "\(ask.headline) \(ask.why)"
        content.threadIdentifier = ask.session.rawValue
        content.categoryIdentifier = Self.category(ask.primary)
        content.interruptionLevel = .active
        center.add(UNNotificationRequest(identifier: ask.id, content: content, trigger: nil)) { error in
            if let error { Log.ui.error("Could not post an ask: \(error, privacy: .public)") }
        }
    }

    func withdraw(_ id: String) {
        guard posted.remove(id) != nil else { return }
        center?.removeDeliveredNotifications(withIdentifiers: [id])
        center?.removePendingNotificationRequests(withIdentifiers: [id])
    }

    private static func category(_ primary: String) -> String { "ask." + primary }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let id = response.notification.request.identifier
        let action = response.actionIdentifier
        guard action != UNNotificationDismissActionIdentifier else { return }
        await MainActor.run { answer(id, action != Self.notNowAction) }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
