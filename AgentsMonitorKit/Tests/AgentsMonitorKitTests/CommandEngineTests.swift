import Foundation
import XCTest
@testable import AgentsMonitorKit

final class CommandEngineTests: XCTestCase {
    func testLocalParsingAndFiles() {
        XCTAssertEqual(CommandEngine.local(["room", "--min=25", "--min", "26"])?.exit, 2)
        XCTAssertEqual(CommandEngine.local(["settings", "reset", "--all"])?.exit, 2)
        XCTAssertNil(CommandEngine.local(["accounts", "show", "--", "--named"]))
        XCTAssertEqual(CommandEngine.local(["room", "--help"])?.exit, 0)
        XCTAssertEqual(CommandEngine.inputFile(["settings", "import", "--dry-run", "-"]), "-")
        XCTAssertEqual(CommandEngine.outputFile(["settings", "export", "account file.json"]), "account file.json")
        XCTAssertNil(CommandEngine.outputFile(["settings", "export", "account file.json", "--dry-run"]))
        XCTAssertFalse(CommandEngine.needsApp(["room"]))
        XCTAssertTrue(CommandEngine.needsApp(["settings", "set", "alerts.enabled", "off"]))
    }

    @MainActor
    func testClosedRoomAndStateVersion() async throws {
        let state = CommandState(version: "1.0", savedAt: Vectors.now)
        let bytes = try state.encode()
        XCTAssertEqual(try CommandState.decode(bytes), state)
        XCTAssertThrowsError(try CommandState.decode(Data(#"{"v":2}"#.utf8)))
        let room = await CommandEngine.run(CommandCall(args: ["room", "--json"], folder: "/fixture"),
                                           state: state, history: [], now: Vectors.now, home: "/fixture")
        XCTAssertEqual(room, CommandAnswer(out: "{\n  \"other\": [],\n  \"usable\": []\n}\n"))
        let change = await CommandEngine.run(CommandCall(args: ["refresh"], folder: "/fixture"),
                                             state: state, history: [], now: Vectors.now, home: "/fixture")
        XCTAssertEqual(change.exit, 3)
    }

    func testSettingsCoverageAndOldDefault() throws {
        func fields<T>(_ value: T) -> Set<String> {
            Set(Mirror(reflecting: value).children.compactMap(\.label).map { "\(T.self).\($0)" })
        }
        let stored = fields(Settings()).union(fields(OpenRouterSettings())).union(fields(Look()))
            .union(fields(Account(name: "Fixture", kind: .remote))).union(fields(SpendRule()))
            .union(fields(SpendGroup(name: "Fixture"))).union(fields(KeyPrefs()))
        XCTAssertEqual(stored, CommandSettings.covers.union(CommandSettings.notSettings))
        XCTAssertFalse(try JSONDecoder().decode(Settings.self, from: Data("{}".utf8)).commandsMayChangeProtected)
    }
}

extension CommandEngineTests {
    @MainActor
    func testLiveStateAndAnswersHideSecrets() async throws {
        try await withStore { store, folder in
            let now = commandVectorNow
            let email = "local-address@example.invalid"
            let otherEmail = "known-address@example.invalid"
            let outsidePath = "/fixture-private/location-marker"
            let markers = ["default-topic-marker", "account-topic-marker", "key-topic-marker",
                           "server-user-marker", "server-password-marker", "server-route-marker",
                           "router-hint-marker", "router-fresh-hint-marker", "anthropic-hint-marker",
                           "sample-access-marker", "sample-fallback-marker"]
            var account = Account(id: Vectors.work, name: email, kind: .local(configDirPath: outsidePath))
            account.ntfyTopicOverride = markers[1]
            account.loginEmail = otherEmail
            store.accounts = [account]
            store.settings.ntfyDefaultTopic = markers[0]
            store.settings.openRouter.ntfyTopicOverride = markers[2]
            store.settings.ntfyServer = "https://\(markers[3]):\(markers[4])@alerts.example.invalid/\(markers[5])"
            store.openRouterKeys = [.init(id: "fake-key-id", source: .managed, lastLabel: markers[6])]
            var key = OpenRouterKeyUsage(id: "fake-key-id", name: "Service name\u{1b}\nNew line", label: markers[7])
            key.error = "Can't read \(markers[7]) or \(markers[2])."
            store.setOpenRouterStateForTesting(.ok(.init(keys: [key], fetchedAt: now)))
            store.anthropicSpend = .ok(.init(keys: [
                .init(id: "api-fixture-id", name: "Another server name", hint: markers[8],
                      actualUSD: 0, estimatedUSD: 0, active: true)
            ], costThrough: now, usageThrough: nil, fetchedAt: now))
            var snapshot = commandSnapshot(at: now, kind: "other\u{1b}\nbucket", model: "Test\u{07} model\nNext line")
            snapshot.plan = "Plan\r\nNext line"
            snapshot.notes = ["Note with \(otherEmail)", "Note with \(markers[8])", "Folder \(outsidePath)"]
            store.states[account.id] = .stale(snapshot, error: "An error from outside\u{07}\nNext line")
            let host = StoreCommandHost(store: store, version: "1.0", home: folder.path, now: { now },
                                        secretPresence: { _ in true })
            let state = host.state()
            let stateData = try state.encode()
            let serialized = String(decoding: stateData, as: UTF8.self)
            XCTAssertTrue(serialized.contains(email))
            XCTAssertTrue(serialized.contains(otherEmail))
            XCTAssertEqual(try CommandState.decode(stateData), state)
            for marker in markers + [outsidePath] { XCTAssertFalse(serialized.contains(marker), marker) }
            XCTAssertEqual(state.settings["alerts.ntfyToken"], .secret(true))
            XCTAssertEqual(state.settings["alerts.ntfyFallback"], .secret(true))
            XCTAssertEqual(state.settings["alerts.ntfyServer"], .string("https://alerts.example.invalid"))
            XCTAssertEqual(state.accounts[0].ownNtfyTopic, true)

            var answers = ""
            for args in [["status"], ["room", "--json"], ["accounts"], ["accounts", "show", "AAAA", "--json"],
                         ["settings", "list", "--json"], ["keys", "--json"], ["alerts"], ["settings", "export", "-"],
                         ["accounts", "rename", "aaaa", "new-address@example.invalid", "--dry-run", "--json"]] {
                let call = CommandCall(args: args, folder: folder.path)
                let answer = await CommandEngine.run(call, state: state, history: [], now: now, home: folder.path, host: host)
                XCTAssertEqual(answer.exit, 0, answer.err)
                answers += answer.out + answer.err
            }
            for marker in markers + [email, otherEmail, outsidePath, "new-address@example.invalid"] {
                XCTAssertFalse(answers.contains(marker), marker)
            }
            XCTAssertTrue(answers.contains(CommandText.outsideNotice))
            XCTAssertTrue(answers.contains("\n| An error from outside\n| Next line\n"))
            XCTAssertFalse(answers.contains("\u{07}"))

            let emails = await CommandEngine.run(CommandCall(args: ["accounts", "show", "AAAA", "--json", "--emails"], folder: folder.path),
                                                 state: state, history: [], now: now, home: folder.path, host: host)
            XCTAssertTrue(emails.out.contains(email))
            XCTAssertTrue(emails.out.contains(otherEmail))
            XCTAssertEqual(emails.out.components(separatedBy: otherEmail).count, 2, "Email only appears in its explicit field.")
        }
    }

    @MainActor
    func testCommandImportSavesUndoWithoutPollingOrChangingPermission() async throws {
        let answered = Flag()
        try await withStore(mayRead: answered) { store, folder in
            let now = commandVectorNow
            let nextID = Vectors.personal
            store.settings.commandsMayChangeProtected = true
            store.lastRefresh = now.addingTimeInterval(-321)
            var settings = Settings()
            settings.commandsMayChangeProtected = false
            settings.pollSeconds = 60
            settings.thresholds.warning = 86
            let portable = Account(name: "Portable", kind: .local(configDirPath: folder.appendingPathComponent(".claude-fixture").path))
            let export = try AccountFile.export(accounts: [portable], settings: settings, home: folder.path,
                                                folderFacts: [".claude-fixture": .missing])
            XCTAssertFalse(export.text.contains("commandsMayChangeProtected"))
            let host = StoreCommandHost(store: store, version: "1.0", home: folder.path, now: { now })
            let args = ["settings", "import", "-", "--yes", "--json"]
            let command = CommandEngine(makeID: { nextID })
            let answer = await command.run(CommandCall(args: args, input: export.text, folder: folder.path),
                                           state: host.state(), history: [], now: now, home: folder.path, host: host)
            XCTAssertEqual(answer.exit, 0, answer.err)
            XCTAssertTrue(answer.out.contains("Undo Import"))
            XCTAssertEqual(store.accounts.map(\.id), [nextID])
            XCTAssertEqual(store.settings.pollSeconds, 60)
            XCTAssertEqual(store.settings.thresholds.warning, 86)
            XCTAssertTrue(store.settings.commandsMayChangeProtected)
            XCTAssertTrue(store.canUndoAccountImport)
            XCTAssertEqual(store.lastRefresh, now.addingTimeInterval(-321))
            XCTAssertFalse(store.isRefreshing)
            // The app checks the added account by itself, after the answer. It must end here, not inside the next test.
            answered.value = true
            await host.requestRefresh().value

            let plan = try host.planImport(AccountFile.read(export.data), choices: .init(takeSettings: true))
            store.settings.commandsMayChangeProtected = false
            XCTAssertThrowsError(try host.applyImport(plan, makeID: { nextID })) {
                XCTAssertEqual($0 as? AccountFileError, .stale)
            }
        }
    }

    @MainActor
    func testUsedUpExtraCreditsDoNotHideRoomButAWorkspaceLimitDoes() throws {
        let now = commandVectorNow
        let base = #"{"rate_limit":{"primary_window":{"used_percent":25,"limit_window_seconds":18000}}"#
        func projectedReason(_ extra: String) throws -> String? {
            let payload = Data((base + "," + extra + "}").utf8)
            let snapshot = try UsageSnapshot.decodeCodex(payload, fetchedAt: now)
            let account = Account(name: "Fixture", kind: .remote, provider: .codex)
            var profile = CommandState.Profile(account: account, home: "/fixture")
            profile.state = .ok
            profile.numbers = .init(snapshot)
            let state = CommandState(version: "1.0", savedAt: now)
            let reader = CommandReaders(state: state, args: try CommandArguments(["room"]), history: [], now: now, running: true)
            return reader.room(profile).why
        }
        XCTAssertNil(try projectedReason(#""credits":{"has_credits":false,"overage_limit_reached":false}"#))
        // Extra credits come after the plan's own windows: used up, the plan still has room.
        XCTAssertNil(try projectedReason(#""credits":{"has_credits":true,"balance":"0","overage_limit_reached":true}"#))
        XCTAssertEqual(try projectedReason(#""spend_control":{"reached":true,"individual_limit":{"used_percent":40}}"#), "workspace-limit")
    }

    func testClaudeExtraUsageOutOfCreditsLeavesThePlansRoom() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "usage_extra_out_of_credits", withExtension: "json", subdirectory: "Fixtures"))
        let numbers = CommandState.Numbers(try UsageSnapshot.decode(Data(contentsOf: url)))
        XCTAssertFalse(numbers.workspaceBlocked)
    }

    @MainActor
    func testHistoryPointLimitAndBuckets() async throws {
        let now = commandVectorNow
        let account = Account(id: Vectors.work, name: "Fixture", kind: .remote)
        var state = CommandState(version: "1.0", savedAt: now)
        state.accounts = [.init(account: account, home: "/fixture")]
        let epoch = floor(now.timeIntervalSince1970 / 3_600) * 3_600
        let snapshot = commandSnapshot(at: now, used: 1)
        var history = (0..<5_000).map {
            UsageSample(account: account.id, snapshot: snapshot, at: Date(timeIntervalSince1970: epoch - Double($0 + 1)))
        }
        let raw = CommandCall(args: ["history", "AAAA", "--json"], folder: "/fixture")
        let maxPoints = await CommandEngine.run(raw, state: state, history: history, now: now, home: "/fixture")
        XCTAssertEqual(maxPoints.exit, 0)
        let top = commandSnapshot(at: now, used: 95)
        history.append(UsageSample(account: account.id, snapshot: top, at: Date(timeIntervalSince1970: epoch - 400)))
        let refused = await CommandEngine.run(raw, state: state, history: history, now: now, home: "/fixture")
        XCTAssertEqual(refused.exit, 1)
        XCTAssertTrue(refused.err.contains("5,000"))
        let bucketed = await CommandEngine.run(CommandCall(args: raw.args + ["--every", "hour"], folder: raw.folder),
                                               state: state, history: history, now: now, home: "/fixture")
        let output = try XCTUnwrap(try Vectors.json(Data(bucketed.out.utf8)) as? VectorJSON)
        let series = try XCTUnwrap(output["series"] as? [VectorJSON])
        let points = try XCTUnwrap(series.first?["points"] as? [[Any]])
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points.last?.last as? Int, 95)
        XCTAssertEqual(points.last?.first as? String, CommandValue.date(Date(timeIntervalSince1970: epoch - 3_600)).string)
    }

    @MainActor
    /// Through the app's own entry: the pace, the alert lines and the IDs as they are.
    func testRoomAndAlertsAsTheAppJudgesThem() async throws {
        try await withStore { store, root in
            let now = Date(), reset = now.addingTimeInterval(3 * 3600)
            func session(_ percent: Int, _ severity: Severity = .normal) -> LimitInfo {
                LimitInfo(kind: "session", group: nil, percent: percent, severity: severity, resetsAt: reset, modelDisplayName: nil, isActive: true)
            }
            let work = Account(name: "Work", kind: .remote), other = Account(name: "Other", kind: .local(configDirPath: root.path), provider: .codex)
            store.setAccounts([work, other])
            store.states[work.id] = .ok(UsageSnapshot(limits: [session(50)], spend: nil, fetchedAt: now))
            store.states[other.id] = .ok(UsageSnapshot(limits: [session(85, .warning)], spend: nil, fetchedAt: now))
            store.history[work.id] = [30, 40, 50].enumerated().map { index, percent in
                UsageSample(account: work.id, snapshot: UsageSnapshot(limits: [session(percent)], spend: nil), at: now.addingTimeInterval(Double(index - 2) * 1200))
            }
            store.settings.thresholds = .init(warning: 90, critical: 95)
            store.openRouterKeys = ["bad\nline", "good-1"].map { OpenRouterKeyConfig(id: $0, source: .managed) }
            let host = StoreCommandHost(store: store, version: "1", home: root.path)
            func ask(_ args: String...) async throws -> Any {
                let answer = await CommandEngine.answer(CommandCall(args: args + ["--json"], input: nil, folder: root.path),
                                                        history: root.appendingPathComponent("none"), home: root.path, host: host)
                XCTAssertEqual(answer.exit, 0, answer.err)
                return try JSONSerialization.jsonObject(with: Data(answer.out.utf8))
            }
            let room = try await ask("room") as? [String: Any]
            let first = try XCTUnwrap((room?["usable"] as? [[String: Any]])?.first)
            XCTAssertEqual(first["name"] as? String, "Work")
            XCTAssertNotNil(first["fullAt"] as? String, "60% an hour is full before the reset")
            let alerts = try await ask("alerts") as? [String: Any]
            XCTAssertEqual((alerts?["limits"] as? [Any])?.count, 0, "85% is under the user's 90%")
            let keys = (try await ask("keys") as? [String: Any])?["keys"] as? [[String: Any]]
            XCTAssertEqual(keys?.compactMap { $0["ref"] as? String }, ["or:good-1"])
            _ = try await ask("settings", "set", "app.pollSeconds", "180")
            XCTAssertEqual(store.openRouterKeys.map(\.id), ["bad\nline", "good-1"], "a change keeps the key no command shows")
        }
    }

    func testASettingGivenTwiceIsWrongUsageAlsoWithTheAppClosed() {
        for args in [["settings", "set", "app.pollSeconds", "60", "APP.POLLSECONDS", "180"], ["settings", "reset", "app.pollSeconds", "app.pollSeconds"]] {
            XCTAssertEqual(CommandEngine.local(args)?.exit, CommandExit.usage)
        }
    }

    /// A command can change a total or a new key while its editor is open, or its notice is up.
    @MainActor
    func testCommandsAndOpenEditorsKeepEachOthersChanges() async throws {
        try await withStore { store, root in
            let keys = ["a", "b", "c"].map { KeyRef(.openRouter, $0) }
            store.openRouterKeys = keys.map { OpenRouterKeyConfig(id: $0.id, source: .managed, placement: .hidden) }
            store.keyMemory.newHidden = Array(keys[0...1])
            let opened = SpendGroup(name: "Total", members: [keys[0]])
            store.spendGroups = [opened]
            let host = StoreCommandHost(store: store, version: "1", home: root.path)
            for args in [["totals", "edit", "Total", "--keys", "or:a,or:b"], ["keys", "set", "or:a", "--show-in", "panel"]] {
                let answer = await CommandEngine.answer(CommandCall(args: args, input: nil, folder: root.path),
                                                        history: root.appendingPathComponent("none"), home: root.path, host: host)
                XCTAssertEqual(answer.exit, 0, answer.err)
            }
            XCTAssertEqual(store.keyMemory.newHidden, [keys[1]], "a key put somewhere is no longer new")
            store.setSpendGroupMembers(opened.id, [keys[0], keys[2]], editedFrom: opened.members)
            XCTAssertEqual(store.spendGroups[0].members, [keys[0], keys[2], keys[1]], "the command's key stays")
            store.setSpendGroupMembers(opened.id, [keys[0], keys[1]], editedFrom: [keys[0], keys[1], keys[2]])
            XCTAssertEqual(store.spendGroups[0].members, [keys[0], keys[1]])
        }
    }

    /// What sends outside the app, or installs, is the user's to allow: also when it is turned on, and also as a rule for later.
    @MainActor
    func testNothingThatSendsOrInstallsStartsWithoutTheUsersLeave() async throws {
        try await withStore { store, root in
            let off = SpendRule(enabled: false)
            store.spendRules = [off]
            store.settings.alertsEnabled = false
            (store.settings.warningAlerts, store.settings.criticalAlerts, store.settings.extraUsageAlerts) = (false, false, false)
            store.settings.openRouter.ntfyEnabled = false
            var switched = false
            let host = StoreCommandHost(store: store, version: "1", home: root.path, appSwitch: { $0 == .updateInstall ? false : nil },
                                        setAppSwitch: { _, _ in switched = true })
            let before = (store.settings, store.spendRules)
            for args in [["settings", "set", "alerts.enabled", "on"], ["settings", "set", "alerts.warning", "on"],
                         ["settings", "set", "alerts.critical", "on"], ["settings", "set", "alerts.extraUsage", "on"],
                         ["settings", "set", "alerts.warningPercent", "1"], ["settings", "set", "alerts.criticalPercent", "91"],
                         ["settings", "set", "keys.ntfyAlerts", "on"], ["settings", "set", "app.updateInstall", "on"],
                         ["rules", "add", "--amount", "9"], ["rules", "enable", off.id.uuidString]] {
                let answer = await CommandEngine.answer(CommandCall(args: args + ["--json"], input: nil, folder: root.path),
                                                        history: root.appendingPathComponent("none"), home: root.path, host: host)
                XCTAssertEqual(answer.exit, 1, args.joined(separator: " "))
                XCTAssertTrue(answer.err.contains("\"code\":\"protected\""), "\(args.joined(separator: " ")): \(answer.err)")
            }
            XCTAssertEqual(store.settings, before.0)
            XCTAssertEqual(store.spendRules, before.1)
            XCTAssertFalse(switched)
        }
    }

    /// A right guess and a wrong one get the same answer: nothing a command takes is compared with a secret.
    @MainActor
    func testNoAnswerTellsARightSecretFromAWrongOne() async throws {
        func answers(_ guess: String) async throws -> [CommandAnswer] {
            var result: [CommandAnswer] = []
            try await withStore { store, root in
                let account = Account(id: Vectors.work, name: "Work", kind: .remote)
                store.setAccounts([account])
                store.settings.ntfyDefaultTopic = "topic-right"
                store.openRouterKeys = [OpenRouterKeyConfig(id: "key-1", source: .managed, lastLabel: "topic-right")]
                store.settings.commandsMayChangeProtected = true
                let host = StoreCommandHost(store: store, version: "1", home: root.path, now: { Vectors.now }, secretPresence: { _ in true })
                for args in [["settings", "set", "alerts.ntfyTopic", guess], ["settings", "set", "alerts.ntfyToken", guess],
                             ["settings", "set", "alerts.ntfyFallback", guess], ["accounts", "show", guess], ["keys", "rename", guess, "X"],
                             ["accounts", "rename", "Work", guess], ["accounts", "list"], ["keys", "rename", "or:key-1", guess], ["keys", "list"],
                             ["totals", "add", guess], ["alerts"]] {
                    let answer = await CommandEngine.answer(CommandCall(args: args, input: nil, folder: root.path),
                                                            history: root.appendingPathComponent("none"), home: root.path, host: host)
                    result.append(CommandAnswer(out: answer.out.replacingOccurrences(of: guess, with: "GUESS")
                        .replacingOccurrences(of: "totals\\.[0-9A-F-]+", with: "totals.ID", options: .regularExpression),
                        err: answer.err.replacingOccurrences(of: guess, with: "GUESS"), exit: answer.exit))
                }
            }
            return result
        }
        let right = try await answers("topic-right"), wrong = try await answers("topic-wrong")
        XCTAssertEqual(right, wrong)
    }

    @MainActor
    private func withStore(mayRead: Flag = Flag(), _ run: (AppStore, URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("commands-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = folder.appendingPathComponent("command-tests").path
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let items = LoginItems(read: { _ in
            if !mayRead.value { XCTFail("A command reader must never read a saved credential.") }
            throw CredentialError.notFound
        }, write: { _, _ in XCTFail("A command must never write a credential.") },
           delete: { _ in XCTFail("A command must never delete a credential."); return false },
           exists: { _ in false })
        let store = AppStore(defaults: defaults, credentialStore: CredentialStore(items: items),
                             accountImportBackupFolder: folder.appendingPathComponent("backups"),
                             accountImportRefresh: { _ in XCTFail("Command imports must not call the sheet's refresh.") })
        try await run(store, folder)
    }
}

/// Set once, on the main actor, before the reads it allows.
private final class Flag: @unchecked Sendable { var value = false }
