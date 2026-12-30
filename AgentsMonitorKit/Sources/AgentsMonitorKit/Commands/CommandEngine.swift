import Foundation

public struct CommandEngine {
    let makeID: () -> UUID

    public init(makeID: @escaping () -> UUID = UUID.init) { self.makeID = makeID }

    public static func local(_ args: [String], version: String? = nil) -> CommandAnswer? {
        do {
            let command = try CommandArguments(args)
            if command.verb == "version" { return CommandAnswer(out: "agents-monitor \(version ?? "(development build)")\n") }
            if command.help { return CommandAnswer(out: command.helpText + "\n") }
            return nil
        } catch let error as CommandFailure { return error.answer(json: CommandArguments.wantsJSON(args)) }
        catch { return CommandFailure.usage("Use --help.").answer(json: CommandArguments.wantsJSON(args)) }
    }

    public static func needsApp(_ args: [String]) -> Bool {
        guard let command = try? CommandArguments(args), !command.help else { return false }
        return command.needsApp
    }

    public static func inputFile(_ args: [String]) -> String? { file(args, action: "import") }
    public static func outputFile(_ args: [String]) -> String? { file(args, action: "export") }

    /// For the running app. The history file is read only when a command asks for it, away from the main thread.
    public static func answer(_ call: CommandCall, history: URL, home: String, host: CommandHost) async -> CommandAnswer {
        let samples = await samples(call, history: history)
        return await run(call, state: nil, history: samples, now: Date(), home: home, host: host)
    }

    static func samples(_ call: CommandCall, history: URL) async -> [UsageSample] {
        guard call.args.first.map(AccountFile.asciiFold) == "history" else { return [] }
        return await Task.detached {
            UsageHistory(url: history).load(since: Date().addingTimeInterval(-Double(UsageHistory.keepDays) * 86400))
        }.value
    }

    private static func file(_ args: [String], action: String) -> String? {
        guard let command = try? CommandArguments(args), !command.help,
              command.verb == "settings", command.action == action,
              action != "export" || !command.has("dry-run") else { return nil }
        return command.words.first
    }

    @MainActor
    public static func run(_ call: CommandCall, state: CommandState?, history: [UsageSample], now: Date, home: String,
                           host: CommandHost? = nil) async -> CommandAnswer {
        await Self().run(call, state: state, history: history, now: now, home: home, host: host)
    }

    @MainActor
    public func run(_ call: CommandCall, state: CommandState?, history: [UsageSample], now: Date, home: String,
                    host: CommandHost? = nil) async -> CommandAnswer {
        let json = CommandArguments.wantsJSON(call.args)
        guard call.v == CommandCall.version else {
            return CommandFailure.failed("Restart Agents Monitor.").answer(json: json)
        }
        if let answer = Self.local(call.args, version: state?.version) { return answer }
        do {
            let args = try CommandArguments(call.args)
            if args.needsApp, host == nil {
                throw CommandFailure(code: "not-running", message: "Agents Monitor is not running. Open it and try again.", exit: CommandExit.notRunning)
            }
            guard let state = state ?? host?.state(), state.v == CommandState.fileVersion else {
                throw CommandFailure(code: "not-running", message: "Open Agents Monitor once and try again.", exit: CommandExit.notRunning)
            }
            if args.needsApp, let host {
                guard state.matches(host.state()) else { throw CommandFailure.changed }
                switch args.verb {
                case "refresh": return await refresh(args, state: state, now: now, host: host)
                case "settings" where args.action == "export":
                    return CommandAnswer(out: try host.exportAccounts())
                case "settings" where args.action == "import":
                    return try importSettings(args, input: call.input, state: state, home: home, host: host)
                default:
                    var edit = CommandEdit(state: state)
                    switch args.verb {
                    case "settings": try edit.settings(args)
                    case "accounts": try await edit.accounts(args, folder: call.folder, home: home, host: host, makeID: makeID)
                    case "keys": try edit.keys(args)
                    case "totals": try edit.totals(args, makeID: makeID)
                    case "rules": try edit.rules(args, makeID: makeID)
                    default: throw CommandFailure.usage("Use --help.")
                    }
                    guard state.matches(host.state()) else { throw CommandFailure.changed }
                    try edit.checkProtection(dryRun: args.has("dry-run"))
                    if !args.has("dry-run"), edit.state != state {
                        try await host.commit(CommandChange(before: state, after: edit.state, additions: edit.additions))
                        if !edit.additions.isEmpty { _ = host.requestRefresh() }
                    }
                    return edit.answer(args)
                }
            }
            let samples = history.isEmpty ? host?.recentSamples() ?? [] : history
            let view = CommandReaders(state: state, args: args, history: samples, now: now, running: host != nil)
            switch args.verb {
            case "status": return view.status()
            case "room": return try view.room()
            case "accounts": return try view.accounts()
            case "history": return try view.historyAnswer()
            case "alerts": return view.alerts()
            case "keys": return view.keys()
            case "totals": return view.totals()
            case "rules": return view.rules()
            case "settings": return try view.settings()
            default: throw CommandFailure.usage("Use --help.")
            }
        } catch let error as CommandFailure { return error.answer(json: json) }
        catch let error as AccountFileError { return Self.importFailure(error).answer(json: json) }
        catch { return CommandFailure.failed("The command could not be completed.").answer(json: json) }
    }

    static func importFailure(_ error: AccountFileError) -> CommandFailure {
        switch error {
        case .busy: return CommandFailure(code: "busy", message: error.errorDescription ?? "Import is busy.")
        case .backup, .save, .write, .stale, .noUndo:
            return .failed(error.errorDescription ?? "The account file could not be saved.")
        default: return .invalid(error.errorDescription ?? "The account file is invalid.")
        }
    }

    @MainActor
    private func refresh(_ args: CommandArguments, state: CommandState, now: Date, host: CommandHost) async -> CommandAnswer {
        let allPaused = !state.accounts.isEmpty && state.accounts.allSatisfy { $0.retryAt.map { $0 > now } == true }
            && state.keys.isEmpty && !state.managementKeySet
            && state.sources.anthropic == .off && state.settings["keys.anthropicConnected"] != .secret(true)
        var reason: String?
        if state.refreshing { reason = "already-running" }
        else if let last = state.lastAt, isWithin(AppStore.minRefreshInterval, of: last, now: now) { reason = "just-checked" }
        else if allPaused { reason = "all-paused" }
        else { reason = nil }

        if !args.has("dry-run"), reason == nil {
            let task = host.requestRefresh()
            if args.has("wait") {
                await waitAtMost(90, for: task)
                if host.state().refreshing { reason = "still-checking" }
            }
        } else if !args.has("dry-run"), reason == "already-running", args.has("wait") {
            let deadline = ContinuousClock.now + .seconds(90)
            while host.state().refreshing && ContinuousClock.now < deadline && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if host.state().refreshing { reason = "still-checking" }
        }
        let started = !args.has("dry-run") && (reason == nil || (reason == "still-checking" && !state.refreshing))
        let last = args.has("wait") && !args.has("dry-run") ? host.state().lastAt : state.lastAt
        let result: CommandValue = .object(["started": .bool(started),
                                            "reason": reason.map(CommandValue.string) ?? .null, "lastAt": .date(last)])
        let text: String
        switch reason {
        case "just-checked": text = "Just checked."
        case "already-running": text = "A check is already running."
        case "still-checking": text = "The check is not finished yet."
        case "all-paused": text = "All accounts are paused."
        default: text = args.has("dry-run") ? "Would request a check." : "Check requested."
        }
        return Self.answer(args, result, text + "\n")
    }

    static func answer(_ args: CommandArguments, _ value: CommandValue, _ text: @autoclosure () -> String) -> CommandAnswer {
        CommandAnswer(out: args.json ? value.json() + "\n" : text())
    }

    static func match<T>(_ token: String, in items: [T], noun: String, id: (T) -> String,
                         name: (T) -> String?, shown: (T) -> String) throws -> T {
        let key = AccountFile.asciiFold(token)
        let exact = items.filter { AccountFile.asciiFold(id($0)) == key }
        if exact.count == 1 { return exact[0] }
        let matches = items.filter {
            name($0).map(AccountFile.asciiFold) == key ||
                (key.utf8.count >= 4 && AccountFile.asciiFold(id($0)).hasPrefix(key))
        }
        guard matches.count == 1 else {
            if matches.isEmpty { throw CommandFailure(code: "unknown", message: "No matching \(noun).") }
            let choices = matches.map { "\(shown($0)) (\(id($0)))" }.joined(separator: ", ")
            throw CommandFailure(code: "ambiguous", message: "More than one \(noun) matches: \(choices).")
        }
        return matches[0]
    }

    static func accountIndex(_ token: String, in state: CommandState) throws -> CommandState.Profile {
        try match(token, in: state.accounts, noun: "account", id: { $0.id.uuidString },
                  name: { $0.name }, shown: { $0.privateName })
    }

    static func key(_ token: String, in state: CommandState) throws -> CommandState.Key {
        try match(token, in: state.keys, noun: "key", id: { $0.ref.string }, name: { $0.name },
                  shown: { CommandReaders.privateName($0.name) ?? "Key" })
    }

    static func setting(_ token: String, in state: CommandState) throws -> CommandSettings.Entry {
        let key = AccountFile.asciiFold(token)
        let available = CommandSettings.entries.filter { $0.value(state) != nil }
        if let entry = available.first(where: { AccountFile.asciiFold($0.key) == key }) { return entry }
        let nearest = available.min { distance(key, AccountFile.asciiFold($0.key)) < distance(key, AccountFile.asciiFold($1.key)) }
        let suggestion = nearest.map { " Did you mean \($0.key)?" } ?? ""
        throw CommandFailure(code: "unknown", message: "Unknown setting.\(suggestion)")
    }

    private static func distance(_ lhs: String, _ rhs: String) -> Int {
        let rhs = Array(rhs.utf8)
        var previous = Array(0...rhs.count)
        for (index, a) in lhs.utf8.prefix(256).enumerated() {
            var next = [index + 1]
            for (j, b) in rhs.enumerated() {
                next.append(min(next[j] + 1, previous[j + 1] + 1, previous[j] + (a == b ? 0 : 1)))
            }
            previous = next
        }
        return previous[rhs.count]
    }
}
