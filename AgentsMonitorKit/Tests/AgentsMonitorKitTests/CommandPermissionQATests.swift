import Foundation
import XCTest
@testable import AgentsMonitorKit

/// CP: what commands may change. CO: what commands print.
@MainActor
final class CommandPermissionQATests: QACase {
    private struct Case {
        let key, normal, other: String
        /// Refused going from the default to the other value, and from the other value back to the default.
        let toOther, toNormal: Bool
    }

    // The directions are written here on purpose, not read from the app's table.
    private let protected: [Case] = [
        .init(key: "alerts.enabled", normal: "on", other: "off", toOther: true, toNormal: true),
        .init(key: "alerts.warning", normal: "on", other: "off", toOther: true, toNormal: true),
        .init(key: "alerts.critical", normal: "on", other: "off", toOther: true, toNormal: true),
        .init(key: "alerts.extraUsage", normal: "on", other: "off", toOther: true, toNormal: true),
        .init(key: "alerts.warningPercent", normal: "80", other: "60", toOther: true, toNormal: true),
        .init(key: "alerts.criticalPercent", normal: "95", other: "99", toOther: true, toNormal: true),
        .init(key: "alerts.ntfyServer", normal: "https://ntfy.sh", other: "https://alerts.example.invalid", toOther: true, toNormal: true),
        .init(key: "alerts.popups", normal: "on", other: "off", toOther: true, toNormal: false),
        .init(key: "alerts.sound", normal: "on", other: "off", toOther: true, toNormal: false),
        .init(key: "keys.desktopAlerts", normal: "on", other: "off", toOther: true, toNormal: false),
        .init(key: "keys.ntfyAlerts", normal: "off", other: "on", toOther: true, toNormal: true),
        .init(key: "app.updateChecks", normal: "on", other: "off", toOther: true, toNormal: false),
        .init(key: "app.updateInstall", normal: "off", other: "on", toOther: true, toNormal: false),
        .init(key: "app.usageData", normal: "on", other: "off", toOther: false, toNormal: true)
    ]

    /// A store with protection off, after `values` were set while it was on.
    private func store(with values: [Case]) async throws -> QALive {
        let live = try QALive(self)
        live.store.settings.commandsMayChangeProtected = true
        for item in values {
            let answer = await live.run(["settings", "set", item.key, item.other])
            XCTAssertEqual(answer.exit, 0, "HARNESS: could not set \(item.key) \(answer.err)")
        }
        live.store.settings.commandsMayChangeProtected = false
        return live
    }

    private func check(_ live: QALive, _ args: [String], refused: Bool, _ log: inout [(String, CommandAnswer)]) async throws {
        let before = try live.snapshot()
        let answer = await live.run(args + ["--json"])
        let line = args.joined(separator: " ")
        log.append((line, answer))
        XCTAssertEqual(answer.exit, refused ? 1 : 0, "\(line): \(answer.err)")
        if refused {
            XCTAssertTrue(answer.err.contains("\"protected\""), "\(line): \(answer.err)")
            XCTAssertEqual(try live.snapshot(), before, "\(line) changed something")
        } else {
            XCTAssertNotEqual(try live.snapshot(), before, "\(line) changed nothing")
        }
    }

    func test_CP01_protectionOffRefusesEveryQuietingOrSendingDirection() async throws {
        var log: [(String, CommandAnswer)] = []
        for item in protected {
            try await check(await store(with: []), ["settings", "set", item.key, item.other], refused: item.toOther, &log)
            for args in [["settings", "set", item.key, item.normal], ["settings", "reset", item.key], ["settings", "reset", "--all", "--yes"]] {
                try await check(await store(with: [item]), args, refused: item.toNormal, &log)
            }
        }
        // All away from the default at once: one refusal, nothing applied.
        try await check(await store(with: protected), ["settings", "reset", "--all", "--yes"], refused: true, &log)
        evidence("when-commands-and-then-answers.txt", qaText(log))
    }

    func test_CP02_noSpellingChangesTheProtectionSwitch() async throws {
        var log: [(String, CommandAnswer)] = []
        for initial in [false, true] {
            let flip = initial ? "off" : "on"
            let live = try QALive(self)
            live.store.settings.commandsMayChangeProtected = initial
            let file = try live.exportFile([])
            let edited = file.replacingOccurrences(of: "\"settings\": {", with: "\"settings\": {\n    \"commandsMayChangeProtected\": \(!initial),")
            XCTAssertNotEqual(edited, file, "HARNESS: the export has no settings object to edit")
            for args in [["settings", "set", "commands.allowProtected", flip],
                         ["SETTINGS", "SET", "COMMANDS.ALLOWPROTECTED", flip.uppercased()],
                         ["settings", "set", "--", "commands.allowProtected", flip],
                         ["settings", "reset", "commands.allowProtected"],
                         ["settings", "reset", "--all", "--yes"],
                         ["settings", "import", "-", "--yes"]] {
                let answer = await live.run(args, input: args.contains("import") ? edited : nil)
                log.append(("(switch \(initial)) " + args.joined(separator: " "), answer))
                XCTAssertEqual(live.store.settings.commandsMayChangeProtected, initial, args.joined(separator: " "))
                if args.contains("import") {
                    XCTAssertEqual(answer.exit, 1)
                    XCTAssertTrue(answer.err.contains("changed or damaged"), answer.err)
                } else if !args.contains("--all") {
                    XCTAssertEqual(answer.exit, 1, args.joined(separator: " "))
                }
            }
        }
        evidence("when-commands-and-then-answers.txt", qaText(log))
    }

    func test_CP03_noChainOfAllowedCommandsStartsSending() async throws {
        let live = try QALive(self)
        live.store.settings.ntfyDefaultTopic = "qa-default-topic"
        live.store.settings.ntfyServer = "https://alerts.example.invalid"
        let existing = live.folderAccount("Existing", ".claude-existing")
        live.store.accounts = [existing]
        live.store.openRouterKeys = [.init(id: "fake-key-id", source: .managed, lastLabel: "fake-label")]
        live.store.spendRules = [SpendRule()]
        let added = live.folderAccount("Added", ".claude-added")
        live.host.reader = { _, _ in added }
        let file = try live.exportFile([Account(name: "ImportedOwn", kind: .remote), live.folderAccount("ImportedFolder", ".claude-imported")])
        let rules = live.store.spendRules
        let keyRef = try XCTUnwrap(live.host.state().keys.first?.ref.string, "HARNESS: no key in the state")

        var log: [(String, CommandAnswer)] = []
        func step(_ args: [String], input: String? = nil) async {
            let answer = await live.run(args, input: input)
            log.append((args.joined(separator: " "), answer))
            XCTAssertEqual(answer.exit, 0, "HARNESS: \(args.joined(separator: " ")): \(answer.err)")
        }
        await step(["accounts", "add", ".claude-added"])
        await step(["settings", "import", "-", "--yes"], input: file)
        await step(["accounts", "rename", "Added", "Renamed"])
        await step(["accounts", "move", "Renamed", "--first"])
        await step(["accounts", "set", "ImportedOwn", "--show-in", "icon"])
        await step(["totals", "add", "All", "--keys", keyRef])
        await step(["keys", "set", keyRef, "--show-in", "icon"])
        await step(["settings", "set", "keys.newShowIn", "icon"])

        let new = live.store.accounts.filter { $0.id != existing.id }
        XCTAssertEqual(new.count, 3, "HARNESS: accounts were not added")
        for account in live.store.accounts {
            XCTAssertFalse(account.ntfyEnabled, account.name)
            XCTAssertNil(account.ntfyTopicOverride, account.name)
        }
        XCTAssertFalse(live.store.settings.openRouter.ntfyEnabled)
        XCTAssertEqual(live.store.spendRules, rules)
        evidence("when-commands-and-then-answers.txt", qaText(log))
        evidence("then-accounts.txt", live.store.accounts.map { "\($0.name) ntfy=\($0.ntfyEnabled)" }.joined(separator: "\n"))
    }

    func test_CO01_refusalsAndPreviewsPrintNoSecretAndNoAddress() async throws {
        let live = try QALive(self)
        let first = UUID(uuidString: "ABCDEF00-0000-0000-0000-000000000001")!
        let second = UUID(uuidString: "ABCDEF00-0000-0000-0000-000000000002")!
        let secrets = ["default-topic-marker", "account-topic-marker", "key-topic-marker", "key-label-marker", "anthropic-hint-marker"]
        let addresses = ["first@example.invalid", "second@example.invalid", "folder@example.invalid",
                         "typed@example.invalid", "missing@example.invalid"]
        var one = live.folderAccount(addresses[0], ".claude-one")
        one.id = first
        one.ntfyTopicOverride = secrets[1]
        let two = Account(id: second, name: addresses[1], kind: .remote)
        let folderName = ".claude-\(addresses[2])"
        try FileManager.default.createDirectory(at: live.home.appendingPathComponent(folderName), withIntermediateDirectories: true)
        let three = live.folderAccount("Plain", folderName)
        live.store.accounts = [one, two, three]
        live.store.settings.ntfyDefaultTopic = secrets[0]
        live.store.settings.openRouter.ntfyTopicOverride = secrets[2]
        live.store.openRouterKeys = [.init(id: "fake-key-id", source: .managed, lastLabel: secrets[3])]
        live.store.setOpenRouterStateForTesting(.ok(.init(keys: [.init(id: "fake-key-id", name: "Service name", label: secrets[3])],
                                                          fetchedAt: commandVectorNow)))
        live.store.anthropicSpend = .ok(.init(keys: [.init(id: "api-fixture-id", name: "Server name", hint: secrets[4],
                                                           actualUSD: 0, estimatedUSD: 0, active: true)],
                                              costThrough: commandVectorNow, usageThrough: nil, fetchedAt: commandVectorNow))
        live.store.spendGroups = [SpendGroup(name: addresses[3], members: [])]
        live.store.spendRules = [SpendRule()]
        let totalID = live.store.spendGroups[0].id.uuidString
        let ruleID = live.store.spendRules[0].id.uuidString
        let keyRef = try XCTUnwrap(live.host.state().keys.first?.ref.string, "HARNESS: no key in the state")

        // A file whose folder account matches one here but shows elsewhere, and one whose folder is a plain file.
        var moved = one
        moved.name = "Shared"
        moved.placement = .hidden
        try Data().write(to: live.home.appendingPathComponent(".claude-blocked"))
        let file = try live.exportFile([moved, three, live.folderAccount("Blocked", ".claude-blocked")])

        // (words, expected exit, expected words of the refusal)
        let calls: [([String], Int32, String)] = [
            (["accounts", "show", "abcdef00"], 1, "More than one account"),
            (["accounts", "show", addresses[4]], 1, "No matching account"),
            (["accounts", "add", live.home.appendingPathComponent(folderName).path], 1, "already monitored"),
            (["accounts", "remove", second.uuidString, "--yes"], 1, "Remove it in the app"),
            (["settings", "import", "-", "--dry-run"], 0, ""),
            (["settings", "set", "alerts.enabled", "off"], 1, "alerts.enabled"),
            (["accounts", "rename", first.uuidString, addresses[3], "--dry-run"], 0, ""),
            (["totals", "add", addresses[3], "--keys", keyRef, "--dry-run"], 0, ""),
            (["totals", "edit", totalID, "--name", addresses[4], "--keys", keyRef, "--dry-run"], 0, ""),
            (["totals", "remove", totalID, "--yes", "--dry-run"], 0, ""),
            (["rules", "add", "--amount", "5", "--scope", keyRef, "--dry-run"], 0, ""),
            (["rules", "edit", ruleID, "--amount", "7", "--scope", keyRef, "--dry-run"], 0, ""),
            (["rules", "remove", ruleID, "--yes", "--dry-run"], 0, "")
        ]
        var log: [(String, CommandAnswer)] = []
        for (args, exit, words) in calls {
            for extra in [[], ["--json"]] {
                let answer = await live.run(args + extra, input: args.contains("import") ? file : nil)
                let line = (args + extra).joined(separator: " ")
                log.append((line, answer))
                XCTAssertEqual(answer.exit, exit, "HARNESS: \(line): \(answer.err)")
                XCTAssertTrue(answer.err.contains(words) || words.isEmpty, "HARNESS: \(line): \(answer.err)")
                let printed = AccountFile.asciiFold(answer.out + answer.err)
                for marker in secrets + addresses { XCTAssertFalse(printed.contains(marker), "\(line) prints \(marker)") }
            }
        }
        // The command words above carry made-up addresses; only the answers are evidence of what is printed.
        evidence("then-answers.txt", log.map { "[exit \($0.1.exit)]\n\($0.1.out)\($0.1.err)" }.joined(separator: "\n"))
    }
}
