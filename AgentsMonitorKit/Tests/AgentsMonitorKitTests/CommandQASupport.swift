// QA harness H-14 and H-15: a live made-up store behind the command engine, and fake peers. Made-up data only.
import Darwin
import Foundation
import XCTest
@testable import AgentsMonitorKit

/// `StoreCommandHost` with its usage checks switched off (a check would read the Keychain), and in-memory app switches.
@MainActor
final class QAHost: CommandHost {
    var inner: StoreCommandHost!
    var switches: [CommandAppSwitch: Bool] = [.openAtLogin: false, .updateChecks: true, .updateInstall: false, .usageData: true]
    var reader: ((String, Provider) async throws -> Account?)?

    func state() -> CommandState { inner.state() }
    func commit(_ change: CommandChange) async throws { try await inner.commit(change) }
    func refresh() async {}
    var refreshRequests = 0
    func requestRefresh() -> Task<Void, Never> { refreshRequests += 1; return Task {} }
    func recentSamples() -> [UsageSample] { inner.recentSamples() }
    func readFolder(_ path: String, provider: Provider) async throws -> Account? {
        if let reader { return try await reader(path, provider) }
        return try await inner.readFolder(path, provider: provider)
    }
    func ownLoginKept(_ accountID: UUID) async -> Bool? { await inner.ownLoginKept(accountID) }
    func planImport(_ file: AccountFile, choices: AccountImportChoices) throws -> AccountImportPlan {
        try inner.planImport(file, choices: choices)
    }
    func applyImport(_ plan: AccountImportPlan, makeID: () -> UUID) throws { try inner.applyImport(plan, makeID: makeID) }
    func exportAccounts() throws -> String { try inner.exportAccounts() }
    func appSwitch(_ key: CommandAppSwitch) -> Bool? { switches[key] }
    func setAppSwitch(_ key: CommandAppSwitch, _ value: Bool) throws { switches[key] = value }
}

/// One store in `folder`, with its own settings suite, and a sandbox home under it.
@MainActor
struct QALive {
    let folder: URL
    let home: URL
    let store: AppStore
    let host = QAHost()
    private let defaults: UserDefaults

    /// The app quit and opened again: a new store over the same settings.
    func restarted() -> AppStore {
        let next = AppStore(defaults: defaults, credentialStore: CredentialStore(items: .empty, home: home.path),
                            accountImportBackupFolder: folder.appendingPathComponent("backups"))
        next.bootstrap()
        return next
    }

    var backup: URL { folder.appendingPathComponent("backups/account-import.json") }

    init(_ test: QACase) throws {
        let folder = test.sandbox.appendingPathComponent(UUID().uuidString)
        let home = folder.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let suite = folder.appendingPathComponent("qa-store").path
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        test.addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let items = LoginItems(read: { _ in
            XCTFail("A command must never read a saved credential.")
            throw CredentialError.notFound
        }, write: { _, _ in XCTFail("A command must never write a credential.") },
           delete: { _ in XCTFail("A command must never delete a credential."); return false },
           exists: { _ in false })
        store = AppStore(defaults: defaults, credentialStore: CredentialStore(items: items, home: home.path),
                         accountImportBackupFolder: folder.appendingPathComponent("backups"),
                         accountImportRefresh: { _ in })
        self.folder = folder
        self.home = home
        self.defaults = defaults
        host.inner = StoreCommandHost(store: store, version: "1.0", home: home.path, now: { commandVectorNow },
                                      appSwitch: { [host] in host.switches[$0] },
                                      setAppSwitch: { [host] in host.switches[$0] = $1 },
                                      secretPresence: { _ in false })
    }

    @discardableResult
    func run(_ args: [String], input: String? = nil) async -> CommandAnswer {
        await CommandEngine().run(CommandCall(args: args, input: input, folder: folder.path),
                                  state: host.state(), history: [], now: commandVectorNow, home: home.path, host: host)
    }

    /// Everything a command could have changed, for "nothing changed" asserts.
    func snapshot() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let parts: [Data] = [try encoder.encode(store.accounts), try encoder.encode(store.settings),
                             try encoder.encode(store.spendRules), try encoder.encode(store.spendGroups),
                             try encoder.encode(store.openRouterKeys)]
        let switches = host.switches.map { "\($0.key.rawValue)=\($0.value)" }.sorted()
        return (parts.map { String(decoding: $0, as: UTF8.self) } + switches).joined(separator: "\n")
    }

    /// An account file as the app writes it. Folders are relative to the made-up home.
    func exportFile(_ accounts: [Account], settings: Settings = Settings()) throws -> String {
        var facts: [String: AccountFile.FolderFact] = [:]
        for account in accounts {
            if case .local(let path) = account.kind { facts[String(path.dropFirst(home.path.count + 1))] = .missing }
        }
        return try AccountFile.export(accounts: accounts, settings: settings, home: home.path, folderFacts: facts).text
    }

    func folderAccount(_ name: String, _ folderName: String) -> Account {
        Account(name: name, kind: .local(configDirPath: home.appendingPathComponent(folderName).path))
    }
}

func qaText(_ calls: [(String, CommandAnswer)]) -> String {
    calls.map { "$ \($0.0)\n[exit \($0.1.exit)]\n\($0.1.out)\($0.1.err)" }.joined(separator: "\n")
}

/// Holds folder reads until the test lets them go, one at a time and in any order.
@MainActor
final class QAGate {
    private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]
    private(set) var entered = 0

    func hold() async {
        let number = entered
        entered += 1
        await withCheckedContinuation { waiting[number] = $0 }
    }

    /// Waits until `count` reads are held; false after about 5 seconds.
    func reached(_ count: Int) async -> Bool {
        for _ in 0..<500 where entered < count { try? await Task.sleep(for: .milliseconds(10)) }
        return entered >= count
    }

    func release(_ number: Int) { waiting.removeValue(forKey: number)?.resume() }
}

/// H-15: a listener on the fixture's socket that reads one request line and closes without answering.
final class QAClosingPeer: @unchecked Sendable {
    private let fd: Int32
    private let lock = NSLock()
    private var lines: [String] = []

    var requests: [String] { lock.withLock { lines } }

    init(path: String) throws {
        let fd = try CommandSocket.make()
        try CommandSocket.bind(fd, to: CommandSocket.address(path))
        guard listen(fd, 4) == 0 else { throw CommandIOError.system(errno) }
        self.fd = fd
        Thread.detachNewThread { [self] in
            while true {
                let peer = accept(fd, nil, nil)
                if peer < 0 {
                    if errno == EINTR || errno == EAGAIN { usleep(10_000); continue }
                    return  // closed by stop()
                }
                if let data = try? CommandSocket.read(from: peer, until: .now + .seconds(5)) {
                    lock.withLock { lines.append(String(decoding: data, as: UTF8.self)) }
                }
                close(peer)
            }
        }
    }

    func stop() { close(fd) }
}
