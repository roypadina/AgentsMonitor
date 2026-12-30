import Darwin
import Foundation
import XCTest
@testable import AgentsMonitorKit

final class CommandProgramTests: XCTestCase {
    func testLocalHelpAndUsageAndInvalidHome() async throws {
        let fixture = try CommandChannelTests.Fixture()
        defer { fixture.remove() }
        let help = await run(["--help"], fixture)
        XCTAssertEqual(help, CommandAnswer(out: "help\n"))
        let version = await run(["--version"], fixture)
        XCTAssertEqual(version, CommandAnswer(out: "1.2.3\n"))
        let usage = await run(["unknown"], fixture)
        XCTAssertEqual(usage.exit, 2)
        let program = CommandProgram(engine: Stub())
        let invalid = await program.answer(args: ["--help"], environment: ["AGENTSMONITOR_HOME": "/"], requireMadeUp: true)
        XCTAssertEqual(invalid.exit, 2)
        let missing = await program.answer(args: ["--help"], environment: [:], requireMadeUp: true)
        XCTAssertEqual(missing.exit, 2)
    }

    func testOfflineReadsOnlySavedStateAndHistoryAndHeldLockIsBusy() async throws {
        let fixture = try CommandChannelTests.Fixture()
        defer { fixture.remove() }
        let missing = await run(["status"], fixture)
        XCTAssertEqual(missing.exit, 3)
        XCTAssertTrue(missing.err.contains("Open Agents Monitor once"))
        let change = await run(["settings", "import", "-"], fixture)
        XCTAssertEqual(change.exit, 3)
        XCTAssertTrue(change.err.contains("Agents Monitor is not running"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.place.lock.path))
        try Data("old".utf8).write(to: fixture.place.state)
        let wrong = await run(["status"], fixture)
        XCTAssertEqual(wrong.exit, 3)
        try Data("v1".utf8).write(to: fixture.place.state)
        try Data("sample".utf8).write(to: fixture.place.history)
        let saved = await run(["status"], fixture)
        XCTAssertEqual(saved, CommandAnswer(out: "sample"))

        let lock = try CommandLock(place: fixture.place)
        defer { withExtendedLifetime(lock) {} }
        let busy = await run(["status", "--json"], fixture)
        XCTAssertEqual(busy.exit, 1)
        XCTAssertTrue(busy.err.contains("\"busy\""))
    }

    func testInputAndExclusiveOutput() async throws {
        let fixture = try CommandChannelTests.Fixture()
        let destination = try CommandChannelTests.temporaryFolder()
        defer {
            fixture.remove()
            try? FileManager.default.removeItem(at: destination)
        }
        let lock = try CommandLock(place: fixture.place)
        let server = try fixture.server(lock) { CommandAnswer(out: $0.input ?? "export bytes\n") }
        defer { server.stopAccepting() }
        let named = destination.appendingPathComponent("input")
        try Data("named input".utf8).write(to: named)
        let namedAnswer = await run(["settings", "import", "input"], fixture, folder: destination.path)
        XCTAssertEqual(namedAnswer.out, "named input")

        let pipe = Pipe()
        try pipe.fileHandleForWriting.write(contentsOf: Data("stdin input".utf8))
        try pipe.fileHandleForWriting.close()
        let stdin = await run(["settings", "import", "-"], fixture, input: pipe.fileHandleForReading.fileDescriptor)
        XCTAssertEqual(stdin.out, "stdin input")

        XCTAssertTrue(FileManager.default.createFile(atPath: named.path, contents: Data()))
        let handle = try FileHandle(forWritingTo: named)
        try handle.truncate(atOffset: UInt64(2 * 1024 * 1024 + 1))
        try handle.close()
        let large = await run(["settings", "import", named.path], fixture)
        XCTAssertEqual(large.exit, 2)

        let stdout = await run(["settings", "export", "-"], fixture)
        XCTAssertEqual(stdout.out, "export bytes\n")
        let file = destination.appendingPathComponent("export")
        let exported = await run(["settings", "export", "export"], fixture, folder: destination.path)
        XCTAssertEqual(exported, CommandAnswer())
        XCTAssertEqual(try String(contentsOf: file), stdout.out)
        let existing = await run(["settings", "export", file.path], fixture)
        XCTAssertEqual(existing.exit, 1)
        let link = destination.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: destination.appendingPathComponent("missing"))
        let linked = await run(["settings", "export", link.path], fixture)
        XCTAssertEqual(linked.exit, 1)
        let appFolder = destination.appendingPathComponent("app-folder")
        try FileManager.default.createSymbolicLink(at: appFolder, withDestinationURL: fixture.place.supportFolder)
        let inside = await run(["settings", "export", appFolder.appendingPathComponent("new").path], fixture)
        XCTAssertEqual(inside.exit, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.place.supportFolder.appendingPathComponent("new").path))
        await server.drain()
    }

    func testClosedPipeEndsQuietly() throws {
        var descriptors: [Int32] = [-1, -1]
        XCTAssertEqual(pipe(&descriptors), 0)
        close(descriptors[0])
        defer { close(descriptors[1]) }
        let old = signal(SIGPIPE, SIG_IGN)
        defer { signal(SIGPIPE, old) }
        XCTAssertEqual(CommandProgram.print(CommandAnswer(out: "output", err: "error", exit: 1),
                                            stdout: descriptors[1], stderr: -1), 0)
    }

    private func run(_ args: [String], _ fixture: CommandChannelTests.Fixture, folder: String = "/example",
                     input: Int32 = -1) async -> CommandAnswer {
        await CommandProgram(engine: Stub(), send: { _, call, timeout in try fixture.send(call, timeout: timeout) })
            .answer(args: args, environment: ["AGENTSMONITOR_HOME": fixture.place.supportFolder.path],
                    folder: folder, stdin: input, requireMadeUp: true)
    }

    private struct Stub: CommandProgramEngine {
        func local(_ args: [String]) -> CommandAnswer? {
            switch args.first {
            case nil, "--help": return CommandAnswer(out: "help\n")
            case "--version": return CommandAnswer(out: "1.2.3\n")
            case "unknown": return CommandAnswer(err: "usage\n", exit: 2)
            default: return nil
            }
        }
        func needsApp(_ args: [String]) -> Bool { args.first == "settings" }
        func inputFile(_ args: [String]) -> String? { args.dropFirst().first == "import" ? args.last : nil }
        func outputFile(_ args: [String]) -> String? { args.dropFirst().first == "export" ? args.last : nil }

        func runSaved(_ call: CommandCall, state: Data, place: CommandPlace) async -> CommandAnswer? {
            guard state == Data("v1".utf8) else { return nil }
            return CommandAnswer(out: (try? String(contentsOf: place.history, encoding: .utf8)) ?? "")
        }
    }
}
