import Foundation
import XCTest
@testable import AgentsMonitorKit

final class AccountFileTests: XCTestCase {
    func testWalkStoredStringsForLeaks() throws {
        let home = "/fixture-home"
        var account = Account(id: Vectors.work, name: "Work", kind: .local(configDirPath: home + "/.claude"),
                              ntfyEnabled: true, ntfyTopicOverride: "test-topic")
        account.loginEmail = "test@example.invalid"
        var settings = Settings()
        settings.alertStyles = ["warning": "capsule"]
        var attempted = 0
        func inject<T: Codable>(_ source: T, export: (T) throws -> String) throws {
            func replacingStrings(in value: Any, use: (Any, String) throws -> Void) rethrows {
                switch value {
                case is String:
                    let patterns = ["fixture-\(attempted)@example.invalid", "sk-fixture-\(attempted)",
                                    "/fixture-\(attempted)/private", "fixture-topic-\(attempted)-" + String(repeating: "x", count: 32)]
                    attempted += 1
                    for marker in patterns { try use(marker, marker) }
                case let fields as [String: Any]:
                    for (key, child) in fields.sorted(by: { $0.key < $1.key }) {
                        try replacingStrings(in: child) { changed, marker in
                            var root = fields
                            root[key] = changed
                            try use(root, marker)
                        }
                    }
                case let array as [Any]:
                    for (i, child) in array.enumerated() {
                        try replacingStrings(in: child) { changed, marker in
                            var root = array
                            root[i] = changed
                            try use(root, marker)
                        }
                    }
                default: break
                }
            }
            try replacingStrings(in: Vectors.encoded(source)) { object, marker in
                // Stored enum and UUID fields can reject arbitrary text before it reaches export.
                guard let patched = try? JSONDecoder().decode(T.self, from: Vectors.data(object)) else { return }
                let text = try export(patched)
                XCTAssertFalse(text.contains(marker))
            }
        }
        try inject(account) {
            try AccountFile.export(accounts: [$0], settings: settings, home: home, folderFacts: [".claude": .folder]).text
        }
        try inject(settings) {
            try AccountFile.export(accounts: [account], settings: $0, home: home, folderFacts: [".claude": .folder]).text
        }
        XCTAssertGreaterThan(attempted, 20)
    }

    func testFolderGrammarAndNameRules() {
        for bad in ["..", ".claude-..", ".claude-x.", ".claude-x/y", ".claude-x\\y", ".claude-C:",
                    "CON", "COM1", ".claude-mcp-store", ".CLAUDE-MCP-STORE", ".claude-😀", ".claude-json."] {
            XCTAssertFalse(AccountFile.validFolder(bad, for: .claude), bad)
        }
        for good in [".claude", ".claude2", ".claude-Al_1.a", ".Claude-work"] {
            XCTAssertTrue(AccountFile.validFolder(good, for: .claude), good)
            XCTAssertFalse(AccountFile.validFolder(good, for: .codex), good)
        }
        for bad in ["", "id@example.invalid", "a/b", "a\\b", "a://b", "SK-fixture", "line\nfeed", "\u{0085}",
                    String(repeating: "a", count: 32), String(repeating: "x ", count: 33)] {
            XCTAssertFalse(AccountFile.safeName(bad), bad)
        }
        XCTAssertNil(AccountFile.portableFolder("/fixture-home/\u{301}.claude", for: .claude, home: "/fixture-home"))
        XCTAssertTrue(AccountFile.safeName("Work \"A\" 😀"))
        XCTAssertNotEqual(AccountFile.nameKey("É"), AccountFile.nameKey("é"))
        XCTAssertNotEqual(AccountFile.nameKey("é"), AccountFile.nameKey("e\u{301}"))
    }

    func testSharedTextRulesLookPastCombiningMarks() {
        for name in ["a@\u{301}b", "a/\u{301}b", "a\\\u{301}b", "sk-\u{301}b", "Team SK-fixture", "éSk-1"] {
            XCTAssertFalse(AccountFile.safeName(name), name)
        }
        for scalar in [0x061c, 0x200e, 0x200f, 0x2028, 0x2029] + Array(0x202a...0x202e) + Array(0x2066...0x2069) {
            XCTAssertFalse(AccountFile.safeName("Before" + String(UnicodeScalar(scalar)!) + "After"), String(scalar, radix: 16))
        }
        for name in ["Desk-1", "aSK-1", "9sk-1", "Café"] { XCTAssertTrue(AccountFile.safeName(name), name) }
    }

    func testFolderSecretsAreLeftOutAndPortableFoldersAreVisible() throws {
        let home = "/fixture-home"
        let long = String(repeating: "Q", count: 32)
        let names = [".claude-Desk-1", ".claude-sk-fixture", ".claude-team_SK-fixture",
                     ".claude-work." + long, ".claude-" + String(repeating: "Q", count: 31) + "-work"]
        let accounts = names.enumerated().map { i, name in
            Account(name: "Work \(i)", kind: .local(configDirPath: home + "/" + name))
        }
        let facts = Dictionary(uniqueKeysWithValues: names.map { ($0, AccountFile.FolderFact.folder) })
        let report = try AccountFile.export(accounts: accounts, settings: Settings(), home: home, folderFacts: facts)
        XCTAssertEqual(report.included, ["Work 0 (\(names[0]))", "Work 4 (\(names[4]))"])
        XCTAssertEqual(report.leftOut.count, 3)
        for secret in names[1...3] {
            XCTAssertFalse(report.text.contains(secret))
            XCTAssertFalse(report.leftOut.joined().contains(secret))
        }
        XCTAssertNoThrow(try AccountFile.read(report.data))
    }

    func testStyleNamesAgreeWithTheApp() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("AgentsMonitor/PopupStyles.swift"), encoding: .utf8)
        let declaration = try XCTUnwrap(source.range(of: #"enum PopupStyle: [^\n]+\{\n([\s\S]*?)\n    ///"#, options: .regularExpression))
        let cases = source[declaration].split(separator: "\n").flatMap { line -> [String] in
            let declaration = line.trimmingCharacters(in: .whitespaces)
            guard declaration.hasPrefix("case ") else { return [] }
            return declaration.dropFirst(5).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        XCTAssertEqual(Set(cases), AlertCase.portableStyleNames)
    }

    func testBoundedReadAndFolderLinks() throws {
        try withAccountFileFolder { home in
            let plain = home.appendingPathComponent(".claude")
            let link = home.appendingPathComponent(".claude-link")
            let dangling = home.appendingPathComponent(".codex-link")
            try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: plain)
            try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: home.appendingPathComponent("absent"))
            XCTAssertEqual(AccountFile.folderFact(".claude", home: home.path), .folder)
            XCTAssertEqual(AccountFile.folderFact(".claude-link", home: home.path), .blocked)
            XCTAssertEqual(AccountFile.folderFact(".codex-link", home: home.path), .blocked)
            XCTAssertEqual(AccountFile.folderFact(".codex-free", home: home.path), .missing)
            try FileManager.default.createSymbolicLink(at: plain.appendingPathComponent(".claude.json"), withDestinationURL: dangling)
            XCTAssertEqual(AccountFile.folderFact(".claude", home: home.path), .blocked)

            let file = home.appendingPathComponent("accounts.json")
            XCTAssertThrowsError(try AccountFile.read(from: file)) { XCTAssertEqual($0 as? AccountFileError, .unreadable) }
            try Data(repeating: 32, count: AccountFile.maxBytes + 1).write(to: file)
            XCTAssertThrowsError(try AccountFile.read(from: file)) { XCTAssertEqual($0 as? AccountFileError, .tooLarge) }
            let exported = try AccountFile.export(accounts: [], settings: Settings(), home: home.path)
            try exported.write(to: file)
            XCTAssertNoThrow(try AccountFile.read(from: file))
        }
    }

    @MainActor
    func testApplyAndRestartThenUndoAfterEditsAndSignIn() async throws {
        try await withAccountImportStore { store, defaults, login, home, refreshes in
            let local = Account(id: Vectors.work, name: "Before", kind: .local(configDirPath: home.path + "/.claude"),
                                ntfyEnabled: true, ntfyTopicOverride: "fixture-topic")
            let spare = Account(id: Vectors.personal, name: "Local only", kind: .remote)
            store.accounts = [local, spare]
            store.settings.ntfyDefaultTopic = "fixture-default"
            store.settings.look.numberFollows = local.id.uuidString
            store.settings.alertStyles = ["warning": "meter", "critical": "classic"]
            var incoming = Settings()
            incoming.pollSeconds = 180
            incoming.thresholds = .init(warning: 60, critical: 90)
            incoming.look.cardGap = 12
            incoming.look.numberFollows = NumberFollow.worst
            incoming.alertStyles = ["warning": "capsule"]
            let accounts = [
                Account(name: "After", kind: local.kind, desktopAlerts: false, placement: .hidden),
                Account(name: "Signed in later", kind: .remote), Account(name: "No sign-in", kind: .remote),
                Account(name: "Changed kind", kind: .remote), Account(name: "Legacy login", kind: .remote),
                Account(name: "Unknown login", kind: .remote)
            ]
            let file = try AccountFile.read(AccountFile.export(accounts: accounts, settings: incoming, home: home.path).data)
            let plan = store.planAccountImport(file, choices: .init(takeSettings: true), home: home.path)
            let applied = try await store.applyAccountImport(plan)
            XCTAssertEqual(applied.needsSignIn, accounts.dropFirst().map(\.name))
            XCTAssertTrue(applied.canUndo)
            XCTAssertEqual(store.accounts.map(\.name), ["After", "Local only"] + applied.added)
            XCTAssertEqual(store.accounts[0].ntfyTopicOverride, local.ntfyTopicOverride)
            XCTAssertEqual(store.settings.ntfyDefaultTopic, "fixture-default")
            XCTAssertEqual(store.settings.alertStyles, ["warning": "capsule", "critical": "classic"])
            XCTAssertEqual(store.states[store.accounts[2].id], .idle)
            XCTAssertNil(store.accounts[2].loginEmail)
            XCTAssertFalse(store.accounts[2].ntfyEnabled)
            XCTAssertEqual(refreshes.values, [true])
            let attrs = try FileManager.default.attributesOfItem(atPath: store.accountImportBackupURL.path)
            XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)

            let savedAccounts = try XCTUnwrap(defaults.data(forKey: "AgentsMonitor.accounts"))
            let savedSettings = try XCTUnwrap(defaults.data(forKey: "AgentsMonitor.settings"))
            let restarted = AppStore(defaults: defaults, credentialStore: login.store,
                                     accountImportBackupFolder: store.accountImportBackupURL.deletingLastPathComponent(),
                                     accountImportRefresh: { refreshes.values.append($0) })
            restarted.accounts = try JSONDecoder().decode([Account].self, from: savedAccounts)
            restarted.settings = try JSONDecoder().decode(Settings.self, from: savedSettings)
            XCTAssertTrue(restarted.canUndoAccountImport)
            restarted.accounts[0].placement = .more
            restarted.accounts[4].kind = .local(configDirPath: home.path + "/.claude2")
            restarted.settings.look.cardGap = 13
            restarted.settings.thresholds.critical = 75
            let later = Account(name: "Added later", kind: .remote)
            restarted.accounts.append(later)
            let signedIn = restarted.accounts[2].id, legacy = restarted.accounts[5].id, unknown = restarted.accounts[6].id
            let payload = QAPayload.login(expiresAt: nil)
            try await login.store.storeRemoteCredentials(payload, accountId: signedIn)
            login.legacyHas = legacy
            login.unknown = unknown
            XCTAssertNil(restarted.accounts[2].loginEmail)

            let undo = try await restarted.undoAccountImport()
            XCTAssertEqual(undo.removed, ["No sign-in"])
            XCTAssertEqual(undo.kept, ["Signed in later", "Changed kind", "Legacy login", "Unknown login"])
            XCTAssertEqual(restarted.accounts[0].name, local.name)
            XCTAssertTrue(restarted.accounts[0].desktopAlerts)
            XCTAssertEqual(restarted.accounts[0].placement, .more)
            XCTAssertEqual(restarted.accounts.last, later)
            XCTAssertEqual(restarted.settings.look.cardGap, 13)
            XCTAssertEqual(restarted.settings.look.numberFollows, local.id.uuidString)
            XCTAssertEqual(restarted.settings.thresholds, .init(warning: 60, critical: 75))
            XCTAssertEqual(restarted.settings.alertStyles, ["warning": "meter", "critical": "classic"])
            XCTAssertEqual(restarted.settings.pollSeconds, 300)
            XCTAssertFalse(restarted.canUndoAccountImport)
            XCTAssertEqual(refreshes.values, [true, true])
            XCTAssertTrue(login.chain.reads.isEmpty)
            XCTAssertTrue(login.chain.deletes.isEmpty)
        }
    }

    @MainActor
    func testUndoIsOfferedOnlyWhileSomethingIsLeft() async throws {
        try await withAccountImportStore { store, defaults, login, home, _ in
            var incoming = Settings()
            incoming.soundEnabled = false
            let file = try AccountFile.read(AccountFile.export(accounts: [Account(name: "Sample", kind: .remote)], settings: incoming, home: home.path).data)
            _ = try await store.applyAccountImport(store.planAccountImport(file, choices: .init(takeSettings: true), home: home.path))
            let backup = try Data(contentsOf: store.accountImportBackupURL)
            XCTAssertTrue(store.canUndoAccountImport)
            store.accounts = []
            XCTAssertTrue(store.canUndoAccountImport, "the sound")
            store.settings.soundEnabled = true
            XCTAssertFalse(store.canUndoAccountImport)
            store.settings.soundEnabled = false
            _ = try await store.undoAccountImport()
            XCTAssertFalse(store.canUndoAccountImport)
            // The file could not be deleted: still nothing to undo after a restart.
            try backup.write(to: store.accountImportBackupURL)
            let restarted = AppStore(defaults: defaults, credentialStore: login.store,
                                     accountImportBackupFolder: store.accountImportBackupURL.deletingLastPathComponent())
            restarted.accounts = store.accounts
            restarted.settings = store.settings
            XCTAssertFalse(restarted.canUndoAccountImport)
        }
    }

    @MainActor
    func testStalePlanAndFailedBackupLeaveStateAlone() async throws {
        try await withAccountImportStore { store, defaults, _, home, refreshes in
            let accounts = [Account(name: "One", kind: .remote),
                            Account(name: "Two", kind: .local(configDirPath: home.path + "/.codex-work"), provider: .codex)]
            let file = try AccountFile.read(AccountFile.export(accounts: accounts, settings: Settings(), home: home.path).data)
            let plan = store.planAccountImport(file, home: home.path)
            store.settings.providerColors = false
            await refuse(.stale) { try await store.applyAccountImport(plan) }
            store.settings.providerColors = true
            let codex = home.appendingPathComponent(".codex-work")
            try FileManager.default.createSymbolicLink(at: codex, withDestinationURL: home.appendingPathComponent("absent"))
            await refuse(.stale) { try await store.applyAccountImport(plan) }
            try FileManager.default.removeItem(at: codex)

            let folder = store.accountImportBackupURL.deletingLastPathComponent()
            try Data("occupied".utf8).write(to: folder)
            await refuse(.backup) { try await store.applyAccountImport(plan) }
            XCTAssertTrue(store.accounts.isEmpty)
            XCTAssertEqual(store.settings, Settings())
            XCTAssertNil(defaults.data(forKey: "AgentsMonitor.accounts"))
            XCTAssertFalse(store.canUndoAccountImport)
            XCTAssertTrue(refreshes.values.isEmpty)
        }
    }

    @MainActor
    func testImportKeepsExistingFolderSpellingAndUndoLeavesFolderLogin() async throws {
        try await withAccountImportStore { store, _, login, home, _ in
            let folders = [".claude", ".claude-work", ".codex-lab"]
            for folder in folders {
                try FileManager.default.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: false)
            }
            let auth = home.appendingPathComponent(".codex-lab/auth.json")
            let fakeLogin = Data("fixture login remains here".utf8)
            try fakeLogin.write(to: auth)
            let from = [".CLAUDE", ".claude-Work", ".codex-Lab"]
            let accounts = from.enumerated().map { i, folder in
                Account(name: "Work \(i)", kind: .local(configDirPath: home.path + "/" + folder), provider: i == 2 ? .codex : .claude)
            }
            let facts = Dictionary(uniqueKeysWithValues: from.map { ($0, AccountFile.FolderFact.folder) })
            let export = try AccountFile.export(accounts: accounts, settings: Settings(), home: home.path, folderFacts: facts)
            let plan = store.planAccountImport(try AccountFile.read(export.data), home: home.path)
            XCTAssertEqual(plan.folderSpellings, Dictionary(uniqueKeysWithValues: zip(from, folders)))
            XCTAssertTrue(plan.adds[0].contains("from .claude."))
            let applied = try await store.applyAccountImport(plan)
            XCTAssertEqual(applied.added, accounts.map(\.name))
            XCTAssertEqual(store.accounts.map(\.kind), folders.map { .local(configDirPath: home.path + "/" + $0) })
            let undo = try await store.undoAccountImport()
            XCTAssertEqual(undo.removed, accounts.map(\.name))
            XCTAssertEqual(try Data(contentsOf: auth), fakeLogin)
            XCTAssertTrue(login.chain.deletes.isEmpty)
        }
    }

    @MainActor
    func testAddOnlyRejectsAByteDifferentName() async throws {
        try await withAccountImportStore { store, _, _, home, _ in
            store.accounts = [Account(name: "Café", kind: .remote)]
            let incoming = Account(name: "Work", kind: .remote)
            let file = try AccountFile.read(AccountFile.export(accounts: [incoming], settings: Settings(), home: home.path).data)
            let plan = store.planAccountImport(file, home: home.path)
            let edited = "Cafe\u{301}"
            XCTAssertEqual(store.accounts[0].name, edited)
            store.accounts[0].name = edited
            await refuse(.stale) { try await store.applyAccountImport(plan) }
            XCTAssertEqual(Data(store.accounts[0].name.utf8), Data(edited.utf8))
            XCTAssertEqual(store.accounts.count, 1)
        }
    }

    @MainActor
    func testGeminiImportWaitsForSignInResultAndCanTimeOut() async throws {
        for timeout in [Duration.seconds(2), .milliseconds(5)] {
            try await withAccountImportStore { store, _, _, home, _ in
                store.geminiClient = GeminiUsageClient(run: {
                    try? await Task.sleep(for: .milliseconds(150))
                    return .failure(.signedOut)
                })
                let gemini = AppStore.geminiAccount(home: home.path)
                let file = try AccountFile.read(AccountFile.export(accounts: [gemini], settings: Settings(), home: home.path).data)
                let plan = store.planAccountImport(file, home: home.path)
                let result = try await store.applyAccountImport(plan, geminiWait: timeout)
                let account = try XCTUnwrap(store.accounts.first)
                if timeout == .seconds(2) {
                    XCTAssertEqual(result.needsSignIn, ["Gemini"])
                    XCTAssertEqual(store.states[account.id], .notLoggedIn)
                } else {
                    XCTAssertEqual(result.needsSignIn, [])
                    XCTAssertEqual(result.sentences, ["“Gemini” was not checked."])
                    XCTAssertEqual(store.states[account.id], .idle)
                    let finished = await store.waitForImportedGemini(account, until: ContinuousClock.now + .seconds(2))
                    XCTAssertTrue(finished)
                    XCTAssertEqual(store.states[account.id], .notLoggedIn)
                }
            }
        }
    }

    func testBackupVersionIsRequiredAndChecked() throws {
        try withAccountFileFolder { folder in
            let url = folder.appendingPathComponent("backups/account-import.json")
            for version in [1, 2, nil] {
                let json = version.map { #"{"version":\#($0),"added":[],"accounts":[],"settings":[]}"# }
                    ?? #"{"added":[],"accounts":[],"settings":[]}"#
                try AccountImportBackup.write(Data(json.utf8), to: url)
                if version == 1 {
                    XCTAssertEqual(try AccountImportBackup.read(from: url).version, 1)
                } else {
                    XCTAssertThrowsError(try AccountImportBackup.read(from: url)) {
                        XCTAssertEqual($0 as? AccountFileError, .backup)
                    }
                }
            }
        }
    }

    @MainActor
    func testUndoReservationBlocksLateSignIn() async throws {
        try await withAccountImportStore { _, _, login, _, _ in
            let removed = Vectors.work, retained = Vectors.personal
            let reserved = await login.store.reserveUnsignedForAccountUndo([removed, retained])
            XCTAssertEqual(reserved, [removed, retained])
            let payload = QAPayload.login(expiresAt: nil)
            do {
                try await login.store.storeRemoteCredentials(payload, accountId: removed)
                XCTFail("An account reserved for undo accepted a sign-in.")
            } catch { XCTAssertEqual(error as? CredentialError, .notFound) }
            await login.store.finishAccountUndo(reserved: reserved, removed: [removed])
            do {
                try await login.store.storeRemoteCredentials(payload, accountId: removed)
                XCTFail("A removed account accepted a sign-in.")
            } catch { XCTAssertEqual(error as? CredentialError, .notFound) }
            try await login.store.storeRemoteCredentials(payload, accountId: retained)
        }
    }

    @MainActor
    private func refuse<T>(_ expected: AccountFileError, _ run: () async throws -> T) async {
        do {
            _ = try await run()
            XCTFail("Expected \(expected)")
        } catch { XCTAssertEqual(error as? AccountFileError, expected) }
    }
}

private func withAccountFileFolder<T>(_ run: (URL) throws -> T) throws -> T {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: folder) }
    return try run(folder)
}

private final class AccountImportLogins: @unchecked Sendable {
    let chain = FakeKeychain()
    private let box = LoginBox()
    private let lock = NSLock()
    private var legacy: UUID?
    private var indeterminate: UUID?
    var legacyHas: UUID? { get { lock.withLock { legacy } } set { lock.withLock { legacy = newValue } } }
    var unknown: UUID? { get { lock.withLock { indeterminate } } set { lock.withLock { indeterminate = newValue } } }

    lazy var store: CredentialStore = {
        let items = LoginItems(read: { try self.chain.readItem($0) }, write: box.items.write, delete: { self.chain.deleteItem($0) },
                               exists: { service in
                                   if self.unknown.map(KeychainService.ownedServiceName) == service { return nil }
                                   if self.legacyHas.map(KeychainService.legacyOwnedServiceName) == service { return true }
                                   return self.boxHas(service)
                               })
        return CredentialStore(items: items)
    }()

    private func boxHas(_ service: String) -> Bool {
        let prefix = KeychainService.ownedServiceName(accountId: Vectors.work).dropLast(36)
        guard service.hasPrefix(prefix), let id = UUID(uuidString: String(service.dropFirst(prefix.count))) else { return false }
        return box[id] != nil
    }
}

@MainActor private final class ImportRefreshes { var values: [Bool] = [] }

@MainActor
private func withAccountImportStore(_ run: (AppStore, UserDefaults, AccountImportLogins, URL, ImportRefreshes) async throws -> Void) async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let suite = "AccountImportTests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: home)
    }
    let logins = AccountImportLogins()
    let refreshes = ImportRefreshes()
    let store = AppStore(defaults: defaults, credentialStore: logins.store,
                         accountImportBackupFolder: home.appendingPathComponent("backups"),
                         accountImportRefresh: { refreshes.values.append($0) })
    try await run(store, defaults, logins, home, refreshes)
}
