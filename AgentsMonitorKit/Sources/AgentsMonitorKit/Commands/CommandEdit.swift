import Foundation

struct CommandEdit {
    struct Difference {
        let key: String
        let old: CommandValue
        let new: CommandValue
        let protected: Bool

        var json: CommandValue { .object(["key": .string(key), "old": old, "new": new]) }
    }

    var state: CommandState
    var additions: [UUID: String] = [:]
    var differences: [Difference] = []
    var notes: [String] = []

    mutating func record(_ key: String, _ old: CommandValue, _ new: CommandValue, protection: CommandSettings.Protection = .no) {
        if old != new { differences.append(Difference(key: key, old: old, new: new, protected: protection.protects(old, new))) }
    }

    func checkProtection(dryRun: Bool) throws {
        guard !dryRun, state.settings["commands.allowProtected"] != .bool(true),
              let change = differences.first(where: \.protected) else { return }
        throw CommandFailure.protected(change.key)
    }

    func answer(_ args: CommandArguments) -> CommandAnswer {
        let protected = args.has("dry-run") ? differences.filter(\.protected).map { "Protected: \($0.key)." } : []
        let notes = notes + protected
        let lines = differences.isEmpty ? ["no changes"] : differences.map { "\($0.key): \($0.old.text) → \($0.new.text)" }
        return CommandEngine.answer(args, .object(["changes": .array(differences.map(\.json)), "notes": .array(notes.map(CommandValue.string))]),
                                    (lines + notes).joined(separator: "\n") + "\n")
    }

    mutating func settings(_ args: CommandArguments) throws {
        let entries: [(CommandSettings.Entry, String?)]
        if args.action == "set" {
            entries = try stride(from: 0, to: args.words.count, by: 2).map {
                (try CommandEngine.setting(args.words[$0], in: state), args.words[$0 + 1])
            }
        } else if args.has("all") {
            entries = CommandSettings.entries.filter { entry in
                entry.value(state) != nil && entry.key != "commands.allowProtected" && entry.allowed.type != "secret"
            }.map { ($0, nil) }
        } else {
            entries = try args.words.map { (try CommandEngine.setting($0, in: state), nil) }
        }
        let keys = entries.map { $0.0.key }
        guard Set(keys).count == keys.count else { throw CommandFailure.usage("Give each setting once.") }
        if keys.contains(CommandAppSwitch.openAtLogin.key), keys.count != 1, !args.has("all") {
            throw CommandFailure.invalid("Set app.openAtLogin in a command by itself.")
        }
        if args.has("all"), state.settings[CommandAppSwitch.openAtLogin.key] == .bool(true),
           entries.contains(where: { $0.0.key != CommandAppSwitch.openAtLogin.key && $0.0.value(state) != $0.0.defaultValue }) {
            throw CommandFailure.invalid("Reset app.openAtLogin by itself first.")
        }

        for (entry, input) in entries {
            guard entry.key != "commands.allowProtected" else {
                throw CommandFailure.invalid("Change commands.allowProtected in Settings › General.")
            }
            if case .secret(let place) = entry.allowed { throw CommandFailure.invalid("Change \(entry.key) in \(place).") }
            guard let old = entry.value(state) else { continue }
            let value = try input.map { try entry.parse($0, state: state) } ?? entry.defaultValue
            if entry.key == "alerts.ntfyServer", value != old, state.settings["alerts.ntfyToken"] != .secret(false) {
                throw CommandFailure.invalid("Change alerts.ntfyServer in Settings › Alerts › ntfy while an access token is set or its presence is unknown.")
            }
            if old != value {
                state.settings[entry.key] = value
                record(entry.key, old, value, protection: entry.protection)
            }
        }
        if keys.contains("alerts.warningPercent") || keys.contains("alerts.criticalPercent") {
            let warning = state.settings["alerts.warningPercent"]?.int ?? Settings().thresholds.warning
            let critical = state.settings["alerts.criticalPercent"]?.int ?? Settings().thresholds.critical
            guard warning < critical else { throw CommandFailure.invalid("The warning percentage must stay below the critical percentage.") }
        }
    }

    @MainActor
    mutating func accounts(_ args: CommandArguments, folder: String, home: String, host: CommandHost,
                           makeID: () -> UUID) async throws {
        if args.action == "add" {
            try await addAccount(args, folder: folder, home: home, host: host, makeID: makeID)
            return
        }
        let account = try CommandEngine.accountIndex(args.words[0], in: state)
        let index = state.accounts.firstIndex { $0.id == account.id }!
        let key = "accounts.\(account.id.uuidString)"
        switch args.action {
        case "rename":
            let name = try Self.name(args.words[1])
            if name != account.name {
                state.accounts[index].name = name
                differences.append(Difference(key: key + ".name", old: .string(account.privateName),
                                              new: .string(state.accounts[index].privateName), protected: false))
            }
        case "move":
            let target = try Self.position(args, from: index, count: state.accounts.count) { token in
                let target = try CommandEngine.accountIndex(token, in: state)
                return state.accounts.firstIndex { $0.id == target.id }!
            }
            state.accounts.insert(state.accounts.remove(at: index), at: target)
            record(key + ".position", .int(index + 1), .int(target + 1))
        case "set":
            if let option = args["show-in"] {
                let placement = try Self.placement(option)
                state.accounts[index].placement = placement
                record(key + ".showIn", .string(account.placement.commandName), .string(placement.commandName))
            }
            if let option = args["desktop-alerts"] {
                let on = try Self.on(option, option: "desktop-alerts")
                state.accounts[index].desktopAlerts = on
                record(key + ".desktopAlerts", .bool(account.desktopAlerts), .bool(on), protection: .off)
            }
            if let option = args["ntfy-alerts"] {
                let on = try Self.on(option, option: "ntfy-alerts")
                state.accounts[index].ntfyAlerts = on
                record(key + ".ntfyAlerts", .bool(account.ntfyAlerts), .bool(on), protection: .yes)
            }
        case "remove":
            guard !account.own, await host.ownLoginKept(account.id) == false else {
                throw CommandFailure.invalid("Remove it in the app.")
            }
            state.accounts.remove(at: index)
            record(key, .string(account.privateName), .null, protection: .yes)
        default: throw CommandFailure.usage("Use accounts --help.")
        }
    }

    @MainActor
    private mutating func addAccount(_ args: CommandArguments, folder: String, home: String, host: CommandHost,
                                     makeID: () -> UUID) async throws {
        let input = args.words[0]
        guard !input.isEmpty, !input.contains("\0") else { throw CommandFailure.invalid("Choose a profile folder with its own sign-in.") }
        let path: String
        if input == "~" { path = home }
        else if input.hasPrefix("~/") { path = AccountFile.homePrefix(home) + input.dropFirst(2) }
        else if input.hasPrefix("/") { path = input }
        else { path = AccountFile.homePrefix(folder) + input }
        let normalized = (path as NSString).standardizingPath
        let provider: Provider
        if let raw = args["provider"] {
            guard let match = Provider(commandName: raw) else { throw CommandFailure.invalid("Choose claude or openai.") }
            guard match != .gemini else { throw CommandFailure.invalid("Add Gemini in the app.") }
            provider = match
        } else {
            let name = AccountFile.asciiFold((normalized as NSString).lastPathComponent)
            provider = name == ".codex" || name.hasPrefix(".codex-") ? .codex : .claude
        }
        let explicitName = try args["name"].map(Self.name)
        guard var added = try await host.readFolder(normalized, provider: provider), added.provider == provider,
              case .local(let actualPath) = added.kind else {
            throw CommandFailure.invalid("No usable \(provider.displayName) sign-in was found in that folder.")
        }
        let shownFolder = CommandState.displayPath(actualPath, home: home)
        let email = added.loginEmail ?? (added.name.contains("@") ? added.name : nil)
        if state.accounts.contains(where: { account in
            guard account.provider == provider else { return false }
            if shownFolder.hasPrefix("~"), account.folder == shownFolder { return true }
            return provider == .claude && email.map { mail in
                [account.email, account.name].compactMap { $0 }.contains { AccountFile.asciiFold($0) == AccountFile.asciiFold(mail) }
            } == true
        }) {
            throw CommandFailure.invalid("This profile is already monitored.")
        }
        if provider == .claude, email != nil,
           state.accounts.contains(where: { $0.provider == .claude && $0.own && $0.email == nil && !$0.nameHidden }) {
            throw CommandFailure.invalid("Add this profile in Settings › Accounts to choose how to match it to an existing sign-in.")
        }
        added.id = makeID()
        guard !state.accounts.contains(where: { $0.id == added.id }) else { throw CommandFailure.failed("Could not assign a new account ID.") }
        added.name = explicitName ?? added.name
        let profile = CommandState.Profile(account: added, home: home, email: email)
        state.accounts.append(profile)
        additions[added.id] = actualPath
        record("accounts.\(added.id.uuidString)", .null,
               .object(["name": .string(profile.privateName), "folder": profile.folder.map(CommandValue.string) ?? .null,
                        "provider": .string(provider.commandName)]))
    }

    mutating func keys(_ args: CommandArguments) throws {
        let resolved = try args.words.prefix(args.action == "set" ? args.words.count : 1).map { try CommandEngine.key($0, in: state) }
        guard Set(resolved.map(\.ref)).count == resolved.count else { throw CommandFailure.usage("Give each key once.") }
        for item in resolved {
            let index = state.keys.firstIndex { $0.ref == item.ref }!
            let key = "keys.\(item.ref.string)"
            switch args.action {
            case "rename":
                guard item.ref.provider == .openRouter else { throw CommandFailure.invalid("Only OpenRouter keys can be renamed.") }
                let name = args.has("clear") ? nil : try Self.name(args.words[1])
                state.keys[index].name = name
                if item.name != name {
                    differences.append(Difference(key: key + ".name", old: Self.privateValue(item.name),
                                                  new: Self.privateValue(name), protected: false))
                }
            case "move":
                guard item.ref.provider == .openRouter else { throw CommandFailure.invalid("Only OpenRouter keys can be moved.") }
                let indices = state.keys.indices.filter { state.keys[$0].ref.provider == .openRouter }
                let from = indices.firstIndex(of: index)!
                let to = try Self.position(args, from: from, count: indices.count) { token in
                    let target = try CommandEngine.key(token, in: state)
                    guard let offset = indices.firstIndex(where: { state.keys[$0].ref == target.ref }) else {
                        throw CommandFailure.invalid("Move relative to an OpenRouter key.")
                    }
                    return offset
                }
                var ordered = indices.map { state.keys[$0] }
                ordered.insert(ordered.remove(at: from), at: to)
                for (i, item) in zip(indices, ordered) { state.keys[i] = item }
                record(key + ".position", .int(from + 1), .int(to + 1))
            case "set":
                if let option = args["show-in"] {
                    let placement = try Self.placement(option)
                    guard item.ref.provider != .anthropic || placement != .menuBar else {
                        throw CommandFailure.invalid("Anthropic keys cannot show on the icon.")
                    }
                    state.keys[index].placement = placement
                    record(key + ".showIn", .string(item.placement.commandName), .string(placement.commandName))
                }
                if let option = args["counted"] {
                    let on = try Self.on(option, option: "counted")
                    state.keys[index].counted = on
                    record(key + ".counted", .bool(item.counted), .bool(on), protection: .off)
                }
            default: throw CommandFailure.usage("Use keys --help.")
            }
        }
    }

    mutating func totals(_ args: CommandArguments, makeID: () -> UUID) throws {
        let members: [KeyRef]? = try args["keys"].map { list in
            let refs = try list.split(separator: ",", omittingEmptySubsequences: list.isEmpty).map { token in
                try CommandEngine.key(String(token).trimmingCharacters(in: .whitespaces), in: state).ref
            }
            var seen = Set<KeyRef>()
            return refs.filter { seen.insert($0).inserted }
        }
        let collapsed = try args["when-collapsed"].map { try Self.on($0, option: "when-collapsed") }
        if args.action == "add" {
            let name = try Self.name(args.words[0])
            let group = SpendGroup(id: makeID(), name: name, members: members ?? [], showsWhenCollapsed: collapsed ?? true)
            guard !state.totals.contains(where: { $0.id == group.id }) else { throw CommandFailure.failed("Could not assign a new total ID.") }
            state.totals.append(group)
            record("totals.\(group.id.uuidString)", .null, .object(["name": Self.privateValue(name),
                   "keys": Self.members(group.members), "whenCollapsed": .bool(group.showsWhenCollapsed)]))
            return
        }
        let group = try CommandEngine.match(args.words[0], in: state.totals, noun: "total", id: { $0.id.uuidString },
                                            name: { $0.name }, shown: { CommandReaders.privateName($0.name) ?? "Total" })
        let index = state.totals.firstIndex { $0.id == group.id }!
        let key = "totals.\(group.id.uuidString)"
        if args.action == "remove" {
            state.totals.remove(at: index)
            record(key, Self.privateValue(group.name), .null, protection: .yes)
            return
        }
        if let raw = args["name"] {
            let name = try Self.name(raw)
            state.totals[index].name = name
            if group.name != name {
                differences.append(Difference(key: key + ".name", old: Self.privateValue(group.name), new: Self.privateValue(name), protected: false))
            }
        }
        if let members {
            state.totals[index].members = members
            record(key + ".keys", Self.members(group.members), Self.members(members),
                   protection: Set(group.members).subtracting(members).isEmpty ? .no : .yes)
        }
        if let collapsed {
            state.totals[index].showsWhenCollapsed = collapsed
            record(key + ".whenCollapsed", .bool(group.showsWhenCollapsed), .bool(collapsed))
        }
    }

    mutating func rules(_ args: CommandArguments, makeID: () -> UUID) throws {
        if args.action == "add" {
            var rule = SpendRule(id: makeID())
            try configure(&rule, args: args)
            guard !state.rules.contains(where: { $0.id == rule.id }) else { throw CommandFailure.failed("Could not assign a new rule ID.") }
            state.rules.append(rule)
            record("rules.\(rule.id.uuidString)", .null, CommandReaders.ruleObject(rule), protection: .yes)
            return
        }
        let rule = try CommandEngine.match(args.words[0], in: state.rules, noun: "rule", id: { $0.id.uuidString },
                                           name: { _ in nil }, shown: { _ in "Rule" })
        let index = state.rules.firstIndex { $0.id == rule.id }!
        let key = "rules.\(rule.id.uuidString)"
        switch args.action {
        case "edit":
            var next = rule
            try configure(&next, args: args)
            state.rules[index] = next
            if next != rule {
                differences.append(Difference(key: key, old: CommandReaders.ruleObject(rule),
                                              new: CommandReaders.ruleObject(next), protected: true))
            }
        case "enable", "disable":
            let on = args.action == "enable"
            state.rules[index].enabled = on
            record(key + ".enabled", .bool(rule.enabled), .bool(on), protection: .yes)
        case "remove":
            state.rules.remove(at: index)
            record(key, CommandReaders.ruleObject(rule), .null, protection: .yes)
        default: throw CommandFailure.usage("Use rules --help.")
        }
    }

    private func configure(_ rule: inout SpendRule, args: CommandArguments) throws {
        let previous = rule.kind
        if let kind = args["kind"] {
            switch AccountFile.asciiFold(kind) {
            case "spend": rule.kind = .spend
            case "cap-remaining": rule.kind = .capRemaining
            case "balance": rule.kind = .balance
            default: throw CommandFailure.invalid("Choose spend, cap-remaining or balance for --kind.")
            }
        }
        if let threshold = args["amount"] {
            guard let amount = Double(threshold), amount.isFinite, amount > 0 else {
                throw CommandFailure.invalid("Enter a finite amount above 0.")
            }
            rule.threshold = amount
        }
        if rule.kind == .balance {
            guard state.managementKeySet else { throw CommandFailure.invalid("Balance alerts need a management key in Settings › OpenRouter.") }
            guard !args.has("scope") else { throw CommandFailure.invalid("Balance alerts do not have a key scope.") }
            rule.scope = .allKeys
        } else if let scope = args["scope"] {
            switch AccountFile.asciiFold(scope) {
            case "all": rule.scope = .allKeys
            case "each": rule.scope = .eachKey
            default:
                let key = try CommandEngine.key(scope, in: state)
                guard key.ref.provider == .openRouter else { throw CommandFailure.invalid("Spend rules use OpenRouter keys.") }
                rule.scope = .key(key.ref.id)
            }
        } else if rule.kind == .capRemaining, previous != .capRemaining, rule.scope == .allKeys { rule.scope = .eachKey }
        if rule.kind == .capRemaining, rule.scope == .allKeys {
            throw CommandFailure.invalid("A cap alert needs each key or a single key.")
        }
        if let raw = args["window"] {
            guard rule.kind == .spend else { throw CommandFailure.invalid("Only spend alerts have a window.") }
            guard let window = SpendWindow.allCases.first(where: { AccountFile.asciiFold($0.rawValue) == AccountFile.asciiFold(raw) }) else {
                throw CommandFailure.invalid("Choose lastHour, last24h, utcDay, utcWeek or utcMonth for --window.")
            }
            rule.window = window
        }
        if let raw = args["unit"] {
            guard let unit = SpendRule.Unit(rawValue: AccountFile.asciiFold(raw)) else {
                throw CommandFailure.invalid("Choose usd or percent for --unit.")
            }
            guard unit != .percent || rule.kind == .capRemaining else {
                throw CommandFailure.invalid("Only cap alerts can use percent.")
            }
            rule.unit = unit
        } else if rule.kind != .capRemaining {
            rule.unit = .usd
        }
        if let raw = args["level"] {
            switch AccountFile.asciiFold(raw) {
            case "warning": rule.level = .warning
            case "critical": rule.level = .critical
            default: throw CommandFailure.invalid("Choose warning or critical for --level.")
            }
        }
    }

    private static func position(_ args: CommandArguments, from: Int, count: Int,
                                 lookup: (String) throws -> Int) throws -> Int {
        if args.has("first") { return 0 }
        if args.has("last") { return count - 1 }
        if let raw = args["to"] {
            guard let to = Int(raw), to >= 1, to <= count else { throw CommandFailure.invalid("Choose a position from 1 to \(count).") }
            return to - 1
        }
        let after = args.has("after")
        let token = args[after ? "after" : "before"]!
        let target = try lookup(token)
        if target == from { return from }
        return target - (from < target ? 1 : 0) + (after ? 1 : 0)
    }

    private static func name(_ raw: String) throws -> String {
        let value = commandClean(raw).trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { throw CommandFailure.invalid("Enter a name.") }
        return value
    }

    private static func placement(_ raw: String) throws -> Placement {
        guard let placement = Placement(commandName: raw) else { throw CommandFailure.invalid("Choose icon, panel, more or hidden.") }
        return placement
    }

    private static func on(_ raw: String, option: String) throws -> Bool {
        guard let on = commandSwitch(raw) else { throw CommandFailure.invalid("Use on or off for --\(option).") }
        return on
    }

    private static func privateValue(_ text: String?) -> CommandValue {
        CommandReaders.privateName(text).map(CommandValue.string) ?? .null
    }

    private static func members(_ refs: [KeyRef]) -> CommandValue { .array(refs.map { .string($0.string) }) }
}
