import Foundation
import os
import UserNotifications
import AgentsMonitorKit

/// Fan-out for a batch of alerts belonging to one account: desktop notification, ntfy push,
/// in-app toast — each gated by the account/settings toggle that owns it. `@MainActor` because
/// it reads `AppStore.shared.settings` (a MainActor-isolated property); this is invoked from
/// `AppStore.onAlerts`, which fires from inside `AppStore.refresh()` — already on MainActor.
@MainActor
enum Notifier {
    typealias Result = @Sendable (Bool) -> Void

    struct Channels {
        let banner: (Alert, Result?) -> Void
        let phone: (Alert, String, String, Result?) -> Void
        let toast: (Alert, AlertNotice?) -> Void
    }

    private static let live = Channels(banner: postDesktopNotification, phone: postNtfy,
                                       toast: { ToastPanel.show($0, notice: $1) })

    /// Returns how many alerts went out on at least one channel.
    @discardableResult
    static func deliver(_ alerts: [Alert], account: Account, counted: Bool = true,
                        channels: Channels? = nil, notices: MonitorNotices? = nil) -> Int {
        guard !alerts.isEmpty else { return 0 }
        let store = AppStore.shared, settings = store.settings
        let channels = channels ?? live
        var sent = 0

        for alert in alerts {
            // "Mac alerts" for an account = desktop notification + toast; off silences both.
            let toast = account.desktopAlerts && settings.toastEnabled
            let topic = account.ntfyEnabled ? (account.ntfyTopicOverride.flatMap { $0.isEmpty ? nil : $0 } ?? settings.ntfyDefaultTopic) : ""
            let out = account.desktopAlerts || !topic.isEmpty
            let notice = counted && out ? (notices ?? .shared).alert(alert, id: UUID(), toast: toast, store: store) : nil
            if account.desktopAlerts {
                channels.banner(alert, result(for: notice) { $0.banner(accepted: $1) })
            }
            if !topic.isEmpty {
                channels.phone(alert, settings.ntfyServer, topic, result(for: notice) { $0.phone(sent: $1) })
                if counted { UsageData.count("phoneAlerts") }
            }
            if toast {
                channels.toast(alert, notice)
            }
            if counted, account.desktopAlerts { UsageData.count("macAlerts") }
            if out { sent += 1 }
        }
        return sent
    }

    private static func result(for notice: AlertNotice?, _ apply: @escaping @MainActor @Sendable (AlertNotice, Bool) -> Void) -> Result? {
        guard let notice else { return nil }
        return { succeeded in Task { @MainActor in apply(notice, succeeded) } }
    }

    private static func postDesktopNotification(_ alert: Alert, result: Result?) {
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { NSLog("AgentsMonitor: notification post error: \(error)") }
            result?(error == nil)
        }
    }

    /// No account/settings state needed beyond the passed-in values — detached from MainActor
    /// so the network round-trip doesn't hold up the main actor's queue.
    nonisolated private static let ntfyLog = Logger(subsystem: "com.roy.agentsmonitor", category: "notify")

    nonisolated private static func postNtfy(_ alert: Alert, server: String, topic: String, result: Result?) {
        guard let serverURL = URL(string: server) else { result?(false); return }
        let flow = Ntfy.flow(forAlertKey: alert.key)
        let event = Ntfy.eventId()
        let payload: [String: Any] = [
            "title": alert.title,
            "message": Ntfy.body(alert.body, flow: flow, event: event),
            "priority": alert.level == .critical ? 4 : 3,
            "tags": Ntfy.tags([alert.level == .critical ? "rotating_light" : "warning"]),
        ]

        Task {
            // Keychain reads block: off the main actor (this Task inherits none).
            let token = Ntfy.secret(.token)
            let fallback = Ntfy.secret(.fallbackURL).flatMap(Ntfy.splitTopicURL)
            let sent = await phoneSucceeded(primary: {
                await send(payload, to: serverURL, topic: topic, token: token, server: serverURL, event: event)
            }, fallback: fallback.map { fallback in
                { await send(payload, to: fallback.server, topic: fallback.topic, token: token, server: serverURL, event: event) }
            })
            result?(sent)
        }
    }

    nonisolated static func phoneSucceeded(primary: () async -> Int?, fallback: (() async -> Int?)?) async -> Bool {
        var status = await primary()
        if let fallback, Ntfy.shouldFallback(status: status, hasFallback: true) { status = await fallback() }
        return status.map { (200..<300).contains($0) } ?? false
    }

    /// One POST; logs one line (never the token). Returns the HTTP status, nil on transport error.
    nonisolated private static func send(_ payload: [String: Any], to url: URL, topic: String,
                                         token: String?, server: URL, event: String) async -> Int? {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let auth = Ntfy.authorization(token: token, target: url, server: server) {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        request.timeoutInterval = 10
        var body = payload
        body["topic"] = topic
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        // A public ntfy.sh topic name is a secret: keep it out of the log.
        let shownTopic = url.host == "ntfy.sh" ? "(hidden)" : topic
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            let id = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["id"] as? String ?? "-"
            ntfyLog.info("ntfy event=\(event, privacy: .public) topic=\(shownTopic, privacy: .public) http=\(status, privacy: .public) id=\(id, privacy: .public)")
            return status
        } catch {
            ntfyLog.error("ntfy event=\(event, privacy: .public) topic=\(shownTopic, privacy: .public) http=error id=- \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}
