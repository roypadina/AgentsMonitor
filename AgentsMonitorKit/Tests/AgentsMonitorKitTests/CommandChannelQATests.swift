import Foundation
import XCTest
@testable import AgentsMonitorKit

/// CH: the app gone, leftover files, and a connection closed without an answer.
@MainActor
final class CommandChannelQATests: QACase {
    private func run(_ args: [String], _ fixture: CommandChannelTests.Fixture, folder: String) async -> CommandAnswer {
        await CommandProgram(engine: CommandSavedEngine(version: "1.0"))
            .answer(args: args, environment: ["AGENTSMONITOR_HOME": fixture.place.supportFolder.path],
                    folder: folder, requireMadeUp: true)
    }

    func test_CH01_leftoverFilesReadAsAClosedApp() async throws {
        let fixture = try CommandChannelTests.Fixture()
        defer { fixture.remove() }
        do { _ = try CommandLock(place: fixture.place) }   // leaves command.lock, not held
        try fixture.leaveSocket()
        let live = try QALive(self)
        live.store.accounts = [Account(name: "Saved", kind: .remote)]
        try live.host.state().encode().write(to: fixture.place.state)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.place.lock.path), "HARNESS: no lock file")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.place.socket.path), "HARNESS: no socket file")

        let status = await run(["status"], fixture, folder: live.folder.path)
        XCTAssertEqual(status.exit, 0, status.err)
        XCTAssertTrue(status.out.contains("Saved"), status.out)
        let change = await run(["settings", "set", "alerts.sound", "on"], fixture, folder: live.folder.path)
        XCTAssertEqual(change.exit, 3, change.err)

        let lock = try CommandLock(place: fixture.place)
        defer { withExtendedLifetime(lock) {} }
        let start = ContinuousClock.now
        let busy = await run(["status", "--json"], fixture, folder: live.folder.path)
        XCTAssertEqual(busy.exit, 1, busy.out)
        XCTAssertTrue(busy.err.contains("\"busy\""), busy.err)
        XCTAssertLessThan(start.duration(to: .now), .seconds(10))
        evidence("then-answers.txt", qaText([("status (lock free)", status), ("settings set (lock free)", change), ("status (lock held)", busy)]))
    }

    func test_CH02_closedBeforeTheAnswerIsAnErrorWithoutAFile() async throws {
        let fixture = try CommandChannelTests.Fixture()
        defer { fixture.remove() }
        let folder = sandbox.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let lock = try CommandLock(place: fixture.place)
        defer { withExtendedLifetime(lock) {} }
        let peer = try QAClosingPeer(path: fixture.place.socket.path)
        defer { peer.stop() }

        var log: [(String, CommandAnswer)] = []
        for (index, args) in [["settings", "export", "out.json"], ["totals", "add", "x"]].enumerated() {
            let start = ContinuousClock.now
            let answer = await run(args, fixture, folder: folder.path)
            log.append((args.joined(separator: " "), answer))
            XCTAssertEqual(answer.exit, 1, answer.out)
            XCTAssertLessThan(start.duration(to: .now), .seconds(10))
            XCTAssertEqual(peer.requests.count, index + 1, "one request per command")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("out.json").path))
        evidence("when-requests.txt", peer.requests.joined())
        evidence("then-answers.txt", qaText(log))
    }

    private func folderReader(_ live: QALive, _ gate: QAGate) -> (String, Provider) async throws -> Account? {
        let added = live.folderAccount("Added", ".claude-added")
        return { _, _ in
            await gate.hold()
            return added
        }
    }

    private func added(_ live: QALive) -> Int { live.store.accounts.filter { $0.name == "Added" }.count }

    func test_CH03_twoCommandsAtOnceLoseNothingAndAddNoFolderTwice() async throws {
        var log: [(String, CommandAnswer)] = []
        // A setting changes while the folder is read.
        let live = try QALive(self)
        let gate = QAGate()
        live.host.reader = folderReader(live, gate)
        let add = Task { await live.run(["accounts", "add", ".claude-added"]) }
        let held = await gate.reached(1)
        XCTAssertTrue(held, "HARNESS: the folder was never read")
        let set = await live.run(["settings", "set", "app.providerColors", "off"])
        XCTAssertEqual(set.exit, 0, set.err)
        gate.release(0)
        let answer = await add.value
        log += [("settings set app.providerColors off (during the read)", set), ("accounts add", answer)]
        XCTAssertFalse(live.store.settings.providerColors)
        XCTAssertEqual(added(live), 0)
        XCTAssertEqual(answer.exit, 1, answer.out)
        XCTAssertTrue(answer.err.contains("Try again"), answer.err)

        // Two adds of one folder, released in both orders.
        for order in [[0, 1], [1, 0]] {
            let live = try QALive(self)
            let gate = QAGate()
            live.host.reader = folderReader(live, gate)
            let adds = [Task { await live.run(["accounts", "add", ".claude-added"]) },
                        Task { await live.run(["accounts", "add", ".claude-added"]) }]
            let both = await gate.reached(2)
            XCTAssertTrue(both, "HARNESS: both folder reads were not held")
            var answers: [CommandAnswer] = []
            gate.release(order[0])
            gate.release(order[1])
            for add in adds { answers.append(await add.value) }
            log += answers.map { ("accounts add, released \(order)", $0) }
            XCTAssertEqual(added(live), 1, "released \(order)")
            XCTAssertEqual(answers.map(\.exit).sorted(), [0, 1], "released \(order)")
            XCTAssertTrue(answers.filter { $0.exit == 1 }.allSatisfy { $0.err.contains("Try again") }, qaText(log))
        }
        evidence("then-answers.txt", qaText(log))
    }

    func test_CH04_aFinishedUsageCheckDoesNotRefuseAnAdd() async throws {
        var log: [(String, CommandAnswer)] = []
        enum Change: String, CaseIterable { case accountNumbers, keyNumbers, staleLogin, failedKeys, setting, loginStatus }
        for change in Change.allCases {
            let live = try QALive(self)
            let existing = live.folderAccount("Existing", ".claude-existing")
            live.store.accounts = [existing]
            live.store.states[existing.id] = .ok(commandSnapshot(at: commandVectorNow, used: 10))
            live.store.settings.openRouter.managementKeyConfigured = true
            func poll(_ daily: Double) {
                var fetch = OpenRouterFetch()
                fetch.listing = [OpenRouterKeyUsage(id: "kid-a", name: "kid-a", label: "sk-or-v1-x...a",
                                                    usageDaily: daily, usageWeekly: daily, usageMonthly: daily)]
                live.store.applyOpenRouter(fetch, now: Date())
            }
            poll(1)
            let gate = QAGate()
            live.host.reader = folderReader(live, gate)
            let add = Task { await live.run(["accounts", "add", ".claude-added"]) }
            let held = await gate.reached(1)
            XCTAssertTrue(held, "HARNESS: the folder was never read")
            let before = live.host.state()
            switch change {
            case .accountNumbers: live.store.states[existing.id] = .ok(commandSnapshot(at: commandVectorNow.addingTimeInterval(60), used: 40))
            case .keyNumbers: poll(5); live.store.lastRefresh = commandVectorNow
            case .staleLogin: live.store.states[existing.id] = .stale(commandSnapshot(at: commandVectorNow, used: 10), error: "old")
            case .failedKeys:
                guard case .ok(let listed) = live.store.openRouterState else { return XCTFail("HARNESS: no key list") }
                live.store.openRouterState = .stale(listed, error: "offline")
            case .setting: live.store.settings.providerColors = false
            case .loginStatus: live.store.states[existing.id] = .notLoggedIn
            }
            XCTAssertNotEqual(live.host.state(), before, "HARNESS: nothing changed during the read")
            gate.release(0)
            let answer = await add.value
            log.append(("accounts add, \(change.rawValue) changed during the read", answer))
            let refused = change == .setting || change == .loginStatus
            XCTAssertEqual(answer.exit, refused ? 1 : 0, "\(change): \(answer.err)")
            XCTAssertEqual(added(live), refused ? 0 : 1, "\(change)")
        }
        evidence("then-answers.txt", qaText(log))
    }
}
