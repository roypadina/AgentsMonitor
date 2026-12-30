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
}
