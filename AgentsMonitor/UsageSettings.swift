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
        let anthropicKeys = store.anthropicSpend.snapshot?.keys ?? []  // keys in the current snapshot; none without one
        let look = s.look, d = Look()
        let lookChoices: [String: String] = [
            "cardOrder": look.order.rawValue, "barStyle": look.barStyle.rawValue, "barColor": look.barColor.rawValue,
            "resetPlacement": look.resetPlacement.rawValue, "resetFormat": look.resetFormat.rawValue,
            "resetPrefix": look.resetPrefix.rawValue, "captionColor": look.captionColor.rawValue, "chevron": look.chevron.rawValue,
            "markStyle": look.markStyle.rawValue, "markColor": look.markColor.rawValue, "markSource": look.markSource.rawValue,
            "markBlocked": look.markBlocked.rawValue, "markFollowed": look.markFollowed.rawValue,
            "numberGlyph": String(look.numberGlyph), "markProviderGap": String(look.markProviderGap),
            "providerStripe": String(look.providerStripe), "providerLogo": String(look.providerLogo),
            "dimBlocked": String(look.dimBlocked), "barLabels": String(look.barLabels), "popoverGlyph": String(look.popoverGlyph),
            "expandOne": String(look.expandOne), "detailEmail": String(look.detailEmail), "detailLimits": String(look.detailLimits),
            "detailResetDate": String(look.detailResetDate), "detailPace": String(look.detailPace),
            "detailSparklines": String(look.detailSparklines), "detailExtraUsage": String(look.detailExtraUsage),
        ]
        func changed<T: Equatable>(_ a: T, _ b: T) -> String { a == b ? "default" : "custom" }
        let lookSizes: [String: String] = [  // sizes only as default or changed
            "popoverWidth": changed(look.popoverWidth, d.popoverWidth), "cardGap": changed(look.cardGap, d.cardGap),
            "cardPadding": changed(look.cardPadding, d.cardPadding), "cardRadius": changed(look.cardRadius, d.cardRadius),
            "nameWidth": changed(look.nameWidth, d.nameWidth), "barThickness": changed(look.barThickness, d.barThickness),
            "percentSize": changed(look.percentSize, d.percentSize), "captionSize": changed(look.captionSize, d.captionSize),
            "markSize": changed(look.markSize, d.markSize), "markGap": changed(look.markGap, d.markGap),
            "warnFrom": changed(look.warnFrom, d.warnFrom), "blockedAt": changed(look.blockedAt, d.blockedAt),
        ]
        let others: [String: String] = [
            "placeMenuBar": bucket(accounts.filter { $0.placement == .menuBar }.count),
            "placePopover": bucket(accounts.filter { $0.placement == .popover }.count),
            "placeMore": bucket(accounts.filter { $0.placement == .more }.count),
            "placeHidden": bucket(accounts.filter { $0.placement == .hidden }.count),
            "macAlertsOff": bucket(accounts.filter { !$0.desktopAlerts }.count),
            "phoneAlertsOn": bucket(accounts.filter(\.ntfyEnabled).count),
            "orBalance": s.openRouter.balancePlacement.rawValue,
            "orDesktopAlerts": String(s.openRouter.desktopAlerts),
            "orPhoneAlerts": String(s.openRouter.ntfyEnabled),
            "orKeysInMenu": bucket(store.openRouterKeys.filter { $0.placement == .menuBar }.count),
            "orKeysInPopover": bucket(store.openRouterKeys.filter { $0.placement == .popover }.count),
            "spendRules": bucket(store.spendRules.count),
            "spendRulesOn": bucket(store.spendRules.filter(\.enabled).count),
            "anthropicCollapsed": String(UserDefaults.standard.object(forKey: KeySectionKeys.anthropic) as? Bool ?? true),
            "anthropicPins": bucket(store.anthropicKeyPrefs.values.filter { $0.placement.showsInPopover }.count),
            "orKeysHidden": bucket(store.openRouterKeys.filter { $0.placement == .hidden }.count),
            "orKeysUncounted": bucket(store.openRouterKeys.filter { !$0.counted }.count),
            "anthropicKeysHidden": bucket(anthropicKeys.filter { store.anthropicPrefs($0.id).placement == .hidden }.count),
            "anthropicKeysUncounted": bucket(anthropicKeys.filter { !store.anthropicPrefs($0.id).counted }.count),
            "customTotals": bucket(store.spendGroups.count),
            "customTotalsPinned": bucket(store.spendGroups.filter(\.showsWhenCollapsed).count),
            "customTotalsMixed": String(store.spendGroups.contains { Set($0.members.map(\.provider)).count > 1 }),
            "anthropicPeriod": store.anthropicPeriod.rawValue,
            "openRouterCollapsed": String(UserDefaults.standard.object(forKey: KeySectionKeys.openRouter) as? Bool ?? true),
            "totalsCollapsed": String(UserDefaults.standard.object(forKey: KeySectionKeys.totals) as? Bool ?? true),
        ]
        return lookChoices.merging(lookSizes) { a, _ in a }.merging(others) { a, _ in a }.merging([
            "claudeAccounts": bucket(accounts.filter { $0.provider == .claude }.count),
            "codexAccounts": bucket(accounts.filter { $0.provider == .codex }.count),
            "geminiAccounts": bucket(accounts.filter { $0.provider == .gemini }.count),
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
            "newKeyPlacement": s.newKeys.placement.rawValue,
            "newKeysCounted": String(s.newKeys.counted),
            "commandsProtected": String(s.commandsMayChangeProtected),
            "launchAtLogin": String(SMAppService.mainApp.status == .enabled),
        ]) { a, _ in a }
    }
}
