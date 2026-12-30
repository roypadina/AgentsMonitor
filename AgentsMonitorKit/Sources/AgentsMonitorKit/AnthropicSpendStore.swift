import Foundation

public struct AnthropicSetupError: LocalizedError {
    public let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension AppStore {
    /// Every `AnthropicSpend.pollInterval` (or at once with `force`), off the main poll's cadence:
    /// the cost data only moves hourly and lands 4–24 h late.
    func refreshAnthropicSpend(now: Date, force: Bool = false) async {
        if !force, let last = anthropicSpendFetchedAt, isWithin(AnthropicSpend.pollInterval, of: last, now: now) { return }
        anthropicSpendFetchedAt = now
        // Connected = an Admin key is in the Keychain (Settings › Anthropic API, or `security add-generic-password -s AgentsMonitor-anthropic-admin`).
        let key: String
        do {
            key = String(decoding: try KeychainService.readPayload(service: AnthropicSpend.adminService), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } catch CredentialError.notFound {
            anthropicSpend = .off
            return
        } catch {
            anthropicSpend = .failed("Couldn't read the Admin key from the Keychain", last: lastAnthropicSnapshot)
            return
        }
        let last = lastAnthropicSnapshot
        if last == nil { anthropicSpend = .loading }
        do {
            let snapshot = try await anthropicSpendClient.fetch(adminKey: key, now: now)
            settleAnthropicKeys(snapshot)
            anthropicSpend = .ok(snapshot)
        } catch let error as UsageError {
            anthropicSpend = .failed(Self.anthropicMessage(error), last: last)
            // A network blip retries on the next poll; a rejected key or throttling waits the full interval.
            if ![.rateLimited, .unauthorized, .forbidden, .http(404)].contains(error) { anthropicSpendFetchedAt = nil }
        } catch {
            anthropicSpend = .failed(error.localizedDescription, last: last)
            anthropicSpendFetchedAt = nil
        }
    }

    /// The Refresh button: fetch now instead of waiting out the 15-minute interval, at most once a minute.
    public func refreshAnthropicSpendNow() async {
        if let last = anthropicSpendFetchedAt, isWithin(60, of: last, now: Date()) { return }
        await refreshAnthropicSpend(now: Date(), force: true)
    }

    var lastAnthropicSnapshot: AnthropicSpendSnapshot? {
        switch anthropicSpend {
        case .ok(let s): return s
        case .failed(_, let s): return s
        default: return nil
        }
    }

    static func anthropicMessage(_ error: UsageError) -> String {
        switch error {
        case .unauthorized: return "Anthropic rejected the Admin key"
        case .forbidden: return "This key can't read usage — it must be an Admin API key"
        case .http(404): return "Usage analytics isn't available for this organization"
        default: return error.message(company: "Anthropic")
        }
    }

    // MARK: - Settings-facing API

    /// Validates by fetching once (a regular key gets 401/403), stores the key, shows the result.
    public func connectAnthropicAdminKey(_ key: String) async throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AnthropicSetupError("Paste an Admin API key first.") }
        guard key.hasPrefix("sk-ant-admin") else { throw AnthropicSetupError("That's not an Admin API key (they start with sk-ant-admin).") }
        let snapshot: AnthropicSpendSnapshot
        do {
            snapshot = try await anthropicSpendClient.fetch(adminKey: key)
        } catch let error as UsageError {
            throw AnthropicSetupError(Self.anthropicMessage(error) + ".")
        }
        do {
            try KeychainService.writeOwnedPayload(Data(key.utf8), service: AnthropicSpend.adminService)
        } catch {
            throw AnthropicSetupError("Couldn't save the key in the Keychain.")
        }
        settleAnthropicKeys(snapshot)
        anthropicSpend = .ok(snapshot)
        anthropicSpendFetchedAt = snapshot.fetchedAt
    }

    public func disconnectAnthropicAdminKey() {
        KeychainService.deleteOwnedPayload(service: AnthropicSpend.adminService)
        anthropicSpend = .off
        anthropicSpendFetchedAt = nil
    }
}
