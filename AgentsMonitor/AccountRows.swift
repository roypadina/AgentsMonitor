import SwiftUI
import Charts
import AgentsMonitorKit
import PadinaDesignSystem

/// Row height (compact density).
let popoverRowHeight: CGFloat = 26
/// Leading and trailing inset of every popover row.
let popoverInset: CGFloat = 12

// MARK: - Heat (severity look)

/// How a percent looks in the popover: monochrome below the warn threshold, the warning hue from it (or when the
/// server says warning), the critical hue at the blocked threshold (Settings › Appearance; display only, alerts keep
/// their own thresholds). The colours are the design system's amber and coral (contrast-checked, with Increase Contrast variants); the
/// triangle / no-entry glyph is optional (Look.popoverGlyph), and VoiceOver always says the level.
enum Heat: Int {
    case calm, hot, blocked

    @MainActor init(percent: Int, severity: Severity = .normal) {
        self = Heat(rawValue: AppStore.shared.settings.look.level(percent, severity: severity)) ?? .calm
    }

    @MainActor init(_ limit: LimitInfo) { self.init(percent: limit.percent, severity: limit.severity) }

    /// The glyph beside a hot percent, when Settings › Appearance has it on.
    @MainActor var symbol: String? {
        guard AppStore.shared.settings.look.popoverGlyph else { return nil }
        switch self {
        case .calm: return nil
        case .hot: return "exclamationmark.triangle.fill"
        case .blocked: return "nosign"
        }
    }

    /// Text and line colour.
    var ink: Color {
        switch self {
        case .calm: AppLook.theme.ink
        case .hot: AppLook.theme.tone(.turn).ink
        case .blocked: AppLook.theme.tone(.fix).ink
        }
    }

    /// The filled part of a bar: the ring's own colours in the header.
    var bar: Color {
        switch self {
        case .calm: AppLook.theme.ink.opacity(0.55)
        case .hot: AppLook.theme.tone(.turn).circle
        case .blocked: AppLook.theme.tone(.fix).circle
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
func dayCountdown(to date: Date, now: Date = Date()) -> String {
    let hours = Int(max(0, date.timeIntervalSince(now))) / 3600
    return hours >= 24 ? "\(hours / 24)d \(hours % 24)h" : shortCountdown(to: date, now: now)
}

/// "14:14" today, "Wed 20:54" on another day.
func clockTime(_ date: Date) -> String {
    date.formatted(Calendar.current.isDateInToday(date) ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).hour().minute())
}

/// The caption under a bar: when that limit resets, in the Settings › Appearance format ("smart": the 5h session as a
/// countdown, "2h 14m", the week limits as day + time, "Thu 14:00"). "not started" when the server gave no reset.
func resetCaption(_ limit: LimitInfo, slot: Int, look: Look, now: Date = Date()) -> String {
    guard let at = limit.resetsAt, at > now else { return "not started" }
    let text: String
    switch look.resetFormat {
    case .smart: text = slot == 0 ? shortCountdown(to: at, now: now) : clockTime(at)
    case .relative: text = dayCountdown(to: at, now: now)
    case .clock: text = clockTime(at)
    case .both: text = "\(dayCountdown(to: at, now: now)) · \(clockTime(at))"
    }
    switch look.resetPrefix {
    case .none: return text
    case .resets: return "resets " + text
    case .arrow: return "↻ " + text
    }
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
            .background(hovering ? AppLook.theme.ink.opacity(0.06) : .clear)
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
                .foregroundStyle(settings.providerColors ? AnyShapeStyle(provider.tint) : AnyShapeStyle(AppLook.theme.secondaryInk))
                .accessibilityLabel(provider.displayName)
        }
    }
}

extension Account {
    var isLocal: Bool {
        if case .local = kind { return true }
        return false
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
        return ("clock", AppLook.theme.secondaryInk, "Waiting for first refresh…", nil)
    case .notLoggedIn where account.provider == .gemini:
        return ("person.crop.circle.badge.questionmark", AppLook.theme.secondaryInk, "Not available: \(account.provider.reauthHint)", nil)
    case .notLoggedIn:
        return ("person.crop.circle.badge.questionmark", AppLook.theme.secondaryInk, "Not logged in", nil)
    case .keychainDenied:
        return ("lock.slash", AppLook.theme.tone(.turn).ink, "Keychain access denied", nil)
    case .needsReauth:
        return ("exclamationmark.arrow.trianglehead.2.clockwise.rotate.90", AppLook.theme.tone(.fix).ink,
                "Login token expired — \(account.provider.reauthHintShort)",
                "Login token expired — \(account.provider.reauthHint)")
    case .needsCredentialsRepaste:
        return ("key.slash", AppLook.theme.tone(.fix).ink, "Credentials expired", nil)
    case .rateLimited(let until):
        return ("hourglass", AppLook.theme.tone(.turn).ink, "Usage API throttled — retrying \(until.formatted(date: .omitted, time: .shortened))", nil)
    case .failed(let message):
        return ("xmark.octagon", AppLook.theme.tone(.fix).ink, message, nil)
    case .ok, .stale:  // numbers to show: the pills or the page say it
        return nil
    }
}

/// A hairline between popover sections.
struct PopoverDivider: View {
    var body: some View {
        Rectangle().fill(AppLook.theme.stroke).frame(height: 1).padding(.horizontal, popoverInset).padding(.vertical, 5)
    }
}

// MARK: - Limit block (expanded card)

/// "Week 7d … 49%" over a 6 pt bar with the even-pace tick, then "resets in 5d 11h · Wed 16 Dec, 20:54 … pace 22%"
/// and, when the recent pace runs it out first, "full in ~2d 3h at this pace".
@MainActor
struct LimitBlock: View {
    let limit: LimitInfo
    var index = 0
    /// When the recent pace runs it out before it resets (`projectedFull`); nil hides the line.
    var full: Date?
    /// The full reset date after the countdown (Settings › Appearance › Full reset date).
    var showDate = true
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
                Text(limit.label).font(PDType.font(13))
                Text(limit.shortTag).font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
                Spacer(minLength: 8)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    if let symbol = heat.symbol {
                        Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).padding(.trailing, 3)
                    }
                    Text("\(limit.percent)")
                        .font(PDType.font(16, limit.percent == 0 ? .medium : .heavy).monospacedDigit())
                        .contentTransition(.numericText())
                        .animation(reduceMotion ? nil : .smooth, value: limit.percent)
                    Text("%").font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
                }
                .foregroundStyle(limit.percent == 0 ? AnyShapeStyle(AppLook.theme.secondaryInk) : AnyShapeStyle(heat.ink))
            }
            bar(heat, shown: shown)
                .padding(.top, 6).padding(.bottom, 7)
            HStack {
                if let resetsAt = limit.resetsAt {
                    Text("resets in \(dayCountdown(to: resetsAt))"
                         + (showDate ? " · " + resetsAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()) : ""))
                } else {
                    Text(["session", "five_hour"].contains(limit.kind) ? "Starts with your next message" : "Not started")
                }
                Spacer(minLength: 8)
                if let pacing {
                    Text("pace \(Int((pacing * 100).rounded()))%").help("Share of the window gone (the tick)")
                }
            }
            .font(PDType.small)
            .foregroundStyle(AppLook.theme.secondaryInk)
            .lineLimit(1)
            if let full {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(AppLook.theme.tone(.turn).ink)
                    Text("full in ~\(dayCountdown(to: full)) at this pace").foregroundStyle(AppLook.theme.secondaryInk)
                }
                .font(PDType.small)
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
                Capsule().fill(AppLook.theme.ink.opacity(0.06))
                    .overlay(Capsule().strokeBorder(AppLook.theme.ink.opacity(contrast == .increased ? 0.5 : 0.08)))
                Capsule().fill(barFill(heat, percent: limit.percent))
                    .frame(width: geo.size.width * CGFloat(min(limit.percent, 100)) / 100 * (shown ? 1 : 0))
                if let pacing {
                    // Where an even burn rate would be right now.
                    RoundedRectangle(cornerRadius: 1)
                        .fill(AppLook.theme.ink.opacity(0.85))
                        .frame(width: 2, height: 10)
                        .offset(x: max(0, geo.size.width * pacing - 1))
                        .opacity(shown ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.22).delay(0.42 + Double(index) * 0.04), value: shown)
                        .help("Even pace: \(Int((pacing * 100).rounded()))% of the window gone")
                }
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

// MARK: - Extra usage (expanded card)

/// "Extra usage · Dec  [Day|Month]  $61.20 of $100.00 · 61%" over a bar per day (last 30) or per month, from the
/// spend recorded in the usage history; then the Spend bar when there is a budget. "Off" (and why, when the server says) when it is off.
@MainActor
struct ExtraUsageSection: View {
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
                        .font(PDType.font(11, .bold)).foregroundStyle(AppLook.theme.secondaryInk).lineLimit(1)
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
                Text("Extra usage").font(PDType.font(11, .bold)).foregroundStyle(AppLook.theme.secondaryInk)
                Spacer()
                Text(spend?.statusLabel ?? "Off").font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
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
            Text(spend.usedFormatted).font(PDType.meta.monospacedDigit()).foregroundStyle(heat.ink)
            if let limit = spend.limitFormatted {
                Text("of \(limit) · \(spend.percent)%").font(PDType.small.monospacedDigit()).foregroundStyle(AppLook.theme.secondaryInk)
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
                    .foregroundStyle(index == bars.count - 1 ? AppLook.theme.ink.opacity(0.85) : AppLook.theme.ink.opacity(0.26))
                    .accessibilityLabel(index == bars.count - 1 ? (month ? "This month" : "Today") : bar.label)
                    .accessibilityValue(spend?.format(minor: bar.minor) ?? "")
            }
            RuleMark(y: .value("Zero", 0)).lineStyle(StrokeStyle(lineWidth: 0.5)).foregroundStyle(AppLook.theme.ink.opacity(0.15))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: 44)
        .overlay {
            if samples.lazy.filter({ $0.spend != nil }).prefix(2).count < 2 {
                Text("collecting data…").font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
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
            Text("Spend").font(PDType.font(11, .bold)).foregroundStyle(AppLook.theme.secondaryInk)
            Spacer(minLength: 8)
            MiniBar(percent: spend.percent, heat: heat).frame(width: 100)
            if let symbol = heat.symbol { Image(systemName: symbol).font(PDType.small).foregroundStyle(heat.ink) }
            Text("\(spend.usedFormatted) / \(spend.limitFormatted ?? "") · \(spend.percent)%")
                .font(PDType.small.monospacedDigit())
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
        Capsule().fill(AppLook.theme.ink.opacity(0.06))
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    Capsule().fill(heat.bar).frame(width: geo.size.width * CGFloat(min(max(percent, 0), 100)) / 100)
                }
            }
            .overlay(Capsule().strokeBorder(AppLook.theme.ink.opacity(0.08)))
            .frame(height: 5)
            .accessibilityHidden(true)
    }
}
