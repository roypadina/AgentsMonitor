import XCTest
@testable import AgentsMonitorKit

/// The built `agents-monitor` against a live store in this process, over the real lock, socket and files of a made-up home.
@MainActor
final class CommandEndToEndTests: XCTestCase {
    private var folder: URL!
    private var work: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("am-e2e-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("home"), withIntermediateDirectories: true)
        work = FileManager.default.temporaryDirectory.appendingPathComponent(folder.lastPathComponent + "-work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for made in [folder!, work!] { try? FileManager.default.removeItem(at: made) }
    }

    /// Off the main actor: the store answers on it meanwhile.
    private func run(_ args: String..., input: String? = nil) async throws -> CommandAnswer {
        let program = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("agents-monitor")
        let folder = self.folder!, work = self.work!
        return try await Task.detached {
            let process = Process(), out = Pipe(), err = Pipe(), stdin = Pipe()
            process.executableURL = program
            process.arguments = args
            process.environment = ["AGENTSMONITOR_HOME": folder.path]
            process.currentDirectoryURL = work
            (process.standardOutput, process.standardError, process.standardInput) = (out, err, stdin)
            try process.run()
            if let input { try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
            try stdin.fileHandleForWriting.close()
            let answer = out.fileHandleForReading.readDataToEndOfFile(), reason = err.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return CommandAnswer(out: String(decoding: answer, as: UTF8.self), err: String(decoding: reason, as: UTF8.self), exit: process.terminationStatus)
        }.value
    }

    func testTheProgramAgainstALiveAppAndAClosedOne() async throws {
        let place = try CommandPlace.resolve(environment: ["AGENTSMONITOR_HOME": folder.path], requireMadeUp: true)
        var answer = try await run("status")
        XCTAssertEqual(answer.exit, CommandExit.notRunning)

        let store = AppStore(place: place)
        let account = Account(name: "Work", kind: .local(configDirPath: place.userHome.path + "/.claude-work"))
        let mail = Account(name: "someone@example.com", kind: .remote)
        store.setAccounts([account, mail])
        let numbers = AccountState.ok(UsageSnapshot(limits: [
            LimitInfo(kind: "session", group: nil, percent: 28, severity: .normal, resetsAt: Date().addingTimeInterval(3600), modelDisplayName: nil, isActive: true),
        ], spend: nil))
        store.states[account.id] = numbers
        let host = StoreCommandHost(store: store, version: "9.9.9", home: place.userHome.path, secretPresence: { _ in false })
        var lock: CommandLock? = try CommandLock(place: place)
        store.startCommandState(lock: lock!, content: { try? host.state().encode() })
        var server: CommandServer? = try CommandServer(lock: lock!) { call in
            let answer = await CommandEngine.answer(call, history: place.history, home: place.userHome.path, host: host)
            try? await store.flushCommandState()
            return answer
        }

        answer = try await run("room", "--json")
        XCTAssertEqual(answer.exit, 0, answer.err)
        let room = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(answer.out.utf8)) as? [String: Any])
        XCTAssertEqual((room["usable"] as? [[String: Any]])?.first?["roomPercent"] as? Int, 72)
        XCTAssertFalse(answer.out.contains("someone@example.com"))

        // A change is in the app at once; a protected one is refused until the user allows it.
        answer = try await run("settings", "set", "app.pollSeconds", "60", "look.cardGap", "4")
        XCTAssertEqual(answer.exit, 0, answer.err)
        XCTAssertEqual(store.settings.pollSeconds, 60)
        XCTAssertEqual(store.settings.look.cardGap, 4)
        answer = try await run("settings", "set", "app.pollSeconds", "300", "alerts.enabled", "off", "--json")
        XCTAssertEqual(answer.exit, CommandExit.refused)
        XCTAssertTrue(answer.err.contains("\"protected\""), answer.err)
        XCTAssertEqual(store.settings.pollSeconds, 60)
        XCTAssertTrue(store.settings.alertsEnabled)
        store.settings.commandsMayChangeProtected = true
        answer = try await run("settings", "set", "alerts.enabled", "off")
        XCTAssertEqual(answer.exit, 0, answer.err)
        XCTAssertFalse(store.settings.alertsEnabled)
        answer = try await run("settings", "set", "commands.allowProtected", "off")
        XCTAssertEqual(answer.exit, CommandExit.refused)

        // The file goes out and comes back through the program, never through the app.
        answer = try await run("settings", "export", "list.json")
        XCTAssertEqual(answer.exit, 0, answer.err)
        let file = try String(contentsOf: work.appendingPathComponent("list.json"), encoding: .utf8)
        XCTAssertNoThrow(try AccountFile.read(Data(file.utf8)))
        answer = try await run("settings", "export", "list.json")
        XCTAssertEqual(answer.exit, CommandExit.refused)
        answer = try await run("settings", "export", folder.path + "/list.json")
        XCTAssertEqual(answer.exit, CommandExit.refused, "The app's own folder takes no file")
        answer = try await run("settings", "import", "-", "--yes", input: file)
        XCTAssertEqual(answer.exit, 0, answer.err)
        // The import added an account, so the app is checking. Let that end, then put the made-up numbers back.
        await host.requestRefresh().value
        store.states[account.id] = numbers

        // Closed: the last saved numbers, and nobody is "usable".
        server?.stopAccepting()
        await server?.drain()
        server = nil
        try store.finishCommandState()
        lock = nil
        answer = try await run("room", "--json")
        XCTAssertEqual(answer.exit, 0, answer.err)
        XCTAssertTrue(answer.out.contains("closed-app") && answer.out.contains("72"), answer.out)
        answer = try await run("accounts", "rename", "Work", "Play")
        XCTAssertEqual(answer.exit, CommandExit.notRunning)
        XCTAssertEqual(store.accounts.first?.name, "Work")
        let saved = try String(contentsOf: place.state, encoding: .utf8)
        XCTAssertFalse(saved.contains("/.claude-work\"") && saved.contains(place.userHome.path))
    }
}
