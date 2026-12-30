import SwiftUI
import Charts
import AgentsMonitorKit
import PadinaDesignSystem

/// Popover section. Expanded: spend per day over the last 30 days as a bar graph (counted keys), then one row per visible
/// Claude Console API key. Collapsed: the header, the keys shown when collapsed, "N more" and the Total (no graph).
/// Rows read "last 30 days" (actual cost + an estimate where the cost report lags) or, with Settings' calendar period,
/// Today · Week · Month on the UTC calendar.
@MainActor
struct AnthropicSpendSection: View {
    private let store = AppStore.shared
    @AppStorage(KeySectionKeys.anthropic) private var collapsed = true

    var body: some View {
        switch store.anthropicSpend {
        case .off:
            EmptyView()
        case .loading:
            section(nil, detail: "loading…", problem: nil)
        case .ok(let snapshot):
            section(snapshot, detail: Self.asOf(snapshot), problem: nil)
        case .failed(let message, let last):
            section(last, detail: last.flatMap(Self.asOf), problem: message)
        }
    }

    /// Every active key in the organization plus any other key that spent, largest first, then the Total of counted keys.
    private func section(_ s: AnthropicSpendSnapshot?, detail: String?, problem: String?) -> some View {
        let keys = s?.keys ?? [], prefs = store.anthropicKeyPrefs, calendar = store.anthropicPeriod == .calendar
        let visible = keys.filter { store.anthropicPrefs($0.id).placement.showsOnMore }
        let shown = collapsed ? visible.filter { store.anthropicPrefs($0.id).placement.showsInPopover } : visible
        let counted = keys.filter { store.anthropicPrefs($0.id).counted }
        let label = totalLabel(counted: counted.count, of: keys.count)
        var total: String?, spoken: String?, partial: String?
        if s != nil, keys.count > 1 || shown.count < visible.count {
            if calendar {
                // Provider-only total: the other provider counts as not connected.
                let t = SpendTotals.main(store.keyLines.filter { $0.ref.provider == .anthropic },
                                         sources: SpendSources(openRouter: .off, anthropic: store.spendSources.anthropic))
                let amounts: [Double?] = t.keys > 0 ? [t.today, t.week, t.month] : [nil, nil, nil]
                total = label + " " + spendAmounts(today: amounts[0], week: amounts[1], month: amounts[2])
                spoken = label + ", " + spendSpoken(today: amounts[0], week: amounts[1], month: amounts[2])
                partial = TotalRow.partialWords(t)  // keys without per-day cost are left out, never filled in
            } else {
                total = label + " " + OpenRouter.formatUSD(counted.reduce(0) { $0 + $1.totalUSD })
            }
        }
        // Every key counted: the organization-wide series (no per-key series needed); otherwise the counted keys' own.
        let days = counted.count == keys.count ? (s?.daily ?? []) : SpendTotals.countedDaily(keys, prefs: prefs)
        return KeySection(title: "Anthropic API", words: calendar ? "UTC day · week · month" : "last 30 days", detail: detail,
                          problem: problem.map { SectionProblem(text: $0) }, collapsed: $collapsed,
                          more: visible.count - shown.count, total: total, totalSpoken: spoken, partial: partial,
                          hidden: !collapsed || visible.isEmpty ? keys.count - visible.count : 0,
                          newHidden: store.newHiddenKeys(.anthropic),
                          spokenItems: "Anthropic API keys") {
            if !collapsed, !days.isEmpty {
                AnthropicDailyChart(days: days)
                    .padding(.horizontal, popoverInset)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
            }
            if s != nil, keys.isEmpty {
                Text("No API keys in this organization.")
                    .font(PDType.small)
                    .foregroundStyle(AppLook.theme.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, popoverInset)
            }
            ForEach(shown) { key in
                if calendar, let s { calendarRow(key, now: s.fetchedAt) } else { row(key) }
            }
        }
    }

    private func row(_ key: AnthropicKeySpend) -> some View {
        card(key, spoken: "\(key.name), \(OpenRouter.formatUSD(key.totalUSD)) in 30 days, about \(OpenRouter.formatUSD(key.estimatedUSD)) of it estimated") {
            HStack(spacing: 6) {
                Text(key.name).font(PDType.meta).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if key.estimatedUSD > 0 {
                    Text("≈" + OpenRouter.formatUSD(key.estimatedUSD) + " recent")
                        .font(PDType.small.monospacedDigit())
                        .foregroundStyle(AppLook.theme.secondaryInk)
                }
                Text(OpenRouter.formatUSD(key.totalUSD)).font(PDType.meta.monospacedDigit())
                    .frame(minWidth: 70, alignment: .trailing)
            }
            .foregroundStyle(key.totalUSD > 0 ? AppLook.theme.ink : AppLook.theme.secondaryInk)
            .frame(minHeight: 22)
        }
    }

    /// Today · Week · Month from the key's per-day cost; without it (that call failed) the row dims with "—", never the
    /// 30-day figure (a different period).
    private func calendarRow(_ key: AnthropicKeySpend, now: Date) -> some View {
        let today = key.spend(in: .utcDay, now: now), week = key.spend(in: .utcWeek, now: now), month = key.spend(in: .utcMonth, now: now)
        return card(key, spoken: "\(key.name), " + (month == nil ? "no per-day cost this time" : spendSpoken(today: today, week: week, month: month))) {
            HStack(spacing: 6) {
                Text(key.name).font(PDType.meta).lineLimit(1).truncationMode(.middle)
                    .frame(minWidth: 48, maxWidth: 120, alignment: .leading)  // gives way before the money does
                Spacer(minLength: 0)
                Text(spendAmounts(today: today, week: week, month: month))
                    .font(PDType.small.monospacedDigit())
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .foregroundStyle(month == nil ? AppLook.theme.secondaryInk : AppLook.theme.ink)
            .frame(minHeight: 22)
        }
    }

    private func card(_ key: AnthropicKeySpend, spoken: String, @ViewBuilder header: () -> some View) -> some View {
        let prefs = store.anthropicPrefs(key.id)
        return KeyCard(id: key.id, spoken: spoken, header: header) {
            AnthropicKeyDetail(key: key)
        }
        .help(key.hint ?? key.id)
        .contextMenu { KeyRowMenu(ref: KeyRef(.anthropic, key.id), placement: prefs.placement, counted: prefs.counted) }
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
                        .foregroundStyle(index == days.count - 1 ? AppLook.theme.ink.opacity(0.85) : AppLook.theme.ink.opacity(0.28))
                        .accessibilityLabel(index == days.count - 1 ? "Today" : day.day.formatted(Self.dayStyle))
                        .accessibilityValue(OpenRouter.formatUSD(day.totalUSD) + (day.estimatedUSD > 0 ? ", partly estimated" : ""))
                }
                RuleMark(y: .value("Zero", 0)).lineStyle(StrokeStyle(lineWidth: 0.5)).foregroundStyle(AppLook.theme.ink.opacity(0.15))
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
            .font(PDType.small)
            .foregroundStyle(AppLook.theme.secondaryInk)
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

/// Settings › Anthropic API: connect or disconnect the Admin API key.
struct AnthropicTab: View {
    @State private var key = ""
    @State private var busy = false
    @State private var error: String?
    @State private var confirmDisconnect = false
    private let store = AppStore.shared

    var body: some View {
        PDPane {
            VStack(alignment: .leading, spacing: 6) {
                Text("Shows the last 30 days of spend for each API key in your Claude Console organization: actual cost from the Admin API's cost report for days that ended more than a day ago, plus an estimate for yesterday and today from token counts at list prices (about 30 minutes behind).")
                Text("An Admin API key has full admin rights over the organization. Agents Monitor only reads the cost report, token counts and the key names with it. It keeps the key in your login Keychain.")
            }
            .font(PDType.font(12)).foregroundStyle(AppLook.theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            PDGroup("Admin API key") {
                if store.anthropicSpend != .off {
                    PDLine("Status") {
                        HStack(spacing: 8) {
                            PDPill("Connected", symbol: "checkmark", role: .ready)
                            Button("Disconnect…", role: .destructive) { confirmDisconnect = true }
                                .pdButton(small: true, tip: "Forget the key and its numbers")
                        }
                    }
                } else {
                    PDField("Admin API key", text: $key, prompt: "sk-ant-admin…", problem: error ?? "", secret: true) {
                        Button(busy ? "Checking…" : "Connect") { connect() }
                            .pdButton(small: true, tip: "Check the key and keep it (↩)")
                            .disabled(busy || key.trimmingCharacters(in: .whitespaces).isEmpty)
                            .keyboardShortcut(.defaultAction)
                    }
                    .textContentType(.password)
                    PDBlock {
                        Link("Create one in the Claude Console", destination: URL(string: "https://platform.claude.com/settings/admin-keys")!)
                            .foregroundStyle(AppLook.theme.accent)
                    }
                }
            }
        }
        // As for the OpenRouter keys: the app cannot give a deleted secret back (UND-1).
        .confirmationDialog("Disconnect the Admin API key?", isPresented: $confirmDisconnect) {
            Button("Disconnect") { store.disconnectAnthropicAdminKey() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The key is deleted from the Keychain, and its spend leaves the app. To see it again, paste the key again.")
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
