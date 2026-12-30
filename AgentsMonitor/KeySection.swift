import SwiftUI
import AgentsMonitorKit
import PadinaDesignSystem

// The popover's key sections (Totals, OpenRouter, Anthropic API) share one look: a header that collapses and expands the
// section in place, the rows, then "N more" on the left and the Total on the right. Collapsed shows the rows placed to show
// when collapsed; expanded shows every row that is not hidden. Hidden keys are never in "N more".

/// Where each section keeps its collapsed state. All three go back to collapsed when the popover hides (PopoverExpansion).
enum KeySectionKeys {
    static let totals = "totalsCollapsed"
    static let openRouter = "openRouterCollapsed"
    static let anthropic = "anthropicSpendCollapsed"
    static let all = [totals, openRouter, anthropic]
}

/// A section-wide problem: a glyph in the header and the words in a line under it, never a tooltip only.
struct SectionProblem {
    var symbol = "exclamationmark.triangle.fill"
    var color = AppLook.theme.tone(.turn).ink
    let text: String
    /// Old numbers after a failed poll: the line offers Try Again.
    var retry = false
}

struct KeySection<Rows: View>: View {
    let title: String
    /// After the title: the period or the provider summary.
    var words: String?
    /// Right side of the header.
    var detail: String?
    var problem: SectionProblem?
    @Binding var collapsed: Bool
    /// Visible rows not shown while collapsed.
    var more = 0
    /// The footer's right side ("Total …"); nil = no Total line.
    var total: String?
    var totalSpoken: String?
    var waiting = false
    /// Why the Total leaves something out (a triangle before it and these words under it); nil = complete.
    var partial: String?
    /// Expanded caption, before the hidden-key line.
    var note: String?
    /// Hidden keys to mention ("N hidden keys — see Settings"); 0 = none.
    var hidden = 0
    /// New keys that started hidden: said in the closed section too.
    var newHidden: [KeyLine] = []
    /// "OpenRouter keys" in "Show 3 more OpenRouter keys".
    var spokenItems: String
    @ViewBuilder var rows: Rows
    private let store = AppStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        header
        if let problem { problemLine(problem) }
        rows
        if more > 0 || total != nil {
            HStack {
                if more > 0 {
                    Button("\(more) more") { collapsed = false }
                        .buttonStyle(.plain)
                        .font(PDType.small)
                        .foregroundStyle(AppLook.theme.secondaryInk)
                        .accessibilityLabel("Show \(more) more \(spokenItems)")
                }
                Spacer(minLength: 8)
                if let total {
                    if partial != nil && !waiting {
                        Image(systemName: "exclamationmark.triangle.fill").font(PDType.small).foregroundStyle(AppLook.theme.tone(.turn).ink)
                    }
                    Text(total)
                        .font(PDType.font(11, .bold).monospacedDigit())
                        .lineLimit(1)
                        .redacted(reason: waiting ? .placeholder : [])
                        .accessibilityLabel(waiting ? "Total, checking" : (totalSpoken ?? total) + (partial == nil ? "" : ", partial"))
                }
            }
            .padding(.horizontal, popoverInset)
            .frame(minHeight: 24)
            if total != nil, !waiting, let partial { caption(Text(partial)) }
        }
        if !collapsed, let note {
            caption(Text(note))
        }
        if let words = newKeyWords(newHidden) { settingsLine("\(words) — see Settings") }
        if hidden > newHidden.count { settingsLine("\(keyCount(hidden, "hidden key")) — see Settings") }
    }

    private func settingsLine(_ words: String) -> some View {
        Button { SettingsWindow.shared.show(tab: "API Keys") } label: { caption(Text(words)) }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Settings")
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button { collapsed.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(PDType.font(11, .bold))
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: collapsed)
                        .foregroundStyle(AppLook.theme.secondaryInk)
                    Text(title).font(PDType.heading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(collapsed ? "Expand \(spokenItems)" : "Collapse \(spokenItems)")
            if let words {
                Text(words).font(PDType.small.monospacedDigit()).foregroundStyle(AppLook.theme.secondaryInk).lineLimit(1)
            }
            if let problem {
                Image(systemName: problem.symbol)
                    .font(PDType.small)
                    .foregroundStyle(problem.color)
                    .accessibilityHidden(true)  // the problem line under the header says it in words
            }
            Spacer(minLength: 0)
            if let detail {
                Text(detail).font(PDType.small.monospacedDigit()).foregroundStyle(AppLook.theme.secondaryInk).lineLimit(1)
            }
        }
        .padding(.horizontal, popoverInset)
        .frame(minHeight: popoverRowHeight)
        .modifier(HoverTint())
    }

    private func problemLine(_ problem: SectionProblem) -> some View {
        HStack(spacing: 4) {
            Text(problem.text).foregroundStyle(AppLook.theme.secondaryInk).lineLimit(2)
            if problem.retry {
                Button("Try Again") { Task { await store.refresh() } }
                    .pdButton(small: true, tip: "Ask OpenRouter again")
                    .disabled(store.isRefreshing)
            }
            Spacer(minLength: 0)
        }
        .font(PDType.small)
        .padding(.horizontal, popoverInset)
        .padding(.bottom, 4)
    }

    private func caption(_ text: Text) -> some View {
        text.font(PDType.small)
            .foregroundStyle(AppLook.theme.secondaryInk)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, popoverInset)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
    }
}

/// "1 key", "3 hidden keys".
func keyCount(_ n: Int, _ noun: String = "key") -> String { n == 1 ? "1 \(noun)" : "\(n) \(noun)s" }

/// "1 new key, hidden", "3 new keys, hidden, 2 not in the Total"; nil without any.
func newKeyWords(_ lines: [KeyLine]) -> String? {
    guard !lines.isEmpty else { return nil }
    let out = lines.filter { !$0.counted }.count
    return keyCount(lines.count, "new key") + ", hidden" + (out == 0 ? "" : out == lines.count ? ", not in the Total" : ", \(out) not in the Total")
}

/// "Today $1.10 · Week $6.40 · Month $31.20", compact so three amounts fit at the narrowest popover.
func spendAmounts(today: Double?, week: Double?, month: Double?) -> String {
    func c(_ usd: Double?) -> String { usd.map(OpenRouter.formatUSDCompact) ?? "—" }
    return "Today \(c(today)) · Week \(c(week)) · Month \(c(month))"
}

func spendSpoken(today: Double?, week: Double?, month: Double?) -> String {
    func c(_ usd: Double?) -> String { usd.map(OpenRouter.formatUSD) ?? "unknown" }
    return "\(c(today)) today, \(c(week)) this week, \(c(month)) this month"
}

/// "Total" or "Total (48 of 52 keys)" when some keys are left out of it.
func totalLabel(counted: Int, of all: Int) -> String { counted == all ? "Total" : "Total (\(counted) of \(keyCount(all)))" }

/// A key row's context menu, both providers: Show When Collapsed, (OpenRouter) Show in Menu Bar, Count in Total, Hide.
@MainActor
struct KeyRowMenu: View {
    let ref: KeyRef
    let placement: Placement
    let counted: Bool
    private let store = AppStore.shared

    var body: some View {
        Toggle("Show When Collapsed", isOn: placementBinding(\.showsInPopover))
        if ref.provider == .openRouter { Toggle("Show in Menu Bar", isOn: placementBinding(\.showsInMenuBar)) }
        Toggle("Count in Total", isOn: Binding(get: { counted }, set: { store.setCounted($0, for: [ref]) }))
        Divider()
        Button("Hide") { placementBinding(\.showsOnMore).wrappedValue = false }
    }

    private func placementBinding(_ box: WritableKeyPath<Placement, Bool>) -> Binding<Bool> {
        Binding(get: { placement[keyPath: box] },
                set: { var p = placement; p[keyPath: box] = $0; store.setPlacement(p, for: [ref]) })
    }
}

// MARK: - Totals

/// The main Total of every counted key, then the custom totals. Always Today · Week · Month on the UTC calendar.
@MainActor
struct TotalsSection: View {
    @AppStorage(KeySectionKeys.totals) private var collapsed = true
    private let store = AppStore.shared

    /// Mixed totals belong to no provider: shown with both providers connected or once a custom total exists.
    static func isShown(_ store: AppStore) -> Bool {
        (store.openRouterConfigured && store.anthropicSpend != .off) || !store.spendGroups.isEmpty
    }

    var body: some View {
        let lines = store.keyLines, sources = store.spendSources, groups = store.spendGroups
        let shown = collapsed ? groups.filter(\.showsWhenCollapsed) : groups
        let all = SpendGroup(name: "Total", members: lines.filter(\.counted).map(\.ref))
        let since = staleSince
        KeySection(title: "Totals", words: "UTC day, week, month", collapsed: $collapsed, more: groups.count - shown.count,
                   note: "Day, week and month follow the UTC calendar."
                       + (sources.anthropic == .off ? "" : " Anthropic's last day or two are estimates."),
                   spokenItems: "totals") {
            TotalRow(id: "total:main", group: all, total: SpendTotals.main(lines, sources: sources), lines: lines, staleSince: since,
                     notCounted: lines.count - all.members.count)
            ForEach(shown) { group in
                TotalRow(id: "total:\(group.id.uuidString)", group: group,
                         total: SpendTotals.group(group, lines: lines, sources: sources), lines: lines, staleSince: since)
                    .contextMenu {
                        Toggle("Show When Collapsed", isOn: Binding(get: { group.showsWhenCollapsed },
                                                                    set: { store.setShowsWhenCollapsed($0, forGroup: group.id) }))
                    }
            }
        }
    }

    /// The oldest poll whose numbers are shown after a failed one.
    private var staleSince: Date? {
        var dates: [Date] = []
        if case .stale(let s, _) = store.openRouterState { dates.append(s.fetchedAt) }
        if case .failed(_, let last?) = store.anthropicSpend { dates.append(last.fetchedAt) }
        return dates.min()
    }
}

/// One total: name and Today · Week · Month (the OpenRouter row layout); opens into its members, largest month first.
@MainActor
struct TotalRow: View {
    let id: String
    let group: SpendGroup
    let total: SpendTotal
    let lines: [KeyLine]
    var staleSince: Date?
    /// The main Total only: keys with In Total off.
    var notCounted = 0

    var body: some View {
        let empty = group.members.isEmpty && !total.isWaiting  // the main Total has no lines before the first poll
        KeyCard(id: id, spoken: group.name, canOpen: !empty && !total.isWaiting, spokenValue: spoken(empty: empty)) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(group.name)
                        .font(PDType.rowTitle)
                        .lineLimit(1)
                        .frame(minWidth: 48, maxWidth: 96, alignment: .leading)  // gives way before the money does
                    Spacer(minLength: 0)
                    if empty {
                        Text("No keys").font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
                    } else {
                        if total.isPartial && !total.isWaiting {
                            Image(systemName: "exclamationmark.triangle.fill").font(PDType.small).foregroundStyle(AppLook.theme.tone(.turn).ink)
                        }
                        Text(spendAmounts(today: total.today, week: total.week, month: total.month))
                            .font(PDType.small.monospacedDigit())
                            .lineLimit(1)
                            .layoutPriority(1)
                            .redacted(reason: total.isWaiting ? .placeholder : [])  // first poll: a placeholder, not "$0.00"
                    }
                }
                if !empty, !total.isWaiting, let why = Self.partialWords(total, staleSince: staleSince) {
                    Text(why).font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk).lineLimit(1)
                }
            }
            .padding(.vertical, 4)
        } detail: {
            TotalBreakdown(group: group, total: total, lines: lines, notCounted: notCounted)
        }
    }

    /// Why the amounts are not the whole story, in one line. Also the provider Total lines'.
    static func partialWords(_ total: SpendTotal, staleSince: Date? = nil) -> String? {
        var parts: [String] = []
        if total.unread > 0 { parts.append("Without \(keyCount(total.unread)) that couldn't be read.") }
        if total.stale, let staleSince {
            parts.append("Includes numbers from \(staleSince.formatted(date: .omitted, time: .shortened)).")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private func spoken(empty: Bool) -> String {
        if empty { return "No keys" }
        if total.isWaiting { return "checking" }
        let amounts = spendSpoken(today: total.today, week: total.week, month: total.month)
        return total.isPartial ? amounts + ", partial" : amounts
    }
}

/// A total's open card: visible members by this month's spend, hidden ones folded without names, then what is missing.
@MainActor
struct TotalBreakdown: View {
    let group: SpendGroup
    let total: SpendTotal
    let lines: [KeyLine]
    var notCounted = 0
    /// Members named in the card; the smaller rest folds into one "N more" line (the main Total can hold 50+ keys).
    static let listed = 8

    var body: some View {
        let b = SpendTotals.breakdown(group, lines: lines)
        VStack(alignment: .leading, spacing: 3) {
            Text("This month by key").font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
            ForEach(b.rows.prefix(Self.listed)) { line in
                row(line.name, provider: line.ref.provider == .openRouter ? "OpenRouter" : "Anthropic",
                    amount: line.month.map(OpenRouter.formatUSD) ?? "—")
            }
            if b.rows.count > Self.listed {
                let rest = b.rows.dropFirst(Self.listed)
                row("\(rest.count) more", provider: nil, amount: OpenRouter.formatUSD(rest.reduce(0) { $0 + ($1.month ?? 0) }))
            }
            if b.hiddenCount > 0 {
                row(keyCount(b.hiddenCount, "hidden key"), provider: nil, amount: OpenRouter.formatUSD(b.hiddenMonth))
            }
            if notCounted > 0 { note("Without \(keyCount(notCounted)) not set to count in the Total.") }
            if total.missing > 0 {
                note(total.missing == 1 ? "1 key is no longer in its provider's list."
                                        : "\(total.missing) keys are no longer in their provider's list.")
            }
            if total.off > 0 {
                note(total.off == 1 ? "1 key belongs to a provider that is not connected."
                                    : "\(total.off) keys belong to a provider that is not connected.")
            }
        }
    }

    private func row(_ name: String, provider: String?, amount: String) -> some View {
        HStack(spacing: 6) {
            Text(name).lineLimit(1).truncationMode(.middle)
            if let provider { Text(provider).foregroundStyle(AppLook.theme.secondaryInk) }
            Spacer(minLength: 8)
            Text(amount).monospacedDigit()
        }
        .font(PDType.small)
        .accessibilityElement(children: .combine)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk).padding(.top, 2)
    }
}
