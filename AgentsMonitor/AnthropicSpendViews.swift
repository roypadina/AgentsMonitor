import SwiftUI
import AgentsMonitorKit

/// Popover section: one row per Claude Console API key, last 30 days (actual cost + an estimate where the cost report lags).
struct AnthropicSpendSection: View {
    private let store = AppStore.shared

    var body: some View {
        switch store.anthropicSpend {
        case .off:
            EmptyView()
        case .loading:
            header(detail: "loading…", problem: nil)
        case .ok(let snapshot):
            content(snapshot, problem: nil)
        case .failed(let message, let last):
            if let last { content(last, problem: message) } else { header(detail: nil, problem: message) }
        }
    }

    /// Every active key in the organization plus any other key that spent, largest first, then the total.
    @ViewBuilder
    private func content(_ s: AnthropicSpendSnapshot, problem: String?) -> some View {
        header(detail: Self.asOf(s), problem: problem)
        if s.keys.isEmpty {
            Text("No API keys in this organization.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
        }
        ForEach(s.keys) { key in
            HStack(spacing: 6) {
                Text(key.name).font(.subheadline).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if key.estimatedUSD > 0 {
                    Text("≈" + OpenRouter.formatUSD(key.estimatedUSD) + " recent")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(OpenRouter.formatUSD(key.totalUSD)).font(.subheadline.monospacedDigit())
                    .frame(minWidth: 70, alignment: .trailing)
            }
            .foregroundStyle(key.totalUSD > 0 ? .primary : .secondary)
            .padding(.horizontal, 8)
            .help(key.hint ?? key.id)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(key.name), \(OpenRouter.formatUSD(key.totalUSD)) in 30 days, about \(OpenRouter.formatUSD(key.estimatedUSD)) of it estimated")
        }
        if s.keys.count > 1 {
            HStack {
                Spacer(minLength: 8)
                Text("Total " + OpenRouter.formatUSD(s.keys.reduce(0) { $0 + $1.totalUSD }))
                    .font(.caption.weight(.semibold).monospacedDigit())
            }
            .padding(.horizontal, 8)
        }
    }

    private func header(detail: String?, problem: String?) -> some View {
        HStack(spacing: 6) {
            Text("Anthropic API").font(.subheadline.weight(.semibold))
            Text("last 30 days").font(.caption).foregroundStyle(.secondary)
            if let problem {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .help(problem)
                    .accessibilityLabel(problem)
            }
            Spacer(minLength: 0)
            if let detail {
                Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
    }

    /// Actual cost runs to `costThrough`; the estimate from there to the last hourly token bucket.
    static func asOf(_ s: AnthropicSpendSnapshot) -> String? {
        func t(_ d: Date) -> String {
            d.formatted(Calendar.current.isDateInToday(d) ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).hour().minute())
        }
        let actual = "cost to " + t(s.costThrough)
        guard let est = s.usageThrough, est > s.costThrough else { return actual }
        return actual + " · est. to " + t(est)
    }
}

/// Settings › Anthropic API: connect or disconnect the Admin API key.
struct AnthropicTab: View {
    @State private var key = ""
    @State private var busy = false
    @State private var error: String?
    private let store = AppStore.shared

    var body: some View {
        Form {
            Section {
                Text("Shows the last 30 days of spend for each API key in your Claude Console organization: actual cost from the Admin API's cost report for days that ended more than a day ago, plus an estimate for yesterday and today from token counts at list prices (about 30 minutes behind).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("An Admin API key has full admin rights over the organization. Agents Monitor only reads the cost report, token counts and the key names with it. It keeps the key in your login Keychain.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Admin API key") {
                if store.anthropicSpend != .off {
                    LabeledContent("Status", value: "Connected")
                    Button("Disconnect", role: .destructive) { store.disconnectAnthropicAdminKey() }
                } else {
                    SecureField("sk-ant-admin…", text: $key)
                        .textContentType(.password)
                        .accessibilityLabel("Admin API key")
                    HStack {
                        Button(busy ? "Checking…" : "Connect") { connect() }
                            .disabled(busy || key.trimmingCharacters(in: .whitespaces).isEmpty)
                            .keyboardShortcut(.defaultAction)
                        Link("Create one in the Claude Console", destination: URL(string: "https://platform.claude.com/settings/admin-keys")!)
                    }
                    if let error {
                        Text(error).font(.callout).foregroundStyle(.red)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func connect() {
        busy = true
        error = nil
        Task {
            do {
                try await store.connectAnthropicAdminKey(key)
                key = ""
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}
