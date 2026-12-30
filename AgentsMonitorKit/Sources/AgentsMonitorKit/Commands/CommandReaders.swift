import Foundation

struct CommandReaders {
    let state: CommandState
    let args: CommandArguments
    let history: [UsageSample]
    let now: Date
    let running: Bool

    private var pollSeconds: Int { state.settings["app.pollSeconds"]?.int ?? Settings().pollSeconds }
    private var emails: Bool { args.has("emails") }

    struct Room {
        let why: String?
        let percent: Int?
        let resetsAt: Date?
        let freeAgainAt: Date?
        let age: Int?
        let tightest: [CommandState.Limit]
    }

    func room(_ account: CommandState.Profile, minimum: Int = 0, requireRunning: Bool = true) -> Room {
        let windows = account.numbers?.limits.filter(\.blocks) ?? []
        let highest = windows.map(\.used).max()
        let percent = highest.map { 100 - $0 }
        let tightest = windows.filter { $0.used == highest }
        func latest(_ limits: [CommandState.Limit]) -> Date? {
            limits.contains { $0.resetsAt == nil } ? nil : limits.compactMap(\.resetsAt).max()
        }
        let age = account.numbers.map { now.timeIntervalSince($0.at) }
        let why: String?
        if requireRunning && !running { why = "closed-app" }
        else if account.state == .stale { why = "old-numbers" }
        else if account.state != .ok { why = account.state.rawValue }
        else if let age, age < 0 || age > max(600, Double(pollSeconds) * 2) { why = "old-numbers" }
        else if account.numbers?.workspaceBlocked == true { why = "workspace-limit" }
        else if highest == nil { why = "no-window" }
        else if highest == 100 { why = "full" }
        else if let percent, percent < minimum { why = "below-minimum" }
        else { why = nil }
        return Room(why: why, percent: percent, resetsAt: latest(tightest),
                    freeAgainAt: latest(windows.filter { $0.used == 100 }),
                    age: age.map(Self.seconds), tightest: tightest)
    }

    private func byRoom(_ accounts: [CommandState.Profile], minimum: Int = 0) -> [(CommandState.Profile, Room)] {
        accounts.enumerated().map { ($0.offset, $0.element, room($0.element, minimum: minimum)) }
            .sorted { ($0.2.percent ?? -1, -$0.0) > ($1.2.percent ?? -1, -$1.0) }
            .map { ($0.1, $0.2) }
    }

    func status() -> CommandAnswer {
        let rooms = byRoom(state.accounts)
        let usable = rooms.filter { $0.1.why == nil }
        let full = state.accounts.filter { ["full", "workspace-limit"].contains(room($0, requireRunning: false).why ?? "") }.count
        let needSignIn = state.accounts.filter { $0.state.needsUser }.count
        let best: CommandValue = usable.first.map { account, room in
            .object(["id": .string(account.id.uuidString), "name": .string(account.privateName), "roomPercent": number(room.percent)])
        } ?? .null
        let result: CommandValue = .object([
            "running": .bool(running), "version": .string(state.version),
            "polling": .object(["everySeconds": .int(pollSeconds), "lastAt": .date(state.lastAt), "refreshing": .bool(running && state.refreshing)]),
            "accounts": .object(["total": .int(rooms.count), "usable": .int(usable.count), "full": .int(full),
                                 "needSignIn": .int(needSignIn), "unknown": .int(rooms.count - usable.count - full - needSignIn)]),
            "best": best, "alerts": .bool(settingOn("alerts.enabled")),
            "allowProtected": .bool(settingOn("commands.allowProtected")), "savedAt": .date(state.savedAt)
        ])
        var lines = [running ? "Agents Monitor is running. \(usable.count) of \(rooms.count) accounts have room." : closedLine]
        lines += state.accounts.map { account in "\(account.privateName): \(roomLine(room(account)))" }
        return CommandEngine.answer(args, result, lines.joined(separator: "\n") + "\n")
    }

    func room() throws -> CommandAnswer {
        let minimum: Int
        if let raw = args["min"] {
            guard let value = Int(raw), (0...100).contains(value) else { throw CommandFailure.invalid("--min must be from 0 to 100.") }
            minimum = value
        } else { minimum = 0 }
        let selected: [CommandState.Profile]
        if let raw = args["provider"] {
            guard let provider = Provider(commandName: raw) else { throw CommandFailure.invalid("Choose claude, openai or gemini.") }
            selected = state.accounts.filter { $0.provider == provider }
        } else { selected = state.accounts }
        let rooms = byRoom(selected, minimum: minimum)
        let usable = rooms.filter { $0.1.why == nil }
        let other = rooms.filter { $0.1.why != nil }
        func fullAt(_ account: CommandState.Profile, _ availability: Room) -> Date? {
            let samples = samples(account)
            return availability.tightest.compactMap { $0.fullAt(history: samples, now: now) }.min()
        }
        func row(_ account: CommandState.Profile, _ room: Room) -> CommandValue {
            var fields: [String: CommandValue] = [
                "id": .string(account.id.uuidString), "name": .string(account.shownName(emails: emails)),
                "provider": .string(account.provider.commandName), "roomPercent": number(room.percent), "ageSeconds": number(room.age)
            ]
            fields["email"] = emails ? string(account.email ?? (account.nameHidden ? account.name : nil)) : .null
            if let why = room.why {
                fields["why"] = .string(why)
                fields["freeAgainAt"] = .date(room.freeAgainAt)
            } else {
                fields["folder"] = string(account.folder)
                fields["login"] = .string(account.login)
                fields["resetsAt"] = .date(room.resetsAt)
                fields["fullAt"] = .date(fullAt(account, room))
            }
            return .object(fields)
        }
        let result: CommandValue = .object(["usable": .array(usable.map(row)), "other": .array(other.map(row))])
        var lines = [running ? (usable.isEmpty ? "No accounts have usable room." : "Accounts with room: \(usable.count).") : closedLine]
        lines += (usable + other).map { account, outcome in
            var details = [roomLine(outcome)]
            if outcome.why == nil {
                details.append(account.folder ?? "own login")
                if let reset = outcome.resetsAt { details.append("resets \(relative(reset))") }
                if let full = fullAt(account, outcome) { details.append("full \(relative(full)) at this pace") }
            } else if let free = outcome.freeAgainAt {
                details.append("full windows reset \(relative(free))")
            }
            if let age = outcome.age { details.append(Self.ageLabel(age)) }
            return "\(account.shownName(emails: emails)): " + details.joined(separator: " · ")
        }
        return CommandEngine.answer(args, result, lines.joined(separator: "\n") + "\n")
    }

    func accounts() throws -> CommandAnswer {
        let accounts = args.action == "show"
            ? [try CommandEngine.accountIndex(args.words[0], in: state)] : state.accounts
        let rows = accounts.map(accountObject)
        var text = CommandText()
        if !running { text.lines.append(closedLine) }
        if accounts.isEmpty { text.lines.append("No accounts.") }
        for account in accounts {
            let reason = room(account)
            let position = (state.accounts.firstIndex(where: { $0.id == account.id }) ?? 0) + 1
            let age = reason.age.map { " · " + Self.ageLabel($0) } ?? ""
            text.lines.append("\(position). \(account.shownName(emails: emails)) [\(account.id.uuidString)] · \(account.provider.displayName) · \(account.placement.commandName) · \(roomLine(reason))\(age)")
            if let folder = account.folder { text.lines.append("  Folder: \(folder)") }
            if let action = action(account) { text.lines.append("  " + action) }
            if let numbers = account.numbers {
                for limit in numbers.limits {
                    let reset = limit.resetsAt.map { " · resets \(relative($0))" } ?? ""
                    text.lines.append("  \(limit.label): \(limit.used)% used\(reset)")
                    text.outside(limit.model)
                    text.outside(limit.rawKind)
                }
                if let spend = numbers.extraUsage {
                    text.lines.append("  Extra usage: \(spend.on ? CommandValue.money(spend.used).text : "off") \(spend.on ? (spend.currency ?? "") : "")".trimmingCharacters(in: .whitespaces))
                }
                text.outside(numbers.plan)
                numbers.notes.forEach { text.outside($0) }
            }
            text.outside(account.error)
        }
        let result = args.action == "show" ? rows[0] : .array(rows)
        return CommandEngine.answer(args, result, text.output)
    }

    private func accountObject(_ account: CommandState.Profile) -> CommandValue {
        let room = room(account)
        return .object([
            "id": .string(account.id.uuidString), "name": .string(account.shownName(emails: emails)),
            "nameHidden": .bool(account.nameHidden && !emails),
            "email": emails ? string(account.email ?? (account.nameHidden ? account.name : nil)) : .null,
            "provider": .string(account.provider.commandName), "login": .string(account.login), "folder": string(account.folder),
            "position": .int((state.accounts.firstIndex { $0.id == account.id } ?? 0) + 1), "showIn": .string(account.placement.commandName),
            "desktopAlerts": .bool(account.desktopAlerts), "ntfyAlerts": .bool(account.ntfyAlerts), "ownNtfyTopic": .secret(account.ownNtfyTopic),
            "state": .string(account.state.rawValue), "retryAt": .date(account.retryAt), "action": string(action(account)),
            "usable": .bool(room.why == nil), "why": string(room.why), "roomPercent": number(room.percent), "freeAgainAt": .date(room.freeAgainAt),
            "numbers": account.numbers.map { numbersObject($0, age: room.age, samples: samples(account)) } ?? .null,
            "untrusted": .object(["error": string(account.error)])
        ])
    }

    private func numbersObject(_ numbers: CommandState.Numbers, age: Int?, samples: [UsageSample]) -> CommandValue {
        let limits: [CommandValue] = numbers.limits.map { limit in
            let pace = limit.resetsAt.flatMap { pacingFraction(resetsAt: $0, windowLength: limit.windowSeconds, now: now) }
            return .object([
                "kind": .string(limit.kind), "label": .string(limit.label), "usedPercent": .int(limit.used), "leftPercent": .int(100 - limit.used),
                "resetsAt": .date(limit.resetsAt), "windowSeconds": .money(limit.windowSeconds), "blocks": .bool(limit.blocks),
                "level": .string(limit.level.rawValue), "evenPercent": number(pace.map { Int(($0 * 100).rounded()) }),
                "fullAt": .date(limit.fullAt(history: samples, now: now)),
                "untrusted": .object(["model": string(limit.model), "kind": string(limit.rawKind)])
            ])
        }
        let extra: CommandValue = numbers.extraUsage.map {
            .object(["on": .bool($0.on), "used": .money($0.used), "limit": .money($0.limit), "currency": string($0.currency),
                     "percent": .int($0.percent), "outOfCredits": .bool($0.outOfCredits)])
        } ?? .null
        return .object([
            "at": .date(numbers.at), "ageSeconds": number(age), "limits": .array(limits), "extraUsage": extra,
            "limitResets": .array(numbers.limitResets.map {
                .object(["left": .int($0.left), "expiresAt": .date($0.expiresAt), "usableNow": .bool($0.usableNow)])
            }),
            "untrusted": .object(["plan": string(numbers.plan), "notes": .array(numbers.notes.map(CommandValue.string))])
        ])
    }

    private func action(_ account: CommandState.Profile) -> String? {
        switch account.state {
        case .signedOut, .needsSignIn:
            return account.own ? "Sign in again in Settings › Accounts." : "Sign in to \(account.provider.displayName) for this profile."
        case .refused: return "Allow access to this sign-in in the app."
        case .paused: return account.retryAt.map { "The next check can run \(relative($0))." }
        default: return nil
        }
    }

    func alerts() -> CommandAnswer {
        let warning = state.settings["alerts.warningPercent"]?.int ?? Settings().thresholds.warning
        let critical = state.settings["alerts.criticalPercent"]?.int ?? Settings().thresholds.critical
        var limits: [CommandValue] = []
        var user: [CommandValue] = []
        var text = CommandText()
        if !running { text.lines.append(closedLine) }
        text.lines.append("Alerts are \(settingOn("alerts.enabled") ? "on" : "off"). Warning at \(warning)%, critical at \(critical)%.")
        let channelSettings = ["alerts.enabled", "alerts.warning", "alerts.critical", "alerts.extraUsage", "alerts.popups",
                               "alerts.sound", "keys.desktopAlerts", "keys.ntfyAlerts"]
        let accounts = state.accounts.map { account -> CommandValue in
            if account.state.needsUser {
                let next = action(account)
                user.append(.object(["id": .string(account.id.uuidString), "name": .string(account.privateName),
                                     "state": .string(account.state.rawValue), "action": string(next)]))
                text.lines.append("\(account.privateName): \(next ?? "Open Settings › Accounts.")")
            }
            // Judged as the alerts are: current numbers only, and only Anthropic grades its own windows.
            let current = account.state == .ok ? account.numbers : nil
            func graded(_ limit: CommandState.Limit) -> Severity { account.provider == .claude ? limit.level : .normal }
            var windows = current?.limits ?? []
            if let spend = current?.extraUsage, spend.on, spend.limit != nil {
                windows.append(CommandState.Limit(LimitInfo(kind: "spend", group: nil, percent: spend.percent,
                                                             severity: .normal, resetsAt: nil, modelDisplayName: nil, isActive: true)))
            }
            for limit in windows where limit.used >= warning || graded(limit) >= .warning {
                let level = limit.used >= critical || graded(limit) == .critical ? "critical" : "warning"
                let label = limit.rawKind == "spend" ? "Extra usage" : limit.label
                limits.append(.object(["id": .string(account.id.uuidString), "name": .string(account.privateName), "kind": .string(limit.kind),
                                       "label": .string(label), "level": .string(level), "usedPercent": .int(limit.used),
                                       "untrusted": .object(["model": string(limit.model), "kind": string(limit.rawKind)])]))
                text.lines.append("\(account.privateName): \(label) at \(limit.used)% (\(level)).")
                text.outside(limit.model)
                if limit.rawKind != "spend" { text.outside(limit.rawKind) }
            }
            let ntfy = account.ntfyAlerts && (account.ownNtfyTopic == true || state.settings["alerts.ntfyTopic"] == .secret(true))
            text.lines.append("\(account.privateName): desktop \(account.desktopAlerts ? "on" : "off"), ntfy \(ntfy ? "on" : "off").")
            return .object(["id": .string(account.id.uuidString), "desktop": .bool(account.desktopAlerts), "ntfy": .bool(ntfy)])
        }
        let channels = Dictionary(uniqueKeysWithValues: channelSettings.map { ($0, CommandValue.bool(settingOn($0))) })
        for key in channelSettings { text.lines.append("\(key) = \(channels[key]!.text)") }
        return CommandEngine.answer(args, .object(["channels": .object(channels), "accounts": .array(accounts), "limits": .array(limits),
                                                    "needUser": .array(user), "warningPercent": .int(warning), "criticalPercent": .int(critical)]), text.output)
    }

    func historyAnswer() throws -> CommandAnswer {
        let account = try CommandEngine.accountIndex(args.words[0], in: state)
        let cap = now.addingTimeInterval(-90 * 86_400)
        let raw = args["since"] ?? "24h"
        let since: Date
        switch AccountFile.asciiFold(raw) {
        case "24h": since = now.addingTimeInterval(-86_400)
        case "7d": since = now.addingTimeInterval(-7 * 86_400)
        default:
            let date = raw.utf8.count == 10 ? raw + "T00:00:00Z" : raw
            guard let parsed = parseDate(date) else { throw CommandFailure.invalid("Use 24h, 7d or an ISO 8601 date for --since.") }
            since = max(cap, parsed)
        }
        let bucket: Double?
        switch args["every"].map(AccountFile.asciiFold) {
        case nil: bucket = nil
        case "hour": bucket = 3_600
        case "day": bucket = 86_400
        default: throw CommandFailure.invalid("Use hour or day for --every.")
        }

        struct Series {
            let limit: CommandState.Limit
            var points: [(Date, Int)] = []
            var buckets: [Double: Int] = [:]
        }
        var series: [String: Series] = [:]
        var pointCount = 0
        for sample in samples(account) where sample.date >= since && sample.date <= now {
            for limit in UsageSnapshot(sample: sample).limits {
                let row = CommandState.Limit(limit)
                let id = limit.id
                if series[id] == nil { series[id] = Series(limit: row) }
                if let bucket {
                    let start = floor(sample.t / bucket) * bucket
                    if series[id]!.buckets[start] == nil { pointCount += 1 }
                    series[id]!.buckets[start] = max(series[id]!.buckets[start] ?? 0, row.used)
                } else {
                    pointCount += 1
                    series[id]!.points.append((sample.date, row.used))
                }
                guard pointCount <= 5_000 else {
                    throw CommandFailure.invalid("History exceeds 5,000 points. Use --every hour or day, or a shorter interval.")
                }
            }
        }
        var text = CommandText()
        if !running { text.lines.append(closedLine) }
        text.lines.append("History for \(account.privateName): \(pointCount) points.")
        let formatter = ISO8601DateFormatter()
        let rows: [CommandValue] = series.keys.sorted().compactMap { id in
            guard let row = series[id] else { return nil }
            let points = bucket == nil ? row.points : row.buckets.sorted { $0.key < $1.key }.map { (Date(timeIntervalSince1970: $0.key), $0.value) }
            text.lines.append(row.limit.label)
            text.outside(row.limit.model)
            text.outside(row.limit.rawKind)
            let dated = points.map { (formatter.string(from: $0.0), $0.1) }
            text.lines += dated.map { "  \($0.0)  \($0.1)%" }
            return .object(["kind": .string(row.limit.kind), "label": .string(row.limit.label),
                            "untrusted": .object(["model": string(row.limit.model), "kind": string(row.limit.rawKind)]),
                            "points": .array(dated.map { .array([.string($0.0), .int($0.1)]) })])
        }
        return CommandEngine.answer(args, .object(["series": .array(rows)]), text.output)
    }

    func keys() -> CommandAnswer {
        var text = CommandText()
        if !running { text.lines.append(closedLine) }
        if state.keys.isEmpty { text.lines.append("No keys.") }
        let rows = state.keys.map { key -> CommandValue in
            let count = key.counted ? "counted" : "excluded from the total"
            let age = key.stale ? " · stale" : ""
            text.lines.append("\(Self.privateName(key.name) ?? "Key") [\(key.ref.string)] · \(key.placement.commandName) · \(count)\(age)")
            text.lines.append("  Today \(moneyText(key.today)) · Week \(moneyText(key.week)) · Month \(moneyText(key.month))")
            text.outside(key.outsideName)
            text.outside(key.error)
            return .object(["ref": .string(key.ref.string), "name": string(Self.privateName(key.name)),
                            "provider": .string(key.ref.provider == .openRouter ? "openrouter" : "anthropic"),
                            "showIn": .string(key.placement.commandName), "counted": .bool(key.counted),
                            "today": .money(key.today), "week": .money(key.week), "month": .money(key.month), "stale": .bool(key.stale),
                            "untrusted": .object(["name": string(key.outsideName), "error": string(key.error)])])
        }
        let total = SpendTotals.main(totalLines, sources: state.sources.spend)
        text.lines.append("Balance: \(moneyText(state.balance)).")
        text.lines.append("Total this month: \(moneyText(total.keys == 0 && total.unread > 0 ? nil : total.month)).")
        return CommandEngine.answer(args, .object(["keys": .array(rows), "balance": .money(state.balance), "currency": .string("USD"),
                                                    "total": totalObject(total)]), text.output)
    }

    func totals() -> CommandAnswer {
        let total = SpendTotals.main(totalLines, sources: state.sources.spend)
        var lines = running ? [] : [closedLine]
        lines.append("Total this month: \(moneyText(total.keys == 0 && total.unread > 0 ? nil : total.month)).")
        let groups = state.totals.map { group -> CommandValue in
            let value = SpendTotals.group(group, lines: totalLines, sources: state.sources.spend)
            lines.append("\(Self.privateName(group.name) ?? "Total") [\(group.id.uuidString)] · \(moneyText(value.keys == 0 && value.unread > 0 ? nil : value.month)) this month")
            return .object(["id": .string(group.id.uuidString), "name": string(Self.privateName(group.name)),
                            "keys": .array(group.members.map { .string($0.string) }), "whenCollapsed": .bool(group.showsWhenCollapsed),
                            "total": totalObject(value)])
        }
        return CommandEngine.answer(args, .object(["total": totalObject(total), "groups": .array(groups)]),
                                    lines.joined(separator: "\n") + "\n")
    }

    private var totalLines: [KeyLine] {
        state.keys.filter { $0.ref.provider != .openRouter || state.sources.openRouter.source != .notLoaded }.map(\.line)
    }

    private func totalObject(_ total: SpendTotal) -> CommandValue {
        let unread = total.keys == 0 && total.unread > 0
        return .object(["today": .money(unread ? nil : total.today), "week": .money(unread ? nil : total.week),
                        "month": .money(unread ? nil : total.month), "currency": .string("USD"),
                        "complete": .bool(!total.isPartial && total.missing == 0 && total.off == 0),
                        "unread": .int(total.unread), "missing": .int(total.missing), "off": .int(total.off), "stale": .bool(total.stale)])
    }

    private func moneyText(_ amount: Double?) -> String {
        amount.map { "USD " + CommandValue.money($0).text } ?? "unread"
    }

    func rules() -> CommandAnswer {
        var lines = running ? [] : [closedLine]
        if state.rules.isEmpty { lines.append("No spend rules.") }
        for rule in state.rules {
            let subject = rule.kind == .balance ? "Balance" : Self.ruleScope(rule.scope).text
            let when = rule.kind == .spend ? " over" : " below"
            lines.append("\(rule.id.uuidString) · \(subject)\(when) \(CommandValue.money(rule.threshold).text) \(rule.unit.rawValue) · \(rule.enabled ? "on" : "off")")
        }
        return CommandEngine.answer(args, .array(state.rules.map(Self.ruleObject)), lines.joined(separator: "\n") + "\n")
    }

    static func ruleScope(_ scope: SpendRule.Scope) -> CommandValue {
        switch scope {
        case .allKeys: return .string("all")
        case .eachKey: return .string("each")
        case .key(let id): return .string(KeyRef(.openRouter, id).string)
        }
    }

    static func ruleObject(_ rule: SpendRule) -> CommandValue {
        .object(["id": .string(rule.id.uuidString), "enabled": .bool(rule.enabled),
                 "kind": .string(rule.kind == .capRemaining ? "cap-remaining" : rule.kind.rawValue),
                 "scope": rule.kind == .balance ? .null : ruleScope(rule.scope),
                 "window": rule.kind == .spend ? .string(rule.window.rawValue) : .null,
                 "unit": .string(rule.unit.rawValue), "amount": .money(rule.threshold),
                 "level": .string(rule.level == .warning ? "warning" : "critical")])
    }

    func settings() throws -> CommandAnswer {
        if args.action == "path" {
            return CommandEngine.answer(args, .object(["path": string(state.settingsPath)]),
                                        (state.settingsPath ?? "Settings path is unavailable.") + "\n")
        }
        let entries = try args.words.first.map { [try CommandEngine.setting($0, in: state)] }
            ?? CommandSettings.entries.filter { $0.value(state) != nil }
        if args.action == "get", let entry = entries.first, let value = entry.value(state) {
            return CommandEngine.answer(args, .object([entry.key: value]), value.text + "\n")
        }

        var fields: [String: CommandValue] = [:]
        var lines: [String] = []
        var group: Substring?
        for entry in entries {
            guard let value = entry.value(state) else { continue }
            let heading = entry.key.prefix(while: { $0 != "." })
            if group != heading {
                if group != nil { lines.append("") }
                lines.append(String(heading))
                group = heading
            }
            if args.action == "describe" {
                fields[entry.key] = .object(["value": value, "default": entry.defaultValue, "allowed": entry.allowed.json,
                                             "type": .string(entry.allowed.type), "help": .string(entry.help), "protected": .string(entry.protection.rawValue)])
                lines.append("\(entry.key) = \(value.text) (default \(entry.defaultValue.text), protected \(entry.protection.rawValue))")
                lines.append("  \(entry.help) Allowed: \(entry.allowed.json.text)")
            } else {
                fields[entry.key] = value
                lines.append("\(entry.key) = \(value.text)" + (value == entry.defaultValue ? "" : " *"))
            }
        }
        return CommandEngine.answer(args, .object(fields), lines.joined(separator: "\n") + "\n")
    }

    private func settingOn(_ key: String) -> Bool {
        state.settings[key]?.bool ?? CommandSettings.entries.first(where: { $0.key == key })?.defaultValue.bool ?? false
    }

    private func samples(_ account: CommandState.Profile) -> [UsageSample] {
        history.filter { $0.id == account.id && $0.t.isFinite }.sorted { $0.t < $1.t }
    }

    private var closedLine: String {
        "Agents Monitor is closed. Saved \(Self.duration(Self.seconds(max(0, now.timeIntervalSince(state.savedAt))))) ago."
    }

    private func roomLine(_ room: Room) -> String {
        let amount = room.percent.map { "\($0)% room" }
        if let why = room.why { return amount.map { "\($0) (\(why))" } ?? why }
        return amount ?? "unknown"
    }

    private func relative(_ date: Date) -> String {
        let span = date.timeIntervalSince(now)
        return span > 0 ? "in " + Self.duration(Self.seconds(span)) : Self.duration(Self.seconds(-span)) + " ago"
    }

    private static func ageLabel(_ seconds: Int) -> String {
        seconds < 0 ? "timestamp \(duration(seconds == Int.min ? Int.max : -seconds)) ahead" : "\(duration(seconds)) old"
    }

    private static func seconds(_ value: Double) -> Int { Int(exactly: value.rounded(.towardZero)) ?? Int.max }

    private static func duration(_ seconds: Int) -> String {
        let days = seconds / 86_400, hours = seconds / 3_600 % 24, minutes = seconds / 60 % 60
        if days > 0 { return "\(days) d" + (hours > 0 ? " \(hours) h" : "") }
        if hours > 0 { return "\(hours) h" + (minutes > 0 ? " \(minutes) min" : "") }
        return minutes > 0 ? "\(minutes) min" : "\(seconds) s"
    }

    private func string(_ value: String?) -> CommandValue { value.map(CommandValue.string) ?? .null }
    private func number(_ value: Int?) -> CommandValue { value.map(CommandValue.int) ?? .null }

    static func privateName(_ text: String?) -> String? {
        text.map { $0.contains("@") ? "(address hidden)" : commandClean($0) }
    }
}
