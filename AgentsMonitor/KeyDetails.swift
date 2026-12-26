import SwiftUI
import Charts
import AgentsMonitorKit
import PadinaDesignSystem

// A click on an API key row (Anthropic API section, OpenRouter keys) opens it in place into a card: the key's spend per
// day for 30 days, the model split and whatever else its API reports. Same rules as the account cards: one open at a
// time (Settings › Appearance › One open card at a time), all closed when the popover hides.

/// Which key rows are open. Cleared when the popover hides (PopoverView).
@MainActor
@Observable
final class OpenKeys {
    static let shared = OpenKeys()
    var ids: Set<String> = RenderHooks.openKeys

    func toggle(_ id: String) {
        if AppStore.shared.settings.look.expandOne { ids = ids.contains(id) ? [] : [id] } else { ids.formSymmetricDifference([id]) }
    }
}

/// How far the open card reaches past the row's text on each side.
private let keyCardBleed: CGFloat = 6

/// A key row that opens into a card: the header is the button, the detail a sibling below it (nested controls keep working).
struct KeyCard<Header: View, Detail: View>: View {
    let id: String
    let spoken: String
    var canOpen = true
    /// Read after the open state (a total's amounts, ending "partial" when they are).
    var spokenValue: String?
    @ViewBuilder var header: Header
    @ViewBuilder var detail: Detail
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let open = OpenKeys.shared.ids.contains(id) && canOpen
        let shape = RoundedRectangle(cornerRadius: CGFloat(AppStore.shared.settings.look.cardRadius), style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) { OpenKeys.shared.toggle(id) }
            } label: {
                header.contentShape(Rectangle()).modifier(HoverTint())
            }
            .buttonStyle(.plain)
            .disabled(!canOpen)
            .accessibilityLabel(spoken)
            .accessibilityValue([canOpen ? (open ? "expanded" : "collapsed") : nil, spokenValue].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint(canOpen ? (open ? "Hides the details" : "Shows the details") : "")
            if open {
                detail
                    .padding(.horizontal, keyCardBleed)
                    .padding(.top, 2)
                    .padding(.bottom, 8)
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .padding(.horizontal, keyCardBleed)
        .padding(.vertical, open ? 4 : 0)
        .background(open ? AppLook.theme.soft : .clear, in: shape)
        .overlay { if open && contrast == .increased { shape.strokeBorder(AppLook.theme.ink.opacity(0.5)) } }
        .padding(.horizontal, popoverInset - keyCardBleed)
    }
}

// MARK: - Shared pieces

struct KeyDay: Hashable {
    let day: Date
    let usd: Double
    /// Estimated or still counting (Anthropic: the last days come from token counts; OpenRouter: today so far).
    let partial: Bool
}

/// "Spend per day" bars, today last, with the span's total and the average in words (never a tooltip only).
struct KeyDailyChart: View {
    let days: [KeyDay]
    let label: String
    /// Both APIs count in UTC days.
    private static var dayStyle: Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.timeZone = TimeZone(identifier: "UTC")!
        return style
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = RenderHooks.still

    var body: some View {
        let shown = grown || reduceMotion
        let total = days.reduce(0) { $0 + $1.usd }
        VStack(alignment: .leading, spacing: 3) {
            Chart {
                ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                    BarMark(x: .value("Day", day.day, unit: .day), y: .value("Spent", shown ? day.usd : 0), width: .ratio(0.62))
                        .foregroundStyle(index == days.count - 1 ? AppLook.theme.ink.opacity(0.85) : AppLook.theme.ink.opacity(day.partial ? 0.4 : 0.28))
                        .accessibilityLabel(index == days.count - 1 ? "Today" : day.day.formatted(Self.dayStyle))
                        .accessibilityValue(OpenRouter.formatUSD(day.usd) + (day.partial ? ", partly estimated" : ""))
                }
                RuleMark(y: .value("Zero", 0)).lineStyle(StrokeStyle(lineWidth: 0.5)).foregroundStyle(AppLook.theme.ink.opacity(0.15))
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 52)
            HStack {
                Text(days.first.map { $0.day.formatted(Self.dayStyle) } ?? "")
                Spacer()
                Text("\(days.count) days \(OpenRouter.formatUSD(total)) · avg \(OpenRouter.formatUSD(total / Double(max(days.count, 1))))/day")
                    .monospacedDigit()
            }
            .font(PDType.small)
            .foregroundStyle(AppLook.theme.secondaryInk)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .onAppear {
            guard !grown, !reduceMotion else { return }
            withAnimation(.smooth(duration: 0.46).delay(0.1)) { grown = true }
        }
    }
}

/// A line of plain words under the graph: something this API cannot give for this key, or a footnote.
struct KeyNote: View {
    let text: String
    var body: some View {
        Text(text).font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "Label    value" rows for the facts of a key.
struct KeyFacts: View {
    let rows: [(String, String)]
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.0).foregroundStyle(AppLook.theme.secondaryInk).frame(width: 74, alignment: .leading)
                    Text(row.1).monospacedDigit().lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .font(PDType.small)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One row per model, largest spend first, the rest folded into "N more".
struct ModelSplit: View {
    struct Row: Hashable { let name: String; let usd: Double; let detail: String }
    let title: String
    let rows: [Row]
    private let shownCount = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(PDType.font(11, .bold)).foregroundStyle(AppLook.theme.secondaryInk)
            ForEach(rows.prefix(shownCount), id: \.self) { row in
                HStack(spacing: 8) {
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(row.detail).foregroundStyle(AppLook.theme.secondaryInk).lineLimit(1)
                    Text(OpenRouter.formatUSD(row.usd)).frame(minWidth: 62, alignment: .trailing)
                }
                .font(PDType.small.monospacedDigit())
                .accessibilityElement(children: .combine)
            }
            if rows.count > shownCount {
                let rest = rows.dropFirst(shownCount)
                Text("\(rest.count) more · \(OpenRouter.formatUSD(rest.reduce(0) { $0 + $1.usd }))")
                    .font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
            }
        }
    }
}

/// 1.2M, 340K, 812.
func compactCount(_ n: Double) -> String {
    switch abs(n) {
    case 1_000_000_000...: return String(format: "%.1fB", n / 1_000_000_000)
    case 1_000_000...: return String(format: "%.1fM", n / 1_000_000)
    case 1_000...: return String(format: "%.0fK", n / 1_000)
    default: return String(format: "%.0f", n)
    }
}

/// "claude-opus-4-1-20250805" → "opus-4-1": the family and version, without the date or the vendor prefix.
func shortModelName(_ model: String) -> String {
    var name = model.hasPrefix("claude-") ? String(model.dropFirst(7)) : model
    if let range = name.range(of: #"-\d{8}$"#, options: .regularExpression) { name.removeSubrange(range) }
    return name.isEmpty ? "unknown" : name
}

// MARK: - Anthropic key detail

struct AnthropicKeyDetail: View {
    let key: AnthropicKeySpend

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            KeyFacts(rows: facts)
            if key.daily.isEmpty {
                KeyNote(text: "Spend per day isn't available right now: Anthropic's cost report didn't answer. It comes back at the next refresh.")
            } else {
                KeyDailyChart(days: key.daily.map { KeyDay(day: $0.day, usd: $0.totalUSD, partial: $0.estimatedUSD > 0) },
                              label: "\(key.name) spend per day, last 30 days")
                if key.estimatedUSD > 0 {
                    KeyNote(text: "The last day or two are estimated from token counts at list prices; the cost report lands a day late.")
                }
            }
            if key.models.isEmpty {
                KeyNote(text: "The model split isn't available right now: Anthropic's usage report didn't answer.")
            } else {
                ModelSplit(title: "By model · tokens at list price",
                           rows: key.models.map { .init(name: shortModelName($0.model), usd: $0.usd, detail: Self.tokens($0)) })
                KeyNote(text: "Anthropic's usage report has no request counts, only tokens.")
            }
        }
    }

    private var facts: [(String, String)] {
        var rows: [(String, String)] = []
        if let hint = key.hint { rows.append(("Key", hint)) }
        rows.append(("Status", key.active ? "Active" : "Inactive or deleted"))
        return rows
    }

    /// "in 312M · out 28M · cache 2.0B": uncached input, output, and cache reads plus writes.
    private static func tokens(_ m: AnthropicModelUse) -> String {
        "in \(compactCount(m.inputTokens)) · out \(compactCount(m.outputTokens)) · cache \(compactCount(m.cacheReadTokens + m.cacheWriteTokens))"
    }
}

// MARK: - OpenRouter key detail

@MainActor
struct OpenRouterKeyDetail: View {
    let config: OpenRouterKeyConfig
    let usage: OpenRouterKeyUsage
    private let store = AppStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            KeyFacts(rows: facts)
            activity
        }
        .task { if !RenderHooks.still { await store.loadOpenRouterActivity(keyId: config.id) } }
    }

    @ViewBuilder
    private var activity: some View {
        if config.source == .pasted {
            KeyNote(text: "Per-day usage needs the management key. This key was added on its own, so OpenRouter only reports its today, week, month and all-time totals.")
        } else if !store.settings.openRouter.managementKeyConfigured {
            KeyNote(text: "Per-day usage needs the management key (Settings › OpenRouter).")
        } else {
            switch store.openRouterActivity[config.id] {
            case nil, .loading?:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Loading the last 30 days…").font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
                }
            case .failed(let message)?:
                KeyNote(text: "Couldn't load this key's days: \(message)")
            case .ok(let activity)?:
                loaded(activity)
            }
        }
    }

    @ViewBuilder
    private func loaded(_ a: OpenRouterKeyActivity) -> some View {
        // OpenRouter's activity stops at yesterday; today so far comes from the key itself.
        let days = Array((a.days.map { KeyDay(day: $0.day, usd: $0.usd, partial: false) }
                          + [KeyDay(day: OpenRouter.utcCalendar.startOfDay(for: a.fetchedAt), usd: usage.usageDaily, partial: true)]).suffix(30))
        KeyDailyChart(days: days, label: "\(config.displayName) spend per day, last 30 days")
        KeyNote(text: "\(a.requests.formatted()) requests · \(compactCount(Double(a.promptTokens))) prompt · "
                + "\(compactCount(Double(a.completionTokens))) completion"
                + (a.reasoningTokens > 0 ? " · \(compactCount(Double(a.reasoningTokens))) reasoning" : "")
                + " in the 30 completed days.")
        if a.models.isEmpty {
            KeyNote(text: "No requests in the last 30 days.")
        } else {
            ModelSplit(title: "By model", rows: a.models.map {
                .init(name: $0.model, usd: $0.usd, detail: "\($0.requests.formatted()) req")
            })
        }
    }

    private var facts: [(String, String)] {
        var rows: [(String, String)] = []
        if !usage.label.isEmpty { rows.append(("Key", usage.label)) }
        rows.append(("All time", OpenRouter.formatUSD(usage.usage)))
        if let expires = usage.expiresAt { rows.append(("Expires", expires.formatted(date: .abbreviated, time: .omitted))) }
        return rows
    }
}
