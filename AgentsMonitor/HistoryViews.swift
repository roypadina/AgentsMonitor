import SwiftUI
import Charts
import AgentsMonitorKit

// MARK: - Graph span

/// Dev-only switches for Scripts/render-screenshots and docs/demo: the account page to open on, its History span, and bars
/// drawn filled from the start (an offscreen render would catch the fill-in mid-way).
enum RenderHooks {
    /// Cards drawn expanded (renders only; the app starts with none).
    nonisolated(unsafe) static var expanded: Set<UUID> = []
    /// API key cards drawn open (renders only).
    nonisolated(unsafe) static var openKeys: Set<String> = []
    nonisolated(unsafe) static var span: GraphSpan = .day
    nonisolated(unsafe) static var still = false
}

/// How far back an account page's History reaches.
enum GraphSpan: String, CaseIterable {
    case day = "Day", week = "Week", month = "Month"

    var seconds: TimeInterval {
        switch self {
        case .day: return 86400
        case .week: return 7 * 86400
        case .month: return AppStore.historyDays * 86400
        }
    }

    var spoken: String {
        switch self {
        case .day: return "last 24 hours"
        case .week: return "last 7 days"
        case .month: return "last 30 days"
        }
    }
}

extension Severity {
    /// Same green/orange/red as the limit bars.
    var tint: Color {
        switch self {
        case .normal: return .green
        case .warning: return .orange
        case .critical: return .red
        }
    }
}

// MARK: - Graph row

/// One limit over time on an account page: its tag, a 22 pt sparkline (no axes) that draws in from the left, and the
/// value now.
struct LimitGraphRow: View {
    let label: String
    let value: String
    let color: Color
    let points: [(date: Date, value: Double)]
    let since: Date
    /// nil = scale to the data (spend without a cap).
    var domain: ClosedRange<Double>? = 0...100
    /// Position in its list: each row starts drawing a little after the one above.
    var index = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = RenderHooks.still

    var body: some View {
        let now = Date()
        let shown = Self.thin(points.filter { $0.date >= since }, to: 150)
        HStack(spacing: 8) {
            Text(label).font(.caption2).foregroundStyle(.secondary).frame(width: 18, alignment: .leading)
            Chart {
                ForEach(shown.indices, id: \.self) { i in
                    AreaMark(x: .value("Time", shown[i].date), y: .value("Value", shown[i].value))
                        .foregroundStyle(Color.primary.opacity(0.07))
                    LineMark(x: .value("Time", shown[i].date), y: .value("Value", shown[i].value))
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                }
            }
            .chartXScale(domain: since...now)
            .chartYScale(domain: domain ?? 0...max(shown.map(\.value).max() ?? 1, 1))
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .mask(alignment: .leading) {
                Rectangle().scaleEffect(x: revealed || reduceMotion ? 1 : 0, y: 1, anchor: .leading)
            }
            .overlay {
                if shown.count < 2 {
                    Text("collecting data…").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(height: 22)
            Text(value).font(.caption.monospacedDigit())
                .foregroundStyle(color == .secondary ? Color.primary : color)
                .frame(width: 38, alignment: .trailing)
        }
        .frame(minHeight: popoverRowHeight + 2)
        .accessibilityElement(children: .ignore)
        .onAppear {
            guard !revealed, !reduceMotion else { return }
            withAnimation(.smooth(duration: 0.6).delay(0.16 + Double(index) * 0.04)) { revealed = true }
        }
    }

    /// Every n-th point, so 30 days of 5-minute polls stays a few hundred marks.
    private static func thin(_ points: [(date: Date, value: Double)], to maxCount: Int) -> [(date: Date, value: Double)] {
        let step = max(1, points.count / maxCount)
        return step == 1 ? points : stride(from: 0, to: points.count, by: step).map { points[$0] }
    }
}
