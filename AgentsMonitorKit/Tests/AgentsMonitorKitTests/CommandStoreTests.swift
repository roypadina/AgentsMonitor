import Foundation
import XCTest
@testable import AgentsMonitorKit

@MainActor
final class CommandStoreTests: XCTestCase {
    /// macOS gives no suite for an app's own identifier: the real app would end at launch.
    func testTheRealAppReadsItsOwnPreferences() {
        XCTAssertTrue(CommandPlace.real.openPreferences() === UserDefaults.standard)
    }

    func testMadeUpStoreSavesAndReloadsEverythingInItsPlace() async throws {
        let root = try CommandChannelTests.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent("store")
        let place = try CommandPlace.resolve(environment: ["AGENTSMONITOR_HOME": support.path])
        let store = AppStore(place: place)
        store.bootstrap()
        XCTAssertTrue(store.accounts.isEmpty)
        store.settings.commandsMayChangeProtected = true
        store.settings.pollSeconds = 60
        store.anthropicPeriod = .calendar
        store.accounts = [Account(name: "Example", kind: .remote)]
        store.save()

        let reopened = AppStore(place: place)
        reopened.bootstrap()
        XCTAssertEqual(reopened.accounts, store.accounts)
        XCTAssertTrue(reopened.settings.commandsMayChangeProtected)
        XCTAssertEqual(reopened.settings.pollSeconds, 60)
        XCTAssertEqual(reopened.anthropicPeriod, .calendar)
        XCTAssertEqual(reopened.usageHistory.url, place.history)
        XCTAssertEqual(reopened.openRouterHistory.url, place.spendHistory)
        XCTAssertEqual(reopened.accountImportBackupURL.deletingLastPathComponent(), place.backups)

        XCTAssertTrue(store.defaults.synchronize())
        let bytes = try Data(contentsOf: place.preferences)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any])
        for key in ["accounts", "settings", "openRouterKeys", "spendRules", "anthropicKeyPrefs", "spendGroups", "anthropicPeriod"] {
            XCTAssertNotNil(plist["AgentsMonitor." + key], key)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["store"])
    }

    func testProtectionStaysLocalToTheStore() throws {
        let fixture = try CommandChannelTests.Fixture()
        defer { fixture.remove() }
        let store = AppStore(place: fixture.place)
        store.settings.commandsMayChangeProtected = true
        var incoming = Settings()
        incoming.pollSeconds = 60
        let plain = try AccountFile.export(accounts: [], settings: incoming, home: store.place.userHome.path)
        incoming.commandsMayChangeProtected = true
        let permitted = try AccountFile.export(accounts: [], settings: incoming, home: store.place.userHome.path)
        XCTAssertEqual(plain.data, permitted.data)
        let parsed = try AccountFile.read(plain.data)
        let plan = store.planAccountImport(parsed, choices: AccountImportChoices(takeSettings: true))
        let (_, next, _) = plan.materialize()
        XCTAssertEqual(next.pollSeconds, 60)
        XCTAssertTrue(next.commandsMayChangeProtected)
    }

    func testSnapshotJoinsSavesAndWritesAfterPollAndAtQuit() async throws {
        let fixture = try CommandChannelTests.Fixture()
        defer { fixture.remove() }
        let store = AppStore(place: fixture.place)
        let lock = try CommandLock(place: fixture.place)
        var captures: [(Int, Bool)] = []
        store.startCommandState(lock: lock) { [weak store] in
            guard let store else { return nil }
            captures.append((store.settings.pollSeconds, store.isRefreshing))
            return Data(String(store.settings.pollSeconds).utf8)
        }
        store.settings.pollSeconds = 60
        store.save()
        store.settings.pollSeconds = 180
        store.save()
        try store.flushCommandState()
        XCTAssertEqual(captures.map(\.0), [180])
        XCTAssertEqual(try String(contentsOf: fixture.place.state), "180")
        XCTAssertEqual(try fixture.permissions(fixture.place.state), 0o600)

        await store.refresh()
        try store.flushCommandState()
        XCTAssertEqual(captures.count, 2)
        XCTAssertFalse(try XCTUnwrap(captures.last).1)
        XCTAssertNotNil(store.lastRefresh)

        store.settings.pollSeconds = 600
        try store.flushCommandState(force: true)
        XCTAssertEqual(try String(contentsOf: fixture.place.state), "600")
        XCTAssertEqual(try fixture.permissions(fixture.place.state), 0o600)
    }
}
