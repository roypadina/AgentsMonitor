import Foundation
import XCTest
@testable import AgentsMonitorKit

final class VectorUsageTests: XCTestCase {
    func testClaudeVectors() throws {
        var vectors = Vectors()
        let now = Vectors.now
        let fixtures = try ["usage_with_spend", "usage_team_no_spend", "usage_extra_out_of_credits", "usage_limit_resets"]
            .map { ($0, try Vectors.fixture($0)) }
        let cases = fixtures + [
            ("empty object", "{}"),
            ("half JSON", #"{"limits":["#),
            ("empty text", ""),
            ("array root", "[]"),
            ("empty limits override legacy", #"{"limits":[],"five_hour":{"utilization":100,"resets_at":null}}"#),
            ("wrong limits type falls back", #"{"limits":[1],"five_hour":{"utilization":12.5,"resets_at":null},"seven_day":{"utilization":true,"resets_at":1},"a_model":{"utilization":-5,"resets_at":"2026-08-10T00:00:00Z"},"missing_reset":{"utilization":90},"string_number":{"utilization":"8","resets_at":null},"extra_usage":{"is_enabled":true}}"#),
            ("null limits with legacy aliases", #"{"limits":null,"five_hour":{"utilization":130,"resets_at":"2026-08-10T23:00:00Z"},"seven_day":{"utilization":50,"resets_at":"2026-08-12T23:00:00.123Z"}}"#),
            ("mixed rows and compact order", #"{"limits":[{"kind":"monthly","percent":100.5},{"kind":"weekly_scoped","percent":90,"scope":{"model":{"display_name":"Fable"}}},{"kind":"weekly_scoped","percent":20,"scope":{"model":{"display_name":"Sonnet"}}},{"kind":"code_review","percent":true,"is_active":1},{"kind":"weekly_all","percent":-4,"severity":"unknown"},{"kind":"session","percent":12.5,"group":"short","severity":"warning","resets_at":"2026-08-10T23:00:00.123Z","is_active":true},{"kind":"unknown_kind","scope":{"model":{"display_name":"Other"}},"percent":"12","resets_at":"yesterday"},{"kind":5},{}]}"#),
            ("compact picks fuller model then review and first unknown", #"{"limits":[{"kind":"extra_bucket","percent":3},{"kind":"code_review","percent":5},{"kind":"weekly_scoped","percent":2},{"kind":"weekly_scoped","percent":8,"scope":{"model":{"display_name":"Fable"}}},{"kind":"spend","percent":1}]}"#),
            ("scoped aliases, bad scope and expired reset", #"{"limits":[{"kind":"session_scoped","scope":false,"resets_at":"2026-08-09T12:00:00Z"},{"kind":"monthly_scoped","scope":{"model":{"display_name":"Work"}}},{"kind":"weekly_scoped","scope":{"model":{"display_name":""}}},{"kind":"weekly_scoped","percent":null,"is_active":"true"},{"kind":"odd","group":1,"severity":false}]}"#),
            ("tie uses higher severity and enabled spend ignores reason", #"{"limits":[{"kind":"session","percent":79.5,"severity":"critical"}],"spend":{"used":{"amount_minor":8050.9,"currency":"EUR","exponent":2},"limit":{"amount_minor":10000},"percent":80,"severity":"warning","enabled":true,"disabled_reason":"out_of_credits"}}"#),
            ("spend defaults and unknown disabled reason", #"{"spend":{"used":{"amount_minor":"40","currency":false,"exponent":null},"limit":{"amount_minor":"100"},"percent":"75","severity":"other","enabled":"true","disabled_reason":"other"}}"#),
            ("boolean minor units and numeric enabled", #"{"spend":{"used":{"amount_minor":true},"limit":{"amount_minor":false},"percent":101,"enabled":1}}"#),
            ("scalar spend and malformed grants", #"{"spend":true,"cedar_ember":{"grants":[null]}}"#),
            ("enabled zero JPY with zero cap and default severity", #"{"spend":{"used":{"amount_minor":0,"currency":"JPY","exponent":0},"limit":{"amount_minor":0},"enabled":true},"limits":[{"kind":"session","resets_at":"2026-08-10T12:00:00Z"}]}"#),
            ("grant sorting, pause, defaults and value types", #"{"cedar_ember":{"grants":[{"id":"undated","resets_left":true,"usable_now":1},{"id":"late","resets_left":2,"ends_at":"2027-03-01T00:00:00Z","usable_now":true,"paused":true},{"id":"early","label":"Work","resets_left":1,"ends_at":"2026-08-01T00:00:00.123Z","usable_now":true},{"id":"empty","resets_left":0},{"id":"wrong","resets_left":"1"},{"resets_left":2}]}}"#)
        ]
        for (name, json) in cases {
            vectors.capture(name, ["json": json, "now": now.timeIntervalSince1970]) {
                vectorSnapshot(try UsageSnapshot.decode(Data(json.utf8), fetchedAt: now))
            }
        }
        try vectors.finish("claude-usage", about: "Claude usage payloads decoded by UsageSnapshot.decode.")
    }

    func testOpenAIVectors() throws {
        var vectors = Vectors()
        let before = 1_798_912_799.0
        let end = before + 1
        let cases: [(String, String, Double)] = [
            ("team fixture before offer end", try Vectors.fixture("codex_usage_team"), Vectors.now.timeIntervalSince1970),
            ("team at offer end", #"{"plan_type":"team"}"#, end),
            ("plus before offer end", #"{"plan_type":"plus"}"#, before),
            ("plus after offer end", #"{"plan_type":"plus"}"#, end + 1),
            ("unknown plan", #"{"plan_type":"work"}"#, before),
            ("pro with a session", #"{"plan_type":"pro","rate_limit":{"primary_window":{"used_percent":1}}}"#, before),
            ("length chooses monthly, duplicate week chooses higher, absolute reset wins", #"{"rate_limit":{"primary_window":{"used_percent":74.5,"limit_window_seconds":604800,"reset_at":1798912801,"reset_after_seconds":500},"secondary_window":{"used_percent":95,"limit_window_seconds":86400,"reset_at":1798912799,"reset_after_seconds":500}},"code_review_rate_limit":{"used_percent":100.5,"limit_window_seconds":1209600,"reset_after_seconds":0.5}}"#, before),
            ("fallback placement, clamps, nonpositive window and past absolute", #"{"rate_limit":{"primary_window":{"used_percent":-1.5,"limit_window_seconds":0,"reset_at":1798912798,"reset_after_seconds":60},"secondary_window":{"used_percent":true,"limit_window_seconds":"604800"}},"code_review_rate_limit":{"used_percent":"90"}}"#, before),
            ("named features deduplicate and keep order", #"{"additional_rate_limits":[1,{},{"limit_name":"","metered_feature":"codex_other","rate_limit":{"primary_window":{"used_percent":76},"secondary_window":{"used_percent":98}}},{"limit_name":"Model","rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":2592000},"secondary_window":{"used_percent":12,"limit_window_seconds":200}}},{"limit_name":"codex_other","rate_limit":{"primary_window":{"used_percent":94.5}}}]}"#, before),
            ("credits unlimited, reset defaults usable", #"{"credits":{"unlimited":true},"rate_limit_reset_credits":{"available_count":2}}"#, before),
            ("numeric credit rounding", #"{"credits":{"has_credits":true,"balance":12.345},"rate_limit_reset_credits":{"available_count":true,"applicable_available_count":0}}"#, before),
            ("credit string with overage and workspace reached", #"{"credits":{"has_credits":true,"balance":"1234.505","overage_limit_reached":true},"spend_control":{"reached":true}}"#, before),
            ("credit overage alone blocks outside limits", #"{"credits":{"has_credits":true,"balance":25,"overage_limit_reached":1}}"#, before),
            ("balance zero is explicitly exhausted, not absent", #"{"credits":{"has_credits":true,"balance":0}}"#, before),
            ("strict decimal string rejects grouping and too many digits", #"{"credits":{"has_credits":true,"balance":"1,000"},"spend_control":{"individual_limit":{"used_percent":"1234567890123456","remaining_percent":false}}}"#, before),
            ("available credit with no amount", #"{"credits":{"has_credits":1,"balance":"1e3"}}"#, before),
            ("zero or negative balance", #"{"credits":{"has_credits":true,"balance":"-0.05"}}"#, before),
            ("explicitly no credits", #"{"credits":{"has_credits":false,"balance":40},"rate_limit_reset_credits":{"available_count":0}}"#, before),
            ("workspace percentages take priority, amounts in USD", #"{"spend_control":{"reached":true,"individual_limit":{"limit":"20","used":10.125,"used_percent":"75.5","remaining_percent":80,"unit":"usd","reset_at":1798912900}}}"#, before),
            ("workspace remaining percent, default credit amounts", #"{"spend_control":{"individual_limit":{"limit":"25.5","used":"10.125","remaining_percent":5}}}"#, before),
            ("workspace computed ratio with unknown unit", #"{"spend_control":{"individual_limit":{"limit":20,"used":15,"unit":"items"}}}"#, before),
            ("workspace invalid cap and wrong credit types", #"{"plan_type":1,"rate_limit":{"primary_window":null,"secondary_window":[]},"spend_control":{"individual_limit":{"limit":0,"used":"5"}},"credits":{"has_credits":"true","balance":null},"rate_limit_reset_credits":{"available_count":"2"}}"#, before),
            ("workspace boolean percent and missing amounts", #"{"spend_control":{"individual_limit":{"used_percent":true,"limit":null}}}"#, before),
            ("empty object", "{}", before), ("array root", "[]", before),
            ("half JSON", #"{"plan_type":"# , before), ("empty text", "", before)
        ] + ["pro", "prolite", "promax", "self_serve_business_prolite"].map { plan in
            ("shared week for \(plan)", #"{"plan_type":"\#(plan)","rate_limit":{"primary_window":{"used_percent":65,"limit_window_seconds":604800}}}"#, before)
        }
        for (name, json, epoch) in cases {
            vectors.capture(name, ["json": json, "now": epoch]) {
                let now = vectorDate(epoch)
                let snapshot = try UsageSnapshot.decodeCodex(Data(json.utf8), fetchedAt: now)
                return vectorSnapshot(snapshot).merging(["openAICoverage": snapshot.openAICoverage,
                                                       "openAINotes": snapshot.openAINotes(now: now)]) { _, new in new }
            }
        }
        try vectors.finish("openai-usage", about: "Codex usage payloads, product coverage and offer wording.")
    }

    func testGeminiVectors() throws {
        let grouped = #"{"groups":[{"name":" Gemini Models ","buckets":[{"window":"18000s","remaining_fraction":0.56,"reset_time":"2026-08-10T23:00:00.123Z"},{"id":"5-h","remainingFraction":0.005,"resetTime":"2026-08-10T23:00:00Z"},{"window":"604800s","remaining_fraction":0},{"window":"2592000s","remaining_fraction":1,"reset_time":"2026-08-01T00:00:00Z"},{"name":"Custom Bundle","remaining_amount":"15.5000"},{"name":"Ignored","disabled":1,"remaining_fraction":0},{}]},{"name":"Claude Models","buckets":[{"window":"weekly","remaining_fraction":0.125},{"window":"five_h","remaining_fraction":0.5},{"window":"monthly","remainingAmount":12.5},{"id":"unlabelled_kind","remaining_fraction":true},{"name":"Wrong fraction type","remaining_fraction":"0.5"},{"name":"Invalid fraction fallback","remaining_fraction":-0.2,"remaining_amount":0}]},{"buckets":[{"window":"30-d","remaining_fraction":1.01,"remaining_amount":"-1"},{"window":"7_d","remaining_fraction":null,"remainingFraction":0,"remaining_amount":false},{"window":"session","remaining_amount":1000000000000}]}]}"#
        let amountOnly = #"{"groups":[{"buckets":[{"name":"Weekly Limit","remaining_amount":"5"}]}]}"#
        let wrapped = try Vectors.text(["answer": ["before", ["text": grouped]]])
        let cases = [
            ("top-level groups and mixed buckets", grouped),
            ("wrapped array and nested JSON text", wrapped),
            ("amount only without Gemini group", amountOnly),
            ("no readable figures", #"{"groups":[{"buckets":[{"window":"month","remaining_amount":"1.12345"}]}]}"#),
            ("disabled buckets do not count", #"{"groups":[{"buckets":[{"window":"week","disabled":true,"remaining_fraction":1}]}]}"#),
            ("groups with wrong bucket type", #"{"groups":[{"buckets":{}}]}"#),
            ("groups beyond search depth", #"{"a":{"b":{"c":{"d":{"e":{"f":\#(grouped)}}}}}}"#),
            ("empty groups", #"{"groups":[]}"#), ("null root", "null"),
            ("half JSON", #"{"groups":["#), ("empty text", "")
        ]
        var vectors = Vectors()
        let now = Vectors.now
        for (name, json) in cases {
            vectors.capture(name, ["operation": "decode", "json": json, "now": now.timeIntervalSince1970]) {
                vectorSnapshot(try UsageSnapshot.decodeGemini(Data(json.utf8), fetchedAt: now))
            }
        }
        let reads: [(String, Int32, String, String)] = [
            ("zero exit with valid output", 0, amountOnly, "sign in"),
            ("zero exit unreadable output", 0, "{", ""),
            ("API key exit overrides wording", 2, amountOnly, "sign in"),
            ("sign in wording is case insensitive", 1, "", "Please SIGN IN"),
            ("authentication required wording", 1, "", "Authentication required."),
            ("not logged in wording", 3, "", "Not logged in."),
            ("unrecognized stderr", 42, amountOnly, "Unknown problem"),
            ("sign-in wording beyond stderr prefix", 1, "", String(repeating: ".", count: 4000) + "sign in")
        ]
        for (name, status, out, err) in reads {
            let result = GeminiUsageClient.read(status: status, out: Data(out.utf8), err: Data(err.utf8), now: now)
            let output: VectorJSON
            switch result {
            case .success(let snapshot): output = vectorSnapshot(snapshot)
            case .failure(let error): output = ["error": name, "message": error.message]
            }
            vectors.add(name, ["operation": "read", "status": status, "json": out, "err": err,
                               "now": now.timeIntervalSince1970], output)
        }
        for (name, error): (String, GeminiError) in [("toolMissing", .toolMissing), ("timedOut", .timedOut)] {
            vectors.add("CLI setup wording for \(name)", ["operation": "message", "error": name], error.message)
        }
        try vectors.finish("gemini-usage", about: "Antigravity quota payloads and CLI exit interpretation.")
    }
}
