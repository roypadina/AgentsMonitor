import Foundation
import XCTest
@testable import AgentsMonitorKit

/// Items in memory, made-up tokens, answers of a stub: neither the Keychain nor the network is touched.
final class LoginBox: @unchecked Sendable {
    private let lock = NSLock()
    private var held: [String: Data] = [:]
    private var refuses: (@Sendable (String) -> Bool)?
    private(set) var deletes = 0

    var items: LoginItems {
        LoginItems(read: { service in
            guard let data = self.lock.withLock({ self.held[service] }) else { throw CredentialError.notFound }
            return data
        }, write: { data, service in
            try self.lock.withLock {
                if self.refuses?(String(decoding: data, as: UTF8.self)) == true { throw CredentialError.badPayload }
                self.held[service] = data
            }
        }, delete: { service in
            self.lock.withLock { self.deletes += 1; self.held[service] = nil }
            return true
        })
    }

    subscript(id: UUID) -> String? {
        get { lock.withLock { held[KeychainService.ownedServiceName(accountId: id)] }.map { String(decoding: $0, as: UTF8.self) } }
        set { lock.withLock { held[KeychainService.ownedServiceName(accountId: id)] = newValue.map { Data($0.utf8) } } }
    }
    func putOld(_ id: UUID, _ login: String) { lock.withLock { held[KeychainService.legacyOwnedServiceName(accountId: id)] = Data(login.utf8) } }
    func refuse(_ rule: (@Sendable (String) -> Bool)?) { lock.withLock { refuses = rule } }
}

/// Answers of the token server, one after the other (the last one repeats), and what was asked.
final class TokenAnswers: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [StubProtocol.Answer]
    private var asked: [String] = []
    init(_ answers: StubProtocol.Answer...) { self.answers = answers }

    var requests: [String] { lock.withLock { asked } }
    var session: URLSession {
        StubProtocol.session { request in
            self.lock.withLock {
                self.asked.append(StubProtocol.body(of: request))
                return self.answers.count > 1 ? self.answers.removeFirst() : self.answers[0]
            }
        }
    }
}

final class OwnLoginTests: XCTestCase {
    private let account = Account(name: "Work", kind: .remote)
    private let box = LoginBox()
    private static let renewed = StubProtocol.Answer(body: #"{"access_token":"access-2","refresh_token":"refresh-2","expires_in":28800}"#)
    private static let refusal = StubProtocol.Answer(status: 400, body: #"{"error":"invalid_grant"}"#)

    private func login(_ access: String = "access-1", _ refresh: String? = "refresh-1", expiresIn: TimeInterval) -> String {
        let at = Int(Date().addingTimeInterval(expiresIn).timeIntervalSince1970 * 1000)
        return #"{"claudeAiOauth":{"accessToken":"\#(access)",\#(refresh.map { #""refreshToken":"\#($0)","# } ?? "")"expiresAt":\#(at),"subscriptionType":"max"}}"#
    }
    private func store(_ answers: TokenAnswers, patience: TimeInterval = 10) -> CredentialStore {
        CredentialStore(session: answers.session, items: box.items, patience: patience)
    }
    private func failure(_ run: () async throws -> Any) async -> Error? {
        do { _ = try await run(); return nil } catch { return error }
    }

    // Renewing

    func testARenewedLoginIsSavedAsBefore() async throws {
        box[account.id] = login(expiresIn: -10)
        let answers = TokenAnswers(Self.renewed)
        let token = try await store(answers).accessToken(for: account)
        XCTAssertEqual(token, "access-2")
        XCTAssertTrue(answers.requests[0].contains("refresh_token=refresh-1"), "the saved one is used up")
        // The shape 1.25.0 wrote and reads: the same fields, everything else kept, milliseconds.
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(box[account.id]).utf8)) as? [String: [String: Any]])
        let saved = try XCTUnwrap(root["claudeAiOauth"])
        XCTAssertEqual(Set(saved.keys), ["accessToken", "refreshToken", "expiresAt", "subscriptionType"])
        XCTAssertEqual(saved["refreshToken"] as? String, "refresh-2")
        XCTAssertEqual(try XCTUnwrap(saved["expiresAt"] as? Double) / 1000, Date().timeIntervalSince1970 + 28800, accuracy: 10)
    }

    func testARenewedLoginThatCannotBeSavedIsKeptAndSavedLater() async throws {
        box[account.id] = login(expiresIn: -10)
        box.refuse { $0.contains("refresh-2") }
        let answers = TokenAnswers(Self.renewed, Self.refusal)
        let store = store(answers)
        for _ in 0..<2 {
            let token = try? await store.accessToken(for: account)
            XCTAssertEqual(token, "access-2")
        }
        XCTAssertEqual(answers.requests.count, 1)
        box.refuse(nil)
        _ = try await store.accessToken(for: account)
        XCTAssertTrue(box[account.id]!.contains("refresh-2"))
    }

    func testNothingIsRenewedWhenTheKeychainTakesNothing() async {
        let before = login(expiresIn: -10)
        box[account.id] = before
        box.refuse { _ in true }
        let answers = TokenAnswers(Self.renewed)
        let error = await failure { try await store(answers).accessToken(for: account) }
        XCTAssertNotNil(error)
        XCTAssertEqual(answers.requests, [], "the refresh token would be used up for nothing")
        XCTAssertEqual(box[account.id], before)
    }

    func testAnAnswerThatComesTooLateForTheCheckIsNotLost() async throws {
        box[account.id] = login(expiresIn: -10)
        var slow = Self.renewed
        slow.delay = 0.6
        let answers = TokenAnswers(slow, Self.refusal)
        let store = store(answers, patience: 0.1)
        let start = Date()
        let late = await failure { try await store.accessToken(for: account) }
        XCTAssertEqual(late as? UsageError, .transport("timed out"))
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5, "the check itself does not wait for it")
        try await Task.sleep(nanoseconds: 900_000_000)
        let token = try await store.accessToken(for: account)
        XCTAssertEqual(token, "access-2")
        XCTAssertEqual(answers.requests.count, 1)
    }

    func testACheckThatIsCancelledDoesNotEndTheRenewal() async throws {
        box[account.id] = login(expiresIn: -10)
        var slow = Self.renewed
        slow.delay = 0.3
        let store = store(TokenAnswers(slow, Self.refusal))
        let check = Task { [account] in try await store.accessToken(for: account) }
        try await Task.sleep(nanoseconds: 100_000_000)
        check.cancel()
        _ = await check.result
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(box[account.id]!.contains("refresh-2"))
    }

    func testTwoChecksAtOnceRenewOnce() async throws {
        box[account.id] = login(expiresIn: -10)
        var slow = Self.renewed
        slow.delay = 0.2
        let answers = TokenAnswers(slow, Self.refusal)
        let store = store(answers)
        async let a = store.accessToken(for: account)
        async let b = store.accessToken(for: account)
        let both = try await [a, b]
        XCTAssertEqual(both, ["access-2", "access-2"])
        XCTAssertEqual(answers.requests.count, 1)
    }

    func testAnAnswerWithoutAnEndTimeIsNotLost() async throws {
        box[account.id] = login(expiresIn: -10)
        let answers = TokenAnswers(.init(body: #"{"access_token":"access-2","refresh_token":"refresh-2"}"#))
        let store = store(answers)
        let token = try await store.accessToken(for: account)
        XCTAssertEqual(token, "access-2")
        XCTAssertTrue(box[account.id]!.contains("refresh-2"))
        // Nor is it renewed at every check, also not after a restart.
        for store in [store, self.store(answers)] { _ = try await store.accessToken(for: account) }
        XCTAssertEqual(answers.requests.count, 1)
    }

    // Saying what went wrong

    func testOnlyTheServersOwnRefusalAsksForANewSignIn() async {
        let trouble: [(String, StubProtocol.Answer)] = [
            ("server down", .init(status: 503, body: "<html>")), ("no connection", .init(fails: true)), ("a firewall", .init(status: 403, body: "<html>")),
            ("a sign-in page of a hotel", .init(status: 200, body: "<html>")), ("400 without a word", .init(status: 400, body: "<html>")),
            ("throttled", .init(status: 429))]
        for (name, answer) in trouble {
            let before = login(expiresIn: -10)
            box[account.id] = before
            let error = await failure { try await store(TokenAnswers(answer)).accessToken(for: account) }
            switch AppStore.state(forError: error!, account: account) {
            case .failed, .rateLimited: break
            case let state: XCTFail("\(name): \(state)")
            }
            XCTAssertEqual(box[account.id], before, name)
        }
        box[account.id] = login(expiresIn: -10)
        let refused = await failure { try await store(TokenAnswers(Self.refusal)).accessToken(for: account) }
        XCTAssertEqual(AppStore.state(forError: refused!, account: account), .needsCredentialsRepaste)
    }

    // A login the server refuses before its time (shared with the Windows app)

    func testALoginRefusedBeforeItsTimeIsRenewedOnce() async throws {
        box[account.id] = login(expiresIn: 3 * 86400)  // renewed while the clock ran ahead
        let answers = TokenAnswers(Self.renewed, Self.refusal)
        let store = store(answers)
        let first = try await store.accessToken(for: account)
        XCTAssertEqual(first, "access-1")
        let renewed = try await store.accessToken(for: account, after401: true)
        XCTAssertEqual(renewed, "access-2")
        XCTAssertTrue(box[account.id]!.contains("refresh-2"))
        // Refused again although it is new: something else is wrong, renewing at every check won't help.
        let again = try await store.accessToken(for: account, after401: true)
        XCTAssertEqual(again, "access-2")
        XCTAssertEqual(answers.requests.count, 1)
    }

    func testANewLoginIsTriedBeforeItIsRenewed() async throws {
        box[account.id] = login(expiresIn: 86400)
        let answers = TokenAnswers(Self.renewed)
        let store = store(answers)
        _ = try await store.accessToken(for: account)
        try await store.storeRemoteCredentials(Data(login("access-9", "refresh-9", expiresIn: 86400).utf8), accountId: account.id, replacing: true)
        let token = try await store.accessToken(for: account, after401: true)
        XCTAssertEqual(token, "access-9")
        XCTAssertEqual(answers.requests, [])
    }

    // Saving and removing

    func testAnIncompleteLoginNeverReplacesASavedOne() async throws {
        let before = login(expiresIn: 86400)
        box[account.id] = before
        let store = store(TokenAnswers(Self.renewed))
        for bad in [login("access-9", nil, expiresIn: 86400), login("access-9", "", expiresIn: 86400), login("", "refresh-9", expiresIn: 86400)] {
            let error = await failure { try await store.storeRemoteCredentials(Data(bad.utf8), accountId: account.id, replacing: true) }
            XCTAssertNotNil(error)
            XCTAssertEqual(box[account.id], before)
        }
        // A new account may have one: it works until it runs out, and nothing is lost.
        let new = UUID()
        try await store.storeRemoteCredentials(Data(login("access-9", nil, expiresIn: 86400).utf8), accountId: new, replacing: false)
        XCTAssertNotNil(box[new])
    }

    func testTheSameLoginIsFound() async {
        let other = UUID(), empty = UUID()
        box[account.id] = login(expiresIn: 86400)
        let store = store(TokenAnswers(Self.renewed))
        // Another access token of the same login: the token that renews it tells.
        let same = await store.holder(of: Data(login("access-7", expiresIn: 60).utf8), among: [empty, other, account.id])
        XCTAssertEqual(same, account.id)
        let none = await store.holder(of: Data(login("access-1", "refresh-7", expiresIn: 60).utf8), among: [empty, other, account.id])
        XCTAssertNil(none)
    }

    func testTheLoginOfAProfileFolderIsFound() async throws {
        let store = store(TokenAnswers(Self.renewed))
        let work = "/nowhere/.claude-work"
        let service = try XCTUnwrap(KeychainService.serviceNames(forConfigDir: work).first)
        try box.items.write(Data(login("access-1", "refresh-1", expiresIn: 60).utf8), service)
        let folders = ["/nowhere/.claude", work]
        for (access, refresh) in [("access-1", "refresh-7"), ("access-7", "refresh-1")] {  // one of its tokens is enough
            let found = await store.folder(with: Data(login(access, refresh, expiresIn: 60).utf8), among: folders)
            XCTAssertEqual(found, work)
        }
        let none = await store.folder(with: Data(login("access-7", "refresh-7", expiresIn: 60).utf8), among: folders)
        XCTAssertNil(none)
    }

    func testRemovingWaitsForARunningRenewal() async throws {
        box[account.id] = login(expiresIn: -10)
        var slow = Self.renewed
        slow.delay = 0.3
        let store = store(TokenAnswers(slow))
        let check = Task { [account] in try await store.accessToken(for: account) }
        try await Task.sleep(nanoseconds: 100_000_000)
        let gone = await store.remove(accountId: account.id)
        _ = await check.result
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(gone)
        XCTAssertNil(box[account.id], "the renewal saved the login again")
    }

    func testQuittingWaitsForARenewal() async throws {
        box[account.id] = login(expiresIn: -10)
        var slow = Self.renewed
        slow.delay = 0.3
        let store = store(TokenAnswers(slow))
        let check = Task { [account] in try await store.accessToken(for: account) }
        try await Task.sleep(nanoseconds: 100_000_000)
        await store.finish()
        XCTAssertTrue(box[account.id]!.contains("refresh-2"))
        _ = await check.result
    }

    func testNoRenewalBeginsWhileQuitting() async {
        box[account.id] = login(expiresIn: -10)
        let answers = TokenAnswers(Self.renewed)
        let store = store(answers)
        await store.finish()
        let error = await failure { try await store.accessToken(for: account) }
        XCTAssertNotNil(error)
        XCTAssertEqual(answers.requests, [])
    }

    func testQuittingSavesWhatIsOnlyInMemory() async throws {
        box[account.id] = login(expiresIn: -10)
        box.refuse { $0.contains("refresh-2") }
        let store = store(TokenAnswers(Self.renewed))
        _ = try await store.accessToken(for: account)
        box.refuse(nil)
        await store.finish()
        XCTAssertTrue(box[account.id]!.contains("refresh-2"))
    }

    func testQuittingWaitsAsLongAsARenewalMayTake() {
        XCTAssertGreaterThanOrEqual(CredentialStore.finishLimit, CredentialStore.renewalLimit + CredentialStore.saveLimit)
    }

    func testWaitingEndsWithTheWorkOrTheLimit() async {
        var start = ContinuousClock.now
        await waitAtMost(5, for: Task { try? await Task.sleep(nanoseconds: 300_000_000) })
        XCTAssertGreaterThan(.now - start, .seconds(0.25), "it did not wait for the work")
        XCTAssertLessThan(.now - start, .seconds(4), "it waited for the limit")
        start = .now
        await waitAtMost(0.3, for: Task { try? await Task.sleep(nanoseconds: 6_000_000_000) })
        XCTAssertGreaterThan(.now - start, .seconds(0.25), "it did not wait up to the limit")
        XCTAssertLessThan(.now - start, .seconds(4), "it went on after the limit")
    }

    func testAnUpdateWaitsUntilTheRenewedLoginIsSaved() async throws {
        box[account.id] = login(expiresIn: -10)
        box.refuse { $0.contains("refresh-2") }
        let store = store(TokenAnswers(Self.renewed))
        _ = try await store.accessToken(for: account)
        let went = expectation(description: "the update goes on")
        let early = expectation(description: "the update went on with the login unsaved")
        early.isInverted = true
        Task { await store.allSaved(retry: 0.2); early.fulfill(); went.fulfill() }
        await fulfillment(of: [early], timeout: 0.6)
        box.refuse(nil)  // no usage check needed
        await fulfillment(of: [went], timeout: 5)
        XCTAssertTrue(box[account.id]!.contains("refresh-2"))
    }

    func testQuittingTriesARefusedSaveAgain() async throws {
        box[account.id] = login(expiresIn: -10)
        box.refuse { $0.contains("refresh-2") }
        let store = store(TokenAnswers(Self.renewed))
        _ = try await store.accessToken(for: account)
        let unlock = Task { [box] in try await Task.sleep(nanoseconds: 1_500_000_000); box.refuse(nil) }
        await store.finish()
        XCTAssertTrue(box[account.id]!.contains("refresh-2"), "the only copy of the login is gone")
        _ = await unlock.result
    }

    func testQuittingWaitsForARemovalToo() async throws {
        box[account.id] = login(expiresIn: -10)
        var slow = Self.renewed
        slow.delay = 0.3
        let store = store(TokenAnswers(slow))
        let check = Task { [account] in try await store.accessToken(for: account) }
        try await Task.sleep(nanoseconds: 100_000_000)
        let removal = Task { [account] in await store.remove(accountId: account.id) }
        try await Task.sleep(nanoseconds: 50_000_000)
        await store.finish()
        XCTAssertNil(box[account.id])
        _ = await (check.result, removal.value)
    }

    func testTheEndTimeComesFromTheServersClock() async throws {
        // The Mac's clock runs three days ahead: what is saved is right once it is set right.
        box[account.id] = login(expiresIn: -10)
        let real = Date().addingTimeInterval(-3 * 86400)
        let http = DateFormatter()
        http.locale = Locale(identifier: "en_US_POSIX"); http.timeZone = TimeZone(identifier: "GMT"); http.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        var dated = Self.renewed
        dated.headers = ["Date": http.string(from: real)]
        let answers = TokenAnswers(dated, Self.refusal)
        let store = store(answers)
        _ = try await store.accessToken(for: account)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(box[account.id]!.utf8)) as? [String: [String: Any]])
        XCTAssertEqual(try XCTUnwrap(root["claudeAiOauth"]?["expiresAt"] as? Double) / 1000, real.timeIntervalSince1970 + 28800, accuracy: 5)
        // While the clock is still wrong the login looks run out. It is not renewed at every check.
        for _ in 0..<3 {
            let token = try await store.accessToken(for: account)
            XCTAssertEqual(token, "access-2")
        }
        XCTAssertEqual(answers.requests.count, 1)
    }

    func testANewLoginSavedDuringARenewalStays() async throws {
        box[account.id] = login(expiresIn: -10)
        var slow = Self.renewed
        slow.delay = 0.3
        let store = store(TokenAnswers(slow))
        let check = Task { [account] in try await store.accessToken(for: account) }
        try await Task.sleep(nanoseconds: 100_000_000)
        try await store.storeRemoteCredentials(Data(login("access-9", "refresh-9", expiresIn: 86400).utf8), accountId: account.id, replacing: true)
        _ = await check.result
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(box[account.id]!.contains("refresh-9"))
    }

    // Logins saved by older versions

    func testALoginOfTheOldNameIsStillFound() async throws {
        box.putOld(account.id, login(expiresIn: 86400))
        let token = try await store(TokenAnswers(Self.renewed)).accessToken(for: account)
        XCTAssertEqual(token, "access-1")
        XCTAssertNotNil(box[account.id])
    }
}
