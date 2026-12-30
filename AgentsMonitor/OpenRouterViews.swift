import SwiftUI
import AgentsMonitorKit
import PadinaDesignSystem

/// The OpenRouter-wide problem to flag next to the summary: a failed poll showing old numbers (⚠), or an
/// error (management key, nothing reachable). Which error it is lives in the words, not the glyph.
@MainActor
private func openRouterProblem(_ store: AppStore) -> (symbol: String, color: Color, text: String, stale: Bool)? {
    switch store.openRouterState {
    case .idle: return nil
    case .stale(let snapshot, let error):
        return ("exclamationmark.triangle.fill", AppLook.theme.tone(.turn).ink,
                "\(error) · numbers from \(snapshot.fetchedAt.formatted(.relative(presentation: .numeric)))", true)
    case .failed(let message): return ("xmark.octagon", AppLook.theme.tone(.fix).ink, message, false)
    case .ok(let snapshot): return snapshot.managementError.map { ("xmark.octagon", AppLook.theme.tone(.fix).ink, $0, false) }
    }
}

// MARK: - Popover section (design § Popover)

/// "OpenRouter  balance $42.17 · 12 keys": collapses and expands in place. Collapsed = keys shown when collapsed;
/// expanded = every key that is not hidden, in config order, then the Total of the counted keys.
@MainActor
struct OpenRouterSection: View {
    @AppStorage(KeySectionKeys.openRouter) private var collapsed = true
    private let store = AppStore.shared

    var body: some View {
        let configs = store.openRouterKeys, visible = store.moreKeys
        let shown = collapsed ? store.popoverKeys : visible
        let problem = openRouterProblem(store).map { SectionProblem(symbol: $0.symbol, color: $0.color, text: $0.text, retry: $0.stale) }
        // Provider-only total: the other provider counts as not connected, so it never makes this one partial.
        let total = SpendTotals.main(store.keyLines.filter { $0.ref.provider == .openRouter },
                                     sources: SpendSources(openRouter: store.spendSources.openRouter, anthropic: .off))
        let counted = configs.filter(\.counted).count
        // No Total when there are no numbers to come (failed with nothing kept): the problem line says why.
        let showsTotal = (configs.count > 1 || shown.count < visible.count) && (store.openRouterSnapshot != nil || store.openRouterState == .idle)
        KeySection(title: "OpenRouter",
                   words: AppStore.openRouterSummary(state: store.openRouterState, keyCount: visible.count,
                                                     showBalance: store.settings.openRouter.balancePlacement != .hidden),
                   problem: problem, collapsed: $collapsed, more: visible.count - shown.count,
                   total: showsTotal ? totalLabel(counted: counted, of: configs.count) + " "
                       + spendAmounts(today: total.today, week: total.week, month: total.month) : nil,
                   totalSpoken: totalLabel(counted: counted, of: configs.count) + ", "
                       + spendSpoken(today: total.today, week: total.week, month: total.month),
                   waiting: total.isWaiting, partial: TotalRow.partialWords(total),
                   note: "Day, week and month follow OpenRouter's UTC calendar.",
                   hidden: !collapsed || visible.isEmpty ? store.hiddenKeyCount : 0,
                   newHidden: store.newHiddenKeys(.openRouter),
                   spokenItems: "OpenRouter keys") {
            if configs.isEmpty && store.openRouterState != .idle && problem == nil {
                HStack {
                    Text("No keys yet.").font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
                    Button("Open Settings…") { SettingsWindow.shared.show(tab: "OpenRouter") }.pdButton(small: true, tip: "Settings › OpenRouter")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, popoverInset)
                .padding(.bottom, 4)
            }
            ForEach(shown) { OpenRouterKeyRow(config: $0) }
        }
    }
}

/// "More  2 accounts  ›": the way to the More page, shown only while accounts are placed there.
@MainActor
struct MoreEntryRow: View {
    var onOpenMore: () -> Void
    private let store = AppStore.shared

    var body: some View {
        let summary = keyCount(store.moreAccounts.count, "account")
        Button(action: onOpenMore) {
            HStack(spacing: 6) {
                Text("More").font(PDType.heading)
                Text(summary).font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(PDType.small)
                    .foregroundStyle(AppLook.theme.secondaryInk)
            }
            .padding(.horizontal, popoverInset)
            .frame(minHeight: popoverRowHeight)
            .contentShape(Rectangle())
            .modifier(HoverTint())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More")
        .accessibilityValue(summary)
    }
}

// MARK: - Key row (design §4.1, §4.2)

/// Name, masked label and today / week / month spend (OpenRouter's UTC calendar); line 2 for a cap or
/// an error. Its context menu sets where it shows and whether it counts.
@MainActor
struct OpenRouterKeyRow: View {
    let config: OpenRouterKeyConfig
    private let store = AppStore.shared

    var body: some View {
        let usage = store.keyUsage(config.id)
        KeyCard(id: config.id, spoken: "\(config.displayName), OpenRouter", canOpen: usage != nil && usage?.error == nil) {
            HStack(spacing: 6) {
                ProviderAccent(provider: .openrouter)
                VStack(alignment: .leading, spacing: 3) {
                    line1(usage)
                    if let usage { line2(usage) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(config.displayName), OpenRouter")
                .accessibilityValue(accessibilityValue(usage))
            }
            .padding(.vertical, 4)
        } detail: {
            if let usage { OpenRouterKeyDetail(config: config, usage: usage) }
        }
        .contextMenu { KeyRowMenu(ref: KeyRef(.openRouter, config.id), placement: config.placement, counted: config.counted) }
    }

    private func line1(_ usage: OpenRouterKeyUsage?) -> some View {
        HStack(spacing: 6) {
            Text(config.displayName)
                .font(PDType.rowTitle)
                .lineLimit(1)
                .frame(minWidth: 48, maxWidth: 96, alignment: .leading)  // gives way before the money does
                .help(config.displayName)
            if let label = maskedLabel(usage) {
                // Only the tail ("…c3f") at popover width: it is what tells keys apart; the help shows it all.
                Text(label.components(separatedBy: "…").last.map { "…" + $0 } ?? label)
                    .font(PDType.small)
                    .foregroundStyle(AppLook.theme.secondaryInk)
                    .lineLimit(1)
                    .fixedSize()  // the whole tail always: it is what tells keys apart
                    .frame(minWidth: 32, alignment: .leading)
                    .help(label)
            }
            Spacer(minLength: 0)
            if usage?.error == nil {
                // No numbers yet (first poll of a launch): the same text as a placeholder, not zeros.
                Text(money(usage ?? OpenRouterKeyUsage(id: config.id, label: "")))
                    .font(PDType.small.monospacedDigit())
                    .lineLimit(1)
                    .layoutPriority(1)  // the masked label gives way first
                    .redacted(reason: usage == nil ? .placeholder : [])
            }
        }
    }

    @ViewBuilder
    private func line2(_ usage: OpenRouterKeyUsage) -> some View {
        if let error = usage.error {
            HStack(spacing: 4) {
                Image(systemName: "xmark.octagon").foregroundStyle(AppLook.theme.tone(.fix).ink)
                Text(error).foregroundStyle(AppLook.theme.secondaryInk).lineLimit(1).help(error)
            }
            .font(PDType.small)
        } else if let percent = usage.capPercent, let cap = capText(usage) {
            let heat = Heat(percent: percent, severity: usage.capSeverity)
            HStack(spacing: 4) {
                Text("cap").foregroundStyle(AppLook.theme.secondaryInk)
                MiniBar(percent: percent, heat: heat).frame(width: 50)
                if let symbol = heat.symbol { Image(systemName: symbol).foregroundStyle(heat.ink) }
                Text(cap).foregroundStyle(AppLook.theme.secondaryInk).monospacedDigit().lineLimit(1)
            }
            .font(PDType.small)
        }
    }

    /// OpenRouter's own masked form, shortened to its tail ("sk-or-v1-abc...123" → "sk-or-…123"): the tail
    /// is what tells keys apart. Skipped when the label already is the name.
    private func maskedLabel(_ usage: OpenRouterKeyUsage?) -> String? {
        Self.maskedLabel(usage?.label ?? config.lastLabel, displayName: config.displayName)
    }

    /// Also used by Settings → OpenRouter.
    static func maskedLabel(_ label: String?, displayName: String) -> String? {
        guard let label, !label.isEmpty, label != displayName else { return nil }
        guard let tail = label.components(separatedBy: "...").last, tail != label else { return label }
        return (label.hasPrefix("sk-or-") ? "sk-or-…" : "…") + tail
    }

    private func money(_ usage: OpenRouterKeyUsage) -> String {
        "Today \(OpenRouter.formatUSDCompact(usage.usageDaily)) · Week \(OpenRouter.formatUSDCompact(usage.usageWeekly))"
            + " · Month \(OpenRouter.formatUSDCompact(usage.usageMonthly))"
    }

    /// "$12.00 of $20.00 · resets daily in 4h 12m".
    private func capText(_ usage: OpenRouterKeyUsage) -> String? {
        guard let total = usage.capTotal, let remaining = usage.capRemaining else { return nil }
        var text = "\(OpenRouter.formatUSD(max(total - remaining, 0))) of \(OpenRouter.formatUSD(total))"
        if let resetsAt = usage.capResetsAt(now: Date()) {
            let interval = (usage.limitReset ?? usage.budget?.resetInterval).map { "\($0) " } ?? ""
            text += " · resets \(interval)in \(dayCountdown(to: resetsAt))"
        }
        return text
    }

    private func accessibilityValue(_ usage: OpenRouterKeyUsage?) -> String {
        guard let usage else { return "checking" }
        if let error = usage.error { return error }
        var parts = ["\(OpenRouter.formatUSD(usage.usageDaily)) today", "\(OpenRouter.formatUSD(usage.usageWeekly)) this week",
                     "\(OpenRouter.formatUSD(usage.usageMonthly)) this month"]
        if usage.capPercent != nil, let cap = capText(usage) { parts.append("cap \(cap)") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - More page (design § Popover)

/// Accounts placed on the More page. API keys live in their own popover sections.
@MainActor
struct MorePage: View {
    var onBack: () -> Void
    var onRepaste: (Account) -> Void
    /// Expanded cards on this page; gone with the page when the popover hides.
    @State private var expanded: Set<UUID> = []
    @State private var span: GraphSpan = .day
    @State private var extraMonth = false
    private let store = AppStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, PDSpace.edge).padding(.vertical, 11).background(AppLook.theme.hero)
            if store.moreAccounts.isEmpty {
                Text("No accounts are placed on the More page.")
                    .font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
                    .padding(.horizontal, PDSpace.edge).padding(.vertical, 14)
            } else {
                CappedScroll(maxHeight: 520) {
                    AccountList(accounts: store.moreAccounts, expanded: $expanded, span: $span, extraMonth: $extraMonth, onRepaste: onRepaste)
                        .padding(.horizontal, PDSpace.edge)
                        .padding(.vertical, 12)
                }
            }
        }
    }

    private var header: some View {
        HStack {
            Button(action: onBack) { Label("Back", systemImage: "chevron.left") }
                .keyboardShortcut("[", modifiers: .command)
                .pdButton(tip: "Back (⌘[)")
            Spacer()
            Button("Settings…") { SettingsWindow.shared.show(tab: "Accounts") }.pdButton(tip: "Choose where each account shows")
        }
        .overlay {
            Text("More").font(PDType.title).accessibilityAddTraits(.isHeader)
        }
    }
}
