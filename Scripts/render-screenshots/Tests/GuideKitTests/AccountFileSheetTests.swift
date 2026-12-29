import AppKit
import SwiftUI
import XCTest
import AgentsMonitorKit
@testable import render

@MainActor
final class AccountFileSheetTests: XCTestCase {
    func testReadAndCheckRunOffTheMainThread() async throws {
        let account = Account(name: "Fixture", kind: .remote)
        let export = try AccountFile.export(accounts: [account], settings: AgentsMonitorKit.Settings(), home: "/fixture-home")
        let url = URL(fileURLWithPath: "/fixture-home/accounts.json")
        let file = try await AccountFileActions.readFile(url) { candidate in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(candidate, url)
            return try AccountFile.read(export.data)
        }
        let plan = AccountImportPlan(file: file, accounts: [], settings: AgentsMonitorKit.Settings(),
                                     home: "/fixture-home", folderFacts: [:])
        XCTAssertEqual(plan.adds.count, 1)
    }

    func testUndoQuestionExplainsWhichSignInsStay() {
        let words = AccountFileActions.undoQuestion
        XCTAssertTrue(words.contains("removed from the list unless Agents Monitor keeps their sign-in"))
        XCTAssertTrue(words.contains("Folders and the sign-ins for Claude Code, Codex, and Google stay on this computer."))
    }

    func testFileSheetsFitShortListsAndCapLongOnes() throws {
        let accounts = (1...100).map { Account(name: "Project \($0) 😀 with a longer name", kind: .remote) }
        let settings = AgentsMonitorKit.Settings()
        let home = "/Users/example"

        func height<V: View>(_ view: V) -> CGFloat {
            let host = NSHostingController(rootView: view)
            return host.sizeThatFits(in: CGSize(width: AccountFileSheetLayout.width, height: 10_000)).height
        }

        let short = try AccountFile.export(accounts: Array(accounts.prefix(1)), settings: settings, home: home)
        let long = try AccountFile.export(accounts: accounts, settings: settings, home: home)
        let exportShort = height(ExportAccountFileSheet(export: short))
        let exportLong = height(ExportAccountFileSheet(export: long))
        XCTAssertGreaterThan(exportLong, exportShort)
        XCTAssertLessThanOrEqual(exportLong, AccountFileSheetLayout.contentLimit + 160)

        func preview(_ export: AccountFile.Export) throws -> ImportAccountFileSheet {
            let file = try AccountFile.read(export.data)
            func rebuild(_ choices: AccountImportChoices) -> AccountImportPlan {
                AccountImportPlan(file: file, accounts: [], settings: settings, home: home, folderFacts: [:], choices: choices)
            }
            return ImportAccountFileSheet(plan: rebuild(.init()), rebuild: rebuild,
                                          apply: { _ in throw AccountFileError.stale },
                                          undo: { throw AccountFileError.noUndo })
        }

        let importShort = try height(preview(short))
        let importLong = try height(preview(long))
        XCTAssertGreaterThan(importLong, importShort)
        XCTAssertLessThanOrEqual(importLong, AccountFileSheetLayout.contentLimit + 200)
    }
}
