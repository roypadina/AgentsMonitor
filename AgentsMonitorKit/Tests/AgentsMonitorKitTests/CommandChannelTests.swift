import Darwin
import Foundation
import XCTest
@testable import AgentsMonitorKit

final class CommandChannelTests: XCTestCase {
    func testPlaceResolvesLinksAndParents() throws {
        let root = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let temp = root.appendingPathComponent("temp")
        let outside = root.appendingPathComponent("outside")
        let inside = temp.appendingPathComponent("inside")
        for dir in [inside, outside] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let escape = temp.appendingPathComponent("escape")
        let entry = root.appendingPathComponent("entry")
        try FileManager.default.createSymbolicLink(at: escape, withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: entry, withDestinationURL: inside)
        let env = "AGENTSMONITOR_HOME"
        XCTAssertThrowsError(try CommandPlace.resolve(environment: [env: escape.path + "/missing"], temporaryDirectory: temp))
        XCTAssertThrowsError(try CommandPlace.resolve(environment: [env: escape.path + "/../missing"], temporaryDirectory: temp))
        XCTAssertThrowsError(try CommandPlace.resolve(environment: [env: inside.path + "/../../outside"], temporaryDirectory: temp))
        XCTAssertThrowsError(try CommandPlace.resolve(environment: [env: temp.path], temporaryDirectory: temp))
        XCTAssertThrowsError(try CommandPlace.resolve(environment: [env: ""], temporaryDirectory: temp))
        let place = try CommandPlace.resolve(environment: [env: entry.path + "/../new"], temporaryDirectory: temp)
        let canonicalTemp = try XCTUnwrap(realpath(temp.path, nil))
        defer { free(canonicalTemp) }
        XCTAssertEqual(place.supportFolder.path, String(cString: canonicalTemp) + "/new")
        XCTAssertEqual(place.userHome.path, place.supportFolder.path + "/home")
        XCTAssertNotEqual(place.preferenceDomain, CommandPlace.real.preferenceDomain)
        let falseHome = inside.appendingPathComponent("home")
        try FileManager.default.createSymbolicLink(at: falseHome, withDestinationURL: outside)
        XCTAssertThrowsError(try CommandPlace.resolve(environment: [env: inside.path], temporaryDirectory: temp))
    }

    func testLockProbeAndLeftoverSocket() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        XCTAssertEqual(CommandLock.probe(fixture.place), .free)
        let lock = try CommandLock(place: fixture.place)
        XCTAssertEqual(CommandLock.probe(fixture.place), .held)
        XCTAssertThrowsError(try CommandLock(place: fixture.place))
        XCTAssertThrowsError(try fixture.send(fixture.call))
        try fixture.leaveSocket()
        let server = try fixture.server(lock) { CommandAnswer(out: $0.folder) }
        XCTAssertEqual(try fixture.send(fixture.call).out, fixture.call.folder)
        XCTAssertEqual(try fixture.permissions(fixture.place.supportFolder), 0o700)
        XCTAssertEqual(try fixture.permissions(fixture.place.socket), 0o600)
        server.stopAccepting()
        await server.drain()
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.place.socket.path))
        XCTAssertEqual(CommandLock.probe(fixture.place), .held)
    }

    func testHalfOversizeAndWrongVersion() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let lock = try CommandLock(place: fixture.place)
        let server = try fixture.server(lock, requestTimeout: 0.25) { _ in CommandAnswer(out: "accepted") }
        defer { server.stopAccepting() }

        let half = try fixture.peer()
        defer { close(half) }
        try CommandSocket.write(Data("{".utf8), to: half, until: .now + .seconds(2))
        XCTAssertEqual(try fixture.answer(half).exit, 1)

        let huge = try fixture.peer()
        defer { close(huge) }
        try? CommandSocket.write(Data(repeating: 0x20, count: CommandSocket.maxLine + 1), to: huge, until: .now + .seconds(2))
        XCTAssertEqual(try fixture.answer(huge).exit, 1)

        var wrong = fixture.call
        wrong.v = 2
        let answer = try fixture.send(wrong)
        XCTAssertEqual(answer.exit, 1)
        XCTAssertTrue(answer.err.contains("restart Agents Monitor"))
        XCTAssertEqual(try fixture.send(fixture.call).out, "accepted")
    }

    func testNinthClientGetsBusyAndQuitDrainsAcceptedCalls() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let lock = try CommandLock(place: fixture.place)
        let gate = Gate()
        let server = try fixture.server(lock) { _ in
            await gate.enter()
            return CommandAnswer(out: "saved")
        }
        defer { server.stopAccepting() }
        var clients: [Int32] = []
        defer { clients.forEach { close($0) } }
        for _ in 0..<8 {
            let peer = try fixture.peer()
            clients.append(peer)
            try CommandSocket.write(CommandSocket.request(fixture.call), to: peer, until: .now + .seconds(2))
        }
        await fulfillment(of: [gate.eight], timeout: 3)
        let ninth = try fixture.send(fixture.call)
        XCTAssertEqual(ninth.exit, 1)
        XCTAssertTrue(ninth.err.contains("busy"))

        close(clients.removeLast())  // the call was already accepted
        server.stopAccepting()
        XCTAssertThrowsError(try fixture.send(fixture.call))
        XCTAssertEqual(CommandLock.probe(fixture.place), .held)
        await gate.release()
        await server.drain()
        XCTAssertEqual(try clients.map { try fixture.answer($0).out }, Array(repeating: "saved", count: 7))
        let completed = await gate.completed
        XCTAssertEqual(completed, 8)
    }

    func testQuitDropsAnIncompleteRequestAndReleasesTheLockAfterDrain() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        do {
            let lock = try CommandLock(place: fixture.place)
            let server = try fixture.server(lock) { _ in
                XCTFail("an incomplete request must never run")
                return CommandAnswer()
            }
            let peer = try fixture.peer()
            defer { close(peer) }
            try CommandSocket.write(Data("{".utf8), to: peer, until: .now + .seconds(2))
            await server.drain()
            XCTAssertEqual(CommandLock.probe(fixture.place), .held)
        }
        XCTAssertEqual(CommandLock.probe(fixture.place), .free)
    }

    func testLongSocketPathLeavesLockHeld() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let lock = try CommandLock(place: fixture.place)
        let long = String(repeating: "a", count: 108)
        XCTAssertThrowsError(try CommandServer(lock: lock, path: long) { _ in CommandAnswer() })
        XCTAssertEqual(CommandLock.probe(fixture.place), .held)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.place.socket.path))
    }

    private actor Gate {
        nonisolated let eight = XCTestExpectation(description: "eight requests entered")
        var waiters: [CheckedContinuation<Void, Never>] = []
        var released = false
        var completed = 0

        func enter() async {
            if !released {
                await withCheckedContinuation { continuation in
                    waiters.append(continuation)
                    if waiters.count == 8 { eight.fulfill() }
                }
            }
            completed += 1
        }

        func release() {
            released = true
            waiters.forEach { $0.resume() }
            waiters.removeAll()
        }
    }

    struct Fixture {
        let place: CommandPlace
        let call = CommandCall(args: ["status"], folder: "/example")
        private static let workingDirectory = NSLock()

        init() throws {
            let root = try CommandChannelTests.temporaryFolder()
            place = try CommandPlace.resolve(environment: ["AGENTSMONITOR_HOME": root.path])
        }

        func remove() { try? FileManager.default.removeItem(at: place.supportFolder) }
        func permissions(_ url: URL) throws -> Int {
            try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
        }

        func server(_ lock: CommandLock, requestTimeout: TimeInterval = 5,
                    run: @escaping @Sendable (CommandCall) async -> CommandAnswer) throws -> CommandServer {
            try withSocketPath { try CommandServer(lock: lock, path: $0, requestTimeout: requestTimeout, run: run) }
        }

        func peer() throws -> Int32 {
            try withSocketPath { try CommandSocket.connect(path: $0, until: .now + .seconds(2)) }
        }

        func send(_ call: CommandCall, timeout: TimeInterval = 10) throws -> CommandAnswer {
            try withSocketPath { try CommandClient(path: $0).send(call, timeout: timeout) }
        }

        func leaveSocket() throws {
            try withSocketPath { path in
                let fd = try CommandSocket.make()
                defer { close(fd) }
                try CommandSocket.bind(fd, to: CommandSocket.address(path))
            }
        }

        private func withSocketPath<T>(_ run: (String) throws -> T) throws -> T {
            if (try? CommandSocket.address(place.socket.path)) != nil { return try run(place.socket.path) }
            // The test runner can have a long scratch directory. Only bind/connect need
            // a short address, so scope the relative address to these synchronous calls.
            return try Self.workingDirectory.withLock {
                let cwd = open(".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
                guard cwd >= 0 else { throw CommandIOError.system(errno) }
                defer { close(cwd) }
                guard chdir(place.supportFolder.path) == 0 else { throw CommandIOError.system(errno) }
                defer { XCTAssertEqual(fchdir(cwd), 0) }
                return try run(place.socket.lastPathComponent)
            }
        }

        func answer(_ fd: Int32) throws -> CommandAnswer {
            try JSONDecoder().decode(CommandAnswer.self, from: CommandSocket.read(from: fd, until: .now + .seconds(2)))
        }
    }

    static func temporaryFolder() throws -> URL {
        let name = "am-" + UUID().uuidString.prefix(12)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(String(name), isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }
}
