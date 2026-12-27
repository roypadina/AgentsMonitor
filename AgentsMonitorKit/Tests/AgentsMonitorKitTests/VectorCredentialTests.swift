import Foundation
import XCTest
@testable import AgentsMonitorKit

final class VectorCredentialTests: XCTestCase {
    func testCredentialVectors() throws {
        var vectors = Vectors()
        let now = Vectors.now
        let epoch = now.timeIntervalSince1970
        for (name, raw) in [("seconds expiry", epoch), ("milliseconds expiry", epoch * 1000 + 125),
                            ("normalization threshold is strict", 1e12), ("just above normalization threshold", 1e12 + 1)] {
            vectors.add(name, ["operation": "expiresAtSeconds", "rawExpiresAt": raw], CredentialStore.expiresAtSeconds(rawExpiresAt: raw))
        }
        let live = #"{"claudeAiOauth":{"accessToken":"access-1","expiresAt":1786363260}}"#
        let stale = #"{"claudeAiOauth":{"accessToken":"access-2","expiresAt":1786363199000}}"#
        let blank = #"{"claudeAiOauth":{"accessToken":"","expiresAt":1786363300000}}"#
        let mcp = #"{"mcp":{"accessToken":"access-3"}}"#
        for (name, payloads) in [
            ("no login payloads", []), ("only MCP, wrong types and half JSON", [mcp, #"{"claudeAiOauth":{"accessToken":true}}"#, "{"]),
            ("blank login is selectable but not live", [blank]), ("blank can be freshest while another login is live", [live, blank, mcp]),
            ("raw expiry sorts mixed units", [live, stale]), ("valid future expiry", [live]),
            ("exact expiry is stale", [#"{"claudeAiOauth":{"accessToken":"access-1","expiresAt":1786363200}}"#]),
            ("missing or string expiry leaves token live", [#"{"claudeAiOauth":{"accessToken":"access-1","expiresAt":"1786363100"}}"#]),
            ("boolean expiry is a number", [#"{"claudeAiOauth":{"accessToken":"access-1","expiresAt":true}}"#])
        ] {
            let inputs = payloads.map { Data($0.utf8) }
            let selected = CredentialStore.freshestLogin(inputs)
            let status = CredentialStore.loginStatus(payloads: inputs, now: now)
            vectors.add(name, ["operation": "loginStatus", "payloads": payloads, "now": epoch],
                        vectorObject(["freshestLogin": try selected.map(Vectors.json), "loginStatus": String(describing: status)]))
        }

        let original = #"{"mcp":{"label":"Work"},"claudeAiOauth":{"accessToken":"access-1","refreshToken":"refresh-1","expiresAt":1,"scopes":["usage"]}}"#
        let inputs: [(String, String, String?)] = [("refresh preserves untouched fields", original, nil),
                                                 ("refresh rotates supplied token", original, "refresh-2"),
                                                 ("refresh requires OAuth object", mcp, nil),
                                                 ("refresh skips broken JSON", "{", nil)]
        for (name, json, refresh) in inputs {
            let response = CredentialStore.RefreshResponse(access_token: "access-2", refresh_token: refresh, expires_in: 60, token_type: nil)
            let clock = now.addingTimeInterval(0.125)
            let merged = CredentialStore.mergeCredentials(cliJSON: Data(json.utf8), refreshed: response, now: clock)
            vectors.add(name, ["operation": "mergeCredentials", "json": json, "now": clock.timeIntervalSince1970,
                               "response": vectorObject(["access_token": response.access_token, "refresh_token": refresh, "expires_in": response.expires_in])],
                        vectorObject(["payload": try merged.map(Vectors.json)]))
        }
        for (name, json) in [
            ("login export keeps only OAuth", original), ("login export requires refresh token", live),
            ("login export rejects empty access token", #"{"claudeAiOauth":{"accessToken":"","refreshToken":"refresh-1"}}"#),
            ("login export rejects empty refresh token", #"{"claudeAiOauth":{"accessToken":"access-1","refreshToken":""}}"#),
            ("login export rejects token of wrong type", #"{"claudeAiOauth":{"accessToken":1,"refreshToken":"refresh-1"}}"#),
            ("login export rejects non-object JSON", "[]")
        ] {
            vectors.add(name, ["operation": "loginOnly", "json": json],
                        vectorObject(["payload": try ClaudeSignIn.loginOnly(Data(json.utf8)).map(Vectors.json)]))
        }
        for (name, text) in [
            ("first HTTPS authorize URL in CLI text", "Open\n\thttps://example.com/oauth/authorize?state=example  https://example.org/oauth/authorize"),
            ("ignores HTTP and unrelated HTTPS URLs", "http://example.com/oauth/authorize https://example.com/start"),
            ("empty CLI text", "")
        ] {
            vectors.add(name, ["operation": "signInURL", "text": text], vectorObject(["url": ClaudeSignIn.signInURL(in: text)?.absoluteString]))
        }
        let claims = Data(#"{"email":"client@example.com","label":"¾"}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        for (name, jwt) in [("base64url JWT claims, missing padding", "header.\(claims).signature"),
                            ("JWT needs at least two segments", "header"), ("empty JWT payload", "header..signature"),
                            ("bad base64 JWT payload", "header.%&.signature"), ("JWT JSON list is not claims", "header.W10.signature"),
                            ("two JWT segments suffice", "header.\(claims)")] {
            vectors.add(name, ["operation": "jwtClaims", "jwt": jwt], vectorObject(["claims": CodexAuthFile.jwtClaims(jwt)]))
        }

        let server = "https://example.com"
        for (name, target, token) in [
            ("scheme case and explicit HTTPS port normalize", "HTTPS://EXAMPLE.COM:443/work", "access-1"),
            ("different HTTPS port", "https://example.com:8443/work", "access-1"),
            ("different host", "https://example.org/work", "access-1"),
            ("HTTP defaults to port 80", "http://example.com/work", "access-1"),
            ("other scheme has no default port", "ftp://example.com/work", "access-1"),
            ("relative URL has no origin", "/work", "access-1"),
            ("empty token omits authorization", "https://example.com/work", ""),
            ("missing token omits authorization", "https://example.com/work", nil)
        ] {
            let targetURL = try XCTUnwrap(URL(string: target))
            let serverURL = try XCTUnwrap(URL(string: server))
            vectors.add(name, vectorObject(["operation": "authorization", "target": target, "server": server, "token": token]),
                        vectorObject(["origin": Ntfy.origin(targetURL), "sameOrigin": Ntfy.sameOrigin(targetURL, serverURL),
                                      "authorization": Ntfy.authorization(token: token, target: targetURL, server: serverURL)]))
        }
        for key in ["session|", "weekly_all|", "monthly|", "weekly_scoped|Fable", "session_scoped|Work",
                    "monthly_scoped|Work", "workspace_limit|", "spendBurst", "spend|", "test", "or|work", "Other Key", ""] {
            let flow = Ntfy.flow(forAlertKey: key)
            vectors.add("notification flow for \(key.isEmpty ? "empty key" : key)",
                        ["operation": "flowAndBody", "key": key, "body": "Work reached a limit", "event": "example", "host": "testhost"],
                        ["flow": flow, "body": Ntfy.body("Work reached a limit", flow: flow, event: "example", host: "testhost")])
        }
        for (status, configured): (Int?, Bool) in [(nil, false), (nil, true), (199, true), (200, true), (299, true), (300, true), (503, false)] {
            vectors.add("fallback \(status.map(String.init) ?? "no response"), configured \(configured)",
                        vectorObject(["operation": "shouldFallback", "status": status, "hasFallback": configured]),
                        Ntfy.shouldFallback(status: status, hasFallback: configured))
        }
        for (name, text) in [
            ("topic drops query, fragment and second path component", " https://example.com:8443/work/sub?view=1#fragment\n"),
            ("HTTP topic", "http://example.com/personal"), ("no topic in URL", "https://example.com/"),
            ("wrong scheme for topic", "ftp://example.com/work"), ("relative topic URL", "/work"), ("empty topic URL", "")
        ] {
            let split = Ntfy.splitTopicURL(text)
            vectors.add(name, ["operation": "splitTopicURL", "text": text],
                        vectorObject(["server": split?.server.absoluteString, "topic": split?.topic]))
        }

        let local = Account(id: Vectors.work, name: "Work", kind: .local(configDirPath: "/profiles/work"))
        let remote = Account(id: Vectors.personal, name: "Personal", kind: .remote, provider: .codex)
        let usageErrors: [(String, UsageError, Account)] = [
            ("unauthorized local", .unauthorized, local), ("unauthorized remote", .unauthorized, remote),
            ("forbidden", .forbidden, remote), ("rate limited", .rateLimited, local),
            ("http:503", .http(503), remote), ("http:400", .http(400), local),
            ("transport:timed out", .transport("timed out"), local), ("decode:wrong shape", .decode("wrong shape"), remote)
        ]
        for (name, error, account) in usageErrors {
            let state = AppStore.state(forError: error, account: account)
            vectors.add(name, ["operation": "usageError", "error": name, "account": try Vectors.encoded(account)],
                        ["message": error.message(company: account.provider.company), "state": vectorState(state, untilText: "<clock>")] as VectorJSON)
        }
        for (name, error): (String, Error) in [
            ("notFound", CredentialError.notFound), ("denied", CredentialError.denied),
            ("badPayload", CredentialError.badPayload), ("refreshFailed:503", CredentialError.refreshFailed(503)),
            ("unknown error", CocoaError(.fileReadCorruptFile))
        ] {
            vectors.add("credential state \(name)", ["operation": "stateForError", "error": name, "account": try Vectors.encoded(remote)],
                        vectorState(AppStore.state(forError: error, account: remote)))
        }

        let last = UsageSnapshot(limits: [], spend: nil, fetchedAt: now)
        let until = now.addingTimeInterval(120)
        for (name, state, keep): (String, AccountState, Bool) in [
            ("failure retains numbers", .failed("Offline"), true), ("failure without saved numbers", .failed("Offline"), false),
            ("throttling retains numbers", .rateLimited(until: until), true), ("throttling without saved numbers", .rateLimited(until: until), false),
            ("reauth hides held numbers", .needsReauth, true), ("repaste hides held numbers", .needsCredentialsRepaste, true),
            ("fresh state stands", .ok(last), true), ("stale state stands", .stale(last, error: "Old"), true),
            ("idle state stands", .idle, true), ("signed-out state stands", .notLoggedIn, true), ("denied state stands", .keychainDenied, true)
        ] {
            let result = AppStore.preservingSnapshot(state, last: keep ? last : nil)
            let marker = "<clock:\(Int(until.timeIntervalSince1970))>"
            let normalized: VectorJSON
            if case .stale = result, case .rateLimited = state { normalized = vectorState(result, untilText: marker) }
            else { normalized = vectorState(result) }
            vectors.add(name, vectorObject(["operation": "preservingSnapshot", "state": vectorState(state),
                                            "last": keep ? vectorSnapshot(last) : nil, "now": epoch]), normalized)
        }
        try vectors.finish("credentials", about: "Pure credential handling, sign-in text, JWT claims, notifications and error state.")
    }
}
