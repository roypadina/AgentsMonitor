import Foundation
import XCTest
@testable import AgentsMonitorKit

/// AF: the account file through commands and imported twice.
@MainActor
final class AccountImportQATests: QACase {
    private func stored(_ live: QALive) throws -> Data {
        let state = try AppStore.encodeAccountImportState(live.store.accounts, live.store.settings)
        return state.accounts + Data("\n".utf8) + state.settings
    }

    private func sheetImport(_ live: QALive, _ text: String) async throws {
        let plan = live.store.planAccountImport(try AccountFile.read(Data(text.utf8)), choices: .init(takeSettings: true),
                                                home: live.home.path)
        _ = try await live.store.applyAccountImport(plan, geminiWait: .zero)
    }

    private func commandImport(_ live: QALive, _ text: String, _ extra: [String] = []) async -> CommandAnswer {
        await live.run(["settings", "import", "-", "--yes"] + extra, input: text)
    }

    func test_AF01_secondImportAddsNothingAndKeepsTheUndo() async throws {
        let live = try QALive(self)
        var settings = Settings()
        settings.pollSeconds = 60
        settings.thresholds.warning = 70
        let file = try live.exportFile([Account(name: "Own", kind: .remote), live.folderAccount("Folder", ".claude-a"),
                                        AppStore.geminiAccount(home: live.home.path)], settings: settings)
        evidence("given-file.json", file)
        try await sheetImport(live, file)
        XCTAssertEqual(live.store.accounts.count, 3, "HARNESS: the first import did not add three accounts")
        let after = try stored(live)
        let backup = try Data(contentsOf: live.backup)

        try await sheetImport(live, file)
        XCTAssertEqual(try stored(live), after)
        XCTAssertEqual(try Data(contentsOf: live.backup), backup, "the sheet's second import rewrote the undo")
        let answer = await commandImport(live, file)
        XCTAssertEqual(answer.exit, 0, answer.err)
        XCTAssertEqual(try stored(live), after)
        XCTAssertEqual(try Data(contentsOf: live.backup), backup, "the command's second import rewrote the undo")

        let undo = try await live.store.undoAccountImport()
        XCTAssertEqual(live.store.accounts, [])
        XCTAssertEqual(live.store.settings, Settings())
        evidence("then-second-import-and-undo.txt", answer.out + "\n" + undo.sentences.joined(separator: "\n"))
    }

    func test_AF03_undoTakesBackOnlyTheSecondImport() async throws {
        let live = try QALive(self)
        let a = try live.exportFile([live.folderAccount("A", ".claude-a")])
        var settings = Settings()
        settings.pollSeconds = 60
        let b = try live.exportFile([live.folderAccount("B", ".claude-b")], settings: settings)
        evidence("given-file-b.json", b)
        try await sheetImport(live, a)
        try await sheetImport(live, b)
        XCTAssertEqual(live.store.accounts.map(\.name), ["A", "B"], "HARNESS: both imports should add")
        XCTAssertEqual(live.store.settings.pollSeconds, 60, "HARNESS: the second import takes the setting")

        let undo = try await live.store.undoAccountImport()
        XCTAssertEqual(live.store.accounts.map(\.name), ["A"])
        XCTAssertEqual(live.store.settings.pollSeconds, Settings().pollSeconds)
        XCTAssertFalse(live.store.canUndoAccountImport)
        evidence("then-undo.txt", undo.sentences.joined(separator: "\n"))
    }

    func test_AF04_refusedFileChangesNothingAndKeepsTheUndo() async throws {
        let live = try QALive(self)
        try await sheetImport(live, try live.exportFile([live.folderAccount("Kept", ".claude-kept")]))
        XCTAssertTrue(live.store.canUndoAccountImport, "HARNESS: no pending undo")
        let before = try stored(live)
        let backup = try Data(contentsOf: live.backup)
        let good = try live.exportFile([live.folderAccount("file-text-marker", ".claude-new")])
        let edited = good.replacingOccurrences(of: "file-text-marker", with: "file-text-marker@example.invalid")
        XCTAssertNotEqual(edited, good, "HARNESS: nothing was edited")
        let files: [(String, String)] = [
            ("not JSON", "file-text-marker {"),
            ("truncated", String(good.prefix(good.count / 2))),
            ("over 1 MB", good + String(repeating: " ", count: AccountFile.maxBytes)),
            ("hopper", "{\n  \"app\": \"AgentsSessionHopper\",\n  \"profiles\": [\"file-text-marker\"]\n}\n"),
            ("name is an address", edited),
            ("nested brackets", String(repeating: "[", count: 100_000) + "file-text-marker")
        ]
        var log: [(String, CommandAnswer)] = []
        for (label, text) in files {
            let answer = await live.run(["settings", "import", "-", "--yes", "--json"], input: text)
            log.append((label, answer))
            XCTAssertEqual(answer.exit, 1, label)
            XCTAssertTrue(answer.err.contains("\"invalid\""), "\(label): \(answer.err)")
            XCTAssertFalse((answer.out + answer.err).contains("file-text-marker"), "\(label) echoes the file")
            XCTAssertEqual(try stored(live), before, label)
            XCTAssertEqual(try Data(contentsOf: live.backup), backup, label)
        }
        evidence("when-files-then-answers.txt", qaText(log))
    }

    func test_AF05_commandImportTakesTheSettingsOver() async throws {
        let live = try QALive(self)
        var settings = Settings()
        settings.pollSeconds = 60
        settings.look.cardGap = 3
        XCTAssertNotEqual(settings.look, Settings().look, "HARNESS: the card gap is already 3")
        let file = try live.exportFile([live.folderAccount("New", ".claude-new")], settings: settings)
        evidence("given-file.json", file)
        let answer = await commandImport(live, file)
        XCTAssertEqual(answer.exit, 0, answer.err)
        XCTAssertEqual(live.store.accounts.map(\.name), ["New"])
        XCTAssertEqual(live.store.settings.pollSeconds, 60)
        XCTAssertEqual(live.store.settings.look.cardGap, 3)
        evidence("then-answer.txt", answer.out)
    }

    func test_AF02_namelessOwnLoginIsAddedAgainByEachImport() async throws {
        let live = try QALive(self)
        live.store.accounts = [Account(name: "own@example.invalid", kind: .remote), Account(name: "Named", kind: .remote)]
        let file = try live.host.exportAccounts()
        evidence("given-file.json", file)
        var previews: [[String]] = []
        for _ in 0..<2 {
            let plan = live.store.planAccountImport(try AccountFile.read(Data(file.utf8)), choices: .init(takeSettings: true),
                                                    home: live.home.path)
            previews.append(plan.adds)
            _ = try await live.store.applyAccountImport(plan, geminiWait: .zero)
        }
        XCTAssertEqual(live.store.accounts.map(\.name), ["own@example.invalid", "Named", "Claude 1", "Claude 2"])
        XCTAssertEqual(previews.map(\.count), [1, 1])
        XCTAssertTrue(previews.allSatisfy { $0.first?.hasPrefix("Add “Claude ") == true }, "\(previews)")
        _ = try await live.store.undoAccountImport()
        XCTAssertEqual(live.store.accounts.map(\.name), ["own@example.invalid", "Named", "Claude 1"])
        evidence("when-previews.txt", previews.joined().joined(separator: "\n"))
        evidence("then-accounts.txt", live.store.accounts.map(\.name).joined(separator: "\n"))
    }

    func test_AF06_importedPollIntervalIsRescheduledByACommand() async throws {
        let live = try QALive(self)
        var count = 0
        live.store.onPollReschedule = { count += 1 }
        live.store.settings.pollSeconds = 600
        await live.run(["settings", "set", "app.pollSeconds", "300"])
        XCTAssertEqual(count, 1, "HARNESS: settings set should reschedule once")
        live.store.settings.pollSeconds = 600

        var settings = Settings()
        settings.pollSeconds = 600
        count = 0
        let same = await commandImport(live, try live.exportFile([live.folderAccount("Same", ".claude-same")], settings: settings))
        XCTAssertEqual(same.exit, 0, "HARNESS: \(same.err)")
        XCTAssertEqual(count, 0, "the same interval needs no reschedule")

        settings.pollSeconds = 30
        let answer = await commandImport(live, try live.exportFile([], settings: settings))
        XCTAssertEqual(answer.exit, 0, "HARNESS: \(answer.err)")
        XCTAssertEqual(live.store.settings.pollSeconds, 30, "HARNESS: the interval was not imported")
        evidence("then-answer.txt", answer.out + "reschedules: \(count)")
        XCTAssertEqual(count, 1)
    }

    func test_AF07_accountsAddedByACommandImportAreCheckedAtOnce() async throws {
        let live = try QALive(self)
        var settings = Settings()
        settings.look.cardGap = 3
        let onlySettings = await commandImport(live, try live.exportFile([], settings: settings))
        XCTAssertEqual(onlySettings.exit, 0, "HARNESS: \(onlySettings.err)")
        XCTAssertEqual(live.host.refreshRequests, 0, "nothing added, nothing to check")

        let answer = await commandImport(live, try live.exportFile([live.folderAccount("New", ".claude-new")], settings: settings))
        XCTAssertEqual(answer.exit, 0, "HARNESS: \(answer.err)")
        XCTAssertEqual(live.store.accounts.map(\.name), ["New"], "HARNESS: the account was not imported")
        evidence("then-answer.txt", answer.out + "checks asked for: \(live.host.refreshRequests)")
        XCTAssertEqual(live.host.refreshRequests, 1)
    }
}
