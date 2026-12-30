import Foundation

enum CommandSettings {
    /// Protected: what makes the app quieter, and what makes it send or install.
    enum Protection: String {
        case no, yes, off, on

        func protects(_ old: CommandValue, _ new: CommandValue) -> Bool {
            guard old != new else { return false }
            switch self {
            case .no: return false
            case .yes: return true
            case .off: return new == .bool(false)
            case .on: return new == .bool(true)
            }
        }
    }

    enum Allowed {
        case toggle, range(ClosedRange<Int>), choices([CommandValue]), text(String), account, secret(String)

        var json: CommandValue {
            switch self {
            case .toggle: return .array([.bool(true), .bool(false)])
            case .range(let range): return .object(["min": .int(range.lowerBound), "max": .int(range.upperBound)])
            case .choices(let choices): return .array(choices)
            case .text(let help), .secret(let help): return .string(help)
            case .account: return .string("room, worst, local or an account")
            }
        }

        var type: String {
            switch self {
            case .toggle: return "switch"
            case .range: return "number"
            case .choices(let values): return values.first?.int == nil ? "choice" : "number"
            case .text: return "text"
            case .account: return "choice"
            case .secret: return "secret"
            }
        }
    }

    struct Entry {
        let key: String
        let allowed: Allowed
        let help: String
        let protection: Protection
        let covers: Set<String>
        let defaultValue: CommandValue
        var switchKey: CommandAppSwitch?
        var read: ((Settings) -> CommandValue)?
        var write: ((inout Settings, CommandValue) -> Void)?

        func value(_ state: CommandState) -> CommandValue? {
            state.settings[key] ?? (switchKey == nil ? defaultValue : nil)
        }

        func parse(_ text: String, state: CommandState) throws -> CommandValue {
            let raw = CommandValue.parse(text)
            let answer: CommandValue?
            switch allowed {
            case .toggle:
                answer = raw.bool.map(CommandValue.bool) ?? raw.string.flatMap(commandSwitch).map(CommandValue.bool)
            case .range(let range):
                answer = raw.int.flatMap { range.contains($0) ? .int($0) : nil }
            case .choices(let choices):
                answer = choices.first { choice in
                    if let word = raw.string, let option = choice.string {
                        return AccountFile.asciiFold(word) == AccountFile.asciiFold(option)
                    }
                    return choice == raw
                }
            case .text:
                answer = raw.string.flatMap { serverOrigin($0) == $0 ? .string($0) : nil }
            case .account:
                if let word = raw.string {
                    let folded = AccountFile.asciiFold(word)
                    answer = ["room", "worst", "local"].contains(folded) ? .string(folded)
                        : .string(try CommandEngine.accountIndex(word, in: state).id.uuidString)
                } else { answer = nil }
            case .secret(let place):
                throw CommandFailure.invalid("Change \(key) in \(place).")
            }
            guard let answer else { throw CommandFailure.invalid("Invalid value for \(key). Allowed: \(allowed.json.text).") }
            return answer
        }
    }

    private static let defaults = Settings()
    static let entries: [Entry] = [
        app(.openAtLogin, "Start Agents Monitor at sign-in."),
        app(.updateChecks, "Check for updates.", .off, defaultOn: true),
        app(.updateInstall, "Install updates automatically.", .on),
        app(.usageData, "Share anonymous usage data.", .on, defaultOn: true),
        portable("app.pollSeconds", "pollSeconds", .choices([30, 60, 180, 300, 600].map(CommandValue.int)), "Seconds between usage checks."),
        portable("app.providerBadge", "providerBadge", choices(ProviderBadgeStyle.self), "How provider badges appear."),
        portable("app.providerColors", "providerColors", .toggle, "Use provider colors."),
        portable("alerts.enabled", "alertsEnabled", .toggle, "Enable alerts.", .yes),
        portable("alerts.warning", "warningAlerts", .toggle, "Enable warning alerts.", .yes),
        portable("alerts.critical", "criticalAlerts", .toggle, "Enable critical alerts.", .yes),
        portable("alerts.extraUsage", "extraUsageAlerts", .toggle, "Alert when paid extra usage starts moving.", .yes),
        portable("alerts.popups", "toastEnabled", .toggle, "Show pop-up alerts.", .off),
        portable("alerts.sound", "soundEnabled", .toggle, "Play alert sounds.", .off),
        portable("alerts.warningPercent", "thresholds.warning", .range(1...99), "Usage percentage for warnings.", .yes),
        portable("alerts.criticalPercent", "thresholds.critical", .range(1...100), "Usage percentage for critical alerts.", .yes),
        portable("alerts.warningStyle", "alertStyles.warning", styles, "Warning pop-up style.", fallback: .string("meter")),
        portable("alerts.criticalStyle", "alertStyles.critical", styles, "Critical pop-up style.", fallback: .string("meter")),
        portable("alerts.groupOpen", "groupAlwaysExpanded", .toggle, "Automatically expand grouped alerts."),
        Entry(key: "alerts.ntfyServer", allowed: .text("An HTTP or HTTPS origin."), help: "Server used for ntfy alerts.",
              protection: .yes, covers: ["Settings.ntfyServer"], defaultValue: .string(defaults.ntfyServer),
              read: { serverOrigin($0.ntfyServer).map(CommandValue.string) ?? .null },
              write: { if let value = $1.string { $0.ntfyServer = value } }),
        secret("alerts.ntfyTopic", "Settings › Alerts › ntfy", covers: ["Settings.ntfyDefaultTopic"],
               read: { .secret(CommandState.isSet($0.ntfyDefaultTopic)) }),
        secret("alerts.ntfyToken", "Settings › Alerts › ntfy"),
        secret("alerts.ntfyFallback", "Settings › Alerts › ntfy"),
        Entry(key: "keys.balanceShowIn", allowed: .choices(Placement.allCases.map { .string($0.commandName) }),
              help: "Where to show the OpenRouter balance.", protection: .no,
              covers: ["OpenRouterSettings.balancePlacement"], defaultValue: .string(defaults.openRouter.balancePlacement.commandName),
              read: { .string($0.openRouter.balancePlacement.commandName) },
              write: { if let value = $1.string.flatMap(Placement.init(commandName:)) { $0.openRouter.balancePlacement = value } }),
        Entry(key: "keys.newShowIn", allowed: .choices(Placement.allCases.map { .string($0.commandName) }),
              help: "Where a key that appears later shows.", protection: .no,
              covers: ["Settings.newKeys"], defaultValue: .string(defaults.newKeys.placement.commandName),
              read: { .string($0.newKeys.placement.commandName) },
              write: { if let value = $1.string.flatMap(Placement.init(commandName:)) { $0.newKeys.placement = value } }),
        portable("keys.newCounted", "newKeys.counted", .toggle, "Count a key that appears later in the Total."),
        switchEntry("keys.desktopAlerts", \.openRouter.desktopAlerts, "OpenRouterSettings.desktopAlerts", "Send desktop spend alerts.", .off),
        switchEntry("keys.ntfyAlerts", \.openRouter.ntfyEnabled, "OpenRouterSettings.ntfyEnabled", "Send ntfy spend alerts.", .yes),
        secret("keys.ntfyTopic", "Settings › OpenRouter › Delivery", covers: ["OpenRouterSettings.ntfyTopicOverride"],
               read: { .secret(CommandState.isSet($0.openRouter.ntfyTopicOverride)) }),
        Entry(key: "keys.anthropicPeriod", allowed: choices(AnthropicPeriod.self), help: "Spend period for Anthropic API keys.",
              protection: .no, covers: [], defaultValue: .string(AnthropicPeriod.last30Days.rawValue)),
        secret("keys.openRouterConnected", "Settings › OpenRouter", covers: ["OpenRouterSettings.managementKeyConfigured"]),
        secret("keys.anthropicConnected", "Settings › API Keys › Anthropic"),
        portable("look.showExtraUsage", "menuBarShowSpend", .toggle, "Show extra usage spent on the icon."),
        switchEntry("commands.allowProtected", \.commandsMayChangeProtected, "Settings.commandsMayChangeProtected",
                    "Allow commands to change protected settings.", .yes, readOnly: true)
    ] + lookEntries

    private static let styles = Allowed.choices(AlertCase.portableStyleNames.sorted().map(CommandValue.string))

    private static let lookEntries: [Entry] = AccountFileSetting.fields.filter { $0.group == "look" }.map { field in
        let allowed: Allowed
        switch field.name {
        case "popoverWidth": allowed = .range(420...560)
        case "cardGap": allowed = .range(0...14)
        case "cardPadding": allowed = .range(2...14)
        case "cardRadius": allowed = .range(0...16)
        case "nameWidth": allowed = .range(70...150)
        case "barThickness": allowed = .range(2...10)
        case "percentSize": allowed = .range(10...15)
        case "captionSize": allowed = .range(9...12)
        case "warnFrom": allowed = .range(50...95)
        case "blockedAt": allowed = .range(90...100)
        case "markSize": allowed = .range(5...14)
        case "markGap": allowed = .range(1...8)
        case "order": allowed = choices(CardOrder.self)
        case "barStyle": allowed = choices(BarStyle.self)
        case "barColor": allowed = choices(BarColor.self)
        case "resetPlacement": allowed = choices(ResetPlacement.self)
        case "resetFormat": allowed = choices(ResetFormat.self)
        case "resetPrefix": allowed = choices(ResetPrefix.self)
        case "captionColor": allowed = choices(CaptionColor.self)
        case "chevron": allowed = choices(ChevronMode.self)
        case "markScope": allowed = choices(MarkScope.self)
        case "markStyle": allowed = choices(MarkStyle.self)
        case "markColor": allowed = choices(MarkColor.self)
        case "markSource", "numberSource": allowed = choices(LimitSource.self)
        case "markBlocked": allowed = choices(BlockedMark.self)
        case "markFollowed": allowed = choices(FollowedMark.self)
        case "numberFollows": allowed = .account
        case "numberVisible": allowed = choices(NumberVisible.self)
        default:
            precondition(field.kind == .boolean, "Add the CLI choices for \(field.key)")
            allowed = .toggle
        }
        let label = field.name.replacingOccurrences(of: "([A-Z])", with: " $1", options: .regularExpression).lowercased()
        return portable(field.key, field.key, allowed, "Appearance: \(label).")
    }

    private static func choices<T: CaseIterable & RawRepresentable>(_ type: T.Type) -> Allowed where T.RawValue == String {
        .choices(T.allCases.map { .string($0.rawValue) })
    }

    private static func app(_ key: CommandAppSwitch, _ help: String, _ protection: Protection = .no, defaultOn: Bool = false) -> Entry {
        Entry(key: key.key, allowed: .toggle, help: help, protection: protection, covers: [], defaultValue: .bool(defaultOn), switchKey: key)
    }

    private static func secret(_ key: String, _ place: String, covers: Set<String> = [],
                               read: ((Settings) -> CommandValue)? = nil) -> Entry {
        Entry(key: key, allowed: .secret(place), help: "Set in \(place).", protection: .yes, covers: covers,
              defaultValue: .secret(nil), read: read)
    }

    private static func switchEntry(_ key: String, _ path: WritableKeyPath<Settings, Bool>, _ field: String,
                                    _ help: String, _ protection: Protection, readOnly: Bool = false) -> Entry {
        Entry(key: key, allowed: .toggle, help: help, protection: protection, covers: [field],
              defaultValue: .bool(defaults[keyPath: path]), read: { .bool($0[keyPath: path]) },
              write: readOnly ? nil : { if let value = $1.bool { $0[keyPath: path] = value } })
    }

    private static func portable(_ key: String, _ fileKey: String, _ allowed: Allowed, _ help: String,
                                 _ protection: Protection = .no, fallback: CommandValue = .null) -> Entry {
        let field = AccountFileSetting.fields.first { $0.key == fileKey }!
        func read(_ settings: Settings) -> CommandValue {
            guard let value = field.get(settings) else { return fallback }
            switch field.kind {
            case .integer, .boolean: return .parse(value)
            case .string:
                if field.group == "alertStyles", !field.allows(value) { return fallback }
                if field.key == "look.numberFollows" {
                    return UUID(uuidString: value).map { .string($0.uuidString) } ?? (field.allows(value) ? .string(value) : .string("room"))
                }
                return .string(value)
            }
        }
        let cover = field.group == "look" ? "Look." + field.name : "Settings." + (field.group ?? field.name)
        return Entry(key: key, allowed: allowed, help: help, protection: protection, covers: [cover],
                     defaultValue: read(defaults), read: read, write: { field.set(&$0, $1.text) })
    }

    static func snapshot(_ settings: Settings, anthropicPeriod: AnthropicPeriod,
                         switches: [CommandAppSwitch: Bool]) -> [String: CommandValue] {
        var result = Dictionary(uniqueKeysWithValues: entries.compactMap { entry in entry.read.map { (entry.key, $0(settings)) } })
        result["keys.anthropicPeriod"] = .string(anthropicPeriod.rawValue)
        for (key, on) in switches { result[key.key] = .bool(on) }
        return result
    }

    // Entity settings are changed by the entity verbs, with the same coverage test as Settings.
    static let entityCovers: [String: Set<String>] = [
        "accounts.rename": ["Account.name"],
        "accounts.set": ["Account.placement", "Account.desktopAlerts", "Account.ntfyEnabled", "Account.ntfyTopicOverride"],
        "keys.set": ["KeyPrefs.placement", "KeyPrefs.counted"],
        "totals.edit": ["SpendGroup.name", "SpendGroup.members", "SpendGroup.showsWhenCollapsed"],
        "rules.edit": ["SpendRule.kind", "SpendRule.scope", "SpendRule.window", "SpendRule.unit", "SpendRule.threshold", "SpendRule.level"],
        "rules.enable": ["SpendRule.enabled"]
    ]
    static let covers = Set(entries.flatMap(\.covers)).union(entityCovers.values.flatMap { $0 })
    static let notSettings: Set<String> = [
        "Settings.look", "Settings.openRouter", "Look.cards",
        "Account.id", "Account.kind", "Account.provider", "Account.loginEmail", "SpendGroup.id", "SpendRule.id"
    ]

    static func serverOrigin(_ text: String) -> String? {
        guard let url = URLComponents(string: text), let scheme = url.scheme,
              ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty else { return nil }
        var origin = URLComponents()
        origin.scheme = scheme
        origin.host = host
        origin.port = url.port
        return origin.string
    }
}

func commandSwitch(_ text: String) -> Bool? {
    switch AccountFile.asciiFold(text) {
    case "on", "true": return true
    case "off", "false": return false
    default: return nil
    }
}
