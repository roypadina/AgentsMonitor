import SwiftUI
import Charts
import AgentsMonitorKit

// Fill pills: three fixed 54 pt columns keep the pills lined up down the popover, whatever a row has.
private let pillWidth: CGFloat = 54
private let pillSpacing: CGFloat = 6
/// Row height (compact density).
let popoverRowHeight: CGFloat = 26
/// Leading and trailing inset of every popover row.
let popoverInset: CGFloat = 12

// MARK: - Heat (severity look)

/// How a percent looks in the popover: monochrome below the warning threshold, the warning hue with a triangle
/// from it (or when the server says warning), the critical hue with a no-entry sign at 100%. The colour never
/// comes alone, and it is PopupTheme's (contrast-checked, with Increase Contrast variants), not plain .orange/.red.
enum Heat {
    case calm, hot, blocked

    @MainActor init(percent: Int, severity: Severity = .normal) {
        self = percent >= 100 ? .blocked
            : severity >= .warning || percent >= AppStore.shared.settings.thresholds.warning ? .hot : .calm
    }

    @MainActor init(_ limit: LimitInfo) { self.init(percent: limit.percent, severity: limit.severity) }

    var symbol: String? {
        switch self {
        case .calm: nil
        case .hot: "exclamationmark.triangle.fill"
        case .blocked: "nosign"
        }
    }

    /// Text and line colour.
    var ink: Color {
        switch self {
        case .calm: .primary
        case .hot: PopupTheme.nativeGlass.warning
        case .blocked: PopupTheme.nativeGlass.critical
        }
    }

    /// The filled part of a pill (faint) or of a bar (strong).
    func fill(strong: Bool) -> Color {
        switch self {
        case .calm: .primary.opacity(strong ? 0.3 : 0.14)
        case .hot: PopupTheme.nativeGlass.warning.opacity(strong ? 0.6 : 0.2)
        case .blocked: PopupTheme.nativeGlass.critical.opacity(strong ? 0.6 : 0.18)
        }
    }

    /// "warning" / "limit reached" for VoiceOver, so the level is never colour alone.
    var spoken: String? {
        switch self {
        case .calm: nil
        case .hot: "warning"
        case .blocked: "limit reached"
        }
    }
}

/// "131h 26m" reads as "5d 11h" past a day.
func dayCountdown(to date: Date) -> String {
    let hours = Int(max(0, date.timeIntervalSinceNow)) / 3600
    return hours >= 24 ? "\(hours / 24)d \(hours % 24)h" : shortCountdown(to: date)
}

/// "14:14" today, "Wed 20:54" on another day.
func clockTime(_ date: Date) -> String {
    date.formatted(Calendar.current.isDateInToday(date) ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).hour().minute())
}

/// The line under a pill: when that limit resets. The 5h session reads as a countdown ("2h 14m"), the week limits as
/// day + time ("Thu 14:00"). nil when the server gave no reset or it has already passed.
func resetCaption(_ limit: LimitInfo?, slot: Int, now: Date = Date()) -> String? {
    guard let at = limit?.resetsAt, at > now else { return nil }
    return slot == 0 ? shortCountdown(to: at, now: now) : clockTime(at)
}

/// The account's look-at-me number: its fullest limit.
extension UsageSnapshot {
    var worstPercent: Int? { compactLimits.map(\.percent).max() }
}

/// A faint row highlight under the pointer.
struct HoverTint: ViewModifier {
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(hovering ? Color.primary.opacity(0.06) : .clear)
            .onHover { hovering = $0 }
    }
}

/// The provider's mark in place of the badge (Settings › General › Accounts can hide it or colour it).
@MainActor
struct ProviderGlyph: View {
    let provider: Provider
    var size: CGFloat = 10

    var body: some View {
        let settings = AppStore.shared.settings
        if settings.providerBadge != .hidden {
            Image(systemName: provider.iconSystemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(settings.providerColors ? AnyShapeStyle(provider.tint) : AnyShapeStyle(.secondary))
                .accessibilityLabel(provider.displayName)
        }
    }
}

/// "Local" with a laptop, for an account whose login lives on this Mac.
struct LocalCapsule: View {
    var body: some View {
        Label("Local", systemImage: "laptopcomputer")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
    }
}

extension Account {
    var isLocal: Bool {
        if case .local = kind { return true }
        return false
    }
}

// MARK: - All page: fill-pill rows

/// The three pill slots: session, week, and the fullest per-model week. Other limits (Codex code review) show on the
/// account's page.
private extension UsageSnapshot {
    var pillSlots: [LimitInfo?] {
        [limits.first { ["session", "five_hour"].contains($0.kind) },
         limits.first { ["weekly_all", "seven_day"].contains($0.kind) },
         limits.filter { $0.kind == "weekly_scoped" }.max { $0.percent < $1.percent }]
    }
}

/// "5h  7d  F" over the pill columns; the third is the per-model tag of the first account that has one.
@MainActor
struct PillHeader: View {
    let accounts: [Account]
    var states: [UUID: AccountState]

    var body: some View {
        let scoped = accounts.lazy.compactMap { account -> String? in
            switch states[account.id] {
            case .ok(let s), .stale(let s, _): s.pillSlots[2]?.shortTag
            default: nil
            }
        }.first ?? "F"
        HStack(spacing: pillSpacing) {
            Spacer(minLength: 0)
            ForEach(Array(["5h", "7d", scoped].enumerated()), id: \.offset) {
                Text($0.element).frame(width: pillWidth - 6, alignment: .trailing).padding(.trailing, 6)
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, popoverInset)
        .frame(minHeight: 16)
        .accessibilityHidden(true)
    }
}

/// One line per account: glyph, name, Local, then three fill pills — or the account's status when it has no
/// numbers. The whole row opens the account's page.
@MainActor
struct AccountPillRow: View {
    let account: Account
    let state: AccountState
    var index = 0
    var onOpen: () -> Void
    var onRepaste: () -> Void

    var body: some View {
        let note = statusNote
        Button(action: onOpen) {
            HStack(spacing: 6) {
                ProviderGlyph(provider: account.provider)
                Text(account.name).lineLimit(1).truncationMode(.tail).help(account.name)
                if account.isLocal {
                    Image(systemName: "laptopcomputer").font(.caption2).foregroundStyle(.secondary)
                        .accessibilityLabel("Local account")
                }
                Spacer(minLength: 6)
                if let note {
                    statusLabel(note)
                    if isExpired { Color.clear.frame(width: 116, height: 1) }  // room for the Paste link below
                } else if let snapshot {
                    HStack(spacing: pillSpacing) {
                        ForEach(Array(snapshot.pillSlots.enumerated()), id: \.offset) { slot, limit in
                            VStack(spacing: 2) {
                                FillPill(limit: limit, delay: 0.06 + Double(index * 3 + slot) * 0.028,
                                         full: limit.flatMap { projectedFull(AppStore.shared.points(for: account.id, label: $0.label), limit: $0) })
                                ResetCaption(limit: limit, slot: slot)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, popoverInset)
            .padding(.vertical, 5)  // a clear gap between a reset caption and the next row's pill
            .fixedSize(horizontal: false, vertical: true)  // never squeezed below its content when the window is short
            .frame(minHeight: popoverRowHeight)
            .contentShape(Rectangle())
            .modifier(HoverTint())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(note?.text ?? "no warnings")
        .accessibilityHint("Opens the account's page")
        // A sibling on top, not inside the row button: nested buttons do not fire.
        .overlay(alignment: .trailing) {
            if isExpired {
                Button("Paste credentials…", action: onRepaste)
                    .buttonStyle(.link)
                    .font(.caption)
                    .padding(.trailing, popoverInset)
            }
        }
    }

    private var snapshot: UsageSnapshot? {
        if case .ok(let snapshot) = state { return snapshot }
        return nil
    }

    private var isExpired: Bool {
        if case .needsCredentialsRepaste = state { return true }
        return false
    }

    /// Any state but fresh numbers shows its status in place of the pills (stale: how old the numbers are).
    private var statusNote: CompactNote? {
        switch state {
        case .ok: return nil
        case .stale(let snapshot, let error):
            return ("clock", .secondary, "Last known · \(shortCountdown(to: Date(), now: snapshot.fetchedAt))", error)
        default: return compactNote(account: account, state: state)
        }
    }

    private func statusLabel(_ note: CompactNote) -> some View {
        HStack(spacing: 5) {
            if let symbol = note.symbol { Image(systemName: symbol).foregroundStyle(note.color) }
            Text(note.text).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
        }
        .font(.caption)
        .help(note.tooltip ?? note.text)
    }

    /// "claude3, Claude, Session 52%, Week 12%, Week Fable 7% warning" (design §12).
    private var accessibilityLabel: String {
        let pills = (snapshot?.pillSlots.enumerated().compactMap { slot, limit -> String? in
            guard let limit else { return nil }
            return ["\(limit.label.replacingOccurrences(of: " · ", with: " ")) \(limit.percent)%", Heat(limit).spoken,
                    resetCaption(limit, slot: slot).map { "resets \(slot == 0 ? "in " : "")\($0)" }].compactMap { $0 }.joined(separator: " ")
        } ?? [])
        return ([account.name, account.provider.displayName] + pills).joined(separator: ", ")
    }
}

/// The pill's reset line, centred under it; blank (same height) when there is nothing to say. Colour follows the
/// pill's heat, so a blocked limit's return time reads in the critical hue.
@MainActor
struct ResetCaption: View {
    let limit: LimitInfo?
    let slot: Int

    var body: some View {
        let heat = limit.map(Heat.init) ?? .calm
        Text(resetCaption(limit, slot: slot) ?? " ")
            .font(.caption2.monospacedDigit().weight(heat == .blocked ? .semibold : .regular))
            .foregroundStyle(heat == .blocked ? AnyShapeStyle(heat.ink) : AnyShapeStyle(.secondary))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(width: pillWidth)
            .accessibilityHidden(true)  // the row's label already says it
    }
}

/// A 54×20 capsule filled to the percent; orange with a triangle at the warning threshold, red with a no-entry sign
/// at 100%. nil = this account has no such limit ("–").
@MainActor
struct FillPill: View {
    let limit: LimitInfo?
    var delay: Double = 0
    /// When the recent pace runs it out before it resets (`projectedFull`), for the help tag.
    var full: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var filled = RenderHooks.still

    var body: some View {
        if let limit {
            let heat = Heat(limit)
            let full = filled || reduceMotion
            HStack(spacing: 2) {
                if let symbol = heat.symbol {
                    Image(systemName: symbol).font(.system(size: 9, weight: .bold))
                }
                (Text("\(limit.percent)").font(.system(size: 12, weight: heat == .calm ? .medium : .semibold).monospacedDigit())
                 + Text("%").font(.system(size: 10)))
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .smooth, value: limit.percent)
            }
            .foregroundStyle(limit.percent == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(heat.ink))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 6)
            .frame(width: pillWidth, height: 20, alignment: .trailing)
            .background(alignment: .leading) {
                GeometryReader { geo in
                    Rectangle().fill(heat.fill(strong: false))
                        .frame(width: geo.size.width * CGFloat(min(limit.percent, 100)) / 100 * (full ? 1 : 0))
                }
            }
            .background(Color.primary.opacity(0.06))
            .clipShape(Capsule())
            .overlay { if contrast == .increased { Capsule().strokeBorder(.primary.opacity(0.5)) } }
            .help(help(limit))
            .onAppear {
                guard !filled, !reduceMotion else { return }
                withAnimation(.smooth(duration: 0.5).delay(delay)) { filled = true }
            }
        } else {
            Text("–").font(.system(size: 12)).foregroundStyle(.secondary)
                .padding(.trailing, 6)
                .frame(width: pillWidth, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    private func help(_ limit: LimitInfo) -> String {
        var text = "\(limit.label) · \(limit.percent)%"
        if let resetsAt = limit.resetsAt { text += " · resets in \(dayCountdown(to: resetsAt))" }
        if let full { text += " · full in ~\(dayCountdown(to: full)) at this pace" }
        return text
    }
}

// MARK: - Status note

/// What a row says in place of its pills. `symbol` nil = no glyph.
typealias CompactNote = (symbol: String?, color: Color, text: String, tooltip: String?)

/// The status of an account with no numbers to show (design §4.1 table); nil when it has numbers.
@MainActor
func compactNote(account: Account, state: AccountState) -> CompactNote? {
    switch state {
    case .idle:
        return ("clock", .secondary, "Waiting for first refresh…", nil)
    case .notLoggedIn:
        return ("person.crop.circle.badge.questionmark", .secondary, "Not logged in", nil)
    case .keychainDenied:
        return ("lock.slash", .orange, "Keychain access denied", nil)
    case .needsReauth:
        return ("exclamationmark.arrow.trianglehead.2.clockwise.rotate.90", .red,
                "Login token expired — \(account.provider.reauthHintShort)",
                "Login token expired — \(account.provider.reauthHint)")
    case .needsCredentialsRepaste:
        return ("key.slash", .red, "Credentials expired", nil)
    case .rateLimited(let until):
        return ("hourglass", .orange, "Usage API throttled — retrying \(until.formatted(date: .omitted, time: .shortened))", nil)
    case .failed(let message):
        return ("xmark.octagon", .red, message, nil)
    case .ok, .stale:  // numbers to show: the pills or the page say it
        return nil
    }
}

// MARK: - Account page

/// One account in full, in place of the All page: its email and placement, every limit with pace and reset, History
/// over a day, week or month, and its extra usage. A status with no numbers shows only the status.
@MainActor
struct AccountDetailView: View {
    let account: Account
    let state: AccountState
    @Binding var span: GraphSpan
    @Binding var extraMonth: Bool
    var onRepaste: () -> Void
    private let store = AppStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            subtitle
            switch state {
            case .ok(let snapshot):
                numbers(snapshot)
            case .stale(let snapshot, let error):
                Label("Showing the last known numbers · \(shortCountdown(to: Date(), now: snapshot.fetchedAt)) old",
                      systemImage: "clock")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, popoverInset).padding(.bottom, 4)
                    .help(error)
                numbers(snapshot)
            default:
                status
            }
        }
        .padding(.bottom, 4)
    }

    /// Email (middle-truncated) and where the account shows (Settings › Accounts › Show in).
    private var subtitle: some View {
        HStack(spacing: 8) {
            if let email = store.accountEmails[account.id], email != account.name {
                Text(email).lineLimit(1).truncationMode(.middle).help(email)
            }
            Spacer(minLength: 0)
            Text(account.placement.label).help("Show in (Settings › Accounts)")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, popoverInset)
        .frame(minHeight: 18)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var status: some View {
        if let note = compactNote(account: account, state: state) {
            VStack(alignment: .leading, spacing: 8) {
                // Only the symbol is tinted: orange/red text is under 4.5:1 on the light popover (CLR-5).
                Label {
                    Text(note.tooltip ?? note.text).foregroundStyle(.primary)
                } icon: {
                    Image(systemName: note.symbol ?? "info.circle").foregroundStyle(note.color)
                }
                .font(.body)
                if case .needsCredentialsRepaste = state {
                    Button("Paste credentials…", action: onRepaste)
                        .controlSize(.small)
                        .padding(.leading, 22)
                }
            }
            .padding(.horizontal, popoverInset)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private func numbers(_ snapshot: UsageSnapshot) -> some View {
        ForEach(Array(snapshot.limits.enumerated()), id: \.element.id) { index, limit in
            LimitBlock(limit: limit, index: index,
                       full: projectedFull(store.points(for: account.id, label: limit.label), limit: limit))
        }
        PopoverDivider()
        history(snapshot)
        if account.provider != .codex {
            PopoverDivider()
            ExtraUsageSection(spend: snapshot.spend, samples: store.history[account.id] ?? [], month: $extraMonth)
        }
    }

    @ViewBuilder
    private func history(_ snapshot: UsageSnapshot) -> some View {
        let since = Date().addingTimeInterval(-span.seconds)
        let samples = store.history[account.id] ?? []
        HStack {
            Text("History").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Picker("History span", selection: $span) {
                ForEach(GraphSpan.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, popoverInset)
        .frame(minHeight: popoverRowHeight)
        ForEach(Array(snapshot.limits.enumerated()), id: \.element.id) { index, limit in
            let heat = Heat(limit)
            LimitGraphRow(label: limit.shortTag, value: "\(limit.percent)%",
                          color: heat == .calm ? .secondary : heat.ink,
                          points: samples.compactMap { s in s.p[limit.label].map { (s.date, Double($0)) } },
                          since: since, index: index)
                .accessibilityLabel("\(limit.label), \(span.spoken), now \(limit.percent)%")
                .padding(.horizontal, popoverInset)
        }
    }
}

/// A hairline between popover sections.
struct PopoverDivider: View {
    var body: some View {
        Divider().padding(.horizontal, popoverInset).padding(.vertical, 5)
    }
}

// MARK: - Limit block (account page)

/// "Week 7d … 49%" over an 8 pt bar with the even-pace tick, then "resets in 5d 11h · Wed 20:54 … pace 22%" and,
/// when the recent pace runs it out first, "full in ~2d 3h at this pace".
@MainActor
private struct LimitBlock: View {
    let limit: LimitInfo
    var index = 0
    /// When the recent pace runs it out before it resets (`projectedFull`).
    var full: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var filled = RenderHooks.still

    private var pacing: Double? {
        guard let resetsAt = limit.resetsAt, limit.windowLength > 0 else { return nil }
        return pacingFraction(resetsAt: resetsAt, windowLength: limit.windowLength)
    }

    var body: some View {
        let heat = Heat(limit)
        let shown = filled || reduceMotion
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(limit.label).font(.callout)
                Text(limit.shortTag).font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    if let symbol = heat.symbol {
                        Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).padding(.trailing, 3)
                    }
                    Text("\(limit.percent)")
                        .font(.system(size: 16, weight: limit.percent == 0 ? .medium : .semibold).monospacedDigit())
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : .smooth, value: limit.percent)
                    Text("%").font(.caption).foregroundStyle(.secondary)
                }
                .foregroundStyle(limit.percent == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(heat.ink))
            }
            bar(heat, shown: shown)
                .padding(.top, 5).padding(.bottom, 6)
            HStack {
                if let resetsAt = limit.resetsAt {
                    Text("resets in \(dayCountdown(to: resetsAt)) · \(clockTime(resetsAt))")
                }
                Spacer(minLength: 8)
                if let pacing {
                    Text("pace \(Int((pacing * 100).rounded()))%").help("Share of the window gone (the tick)")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            if let full {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(PopupTheme.nativeGlass.warning)
                    Text("full in ~\(dayCountdown(to: full)) at this pace").foregroundStyle(.secondary)
                }
                .font(.caption)
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, popoverInset)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .onAppear {
            guard !filled, !reduceMotion else { return }
            withAnimation(.smooth(duration: 0.56).delay(0.08 + Double(index) * 0.04)) { filled = true }
        }
    }

    private func bar(_ heat: Heat, shown: Bool) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.06))
                    .overlay(Capsule().strokeBorder(.primary.opacity(contrast == .increased ? 0.5 : 0.08)))
                Capsule().fill(heat.fill(strong: true))
                    .frame(width: geo.size.width * CGFloat(min(limit.percent, 100)) / 100 * (shown ? 1 : 0))
                if let pacing {
                    // Where an even burn rate would be right now.
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.primary.opacity(0.85))
                        .frame(width: 2, height: 14)
                        .offset(x: max(0, geo.size.width * pacing - 1))
                        .opacity(shown ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.22).delay(0.42 + Double(index) * 0.04), value: shown)
                        .help("Even pace: \(Int((pacing * 100).rounded()))% of the window gone")
                }
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

// MARK: - Extra usage (account page)

/// "Extra usage · Dec  [Day|Month]  $61.20 of $100.00 · 61%" over a bar per day (last 30) or per month, from the
/// spend recorded in the usage history; then the Spend bar when there is a budget. "Off" when the account has none.
@MainActor
private struct ExtraUsageSection: View {
    let spend: SpendInfo?
    let samples: [UsageSample]
    @Binding var month: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = RenderHooks.still

    var body: some View {
        // No budget and nothing spent: one quiet line, as before (no chart of zeros).
        if let spend, spend.enabled, spend.limitMinor != nil || spend.usedMinor > 0 {
            let bars = bars(spend)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Extra usage · \(Date().formatted(.dateTime.month(.abbreviated)))")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Picker("Extra usage chart", selection: $month) {
                        Text("Day").tag(false)
                        Text("Month").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    Spacer(minLength: 0)
                    total(spend)
                }
                .padding(.horizontal, popoverInset)
                .frame(minHeight: popoverRowHeight)
                chart(bars)
                    .padding(.horizontal, popoverInset)
                    .padding(.top, 2).padding(.bottom, 6)
                if spend.limitMinor != nil {
                    SpendRow(spend: spend)
                        .padding(.horizontal, popoverInset)
                        .padding(.bottom, 4)
                }
            }
        } else {
            HStack {
                Text("Extra usage").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text(spend?.enabled == true ? spend?.usedFormatted ?? "" : "Off").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, popoverInset)
            .frame(minHeight: popoverRowHeight)
            .accessibilityElement(children: .combine)
        }
    }

    private func total(_ spend: SpendInfo) -> some View {
        let heat = spend.limitMinor == nil ? Heat.calm : Heat(percent: spend.percent, severity: spend.severity)
        return HStack(spacing: 4) {
            if let symbol = heat.symbol { Image(systemName: symbol).foregroundStyle(heat.ink) }
            Text(spend.usedFormatted).font(.callout.weight(.medium).monospacedDigit()).foregroundStyle(heat.ink)
            if let limit = spend.limitFormatted {
                Text("of \(limit) · \(spend.percent)%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    /// Day: the last 30 days, today last. Month: every month the history reaches, this one last.
    private func bars(_ spend: SpendInfo) -> [(label: String, minor: Int)] {
        if month {
            return extraUsagePerMonth(samples).map { ($0.month.formatted(.dateTime.month(.abbreviated).year()), $0.minor) }
        }
        let days = extraUsagePerDay(samples, days: 30)
        let today = Calendar.current.startOfDay(for: Date())
        return days.enumerated().map { index, minor in
            let day = Calendar.current.date(byAdding: .day, value: index - (days.count - 1), to: today) ?? today
            return (day.formatted(.dateTime.month(.abbreviated).day()), minor)
        }
    }

    private func chart(_ bars: [(label: String, minor: Int)]) -> some View {
        let scale = pow(10, Double(spend?.exponent ?? 2))
        let shown = grown || reduceMotion
        return Chart {
            ForEach(Array(bars.enumerated()), id: \.offset) { index, bar in
                BarMark(x: .value("When", bar.label), y: .value("Spent", shown ? Double(bar.minor) / scale : 0), width: .ratio(0.6))
                    .foregroundStyle(index == bars.count - 1 ? Color.primary.opacity(0.85) : Color.primary.opacity(0.26))
                    .accessibilityLabel(index == bars.count - 1 ? (month ? "This month" : "Today") : bar.label)
                    .accessibilityValue(spend?.format(minor: bar.minor) ?? "")
            }
            RuleMark(y: .value("Zero", 0)).lineStyle(StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.primary.opacity(0.15))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: 44)
        .overlay {
            if samples.lazy.filter({ $0.spend != nil }).prefix(2).count < 2 {
                Text("collecting data…").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            guard !grown, !reduceMotion else { return }
            withAnimation(.smooth(duration: 0.46).delay(0.18)) { grown = true }
        }
    }
}

// MARK: - Spend row

/// "Spend  ▬▬▭▭  $12.40 / $50.00 · 25%" — this month's extra usage against its budget.
struct SpendRow: View {
    let spend: SpendInfo

    var body: some View {
        let heat = Heat(percent: spend.percent, severity: spend.severity)
        HStack(spacing: 8) {
            Text("Spend").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            MiniBar(percent: spend.percent, heat: heat).frame(width: 100)
            if let symbol = heat.symbol { Image(systemName: symbol).font(.caption).foregroundStyle(heat.ink) }
            Text("\(spend.usedFormatted) / \(spend.limitFormatted ?? "") · \(spend.percent)%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(heat.ink)
                .lineLimit(1)
        }
        .frame(minHeight: popoverRowHeight)
        .accessibilityElement(children: .combine)
    }
}

/// A 5 pt bar for a cap or a budget, in the Heat look (the glyph goes beside it).
struct MiniBar: View {
    let percent: Int
    let heat: Heat

    var body: some View {
        Capsule().fill(Color.primary.opacity(0.06))
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    Capsule().fill(heat.fill(strong: true)).frame(width: geo.size.width * CGFloat(min(max(percent, 0), 100)) / 100)
                }
            }
            .overlay(Capsule().strokeBorder(.primary.opacity(0.08)))
            .frame(height: 5)
            .accessibilityHidden(true)
    }
}
