import Foundation
import XCTest
@testable import AgentsMonitorKit

final class VectorPersistenceTests: XCTestCase {
    func testStoredVectors() throws {
        var vectors = Vectors()
        func stored<T: Codable>(_ type: T.Type, _ name: String, _ json: String) {
            vectors.capture(name, ["type": String(describing: type), "json": json]) {
                try Vectors.encoded(JSONDecoder().decode(type, from: Data(json.utf8)))
            }
        }
        stored(Settings.self, "default settings", "{}")
        stored(Settings.self, "protected commands enabled", #"{"commandsMayChangeProtected":true}"#)
        stored(Settings.self, "old session metric and hidden number and marks",
               #"{"pollSeconds":60,"thresholds":{"warning":65,"critical":99},"ntfyServer":"https://example.com","ntfyDefaultTopic":"work","menuBarMetric":"session","showPercentInMenuBar":false,"menuBarBlockedDot":false}"#)
        stored(Settings.self, "old weekly metric", #"{"look":null,"menuBarMetric":"weekly"}"#)
        stored(Settings.self, "old model metric with broken look", #"{"look":12,"menuBarMetric":"modelScoped"}"#)
        stored(Settings.self, "modern look over legacy and unknown alert case dropped",
               #"{"look":{"cards":2,"numberVisible":"always"},"showPercentInMenuBar":false,"alertStyles":{"warning":"meter","critical":"future","unknown":"meter"},"openRouter":{"managementKeyConfigured":true,"balancePlacement":"popover"},"extraUsageAlerts":false}"#)
        stored(Settings.self, "wrong alert styles ignored", #"{"alertStyles":{"warning":1},"menuBarMetric":"worst"}"#)
        stored(Settings.self, "null optional settings default", #"{"pollSeconds":null,"thresholds":null,"providerBadge":null}"#)
        stored(Settings.self, "wrong setting type fails", #"{"toastEnabled":1}"#)
        stored(Settings.self, "incomplete thresholds fail", #"{"thresholds":{"warning":75}}"#)
        stored(Settings.self, "damaged settings JSON fails", "{")

        stored(Look.self, "old default card sizing migrates", #"{"popoverWidth":380,"cardGap":8,"cardPadding":9,"cardRadius":8}"#)
        stored(Look.self, "old custom card sizing survives", #"{"cardGap":7,"cardPadding":4,"cardRadius":11}"#)
        stored(Look.self, "modern cards preserve old dimensions and default bad fields",
               #"{"cards":2,"cardGap":8,"cardPadding":9,"cardRadius":8,"numberVisible":"future","markSize":"11","expandOne":1,"numberGlyph":true,"markScope":"claude"}"#)
        stored(Look.self, "null cards still count as present", #"{"cards":null,"cardGap":8,"cardPadding":9,"cardRadius":8}"#)
        stored(Look.self, "non-object look fails", "[]")

        let local = #"{"id":"\#(Vectors.work.uuidString)","name":"Work","kind":{"local":{"configDirPath":"/profiles/work"}},"showInMenuBar":false}"#
        let remote = #"{"id":"\#(Vectors.personal.uuidString)","name":"Personal","kind":{"remote":{}},"provider":"codex","placement":"more","showInMenuBar":true,"ntfyEnabled":true,"ntfyTopicOverride":"personal","desktopAlerts":false,"loginEmail":"client@example.com"}"#
        stored([Account].self, "valid accounts, both kinds and legacy fields", "[\(local),\(remote)]")
        stored([Account].self, "old account without legacy show switch defaults to menu bar",
               #"[{"id":"\#(Vectors.work.uuidString)","name":"Work","kind":{"remote":{}},"provider":null,"placement":null}]"#)
        for (name, json) in [("clean accounts do not produce backup", "[\(local),\(remote)]"),
                             ("unreadable account skipped and backed up", "[\(local),{\"name\":\"Broken\"},\(remote)]"),
                             ("unreadable accounts blob backed up", "{"), ("empty accounts list", "[]"),
                             ("all entries unreadable", "[null,1]"), ("missing accounts blob", "")] {
            let missing = name == "missing accounts blob"
            let bytes = Data(json.utf8)
            let decoded = missing ? nil : AppStore.decodeAccounts(bytes)
            let backup = AppStore.unreadableBackup(saved: missing ? nil : bytes)
            vectors.add(name, ["type": "[Account]", "operation": "decodeAccountsAndBackup", "json": json, "missing": missing],
                        vectorObject(["value": try decoded.map(Vectors.encoded), "unreadableBackup": backup.map { String(decoding: $0, as: UTF8.self) }]))
        }

        stored([OpenRouterKeyConfig].self, "managed and pasted config defaults", #"[{"id":"work","source":"managed","nickname":"Work","lastName":"Previous","lastLabel":"Example…1234"},{"id":"pasted:\#(Vectors.personal.uuidString)","source":"pasted","placement":"hidden","counted":false}]"#)
        stored([OpenRouterKeyConfig].self, "bad counted defaults narrowly", #"[{"id":"work","source":"managed","counted":1,"placement":null}]"#)
        stored([OpenRouterKeyConfig].self, "unknown placement fails key list", #"[{"id":"work","source":"managed","placement":"future"}]"#)
        stored([SpendRule].self, "all rule scopes and defaults",
               #"[{"id":"\#(Vectors.work.uuidString)","scope":{"allKeys":{}}},{"id":"\#(Vectors.personal.uuidString)","scope":{"eachKey":{}},"kind":"capRemaining","unit":"percent","threshold":12.5,"level":2},{"id":"CCCCCCCC-0000-0000-0000-000000000003","scope":{"key":{"_0":"work"}},"kind":"spend","window":"lastHour","enabled":false}]"#)
        stored([SpendRule].self, "rule null defaults with fixed ID", #"[{"id":"\#(Vectors.work.uuidString)","scope":null,"kind":null,"threshold":null}]"#)
        stored([SpendRule].self, "rule numeric string fails", #"[{"id":"\#(Vectors.work.uuidString)","threshold":"10"}]"#)
        stored([SpendGroup].self, "group skips unrecognized refs and preserves duplicate and missing ids",
               #"[{"id":"\#(Vectors.work.uuidString)","name":"Work","members":["or:pasted:\#(Vectors.personal.uuidString)","an:missing","or:","unknown:x","broken","an:missing"],"showsWhenCollapsed":false}]"#)
        stored([SpendGroup].self, "group broken fields fall back", #"[{"id":"\#(Vectors.work.uuidString)","name":null,"members":["an:work",1],"showsWhenCollapsed":1}]"#)
        stored(KeyPrefs.self, "Anthropic menu placement migrates to popover", #"{"placement":"menuBar","counted":false}"#)
        stored(KeyPrefs.self, "bad key prefs default", #"{"placement":"future","counted":1}"#)
        stored(KeyPrefs.self, "empty key prefs", "{}")
        stored(UsageSample.self, "usage sample with spend and resets", #"{"t":1786363200.25,"id":"\#(Vectors.work.uuidString)","p":{"Session":22,"Week":81},"spend":109,"r":{"Week":1786663200.5}}"#)
        stored(UsageSample.self, "old usage sample without resets or spend", #"{"t":1786363200,"id":"\#(Vectors.work.uuidString)","p":{"Session":25}}"#)
        stored(UsageSample.self, "bad usage sample percent", #"{"t":1,"id":"\#(Vectors.work.uuidString)","p":{"Week":true}}"#)
        stored(OpenRouterSample.self, "OpenRouter sample", #"{"t":1786363200.25,"id":"work","u":8.125}"#)
        stored(OpenRouterSample.self, "OpenRouter sample missing usage", #"{"t":1786363200,"id":"work","u":null}"#)

        let old = #"{"\#(Vectors.work.uuidString)|session|":{"level":1,"window":805000000.25}}"#
        let watch = #"{"\#(Vectors.work.uuidString)|spendWatch":{"level":0,"usedMinor":42,"lastIncreaseAt":805000000.5}}"#
        for (name, json, initial) in [("old alert memory", old, "{}"), ("spend watch date uses reference epoch", watch, old),
                                     ("bad alert memory leaves prior entries", #"{"bad":{"level":8}}"#, old),
                                     ("null optional alert memory fields are omitted", #"{"work":{"level":0,"window":null,"usedMinor":null,"lastIncreaseAt":null}}"#, "{}")] {
            var engine = AlertEngine()
            engine.restoreMemory(from: Data(initial.utf8))
            engine.restoreMemory(from: Data(json.utf8))
            let encoded = try XCTUnwrap(engine.memorySnapshot)
            vectors.add(name, ["type": "AlertMemory", "json": json, "initialJson": initial], try Vectors.json(encoded))
        }

        let now = 1_786_363_200.0
        stored(SharedUsageCache.Entry.self, "shared cache re-encodes epoch fields",
               #"{"fetched_at":1786363200.125,"body":"{\"limits\":[]}","throttled_until":null}"#)
        for (name, json) in [
            ("young cache body", #"{"fetched_at":1786363021,"body":"{\"limits\":[]}"}"#),
            ("cache age boundary fetches", #"{"fetched_at":1786363020,"body":"{}","throttled_until":1786363200}"#),
            ("a limit started again since the fetch", #"{"fetched_at":1786363100,"body":"{\"limits\":[{\"kind\":\"session\",\"percent\":96,\"resets_at\":\"2026-08-10T12:00:00Z\"}]}"}"#),
            ("a reset already past at the fetch does not count", #"{"fetched_at":1786363100,"body":"{\"limits\":[{\"kind\":\"session\",\"percent\":96,\"resets_at\":\"2026-08-10T11:58:00Z\"}]}"}"#),
            ("throttle offers the old body as last known", #"{"fetched_at":1,"body":"{}","throttled_until":1786363210}"#),
            ("throttle without body parks caller", #"{"body":null,"throttled_until":1786363210}"#),
            ("cache missing fields fetches", "{}"), ("cache wrong types fetch", #"{"body":true}"#),
            ("cache truncated fetches", "{")
        ] {
            let bytes = Data(json.utf8)
            let entry = try? JSONDecoder().decode(SharedUsageCache.Entry.self, from: bytes)
            let decision: VectorJSON
            switch SharedUsageCache.decide(entry, now: vectorDate(now)) {
            case .use(let body): decision = ["kind": "use", "body": body]
            case .lastKnown: decision = ["kind": "lastKnown"]
            case .throttled: decision = ["kind": "throttled"]
            case .fetch: decision = ["kind": "fetch"]
            }
            let out = try entry.map(Vectors.encoded) ?? ["error": name]
            vectors.add(name, ["type": "SharedUsageCache.Entry", "operation": "decide", "json": json, "now": now],
                        ["value": out, "decide": decision])
        }
        try vectors.finish("stored", about: "Stored Codable data, migrations, backup and shared-cache decisions.")
    }

    func testHistoryVectors() throws {
        var vectors = Vectors()
        let now = Vectors.now
        let epoch = now.timeIntervalSince1970
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let history = UsageHistory(url: dir.appendingPathComponent("history.jsonl"))
        func sample(_ t: Double, _ p: [String: Int], _ r: [String: Double]? = nil, _ spend: Int? = nil,
                    id: UUID = Vectors.work) throws -> UsageSample {
            let input = vectorObject(["t": t, "id": id.uuidString, "p": p, "r": r, "spend": spend])
            return try JSONDecoder().decode(UsageSample.self, from: Vectors.data(input))
        }
        let week = epoch + 7600
        let month = epoch + 15 * 86400
        let records = try [
            sample(epoch - 2 * 86400, ["Session": 20], ["Session": week + 0.2]),
            sample(epoch - 10, ["Session": 80], ["Session": week + 0.8]),
            sample(epoch - 9, ["Session": 81, "Week": 44], ["Session": week + 0.6]),
            sample(epoch - 8, ["Session": 82], ["Session": week + 0.3, "Week": week + 2]),
            sample(epoch - 7, ["Session": 83], ["Session": week + 0.2], id: Vectors.personal),
            sample(epoch, ["Session": 91], ["Session": month]),
            sample(epoch, ["Session": 94], ["Session": epoch + 86400]),
            sample(epoch, ["Session": 95], ["Session": epoch + 14 * 86400]),
            sample(epoch, ["Session": 96])
        ]
        let lines = try records.map { try Vectors.text(Vectors.encoded($0)) }.joined(separator: "\n") + "\n\n{\nnull\n"
        try Data(lines.utf8).write(to: history.url)
        vectors.add("reads JSON lines, relabels old windows before cutoff and keeps existing labels",
                    ["operation": "load", "lines": lines, "since": epoch - 10],
                    try Vectors.encoded(history.load(since: vectorDate(epoch - 10))))
        let empty = UsageHistory(url: dir.appendingPathComponent("missing.jsonl"))
        vectors.add("absent history file", ["operation": "load", "since": epoch], try Vectors.encoded(empty.load(since: now)))

        let labels = try sample(epoch, ["Session": 20, "Week": 75, "Month": 94, "Week · Fable": 95, "Session · Work": 101,
                                        "Month · Work": -5, "Code Review": 4, "Other Window · A · B": 8],
                                ["Session": epoch - 5, "Week": epoch + 5000], 75)
        vectors.add("restore labels, inferred kinds, local severity and historical reset",
                    ["operation": "snapshot", "sample": try Vectors.encoded(labels)], vectorSnapshot(UsageSnapshot(sample: labels)))
        let dirHistory = UsageHistory(url: dir.appendingPathComponent("written.jsonl"))
        let restored = UsageSnapshot(sample: labels)
        let active = SpendInfo(usedMinor: 50, limitMinor: nil, exponent: 2, currency: "USD", percent: 0, severity: .normal, enabled: true)
        let snapshot = UsageSnapshot(limits: restored.limits, spend: active, fetchedAt: now)
        let written = UsageSample(account: Vectors.work, snapshot: snapshot, at: now)
        dirHistory.append([written])
        let bytes = try Data(contentsOf: dirHistory.url)
        let line = try Vectors.text(Vectors.json(bytes)) + "\n"
        vectors.add("writes one sample with reset epochs and enabled spend",
                    ["operation": "append", "id": Vectors.work.uuidString, "now": epoch, "snapshot": vectorSnapshot(snapshot)],
                    ["line": line, "finalNewline": bytes.last == 0x0A] as VectorJSON)
        let disabled = SpendInfo(usedMinor: 50, limitMinor: nil, exponent: 2, currency: "USD", percent: 0, severity: .normal, enabled: false)
        let off = UsageSnapshot(limits: [], spend: disabled, fetchedAt: now)
        vectors.add("sample omits disabled spend and empty resets", ["operation": "sample", "id": Vectors.work.uuidString,
                    "now": epoch, "snapshot": vectorSnapshot(off)], try Vectors.encoded(UsageSample(account: Vectors.work, snapshot: off, at: now)))

        let past = try sample(epoch - 10, ["Session": 80], ["Session": epoch + 500])
        let exactAge = try sample(epoch - 7 * 86400, ["Unknown": 10])
        let expired = try sample(epoch - 6 * 3600, ["Session": 80])
        let mixed = try sample(epoch - 6 * 3600, ["Session": 99, "Week": 70, "Unknown": 40],
                               ["Session": epoch, "Week": epoch + 500])
        let known: [(String, UsageSample?, Double?, String?)] = [
            ("selected cache ties history timestamp", past, past.t, #"{"limits":[{"kind":"session","percent":44,"resets_at":"2026-08-10T23:00:00Z"}]}"#),
            ("older cache ignored", past, past.t - 1, #"{"limits":[{"kind":"weekly_all","percent":44}]}"#),
            ("damaged newer cache falls back", past, epoch - 1, "{"),
            ("cache without timestamp falls back", past, nil, "{}"),
            ("seed age exactly seven days expires", exactAge, nil, nil),
            ("length without reset expires", expired, nil, nil),
            ("drops reset at now and keeps unknown window and future week", mixed, nil, nil),
            ("spend-only cache is a usable seed", nil, epoch - 1, #"{"spend":{"enabled":true}}"#),
            ("no cache or history", nil, nil, nil)
        ]
        for (name, latest, fetched, body) in known {
            let cache = body.map { SharedUsageCache.Entry(fetched_at: fetched, body: $0) }
            let result = AppStore.lastKnownSnapshot(cache: cache, latest: latest, now: now)
            vectors.add(name, vectorObject(["operation": "lastKnownSnapshot", "now": epoch,
                                            "cache": try cache.map(Vectors.encoded), "latest": try latest.map(Vectors.encoded)]),
                        vectorObject(["snapshot": result.map(vectorSnapshot), "fetchedAt": result?.fetchedAt.timeIntervalSince1970]))
        }

        let projections: [(String, [Double], [Int], Int, Double?, Double)] = [
            ("pace reaches full before reset", [-2000, -1000, 0], [10, 40, 80], 80, 2000, 18000),
            ("first sample must be within observation window", [-4200, -4000, 0], [10, 40, 80], 80, 2000, 18000),
            ("points from past window and future are discarded", [-3000, -1000, 0, 50], [2, 40, 80, 99], 80, 16_500, 18_000),
            ("flat or dropping pace", [-1800, 0], [90, 80], 80, 2000, 18000),
            ("short pace span", [-899, 0], [40, 80], 80, 2000, 18000),
            ("full after reset", [-1800, 0], [79, 80], 80, 2000, 18000),
            ("no reset", [-1800, 0], [40, 80], 80, nil, 18000),
            ("unknown window length", [-1800, 0], [40, 80], 80, 2000, 0),
            ("already full", [-1800, 0], [40, 100], 100, 2000, 18000),
            ("full exactly at reset", [-1000, 0], [60, 80], 80, 1000, 18000)
        ]
        for (name, offsets, percents, percent, reset, width) in projections {
            let points = zip(offsets, percents).map { (date: now.addingTimeInterval($0), percent: $1) }
            let limit = LimitInfo(kind: "session", group: nil, percent: percent, severity: .normal,
                                  resetsAt: reset.map { now.addingTimeInterval($0) }, modelDisplayName: nil, isActive: true, windowSeconds: width)
            vectors.add(name, ["operation": "projectedFull", "now": epoch, "limit": vectorLimit(limit),
                               "points": points.map { ["date": $0.date.timeIntervalSince1970, "percent": $0.percent] as VectorJSON }],
                        vectorObject(["date": projectedFull(points, limit: limit, now: now)?.timeIntervalSince1970]))
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let dst = 1_773_057_600.0
        let spend = try [
            sample(1_772_341_200, [:], nil, 100), sample(1_772_859_600, [:], nil, 110),
            sample(1_772_946_000, [:], nil, 150), sample(1_772_947_000, [:]),
            sample(1_773_028_800, [:], nil, 20), sample(dst, [:], nil, 28),
            sample(1_775_016_000, [:], nil, 5)
        ]
        vectors.add("calendar spend across spring DST, nil sample and counter drop",
                    ["operation": "extraUsage", "now": dst, "days": 3, "calendar": "gregorian",
                     "timeZone": calendar.timeZone.identifier, "samples": try Vectors.encoded(spend)],
                    ["daily": extraUsagePerDay(spend, days: 3, now: vectorDate(dst), calendar: calendar),
                     "monthly": extraUsagePerMonth(spend, calendar: calendar).map {
                         ["month": $0.month.timeIntervalSince1970, "minor": $0.minor] as VectorJSON
                     }] as VectorJSON)
        vectors.add("empty spend history fills days with zero", ["operation": "extraUsage", "now": dst, "days": 2,
                    "calendar": "gregorian", "timeZone": calendar.timeZone.identifier, "samples": []],
                    ["daily": extraUsagePerDay([], days: 2, now: vectorDate(dst), calendar: calendar),
                     "monthly": extraUsagePerMonth([], calendar: calendar).map(\.minor)])
        for (name, poll, offsets) in [
            ("no future resets", 300, [-1.0, 0]), ("poll minimum is one", 0, []),
            ("cache floor near reset", 300, [0.25, 50]), ("ceil and fifteen second grace", 600, [300.25, 260.25]),
            ("normal poll wins over late reset", 200, [400.0]), ("normal poll can be below cache floor", 30, [1.0])
        ] {
            let resets = offsets.map { now.addingTimeInterval($0) }
            vectors.add(name, ["operation": "nextPollDelay", "now": epoch, "pollSeconds": poll, "resets": resets.map(\.timeIntervalSince1970)],
                        AppStore.nextPollDelay(pollSeconds: poll, resets: resets, now: now))
        }
        var ladder = BackoffLadder()
        let actions = ["advance", "advance", "advance", "advance", "advance", "reset", "advance"]
        let delays: [VectorJSON] = actions.map { action in
            if action == "reset" { ladder.reset(); return [:] }
            return ["delay": ladder.advance()]
        }
        vectors.add("backoff saturates and resets", ["operation": "backoff", "actions": actions], delays)
        try vectors.finish("history", about: "History JSON lines, seed snapshots, projection, calendar spend and poll timing.")
    }
}
