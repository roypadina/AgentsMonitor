import AppKit
import AgentsMonitorKit

// `render live`: real toasts on screen (ToastPanel, the app's code) from a fixed script of made-up alerts, for a
// live look. No status item, no polling, no network, no Keychain; settings are this executable's own defaults
// domain and are never written. Silent. Repeats every 2 minutes until killed.

private func alert(_ title: String, _ body: String, _ level: AlertLevel, key: String = "session", gauge: AlertGauge? = nil) -> AgentsMonitorKit.Alert {
    AgentsMonitorKit.Alert(accountId: UUID(), accountName: "Demo", key: key, title: title, body: body, level: level, gauge: gauge)
}

@MainActor func runLive() -> Never {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let warning = { alert("Claude — Session", "82% used", .warning, gauge: AlertGauge(percent: 82, threshold: 80, resetsAt: Date(timeIntervalSinceNow: 4_350))) }
    let critical = { alert("Claude — Week", "96% used", .critical, key: "weekly_all", gauge: AlertGauge(percent: 96, threshold: 95, resetsAt: Date(timeIntervalSinceNow: 213_000))) }
    let script: [(TimeInterval, String, () -> AgentsMonitorKit.Alert)] = [
        (3, "1 warning Meter", warning),
        (23, "2 critical Meter", critical),
        (43, "3a no numbers, critical → Hairline", { alert("OpenRouter — production cap", "$1,204.10 spent this week · over $1,000.00", .critical, key: "or") }),
        (53, "3b no numbers, warning → Capsule", { alert("Work — extra usage started", "$4.10 just used · $212.40 this month", .warning, key: "spendBurst") }),
        (63, "3c spend Meter (cap)", { alert("Work — extra usage", "$4.10 just used · $12.40 of $50.00 this month", .warning, key: "spendBurst",
                                            gauge: AlertGauge(percent: 24, threshold: nil, resetsAt: nil, value: "$12.40", limit: "$50.00", note: "$4.10 just used")) }),
        (83, "4 two at once", warning), (83.2, "4 two at once", critical),
    ]
    Task { @MainActor in
        let start = Date()
        while true {
            let cycle = Date()
            for (at, label, make) in script {
                let wait = at - Date().timeIntervalSince(cycle)
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                print(String(format: "t+%.0fs %@", Date().timeIntervalSince(start), label)); fflush(stdout)
                ToastPanel.show(make(), sound: false)
            }
            try? await Task.sleep(for: .seconds(120 - Date().timeIntervalSince(cycle)))
        }
    }
    app.run()
    exit(0)
}
