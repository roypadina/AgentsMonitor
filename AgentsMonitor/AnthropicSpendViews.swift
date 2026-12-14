import SwiftUI
import Charts
import AgentsMonitorKit

/// Popover section. Expanded: spend per day over the last 30 days as a bar graph, then one row per Claude Console API key
/// (actual cost + an estimate where the cost report lags). Collapsed: the header, the pinned keys, "N more" and the total
/// (no graph).
struct AnthropicSpendSection: View {
    private let store = AppStore.shared
    @AppStorage(AnthropicKeyPins.collapsedKey) private var collapsed = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AnthropicKeyPins.storageKey) private var pinnedRaw = ""

    var body: some View {
        switch store.anthropicSpend {
        case .off:
            EmptyView()
        case .loading:
            header(detail: "loading…", problem: nil)
        case .ok(let snapshot):
            content(snapshot, problem: nil)
        case .failed(let message, let last):
            if let last { content(last, problem: message) } else { header(detail: nil, problem: message); problemLine(message) }
        }
    }

    /// Every active key in the organization plus any other key that spent, largest first, then the total.
    @ViewBuilder
    private func content(_ s: AnthropicSpendSnapshot, problem: String?) -> some View {
        header(detail: Self.asOf(s), problem: problem)
        if let problem { problemLine(problem) }
        if !collapsed, !s.daily.isEmpty {
            AnthropicDailyChart(days: s.daily)
                .padding(.horizontal, popoverInset)
                .padding(.top, 6)
                .padding(.bottom, 8)
        }
        if s.keys.isEmpty {
            Text("No API keys in this organization.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, popoverInset)
        }
        let pinned = AnthropicKeyPins.decode(pinnedRaw)
        let shown = collapsed ? s.keys.filter { pinned.contains($0.id) } : s.keys
        ForEach(shown) { key in
            KeyCard(id: key.id,
                    spoken: "\(key.name), \(OpenRouter.formatUSD(key.totalUSD)) in 30 days, about \(OpenRouter.formatUSD(key.estimatedUSD)) of it estimated") {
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
                .frame(minHeight: 22)
            } detail: {
                AnthropicKeyDetail(key: key)
            }
            .help(key.hint ?? key.id)
            .contextMenu {
                Toggle("Show When Collapsed", isOn: AnthropicKeyPins.binding(key.id, $pinnedRaw))
            }
        }
        if s.keys.count > 1 || shown.count < s.keys.count {
            HStack {
                if shown.count < s.keys.count {
                    Button("\(s.keys.count - shown.count) more") { collapsed = false }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Show \(s.keys.count - shown.count) more Anthropic API keys")
                }
                Spacer(minLength: 8)
                Text("Total " + OpenRouter.formatUSD(s.keys.reduce(0) { $0 + $1.totalUSD }))
                    .font(.caption.weight(.semibold).monospacedDigit())
            }
            .padding(.horizontal, popoverInset)
            .frame(minHeight: 24)
        }
    }

    private func header(detail: String?, problem: String?) -> some View {
        HStack(spacing: 6) {
            Button { collapsed.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: collapsed)
                        .foregroundStyle(.secondary)
                    Text("Anthropic API").font(.subheadline.weight(.semibold))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(collapsed ? "Expand Anthropic API keys" : "Collapse Anthropic API keys")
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
        .padding(.horizontal, popoverInset)
        .frame(minHeight: popoverRowHeight)
        .modifier(HoverTint())
    }

    /// The error in words under the header (the triangle alone would leave it to a tooltip).
    private func problemLine(_ problem: String) -> some View {
        Text(problem).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, popoverInset)
            .padding(.bottom, 4)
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

/// "Spend per day" bars, today last, from the snapshot's per-UTC-day cost (estimated for the last day or two), with
/// today and the 30-day average in words beside it (never in a tooltip only).
struct AnthropicDailyChart: View {
    let days: [AnthropicDaySpend]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = RenderHooks.still

    var body: some View {
        let shown = grown || reduceMotion
        let average = days.map(\.totalUSD).reduce(0, +) / Double(max(days.count, 1))
        VStack(alignment: .leading, spacing: 3) {
            Chart {
                ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                    BarMark(x: .value("Day", day.day, unit: .day), y: .value("Spent", shown ? day.totalUSD : 0), width: .ratio(0.62))
                        .foregroundStyle(index == days.count - 1 ? Color.primary.opacity(0.85) : Color.primary.opacity(0.28))
                        .accessibilityLabel(index == days.count - 1 ? "Today" : day.day.formatted(Self.dayStyle))
                        .accessibilityValue(OpenRouter.formatUSD(day.totalUSD) + (day.estimatedUSD > 0 ? ", partly estimated" : ""))
                }
                RuleMark(y: .value("Zero", 0)).lineStyle(StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.primary.opacity(0.15))
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 40)
            HStack {
                Text(days.first.map { $0.day.formatted(Self.dayStyle) } ?? "")
                Spacer()
                Text("today \(OpenRouter.formatUSD(days.last?.totalUSD ?? 0)) · avg \(OpenRouter.formatUSD(average))/day")
                    .monospacedDigit()
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Anthropic API spend per day, last 30 days")
        .onAppear {
            guard !grown, !reduceMotion else { return }
            withAnimation(.smooth(duration: 0.46).delay(0.18)) { grown = true }
        }
    }

    /// Days are UTC days (the cost report's buckets).
    private static var dayStyle: Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.timeZone = TimeZone(identifier: "UTC")!
        return style
    }
}

/// Which keys stay visible while the popover's Anthropic API section is collapsed (UserDefaults, space-separated key ids).
enum AnthropicKeyPins {
    static let collapsedKey = "anthropicSpendCollapsed"
    static let storageKey = "anthropicSpendPinnedKeys"
    static func decode(_ raw: String) -> Set<String> { Set(raw.split(separator: " ").map(String.init)) }
    static func binding(_ id: String, _ raw: Binding<String>) -> Binding<Bool> {
        Binding(
            get: { decode(raw.wrappedValue).contains(id) },
            set: { on in
                var set = decode(raw.wrappedValue)
                if on { set.insert(id) } else { set.remove(id) }
                raw.wrappedValue = set.sorted().joined(separator: " ")
            })
    }
}

/// Settings › Anthropic API: connect or disconnect the Admin API key.
struct AnthropicTab: View {
    @AppStorage(AnthropicKeyPins.storageKey) private var pinnedRaw = ""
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
            if let keys = Self.keys(store.anthropicSpend), !keys.isEmpty {
                Section {
                    ForEach(keys) { k in
                        Toggle(k.name, isOn: AnthropicKeyPins.binding(k.id, $pinnedRaw))
                    }
                } header: {
                    Text("Show when collapsed")
                } footer: {
                    Text("Click the Anthropic API header in the popover to collapse or expand the list. The keys turned on here stay visible while it is collapsed.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private static func keys(_ state: AnthropicSpendState) -> [AnthropicKeySpend]? {
        switch state {
        case .ok(let s): s.keys
        case .failed(_, let last): last?.keys
        default: nil
        }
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
