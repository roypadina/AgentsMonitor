import XCTest
import AgentsMonitorKit
@testable import render

/// The popover's header for accounts with no session, week or month limit (LR-11..LR-14). Answers are invented.
@MainActor
final class LimitHeaderQATests: QACase {
    private func openAI(_ json: String) throws -> AccountState {
        evidence("given-answer-\(json.hashValue).json", json)
        return .ok(try UsageSnapshot.decodeCodex(Data(json.utf8)))
    }

    private func say(_ states: [AccountState]) -> String { Standing(states, look: Look()).sentence }

    private func workspace(_ used: Int) -> String { #"{"spend_control":{"individual_limit":{"used_percent":\#(used)}}}"# }

    func test_LR11_noMainLimitIsJudgedByTheFullestOne() throws {
        XCTAssertEqual(say([try openAI(workspace(40))]), "Room to work")
        XCTAssertEqual(say([try openAI(workspace(90))]), "Nearly full")
        let features = #"{"additional_rate_limits":[{"limit_name":"A","rate_limit":{"primary_window":{"used_percent":20}}},{"limit_name":"B","rate_limit":{"primary_window":{"used_percent":100}}}]}"#
        XCTAssertEqual(say([try openAI(features)]), "Limit reached")
        let gemini = #"{"groups":[{"name":"Claude and GPT models","buckets":[{"window":"WEEKLY","remaining_fraction":0.8}]}]}"#
        XCTAssertEqual(say([.ok(try UsageSnapshot.decodeGemini(Data(gemini.utf8)))]), "Room to work")
    }

    func test_LR12_onlyCreditsLeftIsRoom() throws {
        XCTAssertEqual(say([try openAI(#"{"credits":{"has_credits":true,"balance":"12.5"}}"#)]), "Room to work")
        XCTAssertEqual(say([try openAI(#"{"credits":{"has_credits":true}}"#)]), "Room to work")
        XCTAssertEqual(say([try openAI(#"{"credits":{"unlimited":true}}"#)]), "Room to work")
    }

    func test_LR13_onlyCreditsAndNoneLeftIsFull() throws {
        for answer in [#"{"credits":{"has_credits":false}}"#,
                       #"{"credits":{"has_credits":true,"balance":"0"}}"#,
                       #"{"credits":{"has_credits":true,"balance":"5","overage_limit_reached":true}}"#,
                       #"{"credits":{"has_credits":true,"balance":"5"},"spend_control":{"reached":true}}"#] {
            XCTAssertEqual(say([try openAI(answer)]), "Limit reached", answer)
        }
    }

    func test_LR14_gettingYourUsageOnlyWhileAnAnswerIsMissing() throws {
        let soon = Date().addingTimeInterval(60)
        XCTAssertEqual(say([.idle]), "Getting your usage")
        XCTAssertEqual(say([.rateLimited(until: soon)]), "Getting your usage")
        let nothing = try openAI(#"{"plan_type":"business"}"#)
        XCTAssertEqual(say([nothing]), "Agents Monitor")
        XCTAssertEqual(say([nothing, .idle]), "Getting your usage")
        XCTAssertEqual(Standing([nothing, .idle], look: Look()).waiting, 1)
    }
}
