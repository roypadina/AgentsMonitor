import AgentsMonitorKit
import ServiceManagement

extension UsageData {
    /// Settings snapshot for the daily usage report: booleans, fixed choices and count ranges only. Never account names or
    /// emails, config folders, ntfy servers or topics, OpenRouter key names, Admin keys, or any amount of usage or spend.
    /// Its keys must equal the relay config (`app-feedback-relay`, slug `agentsmonitor`).
    @MainActor static func usageSettings(_ given: AppStore? = nil) -> [String: String] {
        let store = given ?? AppStore.shared
        let s = store.settings
        let accounts = store.accounts
        let phone = accounts.contains { $0.ntfyEnabled && !($0.ntfyTopicOverride?.isEmpty == false ? $0.ntfyTopicOverride! : s.ntfyDefaultTopic).isEmpty }
        func style(_ c: AlertCase) -> String {  // only the four built-in names ever leave the Mac
            let raw = s.alertStyles[c.rawValue] ?? "default"
            return (["default"] + PopupStyle.allCases.map(\.rawValue)).contains(raw) ? raw : "other"
        }
        return [
            "claudeAccounts": bucket(accounts.filter { $0.provider == .claude }.count),
            "codexAccounts": bucket(accounts.filter { $0.provider == .codex }.count),
            "remoteAccounts": bucket(accounts.filter { $0.kind == .remote }.count),
            "pollSeconds": String(s.pollSeconds),
            "alertsOn": String(s.alertsEnabled),
            "warningAlerts": String(s.warningAlerts),
            "criticalAlerts": String(s.criticalAlerts),
            "extraUsageAlerts": String(s.extraUsageAlerts),
            "defaultThresholds": String(s.thresholds == AlertThresholds()),
            "toast": String(s.toastEnabled),
            "sound": String(s.soundEnabled),
            "macAlerts": String(accounts.contains { $0.desktopAlerts }),
            "phoneAlerts": String(phone),
            "phoneSelfHosted": String(phone && s.ntfyServer != "https://ntfy.sh"),
            "styleWarning": style(.warning),
            "styleCritical": style(.critical),
            "groupAlwaysExpanded": String(s.groupAlwaysExpanded),
            // Never an account name: a chosen account is just "account".
            "numberFollows": [NumberFollow.mostRoom, NumberFollow.worst, NumberFollow.local].contains(s.look.numberFollows)
                ? s.look.numberFollows : "account",
            "numberSource": s.look.numberSource.rawValue,
            "numberVisible": s.look.numberVisible.rawValue,
            "marks": s.look.markScope.rawValue,
            "menuBarSpend": String(s.menuBarShowSpend),
            "defaultLook": String(s.look == Look()),
            "providerBadge": s.providerBadge.rawValue,
            "providerColors": String(s.providerColors),
            "openRouterKeys": bucket(store.openRouterKeys.count),
            "openRouterManagement": String(s.openRouter.managementKeyConfigured),
            "anthropicApi": String(store.anthropicSpend != .off),
            "launchAtLogin": String(SMAppService.mainApp.status == .enabled),
        ]
    }
}
