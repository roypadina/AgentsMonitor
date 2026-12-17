import XCTest
import AgentsMonitorKit
@testable import render

/// AC (render side): what removing an account deletes.
@MainActor
final class AccountRemovalQATests: QACase {
    /// AC-04: removing a Claude account names the login the app stored for it; a Codex account names none.
    func test_AC04_removingAnOwnLoginAlsoRemovesItsKeychainItem() {
        let own = Account(name: "acct#1", kind: .remote)
        let local = Account(name: "me@example.com", kind: .local(configDirPath: "/qa/home/.claude"))
        let forOwn = AccountsTab.keychainItemsToDelete(onRemove: own)
        let forLocal = AccountsTab.keychainItemsToDelete(onRemove: local)
        let codex = Account(name: "codex", kind: .local(configDirPath: "/qa/home/.codex"), provider: .codex)
        let forCodex = AccountsTab.keychainItemsToDelete(onRemove: codex)
        evidence("given-input.txt", "own login \(own.id.uuidString); Claude Code login /qa/home/.claude (maybe converted from an own login); Codex")
        evidence("then-items.txt", "own: \(forOwn)\nClaude Code: \(forLocal)\nCodex: \(forCodex)")
        XCTAssertEqual(forOwn, ["AgentsMonitor-account-\(own.id.uuidString)"])
        // A converted account keeps its own item until removed (F-11); a never-converted one has none (delete finds nothing).
        XCTAssertEqual(forLocal, ["AgentsMonitor-account-\(local.id.uuidString)"])
        XCTAssertEqual(forCodex, [], "Codex's items are never the app's to delete")
    }
}
