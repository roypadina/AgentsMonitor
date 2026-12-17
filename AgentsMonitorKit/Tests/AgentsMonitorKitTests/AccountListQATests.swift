import XCTest
@testable import AgentsMonitorKit

final class AccountListQATests: QACase {
    private func json(_ accounts: [Account]) throws -> [[String: Any]] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(accounts)) as! [[String: Any]]
    }
    private func data(_ objs: [[String: Any]]) throws -> Data { try JSONSerialization.data(withJSONObject: objs, options: [.sortedKeys]) }
    private func text(_ d: Data) -> String { String(decoding: d, as: UTF8.self) }

    /// AC-01: loginEmail absent, null and set; ids and kinds survive; the key is written only when set.
    func test_AC01_listDecodesWithAbsentNullAndSetLoginEmail() throws {
        let accounts = realShapeAccounts(home: sandbox.path)
        let old = try json(accounts)                       // previous version: no loginEmail key
        var withNull = old; withNull[2]["loginEmail"] = NSNull()
        var withSet = old; withSet[3]["loginEmail"] = "p1@example.com"
        var log: [String] = []
        for (label, objs, idx, want) in [("absent", old, 2, nil), ("null", withNull, 2, nil), ("set", withSet, 3, "p1@example.com")] as [(String, [[String: Any]], Int, String?)] {
            let raw = try data(objs)
            let first = try JSONDecoder().decode([Account].self, from: raw)
            let again = try JSONDecoder().decode([Account].self, from: JSONEncoder().encode(first))
            let reenc = try json(again)
            log.append("\(label): \(first.count) accounts, loginEmail[\(idx)]=\(first[idx].loginEmail ?? "nil"), re-encoded keys of [\(idx)]: \(reenc[idx].keys.sorted().joined(separator: ","))")
            for list in [first, again] {
                XCTAssertEqual(list.count, 8, label)
                XCTAssertEqual(list.map(\.id), accounts.map(\.id), label)
                XCTAssertEqual(list.map(\.kind), accounts.map(\.kind), label)
                XCTAssertEqual(list[idx].loginEmail, want, label)
            }
            for (i, o) in reenc.enumerated() where i != idx || want == nil { XCTAssertNil(o["loginEmail"], "\(label) [\(i)] wrote the key") }
            if want != nil { XCTAssertEqual(reenc[idx]["loginEmail"] as? String, want) }
        }
        evidence("given-old-blob.json", text(try data(old)))
        evidence("then-decoded.txt", log.joined(separator: "\n"))
    }

    /// AC-02: own login -> its loginEmail; Claude Code login -> its folder's email; none for the rest.
    func test_AC02_emailPerLoginKind() {
        let own = { () -> Account in var a = Account(name: "acct#1", kind: .remote); a.loginEmail = "own@example.com"; return a }()
        let noEmail = Account(name: "acct#2", kind: .remote)
        var converted = Account(name: "folder", kind: .local(configDirPath: "/qa/home/.claude-w")); converted.loginEmail = "old@example.com"
        var codex = Account(name: "codex", kind: .remote, provider: .codex); codex.loginEmail = "codex@example.com"
        let map = AppStore.accountEmails(for: [own, noEmail, converted, codex], readFolderEmail: { $0 == "/qa/home/.claude-w" ? "folder@example.com" : nil })
        evidence("given-accounts.txt", "own(loginEmail own@) | own without | Claude Code login on folder (email folder@, loginEmail old@) | Codex (loginEmail codex@)")
        evidence("then-email-map.txt", [own, noEmail, converted, codex].map { "\($0.name): \(map[$0.id] ?? "none")" }.joined(separator: "\n"))
        XCTAssertEqual(map[own.id], "own@example.com")
        XCTAssertNil(map[noEmail.id])
        XCTAssertEqual(map[converted.id], "folder@example.com")
        XCTAssertNil(map[codex.id])
    }

    private func three() throws -> [[String: Any]] {
        try json([Account(name: "a", kind: .remote), Account(name: "b", kind: .remote), Account(name: "c", kind: .remote)])
    }

    /// AC-03: one bad element must not cost the others.
    func test_AC03_oneBadEntryKeepsTheOthers() throws {
        let good = try three()
        let ids = good.map { $0["id"] as! String }
        var badEmail = good; badEmail[1]["loginEmail"] = 7
        var badKind = good; badKind[1]["kind"] = ["hologram": [String: String]()]
        let a = AppStore.decodeAccounts(try data(badEmail)), b = AppStore.decodeAccounts(try data(badKind))
        evidence("given-bad-lists.txt", "list 1: middle account has \"loginEmail\": 7\nlist 2: middle account has kind {\"hologram\": {}}\nlist 1 json: \(text(try data(badEmail)))")
        evidence("then-decoded.txt", "list 1 -> \(a.map { $0.map(\.name) } ?? [])\nlist 2 -> \(b.map { $0.map(\.name) } ?? [])")
        XCTAssertEqual(a?.map { $0.id.uuidString }, [ids[0], ids[2]])
        XCTAssertEqual(b?.map { $0.id.uuidString }, [ids[0], ids[2]])
        XCTAssertEqual(AppStore.decodeAccounts(try data(good))?.map { $0.id.uuidString }, ids)
        XCTAssertTrue((AppStore.decodeAccounts(Data(#"{"a":1}"#.utf8)) ?? []).isEmpty)
    }

    /// AC-05: unreadable saved data is backed up before discovery replaces it.
    func test_AC05_unreadableSavedListIsBackedUpBeforeDiscovery() throws {
        let discovered = [Account(name: "found@example.com", kind: .local(configDirPath: "/qa/home/.claude"))]
        let saved = try data(try three())
        let first = AppStore.accountsToLoad(saved: nil, discover: { discovered })
        let wellFormed = AppStore.accountsToLoad(saved: saved, discover: { discovered })
        let brokenBytes = Data("not json {".utf8)
        let broken = AppStore.accountsToLoad(saved: brokenBytes, discover: { discovered })
        evidence("given-inputs.txt", "no saved data | well-formed list of 3 | undecodable bytes; discover -> 1 Claude Code login")
        evidence("then-loaded.txt", "no data -> \(first.map(\.name))\nwell-formed -> \(wellFormed.map(\.name))\nundecodable -> \(broken.map(\.name))")
        XCTAssertEqual(first, discovered)
        XCTAssertEqual(wellFormed.map(\.name), ["a", "b", "c"])
        XCTAssertEqual(broken, discovered)
        XCTAssertEqual(AppStore.unreadableBackup(saved: brokenBytes), brokenBytes)
    }

    /// AC-06: only a list that loads short is backed up.
    func test_AC06_onlyAListThatLoadsShortIsBackedUp() throws {
        let good = try three()
        var bad = good; bad[1]["loginEmail"] = 7
        let goodData = try data(good), badData = try data(bad)
        let notJson = Data("not json {".utf8), notArray = Data(#"{"a":1}"#.utf8)
        evidence("given-inputs.txt", "nil | well-formed 3 | one bad entry | \"not json {\" | {\"a\":1} | []")
        XCTAssertNil(AppStore.unreadableBackup(saved: nil))
        XCTAssertNil(AppStore.unreadableBackup(saved: goodData))
        XCTAssertNil(AppStore.unreadableBackup(saved: Data("[]".utf8)))
        XCTAssertEqual(AppStore.unreadableBackup(saved: badData), badData)
        XCTAssertEqual(AppStore.unreadableBackup(saved: notJson), notJson)
        XCTAssertEqual(AppStore.unreadableBackup(saved: notArray), notArray)
        evidence("then-backups.txt", "nil->nil, good->nil, []->nil, bad entry->bytes, not json->bytes, object->bytes")
    }
}
