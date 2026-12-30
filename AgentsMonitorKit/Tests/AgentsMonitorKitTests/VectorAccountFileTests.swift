import Foundation
import XCTest
@testable import AgentsMonitorKit

final class VectorAccountFileTests: XCTestCase {
    private let home = "/fixture-home"

    func testAccountFileVectors() throws {
        var vectors = Vectors()
        var first = Account(id: Vectors.work, name: "Work \"A\" 😀", kind: .local(configDirPath: home + "/.claude"),
                            desktopAlerts: false, ntfyEnabled: true, ntfyTopicOverride: "fixture-work", placement: .more)
        first.loginEmail = "fixture@example.invalid"
        let accounts = [
            first,
            Account(id: Vectors.personal, name: "fixture@example.invalid", kind: .local(configDirPath: home + "/.codex2"), provider: .codex),
            Account(id: id(1), name: "New own login", kind: .remote, placement: .hidden),
            Account(id: id(2), name: "Second folder", kind: .local(configDirPath: home + "/.claude-a_b.1")),
            AppStore.geminiAccount(home: home, id: id(3)),
            Account(id: id(4), name: "Outside", kind: .local(configDirPath: "/other-fixture/.claude")),
            Account(id: id(5), name: "WORK \"A\" 😀", kind: .remote)
        ]
        let facts: [String: AccountFile.FolderFact] = [".claude": .folder, ".codex2": .missing, ".claude-a_b.1": .folder]
        var settings = Settings()
        settings.pollSeconds = 180
        settings.ntfyServer = "https://example.invalid"
        settings.ntfyDefaultTopic = "fixture-default-topic"
        settings.look.numberFollows = first.id.uuidString
        settings.alertStyles = ["warning": "island", "critical": "hairline", "unknown": "fixture-unknown"]
        settings.thresholds = .init(warning: 82, critical: 99)
        settings.newKeys = .init(placement: .hidden, counted: false)
        let export = try AccountFile.export(accounts: accounts, settings: settings, home: home, folderFacts: facts)
        let text = export.text
        vectors.add("export", ["operation": "export", "accounts": try Vectors.encoded(accounts),
                               "settings": try Vectors.encoded(settings), "home": home, "folders": try Vectors.encoded(facts)],
                    ["text": text, "included": export.included, "leftOut": export.leftOut,
                     "notInFile": export.notInFile, "nameNotice": export.nameNotice])
        XCTAssertTrue(text.contains(#"Work \"A\" \ud83d\ude00"#))
        XCTAssertFalse(text.contains("fixture@"))
        XCTAssertFalse(text.contains("fixture-work"))
        XCTAssertFalse(text.contains("numberFollows"))
        XCTAssertTrue(text.hasSuffix("\n"))
        XCTAssertFalse(text.hasSuffix("\n\n"))

        let reviewedAccounts = [
            Account(id: id(20), name: "Desk-1", kind: .local(configDirPath: home + "/.claude-Desk-1")),
            Account(id: id(21), name: "Hidden@\u{301}mail", kind: .local(configDirPath: home + "/.codex-notes"), provider: .codex),
            Account(id: id(22), name: "Hidden\u{202e}direction", kind: .remote),
            Account(id: id(23), name: "Private", kind: .local(configDirPath: home + "/.claude-team_SK-fixture")),
            Account(id: id(24), name: "Long suffix", kind: .local(configDirPath: home + "/.claude-work." + String(repeating: "Q", count: 32)))
        ]
        let reviewedFacts: [String: AccountFile.FolderFact] = [".claude-Desk-1": .folder, ".codex-notes": .folder]
        let reviewed = try AccountFile.export(accounts: reviewedAccounts, settings: settings, home: home, folderFacts: reviewedFacts)
        XCTAssertEqual(reviewed.included, ["Desk-1 (.claude-Desk-1)", "OpenAI (gets a new name) (.codex-notes)", "Claude (gets a new name)"])
        vectors.add("export-reviewed-names-and-folders",
                    ["operation": "export", "accounts": try Vectors.encoded(reviewedAccounts), "settings": try Vectors.encoded(settings),
                     "home": home, "folders": try Vectors.encoded(reviewedFacts)],
                    ["text": reviewed.text, "included": reviewed.included, "leftOut": reviewed.leftOut, "notInFile": reviewed.notInFile,
                     "nameNotice": reviewed.nameNotice])

        func read(_ name: String, _ text: String) {
            vectors.add(name, ["operation": "read", "text": text], answer(Data(text.utf8)))
        }
        read("read-export", text)
        read("read-crlf", text.replacingOccurrences(of: "\n", with: "\r\n"))
        read("read-not-ours", #"{"app":"Example","format":1}"#)
        read("read-hopper-first", #"{"app":"AgentsSessionHopper","format":999}"#)
        read("read-newer", text.replacingOccurrences(of: #""format": 1"#, with: #""format": 2"#))
        read("read-old", text.replacingOccurrences(of: #""format": 1"#, with: #""format": 0"#))
        read("read-bad-format-type", text.replacingOccurrences(of: #""format": 1"#, with: #""format": true"#))
        read("read-damaged", text.replacingOccurrences(of: "Second folder", with: "Edited folder"))
        read("read-truncated", String(text.dropLast(200)))
        read("read-bom", "\u{FEFF}" + text)
        XCTAssertEqual(answer(Data(("\u{FEFF}" + text).utf8))["error"] as? String, "damaged")
        read("read-extra-key-with-check", checked(text.replacingOccurrences(of: #""format": 1,"#, with: "\"format\": 1,\n  \"addedKey\": false,")))
        read("read-duplicate-key-with-check", checked(text.replacingOccurrences(of: #""format": 1,"#, with: "\"format\": 1,\n  \"format\": 1,")))
        read("read-fraction-with-check", checked(text.replacingOccurrences(of: #""warning": 82"#, with: #""warning": 82.5"#)))
        read("read-zero-after-fraction", checked(text.replacingOccurrences(of: #""warning": 82"#, with: #""warning": 82.50"#)))
        read("read-exponent", checked(text.replacingOccurrences(of: #""warning": 82"#, with: #""warning": 8.2e1"#)))
        read("read-unsafe-name-with-check", checked(text.replacingOccurrences(of: "Second folder", with: "fixture@example.invalid")))
        read("read-control-with-check", checked(text.replacingOccurrences(of: "Second folder", with: #"Second\u000afolder"#)))
        read("read-unsafe-folder-with-check", checked(text.replacingOccurrences(of: ".claude-a_b.1", with: ".claude-..")))
        read("read-safe-desk-name-and-folder", reviewed.text)
        for (name, unsafe) in [("email", #"a@\u0301b"#), ("path", #"a/\u0301b"#), ("secret", #"sK-\u0301b"#),
                               ("bidi", #"a\u202eb"#), ("line-separator", #"a\u2028b"#)] {
            let edited = checked(text.replacingOccurrences(of: "Second folder", with: unsafe))
            XCTAssertEqual(answer(Data(edited.utf8))["error"] as? String, "name")
            read("read-unsafe-name-\(name)", edited)
        }
        for (name, unsafe) in [("secret", ".claude-work.sK-fixture"), ("long-word", ".claude-work." + String(repeating: "Q", count: 32))] {
            let edited = checked(text.replacingOccurrences(of: ".claude-a_b.1", with: unsafe))
            XCTAssertEqual(answer(Data(edited.utf8))["error"] as? String, "folder")
            read("read-unsafe-folder-\(name)", edited)
        }
        read("read-invalid-claude-shape", checked(text.replacingOccurrences(of: #""ownLogin": true"#, with: #""ownLogin": false"#)))
        read("read-invalid-codex-shape", checked(text.replacingOccurrences(of: #""folder": ".codex2""#, with: #""ownLogin": true"#)))
        read("read-gemini-own-login", checked(text.replacingOccurrences(of: #""provider": "gemini","#, with: "\"provider\": \"gemini\",\n      \"ownLogin\": true,")))
        read("read-invalid-placement", checked(text.replacingOccurrences(of: #""placement": "more""#, with: #""placement": "elsewhere""#)))
        read("read-invalid-setting-with-check", checked(text.replacingOccurrences(of: #""pollSeconds": 180"#, with: #""pollSeconds": 601"#)))
        read("read-invalid-look-choice", checked(text.replacingOccurrences(of: #""barColor": "mono""#, with: #""barColor": "fixture-other""#)))
        read("read-invalid-number-follows", checked(text.replacingOccurrences(of: #""numberSource": "higher","#,
             with: "\"numberFollows\": \"fixture-other\",\n      \"numberSource\": \"higher\",")))
        read("read-invalid-style", checked(text.replacingOccurrences(of: #""critical": "hairline""#, with: #""critical": "fixture-other""#)))
        read("read-invalid-kind", checked(text.replacingOccurrences(of: #""warning": "island""#, with: #""unknown": "island""#)))
        read("read-duplicate-name", checked(text.replacingOccurrences(of: "Second folder", with: #"wORK \"A\" \ud83d\ude00"#)))
        read("read-duplicate-folder", checked(text.replacingOccurrences(of: ".claude-a_b.1", with: ".CLAUDE")))
        read("read-duplicate-gemini", checked(text.replacingOccurrences(of: "\"provider\": \"codex\",\n      \"folder\": \".codex2\",",
                                                                      with: #""provider": "gemini","#)))
        let accountRange = try XCTUnwrap(text.range(of: #"(?s)"accounts": \[(.*?)\],\n  "settings""#, options: .regularExpression))
        let tooMany = (1...101).map { i in
            "    {\n      \"name\": \"Account \(i)\",\n      \"provider\": \"claude\",\n      \"ownLogin\": true,\n      \"placement\": \"menuBar\",\n      \"desktopAlerts\": true\n    }"
        }.joined(separator: ",\n")
        read("read-too-many", checked(text.replacingCharacters(in: accountRange, with: "\"accounts\": [\n" + tooMany + "\n  ],\n  \"settings\"")))
        vectors.add("read-invalid-utf8", ["operation": "read", "bytes": [255]], answer(Data([255])))
        vectors.add("read-over-1-mb", ["operation": "read", "repeatByte": 32, "count": AccountFile.maxBytes + 1],
                    answer(Data(repeating: 32, count: AccountFile.maxBytes + 1)))

        let present = [
            Account(id: Vectors.work, name: "Before", kind: .local(configDirPath: home + "/.CLAUDE"), ntfyEnabled: true),
            Account(id: Vectors.personal, name: "new OWN login", kind: .remote),
            Account(id: id(6), name: "Claude 1", kind: .remote),
            Account(id: id(7), name: "OpenAI 1", kind: .remote)
        ]
        var current = Settings()
        current.ntfyDefaultTopic = "fixture-local-topic"
        current.look.numberFollows = Vectors.work.uuidString
        current.alertStyles = ["warning": "meter", "critical": "capsule", "unknown": "fixture-local-style"]
        var planFacts = facts
        planFacts[".claude-a_b.1"] = .blocked
        for takeSettings in [false, true] {
            try addPlan(takeSettings ? "plan-settings-too" : "plan-add-only", text: text, accounts: present, settings: current,
                        facts: planFacts, choices: .init(takeSettings: takeSettings), vectors: &vectors)
        }
        try addPlan("plan-folder-conflict-and-ambiguous-name", text: text, accounts: present + [
            Account(id: id(8), name: "Other folder account", kind: .local(configDirPath: home + "/.claude")),
            Account(id: id(9), name: "New Own Login", kind: .remote)
        ], settings: current, facts: facts, choices: .init(), vectors: &vectors)
        // A file of a version without the setting for new keys: read as before, and the setting here stays.
        var hidesNewKeys = Settings()
        hidesNewKeys.newKeys = .init(placement: .hidden, counted: false)
        let before = try accountFileBeforeNewKeys(text)
        vectors.add("read-before-new-keys", ["operation": "read", "text": before], answer(Data(before.utf8)))
        try addPlan("plan-before-new-keys", text: before, accounts: [], settings: hidesNewKeys, facts: facts,
                    choices: .init(takeSettings: true), vectors: &vectors)
        try addPlan("plan-empty-list", text: text, accounts: [], settings: Settings(), facts: facts,
                    choices: .init(takeSettings: true), vectors: &vectors)
        try addPlan("plan-existing-folder-spelling", text: reviewed.text, accounts: [], settings: Settings(),
                    facts: reviewedFacts, spellings: [".claude-Desk-1": ".claude-desk-1"], choices: .init(), vectors: &vectors)
        let portable = Array(accounts.prefix(5)).map { account -> Account in
            var copy = account
            if !AccountFile.safeName(copy.name) { copy.name = "OpenAI Work" }
            return copy
        }
        var portableSettings = settings
        portableSettings.look.numberFollows = NumberFollow.worst
        let written = try AccountFile.export(accounts: portable, settings: portableSettings, home: home, folderFacts: facts)
        let roundTrip = try AccountFile.read(written.data)
        let imported = AccountImportPlan(file: roundTrip, accounts: [], settings: Settings(), home: home, folderFacts: facts,
                                         choices: .init(takeSettings: true)).materialize()
        let rewritten = try AccountFile.export(accounts: imported.accounts, settings: imported.settings, home: home, folderFacts: facts)
        XCTAssertEqual(written.data, rewritten.data)
        vectors.add("round-trip", ["operation": "roundTrip", "text": written.text, "home": home, "folders": try Vectors.encoded(facts),
                                   "accounts": [VectorJSON](), "settings": try Vectors.encoded(Settings()),
                                   "choices": ["takeSettings": true]], ["text": rewritten.text])
        try vectors.finish("account-file", about: "Agents Monitor account files, refusals and import previews")
    }

    private func addPlan(_ name: String, text: String, accounts: [Account], settings: Settings,
                         facts: [String: AccountFile.FolderFact], spellings: [String: String] = [:],
                         choices: AccountImportChoices, vectors: inout Vectors) throws {
        let file = try AccountFile.read(Data(text.utf8))
        let plan = AccountImportPlan(file: file, accounts: accounts, settings: settings, home: home, folderFacts: facts, folderSpellings: spellings, choices: choices)
        let generatedIds = plan.additions.indices.map { id(100 + $0) }
        var ids = generatedIds.makeIterator()
        let result = plan.materialize { ids.next()! }
        var input: VectorJSON = ["operation": "plan", "text": text, "accounts": try Vectors.encoded(accounts),
                                 "settings": try Vectors.encoded(settings), "home": home, "folders": try Vectors.encoded(facts),
                                 "choices": ["takeSettings": choices.takeSettings], "generatedIds": generatedIds.map(\.uuidString)]
        if !spellings.isEmpty { input["folderSpellings"] = spellings }
        vectors.add(name, input, ["adds": plan.adds, "changes": plan.changes, "leftOut": plan.leftOut, "stays": plan.stays,
                     "accounts": try Vectors.encoded(result.accounts), "settings": try Vectors.encoded(result.settings)])
    }

    private func answer(_ data: Data) -> VectorJSON {
        do { _ = try AccountFile.read(data); return ["accepted": true] }
        catch let error as AccountFileError { return ["error": error.rawValue, "sentence": error.localizedDescription] }
        catch { XCTFail("Unexpected read error: \(error)"); return [:] }
    }

    private func id(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "CCCCCCCC-0000-0000-0000-%012d", n))!
    }

    /// Supply the right check for deliberately edited bytes, independently of the file writer.
    private func checked(_ text: String) -> String {
        let range = text.range(of: #"(?<="check": ")[0-9a-f]{16}(?=")"#, options: .regularExpression)!
        var empty = text
        empty.removeSubrange(range)
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in empty.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return text.replacingCharacters(in: range, with: String(format: "%016llx", hash))
    }
}

/// The file as a version without `newKeys` wrote it, with its own check.
func accountFileBeforeNewKeys(_ text: String) throws -> String {
    let start = try XCTUnwrap(text.range(of: "    \"newKeys\": {")), end = try XCTUnwrap(text.range(of: "    },\n", range: start.upperBound..<text.endIndex))
    var old = text.replacingCharacters(in: start.lowerBound..<end.upperBound, with: "")
    let check = try XCTUnwrap(old.range(of: #""check": "[0-9a-f]{16}""#, options: .regularExpression))
    old.replaceSubrange(check, with: "\"check\": \"\"")
    let hash = old.utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
    return old.replacingOccurrences(of: "\"check\": \"\"", with: "\"check\": \"" + String(format: "%016llx", hash) + "\"")
}
