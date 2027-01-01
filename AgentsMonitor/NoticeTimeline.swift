#if os(macOS)
import PadinaDesignSystem
import SwiftUI

public extension NoticeStep {
    /// Who did it, else what it was.
    var historySymbol: String {
        switch who {
        case .you: return "person.fill"
        case .agent: return "sparkles"
        case .rule: return "gearshape.2.fill"
        case .phone: return "iphone"
        case .elsewhere: return "globe"
        default:
            switch what {
            case .closed, .timedOut, .interrupted: return "clock.fill"
            case .notShown: return "bell.slash"
            case .joined: return "plus"
            case .runStarted, .runFailed: return "gearshape.2.fill"
            case .snoozed: return "moon.zzz"
            default: return "bell.fill"
            }
        }
    }
}

/// Every step of an entry, oldest first. Also for an app that has its own list of notifications.
public struct NoticeTimeline: View {
    private let entry: NoticeEntry
    private let words: (NoticeStep) -> String?
    @Environment(\.pdTheme) private var theme
    @Environment(\.calendar) private var calendar

    public init(entry: NoticeEntry, words: @escaping (NoticeStep) -> String? = { _ in nil }) {
        (self.entry, self.words) = (entry, words)
    }

    public var body: some View {
        let reference = entry.lastShown ?? entry.steps.first?.at
        let lines = entry.steps.map { step in
            let anotherDay = reference.map { !calendar.isDate(step.at, inSameDayAs: $0) } ?? false
            let day = anotherDay ? step.at.formatted(.dateTime.weekday(.abbreviated)) + " " : ""
            return (day + NoticeWords.time(step.at), NoticeWords.sentence(step, words: words))
        }
        let timeWidth: CGFloat = lines.contains { $0.0.count > 8 } ? 86 : 55
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(entry.steps.indices, id: \.self) { i in
                let step = entry.steps[i]
                let last = i == entry.steps.count - 1
                let bad = step.what == .runFailed || step.what == .phoneFailed
                let (time, sentence) = lines[i]
                let ink = bad ? theme.tone(.fix).ink : step.who == .you ? theme.accent : theme.secondaryInk
                HStack(alignment: .top, spacing: 9) {
                    Text(verbatim: time).font(PDType.meta).monospacedDigit().foregroundStyle(theme.secondaryInk)
                        .frame(width: timeWidth, alignment: .trailing).padding(.top, 2)
                    VStack(spacing: 0) {
                        Image(systemName: bad ? "exclamationmark" : step.historySymbol)
                            .font(.system(size: 9, weight: .bold)).foregroundStyle(ink).frame(width: 20, height: 20)
                            .background(Circle().fill(bad ? theme.tone(.fix).pill : step.who == .you ? theme.accentPale : theme.surface))
                            .overlay(Circle().strokeBorder(step.who == .you || bad ? .clear : theme.stroke, lineWidth: 1))
                        if !last { Rectangle().fill(theme.stroke).frame(width: 1.5).frame(maxHeight: .infinity) }
                    }
                    Text(verbatim: sentence).font(PDType.font(12.5, last ? .bold : .medium))
                        .foregroundStyle(bad ? theme.tone(.fix).ink : theme.ink).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2).padding(.bottom, last ? 0 : 8)
                    Spacer(minLength: 0)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .ignore).accessibilityLabel("\(time). \(sentence)")
            }
        }
    }
}
#endif
