import XCTest
@testable import AgentsMonitorKit

/// OpenAI's usage answer beyond the two main windows. Every value here is invented; the field names are Codex's public ones.
final class OpenAIUsageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_300_000)   // 26 Dec 2026
    private let afterOffer = Date(timeIntervalSince1970: 1_799_000_000)  // 3 Jan 2027

    private func decode(_ json: String) throws -> UsageSnapshot {
        try UsageSnapshot.decodeCodex(Data(json.utf8), fetchedAt: now)
    }

    private let week = #""rate_limit":{"primary_window":{"used_percent":37,"limit_window_seconds":604800,"reset_at":1798700000}}"#
    private let both = #""rate_limit":{"primary_window":{"used_percent":10,"limit_window_seconds":18000,"reset_at":1798310000},"secondary_window":{"used_percent":37,"limit_window_seconds":604800,"reset_at":1798700000}}"#

    func testFullAnswer() throws {
        let s = try decode("""
        {"plan_type":"pro",\(week),
         "additional_rate_limits":[
           {"limit_name":"Image Studio","metered_feature":"img","rate_limit":{"allowed":true,"limit_reached":false,
             "primary_window":{"used_percent":20,"limit_window_seconds":18000,"reset_at":1798310000},
             "secondary_window":{"used_percent":55,"limit_window_seconds":604800,"reset_at":1798700000}}},
           {"limit_name":"codex_other","metered_feature":"codex_other","rate_limit":{"primary_window":{"used_percent":5,"limit_window_seconds":2592000}}}],
         "credits":{"has_credits":true,"unlimited":false,"overage_limit_reached":false,"balance":"1234.500"},
         "spend_control":{"reached":false,"individual_limit":{"unit":"credit","limit":"100","used":"40","remaining":"60","used_percent":40,"remaining_percent":60,"reset_at":1798700000}},
         "rate_limit_reset_credits":{"available_count":2,"applicable_available_count":0}}
        """)
        XCTAssertEqual(s.limits.map(\.label), ["Week", "Session · Image Studio", "Week · Image Studio", "Month · Codex Other", "Workspace Limit"])
        XCTAssertEqual(s.limits.map(\.percent), [37, 20, 55, 5, 40])
        XCTAssertEqual(s.limits.map(\.shortTag), ["7d", "5h I", "I", "30d C", "WL"])
        XCTAssertEqual(s.blockingPercent, 37, "only the shared window stops all work")
        XCTAssertEqual(s.plan, "pro")
        XCTAssertEqual(s.creditsLeft, "1234.5")
        XCTAssertEqual(s.notes, ["Workspace limit: 40 of 100 credits used."])
        XCTAssertEqual(s.resets.map(\.left), [2])
        XCTAssertEqual(s.resets.map(\.usableNow), [false])
        XCTAssertNil(s.spend, "a remaining balance is not money spent")
    }

    /// The graphs and the numbers after a relaunch come from the labels.
    func testExtraWindowsSurviveHistory() throws {
        let s = try decode("""
        {\(both),"additional_rate_limits":[{"limit_name":"X","rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":18000},
         "secondary_window":{"used_percent":5,"limit_window_seconds":2592000}}}],"spend_control":{"individual_limit":{"used_percent":3}}}
        """)
        let back = UsageSnapshot(sample: UsageSample(account: UUID(), snapshot: s, at: now))
        XCTAssertEqual(Set(back.limits.map(\.id)), Set(s.limits.map(\.id)))
    }

    /// Missing, null and changed fields leave their part out; the windows still show.
    func testMissingAndChangedFields() throws {
        for extra in ["", #","additional_rate_limits":null,"credits":null,"spend_control":null,"rate_limit_reset_credits":null,"plan_type":null"#,
                      #","additional_rate_limits":{"a":1},"credits":"many","spend_control":[1],"rate_limit_reset_credits":7,"plan_type":{"x":1}"#,
                      #","additional_rate_limits":[1,{},{"limit_name":"No window"},{"limit_name":"Bad","rate_limit":{"primary_window":{"used_percent":"half"}}},{"rate_limit":{"primary_window":{"used_percent":9}}}]"#,
                      #","credits":{"has_credits":false,"balance":"5"},"spend_control":{"individual_limit":{"unit":"credit","limit":"lots"}}"#] {
            let s = try decode("{\(both)\(extra)}")
            XCTAssertEqual(s.limits.map(\.label), ["Session", "Week"], extra)
            XCTAssertNil(s.creditsLeft, extra)
            XCTAssertEqual(s.notes, [], extra)
            XCTAssertEqual(s.resets, [], extra)
            XCTAssertNil(s.plan, extra)
        }
    }

    func testAbsurdPercentIsClampedNotACrash() throws {
        let s = try decode(#"{"rate_limit":{"primary_window":{"used_percent":1e300,"limit_window_seconds":18000},"secondary_window":{"used_percent":-5}}}"#)
        XCTAssertEqual(s.limits.map(\.percent), [100, 0])
    }

    func testCreditsInWords() throws {
        func credits(_ json: String) throws -> String? { try decode(#"{"credits":\#(json)}"#).creditsLeft }
        XCTAssertEqual(try credits(#"{"has_credits":true,"unlimited":true}"#), "Unlimited")
        XCTAssertEqual(try credits(#"{"has_credits":true,"balance":null}"#), "Available, amount not given")
        XCTAssertEqual(try credits(#"{"has_credits":true,"balance":"soon"}"#), "Available, amount not given")
        XCTAssertEqual(try credits(#"{"has_credits":true,"balance":9.99}"#), "9.99")
        XCTAssertEqual(try credits(#"{"has_credits":true,"balance":"0","overage_limit_reached":true}"#), "0 · limit reached")
    }

    func testWorkspaceLimitUnits() throws {
        func cap(_ json: String) throws -> UsageSnapshot { try decode(#"{"spend_control":\#(json)}"#) }
        let usd = try cap(#"{"individual_limit":{"unit":"usd","limit":"50","used":"12.345"}}"#)
        XCTAssertEqual(usd.limits.map(\.percent), [25])
        XCTAssertEqual(usd.notes, ["Workspace limit: $12.35 of $50 used."])
        let unknown = try cap(#"{"individual_limit":{"unit":"tokens","limit":"50","used":"5","remaining_percent":90}}"#)
        XCTAssertEqual(unknown.limits.map(\.percent), [10])
        XCTAssertEqual(unknown.notes, [], "an unknown unit gets no amounts")
        XCTAssertEqual(try cap(#"{"reached":true,"individual_limit":null}"#).notes, ["Your workspace's spending limit is reached."])
        XCTAssertEqual(try cap(#"{"individual_limit":{"limit":"0","used":"0"}}"#).limits, [])
    }

    func testCoverageByPlan() throws {
        func covers(_ plan: String, _ windows: String) throws -> String { try decode(#"{"plan_type":"\#(plan)",\#(windows)}"#).openAICoverage }
        for plan in ["pro", "prolite", "promax", "self_serve_business_prolite"] {
            XCTAssertEqual(try covers(plan, week), "Chat, Codex, Skydive")
            XCTAssertEqual(try covers(plan, both), "Codex", "a 5-hour window means it is not the plan OpenAI describes")
        }
        XCTAssertEqual(try covers("team", both), "Chat, Codex")
        for plan in ["plus", "go", "free", "enterprise", "something_new"] { XCTAssertEqual(try covers(plan, both), "Codex") }
        XCTAssertEqual(try decode("{\(week)}").openAICoverage, "Codex")
    }

    /// No Skydive number is ever made up, and the holiday-offer line goes away by itself.
    func testSkydiveLineFollowsTheOfferDate() throws {
        for plan in ["plus", "team"] {
            let s = try decode(#"{"plan_type":"\#(plan)",\#(both)}"#)
            XCTAssertTrue(s.openAINotes(now: now)[1].contains("until Jan 2, 2027"))
            XCTAssertEqual(s.openAINotes(now: afterOffer)[1], "OpenAI sends no separate Skydive number for this plan.")
        }
        XCTAssertEqual(try decode(#"{"plan_type":"pro",\#(week)}"#).openAINotes(now: now).count, 1)
        XCTAssertEqual(try decode(#"{"plan_type":"go",\#(week)}"#).openAINotes(now: now), [])
    }

    func testAlertsCoverTheExtraWindowsByTheUsersThresholds() throws {
        let s = try decode("""
        {\(week),"additional_rate_limits":[{"limit_name":"X","rate_limit":{"secondary_window":{"used_percent":85,"limit_window_seconds":604800}}}],
         "spend_control":{"individual_limit":{"used_percent":97}}}
        """)
        var engine = AlertEngine(thresholds: AlertThresholds(warning: 80, critical: 95))
        let account = Account(name: "a", kind: .local(configDirPath: "/tmp/.codex"), provider: .codex)
        let alerts = engine.evaluate(account: account, state: .ok(s), now: now)
        XCTAssertEqual(alerts.map(\.title), ["a — Week · X", "a — Workspace Limit"])
        XCTAssertEqual(alerts.map(\.level), [.warning, .critical])
    }
}
