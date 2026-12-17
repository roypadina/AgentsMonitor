import XCTest
@testable import AgentsMonitorKit

final class SignInRunQATests: QACase {
    private var saved: [String: String?] = [:]
    private var home: URL { sandbox.appendingPathComponent("home") }
    private var workRoot: URL { sandbox.appendingPathComponent("work") }

    override func tearDown() {
        for (k, v) in saved { if let v { setenv(k, v, 1) } else { unsetenv(k) } }
        super.tearDown()
    }

    private func setParentEnv(_ k: String, _ v: String) {
        if saved[k] == nil { saved[k] = ProcessInfo.processInfo.environment[k] }
        setenv(k, v, 1)
    }

    private func runner(_ claude: String, _ kc: FakeKeychain) -> ClaudeSignIn {
        ClaudeSignIn(claudePath: claude, workRoot: workRoot, home: home.path,
                     readItem: kc.readItem(_:), deleteItem: kc.deleteItem(_:))
    }

    private func read(_ name: String, in out: URL) -> String {
        ((try? String(contentsOf: out.appendingPathComponent(name), encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// SI-01: nothing of the parent's token, key or config dir reaches the child.
    func test_SI01_childGetsACleanEnvironment() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let parentProfile = sandbox.appendingPathComponent("parent-profile").path
        setParentEnv("CLAUDE_CODE_OAUTH_TOKEN", "qa-fake-token")
        setParentEnv("ANTHROPIC_API_KEY", "qa-fake-key")
        setParentEnv("CLAUDE_CONFIG_DIR", parentProfile)
        let out = sandbox.appendingPathComponent("out"), bin = sandbox.appendingPathComponent("bin")
        let claude = try FakeClaude(email: "me@example.com").write(in: bin, outDir: out)
        evidence("given-parent-env.txt", "CLAUDE_CODE_OAUTH_TOKEN=qa-fake-token\nANTHROPIC_API_KEY=qa-fake-key\nCLAUDE_CONFIG_DIR=\(parentProfile)")

        let kc = FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))
        _ = try await runner(claude, kc).run(expectedEmail: nil)

        let names = Set(read("env-names", in: out).split(separator: " ").map(String.init))
        let shellAdded: Set = ["PWD", "SHLVL", "_", "OLDPWD", "__CF_USER_TEXT_ENCODING"]
        let want: Set = ["HOME", "USER", "LOGNAME", "PATH", "LANG", "TMPDIR", "CLAUDE_CONFIG_DIR"]
        let dir = read("config-dir", in: out), path = read("path", in: out)
        evidence("then-child-env-names.txt", names.sorted().joined(separator: " "))
        evidence("then-child-config-dir-and-path.txt", "CLAUDE_CONFIG_DIR=\(dir)\nPATH=\(path)")

        XCTAssertEqual(names.subtracting(shellAdded), want)
        XCTAssertNotEqual(dir, parentProfile)
        XCTAssertTrue(dir.hasPrefix(workRoot.path + "/"), "config dir \(dir) not under workRoot")
        // $TMPDIR ends in "/": the app normalises the folder it puts first.
        XCTAssertTrue(path.hasPrefix(bin.path.replacingOccurrences(of: "//", with: "/") + ":"), "PATH \(path)")
    }

    /// SI-03: eight endings, one cleanup each.
    func test_SI03_everyEndingDeletesFolderAndItem() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        enum Want { case result, failure(ClaudeSignIn.Failure) }
        struct Row { let label: String; let claude: FakeClaude; let item: Data?; let expected: String?
                     let want: Want; var timeout: TimeInterval = 600; var cancelAfter: Double?; var missing = false }
        let good = QAPayload.login(expiresAt: 1)
        let rows = [
            Row(label: "success", claude: FakeClaude(), item: good, expected: nil, want: .result),
            Row(label: "exit1", claude: FakeClaude(exitCode: 1), item: nil, expected: nil, want: .failure(.exited(1))),
            Row(label: "noItem", claude: FakeClaude(), item: nil, expected: nil, want: .failure(.noLogin)),
            Row(label: "blankRefresh", claude: FakeClaude(), item: QAPayload.login(refresh: "", expiresAt: 1), expected: nil, want: .failure(.noLogin)),
            Row(label: "wrongAccount", claude: FakeClaude(email: "other@example.com"), item: good, expected: "me@example.com", want: .failure(.wrongAccount("other@example.com"))),
            Row(label: "timedOut", claude: FakeClaude(sleep: 30), item: good, expected: nil, want: .failure(.timedOut), timeout: 0.5),
            Row(label: "cancelled", claude: FakeClaude(sleep: 30), item: good, expected: nil, want: .failure(.cancelled), cancelAfter: 0.3),
            Row(label: "claudeNotFound", claude: FakeClaude(), item: good, expected: nil, want: .failure(.claudeNotFound), missing: true),
        ]
        var log: [String] = []
        for (i, row) in rows.enumerated() {
            let out = sandbox.appendingPathComponent("out\(i)")
            var claude = try row.claude.write(in: sandbox.appendingPathComponent("bin\(i)"), outDir: out)
            if row.missing { claude = sandbox.appendingPathComponent("no-such/claude").path }
            let kc = FakeKeychain(serveAny: row.item)
            let r = runner(claude, kc)
            if let after = row.cancelAfter {
                DispatchQueue.global().asyncAfter(deadline: .now() + after) { r.cancel() }
            }
            var got = "Result"
            do { _ = try await r.run(expectedEmail: row.expected, timeout: row.timeout) }
            catch let f as ClaudeSignIn.Failure { got = "\(f)" }
            let wantText: String
            switch row.want { case .result: wantText = "Result"; case .failure(let f): wantText = "\(f)" }

            let left = (try? FileManager.default.contentsOfDirectory(atPath: workRoot.path)) ?? []
            log.append("\(row.label): got \(got); workRoot left \(left); deletes \(kc.deletes)")
            XCTAssertEqual(got, wantText, row.label)
            XCTAssertEqual(left, [], "\(row.label): workRoot not empty")
            XCTAssertEqual(kc.deletes.count, 1, "\(row.label): deletes \(kc.deletes)")
            if row.missing {
                XCTAssertTrue(kc.deletes.first?.hasPrefix("Claude Code-credentials-") == true, "\(row.label): \(kc.deletes)")
            } else {
                let dir = read("config-dir", in: out)
                XCTAssertFalse(dir.isEmpty, "HARNESS: fake claude recorded no config dir (\(row.label))")
                XCTAssertEqual(kc.deletes, [KeychainService.serviceName(forConfigDir: dir, home: home.path)], row.label)
            }
        }
        evidence("when-endings-and-cleanup.txt", log.joined(separator: "\n"))
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock(); private var v: [URL] = []
        func add(_ u: URL) { lock.withLock { v.append(u) } }
        var all: [URL] { lock.withLock { v } }
    }

    /// SI-02: --email only when one is expected; the address is reported once, the first one.
    func test_SI02_emailArgumentOnlyWhenExpectedAndAddressOnce() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let out = sandbox.appendingPathComponent("out"), bin = sandbox.appendingPathComponent("bin")
        // sleep: keep the process alive past the output so the reader sees both addresses before exit.
        let claude = try FakeClaude(email: "me@example.com", sleep: 1, addresses: 2).write(in: bin, outDir: out)
        evidence("given-fake-claude.txt", "prints 2 different oauth/authorize addresses 0.3 s apart; records its arguments")

        var args: [String] = [], urls: [[URL]] = []
        for expected in ["me@example.com", nil] as [String?] {
            let box = Box()
            let kc = FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))
            _ = try await runner(claude, kc).run(expectedEmail: expected, onURL: { box.add($0) })
            args.append(read("args", in: out)); urls.append(box.all)
        }
        evidence("then-arguments-and-urls.txt", zip(args, urls).map { "\($0) | onURL: \($1.map(\.absoluteString))" }.joined(separator: "\n"))
        XCTAssertEqual(args, ["auth login --claudeai --email me@example.com", "auth login --claudeai"])
        for u in urls { XCTAssertEqual(u.map(\.absoluteString), ["https://claude.ai/oauth/authorize?code=true"]) }
    }

    private func setAge(_ dir: URL, minutes: Double) throws {
        try FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-minutes * 60)], ofItemAtPath: dir.path)
    }

    /// SI-04: the sweep takes folders older than 20 min (UUID names only) with their item.
    func test_SI04_sweepRemovesOnlyOldLeftoversAndTheirItems() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let a = workRoot.appendingPathComponent(UUID().uuidString), b = workRoot.appendingPathComponent(UUID().uuidString)
        let notes = workRoot.appendingPathComponent("notes")
        for d in [a, b, notes] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        try setAge(a, minutes: 21); try setAge(b, minutes: 19); try setAge(notes, minutes: 60)
        let svc = { (d: URL) in KeychainService.serviceName(forConfigDir: d.path, home: self.home.path) }
        let kc = FakeKeychain(items: [svc(a): QAPayload.login(expiresAt: 1), svc(b): QAPayload.login(expiresAt: 1)])
        let claude = try FakeClaude(exitCode: 1).write(in: sandbox.appendingPathComponent("bin"), outDir: sandbox.appendingPathComponent("out"))
        evidence("given-workroot.txt", "\(a.lastPathComponent) 21 min\n\(b.lastPathComponent) 19 min\nnotes 60 min (not a UUID)")

        do { _ = try await runner(claude, kc).run(expectedEmail: nil); XCTFail("expected exited(1)") }
        catch let f as ClaudeSignIn.Failure { XCTAssertEqual(f, .exited(1)) }

        let fm = FileManager.default
        evidence("then-state.txt", "exists: a=\(fm.fileExists(atPath: a.path)) b=\(fm.fileExists(atPath: b.path)) notes=\(fm.fileExists(atPath: notes.path))\ndeletes: \(kc.deletes)")
        XCTAssertFalse(fm.fileExists(atPath: a.path))
        XCTAssertTrue(kc.deletes.contains(svc(a)))
        XCTAssertTrue(fm.fileExists(atPath: b.path))
        XCTAssertTrue(fm.fileExists(atPath: notes.path))
        XCTAssertFalse(kc.deletes.contains(svc(b)))
        XCTAssertTrue(kc.has(svc(b)))
    }

    /// SI-05: an item whose delete failed is retried at a later run.
    func test_SI05_failedItemDeleteIsRetriedLater() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let out1 = sandbox.appendingPathComponent("out1")
        let good = try FakeClaude().write(in: sandbox.appendingPathComponent("bin1"), outDir: out1)
        let kc = FakeKeychain(serveAny: QAPayload.login(expiresAt: 1), refuseFirstDelete: true)
        _ = try await runner(good, kc).run(expectedEmail: nil)
        let item1 = KeychainService.serviceName(forConfigDir: read("config-dir", in: out1), home: home.path)
        let leftFolders = (try? FileManager.default.contentsOfDirectory(atPath: workRoot.path)) ?? []
        for n in leftFolders { try setAge(workRoot.appendingPathComponent(n), minutes: 21) }

        let bad = try FakeClaude(exitCode: 1).write(in: sandbox.appendingPathComponent("bin2"), outDir: sandbox.appendingPathComponent("out2"))
        _ = try? await runner(bad, kc).run(expectedEmail: nil)
        evidence("given-run1.txt", "run 1 succeeded; its delete of \(item1) was refused; folders left in workRoot: \(leftFolders)")
        evidence("then-after-run2.txt", "item of run 1 still in keychain: \(kc.has(item1))\ndeletes: \(kc.deletes)")
        XCTAssertFalse(item1.isEmpty || item1 == KeychainService.serviceName(forConfigDir: "", home: home.path), "HARNESS: no config dir recorded")
        XCTAssertFalse(kc.has(item1))
    }

    /// SI-08 (F-5 guard): a refused delete keeps the sign-in folder; a normal one leaves none.
    func test_SI08_refusedDeleteKeepsTheFolderOnlyUntilTheItemIsGone() async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let claude = try FakeClaude().write(in: sandbox.appendingPathComponent("bin"), outDir: sandbox.appendingPathComponent("out"))
        func folders() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: workRoot.path)) ?? [] }
        _ = try await runner(claude, FakeKeychain(serveAny: QAPayload.login(expiresAt: 1))).run(expectedEmail: nil)
        let normal = folders()
        _ = try await runner(claude, FakeKeychain(serveAny: QAPayload.login(expiresAt: 1), refuseFirstDelete: true)).run(expectedEmail: nil)
        let refused = folders()
        evidence("then-folders.txt", "normal keychain: \(normal)\nrefused first delete: \(refused)")
        XCTAssertEqual(normal, [])
        XCTAssertEqual(refused.count, 1)
    }

    /// SI-06: only /usr/bin/security writes or deletes the app's items.
    func test_SI06_noSecItemWritersInSources() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        var scanned = 0, bad: [String] = [], copyMatching: Set<String> = []
        for sub in ["AgentsMonitorKit/Sources", "AgentsMonitor"] {
            guard let en = FileManager.default.enumerator(at: root.appendingPathComponent(sub), includingPropertiesForKeys: nil) else { continue }
            for case let f as URL in en where f.pathExtension == "swift" {
                guard let text = try? String(contentsOf: f, encoding: .utf8) else { continue }
                scanned += 1
                for (n, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                    for sym in ["SecItemAdd(", "SecItemUpdate(", "SecItemDelete("] where line.contains(sym) { bad.append("\(f.lastPathComponent):\(n + 1) \(sym)") }
                    if line.contains("SecItemCopyMatching(") { copyMatching.insert(f.lastPathComponent) }
                }
            }
        }
        evidence("given-scan.txt", "swift files scanned: \(scanned) under \(root.lastPathComponent)/{AgentsMonitorKit/Sources, AgentsMonitor}")
        evidence("then-hits.txt", "SecItemAdd/Update/Delete hits: \(bad)\nSecItemCopyMatching in: \(copyMatching.sorted())")
        XCTAssertGreaterThan(scanned, 10, "HARNESS: sources not found from #filePath")
        XCTAssertEqual(bad, [])
        XCTAssertEqual(copyMatching, ["KeychainService.swift"])
    }
}
