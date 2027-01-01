import AppKit
import PadinaDesignSystem
import SwiftUI

private let snoozeChoices: [(String, TimeInterval)] = [("15 minutes", 900), ("1 hour", 3_600), ("4 hours", 14_400)]

struct AlertSnoozeMenu: View {
    let run: (TimeInterval) -> Void

    var body: some View {
        Menu("Snooze") {
            ForEach(snoozeChoices, id: \.1) { label, duration in Button(label) { run(duration) } }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Snooze")
    }
}

/// One action per toast, so its feedback follows the alert if it moves into a group.
@MainActor @Observable
final class AlertCopyAction {
    static let tip = "Copy a prompt for an agent session that is already running"
    private let prompt: () -> String?
    private let write: (String) -> Bool
    private let announce: (String) -> Void
    private let didCopy: () -> Void
    private(set) var copied: Bool
    @ObservationIgnored private var reset: Task<Void, Never>?

    init(prompt: @escaping @autoclosure () -> String?, copied: Bool = false,
         write: @escaping (String) -> Bool = { text in
             NSPasteboard.general.clearContents()
             return NSPasteboard.general.setString(text, forType: .string)
         },
         announce: @escaping (String) -> Void = { AccessibilityNotification.Announcement($0).post() },
         didCopy: @escaping () -> Void = {}) {
        self.prompt = prompt
        self.copied = copied
        self.write = write
        self.announce = announce
        self.didCopy = didCopy
    }

    var label: String { copied ? "Copied" : "Copy for Agent" }
    var symbol: String { copied ? "checkmark" : "doc.on.doc" }

    func copy() {
        guard let text = prompt(), write(text) else { return }
        copied = true
        announce(label)
        didCopy()
        reset?.cancel()
        reset = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.copied = false
        }
    }
}

private struct AlertCopyButton: View {
    static let size: CGFloat = 24
    let action: AlertCopyAction

    var body: some View {
        Button(action: action.copy) {
            Image(systemName: action.symbol).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AppLook.theme.secondaryInk)
                .frame(width: Self.size, height: Self.size).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pdTip(AlertCopyAction.tip)
        .accessibilityLabel(action.label)
    }
}

/// A toast's shape. Meter is this app's own: the numbers behind the alert on a bar. The others are the design system's notifications.
enum PopupStyle: String, CaseIterable, Sendable {
    case meter, hairline, capsule, island

    /// nil: drawn here (`MeterCard`).
    var notice: PDNoticeStyle? {
        switch self {
        case .meter: nil
        case .hairline: .hairline
        case .capsule: .capsule
        case .island: .island
        }
    }

    /// A Meter's least: a long title makes it higher (`ToastContent.panelSize`).
    static let meterSize = CGSize(width: PDNoticeStyle.width, height: 142)

    /// Transparent, around the card, for its own shadow (sides and bottom); a Meter's window has the shadow.
    var inset: CGFloat { notice?.inset ?? 0 }
    /// The window's size, fixed for its life: a Capsule opens inside it.
    var panelSize: CGSize { notice?.windowSize ?? Self.meterSize }
    var name: String { rawValue.capitalized }
}

/// What a pop-up says, in plain values: the app's alerts map onto this.
struct PopupContent {
    var title: String
    var meta: String                 // one secondary line
    var word: String                 // state word: the state never rests on colour alone
    var symbol: String               // SF Symbol beside the word
    var role: PDRole                 // .turn = warning, .fix = critical
    var gauge: PopupGauge? = nil     // drawn by a Meter and the group's rows; the others show `meta`

    var accessibilityLabel: String {
        [word + ": " + title, meta, gauge?.note].compactMap { $0 }.joined(separator: ", ")
    }

    @MainActor func noticeWithActions(_ run: ((TimeInterval) -> Void)?, copy: AlertCopyAction?) -> PDNotice {
        var result = notice
        if let run {
            result.actions.append(PDNoticeAction("Snooze", symbol: "clock", display: .title, tip: "Show this alert later",
                                                 menu: snoozeChoices.map { label, duration in PDMenuItem(label) { run(duration) } }))
        }
        if let copy {
            result.actions.append(PDNoticeAction(copy.label, symbol: copy.symbol, display: .icon,
                                                 tip: AlertCopyAction.tip, run: copy.copy))
        }
        return result
    }

    /// The same alert as one of the design system's notifications.
    var notice: PDNotice {
        var n = PDNotice(word, role: role, symbol: symbol)
        n.headline = title
        n.title = [meta, gauge?.note].compactMap { $0 }.joined(separator: " · ")
        return n
    }
}

/// A value against a limit, for a bar.
struct PopupGauge {
    var fraction: Double             // filled part, 0...1
    var value: String                // "85"
    var unit: String                 // "%"
    var tick: Double? = nil          // a mark on the bar, 0...1, e.g. the warning threshold
    var tickLabel: String? = nil
    var end: String                  // the label at the full end, e.g. "limit"
    var note: String? = nil          // a line under the bar, e.g. the reset time
    var noteSymbol = "clock"
}

/// The state in an icon and a word, on its role's pale fill.
private struct StatePill: View {
    let content: PopupContent
    var body: some View { PDPill(content.word, symbol: content.symbol, role: content.role, filled: true).fixedSize() }
}

/// The surface of the pop-ups drawn here: the package's header colours, as its Island and group block have.
private extension View {
    func popupSurface(_ radius: CGFloat, contrast: ColorSchemeContrast) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous), theme = AppLook.theme
        return background(theme.hero)
            .clipShape(shape)
            .overlay(shape.strokeBorder(contrast == .increased ? theme.ink : theme.stroke, lineWidth: contrast == .increased ? 2 : 1))
            .contentShape(shape)
    }
}

// MARK: - Meter

/// The numbers behind an alert: the value in large type, a bar with the threshold's tick, and when the window resets.
/// It never opens, so its words are always whole. A click closes it; pointing at it keeps it up.
struct MeterCard: View {
    let content: PopupContent
    let gauge: PopupGauge
    var onHover: (Bool) -> Void = { _ in }
    var onClick: () -> Void = {}
    var onSnooze: ((TimeInterval) -> Void)?
    var copy: AlertCopyAction?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let theme = AppLook.theme, size = PopupStyle.meterSize
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                PopupSourceTag()
                Spacer(minLength: 0)
                StatePill(content: content)
                if let onSnooze { AlertSnoozeMenu(run: onSnooze) }
                if copy != nil { Color.clear.frame(width: AlertCopyButton.size, height: AlertCopyButton.size) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(content.title).font(PDType.headline).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                Spacer(minLength: 0)
                (Text(gauge.value).font(PDType.font(26, .heavy)) + Text(gauge.unit).font(PDType.meta).foregroundStyle(theme.secondaryInk)).fixedSize()
            }
            .foregroundStyle(theme.ink)
            .padding(.top, 5)
            PopupBar(gauge: gauge, role: content.role, width: size.width - 32).padding(.top, 6)
            if let note = gauge.note {
                Label(note, systemImage: gauge.noteSymbol).labelStyle(.titleAndIcon)
                    .font(PDType.meta).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true).padding(.top, 7)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(minHeight: size.height, alignment: .leading)
        .frame(width: size.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .popupSurface(PDRadius.island, contrast: contrast)
        .onTapGesture(perform: onClick)
        .accessibilityElement(children: onSnooze == nil ? .ignore : .contain)
        .accessibilityLabel("\(PopupSourceTag.name), \(content.accessibilityLabel)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Closes the alert")
        .accessibilityAction { onClick() }
        // Keep the button outside the card's dismiss gesture and accessibility element.
        .overlay(alignment: .topTrailing) {
            if let copy { AlertCopyButton(action: copy).padding(.top, 12).padding(.trailing, 16) }
        }
        .onHover(perform: onHover)
    }
}

/// Track, signal fill, the tick, and (unless `scale` is off) a scale of 0 · tick label · end under it.
struct PopupBar: View {
    let gauge: PopupGauge
    let role: PDRole
    let width: CGFloat
    var scale = true
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let track = Capsule(), theme = AppLook.theme
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .leading) {
                track.fill(theme.track)
                track.fill(theme.tone(role).circle).frame(width: width * min(max(gauge.fraction, 0), 1))
                track.strokeBorder(contrast == .increased ? theme.ink : theme.ink.opacity(0.18), lineWidth: 1)
                if let tick = gauge.tick {
                    RoundedRectangle(cornerRadius: 1).fill(theme.ink).frame(width: 2, height: scale ? 15 : 11).offset(x: width * tick - 1)
                }
            }
            .frame(width: width, height: scale ? 9 : 7)
            if scale {
                ZStack(alignment: .leading) {
                    Text(verbatim: "0")
                    if let tick = gauge.tick, let label = gauge.tickLabel {
                        Text(label).fixedSize().frame(width: 0).offset(x: width * tick)  // centred under the tick
                    }
                    if (gauge.tick ?? 0) < 0.85 {  // a tick near the end would collide with its label
                        Text(gauge.end).frame(width: width, alignment: .trailing)
                    }
                }
                .font(PDType.small).foregroundStyle(theme.secondaryInk)
                .frame(width: width, alignment: .leading)
            }
        }
    }
}

// MARK: - Group block

/// One row of a group block.
struct PopupGroupRow: Identifiable {
    let id: String
    var content: PopupContent
    /// The ✕ on the row, open or closed.
    var close: () -> Void
    /// Starts open, outside the accordion (e.g. a critical alert); a click closes it.
    var urgent = false
    var snooze: ((TimeInterval) -> Void)?
    var copy: AlertCopyAction?
}

/// A group block's rows: one opened by a click at a time (an accordion), or all open (`always`). Urgent rows start open
/// and close on their own click, outside the accordion.
@MainActor @Observable final class PopupGroupState {
    var expanded: String? { didSet { if expanded != oldValue { onChange() } } }
    /// Urgent rows the user closed.
    var collapsed: Set<String> = [] { didSet { if collapsed != oldValue { onChange() } } }
    var always = false { didSet { if always != oldValue { onChange() } } }
    /// The block's height may have changed.
    @ObservationIgnored var onChange: () -> Void = {}

    func isOpen(_ row: PopupGroupRow) -> Bool { always || (row.urgent ? !collapsed.contains(row.id) : expanded == row.id) }

    /// A click on a row: it opens and the open one closes; a click on the open one closes it. An urgent row just
    /// opens or closes.
    func toggle(_ row: PopupGroupRow) {
        if row.urgent { collapsed.formSymmetricDifference([row.id]) } else { expanded = expanded == row.id ? nil : row.id }
    }
}

/// The group block's geometry, pure: one card top-right, its top edge fixed; only its height changes.
enum PopupGroupLayout {
    static let maxRows = 5
    static let width = PDNoticeStyle.width
    static let inset: CGFloat = 12
    static let header: CGFloat = 44
    static let row: CGFloat = 40        // a row's least
    /// Lines of the title, and of the text under it, in a closed row.
    static let closedLines = 2
    static let gap = PDSpace.gap
    static let more: CGFloat = 26

    /// Rows shown (the rest go under "+N more"): at most `maxRows`, and fewer while the block (`height(n)` with n rows) is
    /// taller than `room`; at least one.
    static func shown(_ count: Int, room: CGFloat, height: (Int) -> CGFloat) -> Int {
        var n = min(count, maxRows)
        while n > 1, height(n) > room { n -= 1 }
        return n
    }

    /// Opening the row shows something a closed one doesn't: the bar's scale and note, or words the closed one cuts.
    @MainActor static func hasMore(_ row: PopupGroupRow) -> Bool {
        guard row.content.gauge == nil else { return true }
        func height(open: Bool) -> CGFloat {
            NSHostingView(rootView: PopupGroupRowView(row: row, open: open, toggle: nil)
                .frame(width: width - 2 * inset).fontDesign(.rounded)).fittingSize.height
        }
        return height(open: true) > height(open: false)
    }

    /// Top-right, the top edge `margin` under the visible frame's top whatever the height; the height capped to the
    /// visible frame.
    static func frame(height: CGFloat, in visible: CGRect, margin: CGFloat) -> CGRect {
        let h = min(height, visible.height - 2 * margin)
        return CGRect(x: visible.maxX - margin - width, y: visible.maxY - margin - h, width: width, height: h)
    }
}

/// Several alerts as one card, each with its Meter bar (the package's own block has no bars): a header ("3 alerts") with
/// "Dismiss All", a card per alert, then "+N more". A click opens a row in place (`PopupGroupState`); hover changes nothing.
/// The block grows and shrinks downward from its top edge.
struct PopupGroupView: View {
    let title: String
    let symbol: String
    let role: PDRole               // the header's: the most urgent row's
    let rows: [PopupGroupRow]
    var shown = PopupGroupLayout.maxRows
    let state: PopupGroupState
    var onHover: (Bool) -> Void = { _ in }
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let count = min(shown, rows.count), theme = AppLook.theme
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                PopupSourceTag()
                Spacer(minLength: 0)
                PDPill(title, symbol: symbol, role: role, filled: true)
                Button("Dismiss All") { Self.dismissAll(rows) }.pdButton(.quiet, small: true, tip: "Close every alert here")
            }
            .frame(height: PopupGroupLayout.header)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isHeader)
            VStack(spacing: PopupGroupLayout.gap) {
                ForEach(rows.prefix(count)) { row in
                    PopupGroupRowView(row: row, open: state.isOpen(row), toggle: state.always || !PopupGroupLayout.hasMore(row) ? nil : { state.toggle(row) })
                }
            }
            if count < rows.count {
                Text("+\(rows.count - count) more").font(PDType.meta).foregroundStyle(theme.secondaryInk)
                    .padding(.horizontal, 4)
                    .frame(height: PopupGroupLayout.more)
            }
        }
        .padding(.horizontal, PopupGroupLayout.inset)
        .padding(.bottom, PopupGroupLayout.inset)
        .frame(width: PopupGroupLayout.width, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .popupSurface(PDRadius.island, contrast: contrast)
        .onHover(perform: onHover)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(PopupSourceTag.name), \(title)")
    }

    /// "Dismiss All": every row's ✕, the rows under "+N more" too.
    static func dismissAll(_ rows: [PopupGroupRow]) { for row in rows { row.close() } }
}

/// One row: symbol, word and title, then the value on a small bar (or the meta line), two lines of each at most; open, every
/// word and the full bar with its scale and note. `toggle` nil: no chevron (always open, or nothing more to show). One
/// VoiceOver element: its default action opens or closes it.
private struct PopupGroupRowView: View {
    let row: PopupGroupRow
    let open: Bool
    let toggle: (() -> Void)?

    private static let inner: CGFloat = 10

    var body: some View {
        let c = row.content, theme = AppLook.theme
        // Beside Snooze it takes room from the words: a row with a bar has it below the bar, when open.
        let copy = c.gauge == nil && (open || toggle == nil) ? row.copy : nil
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {  // under a second line the rest stays beside the first one
                StatePill(content: c).frame(height: PopupGroupLayout.row)
                words.padding(.vertical, 11).frame(minHeight: PopupGroupLayout.row).layoutPriority(1)
                Spacer(minLength: 0)
                if let gauge = c.gauge {
                    if !open { PopupBar(gauge: gauge, role: c.role, width: 44, scale: false).frame(height: PopupGroupLayout.row) }
                    // A long unit (" of $50.00") waits for the open row's scale.
                    Text(gauge.value + (gauge.unit.count <= 1 ? gauge.unit : ""))
                        .font(PDType.font(13, .bold).monospacedDigit()).foregroundStyle(theme.ink).fixedSize().frame(height: PopupGroupLayout.row)
                }
                if toggle != nil {
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(theme.secondaryInk).frame(height: PopupGroupLayout.row)
                }
                if let snooze = row.snooze { AlertSnoozeMenu(run: snooze).frame(height: PopupGroupLayout.row) }
                if copy != nil { Color.clear.frame(width: AlertCopyButton.size, height: AlertCopyButton.size) }
                Color.clear.frame(width: 20, height: 20)  // action slots are drawn by the overlay below
            }
            if open, let gauge = c.gauge {
                VStack(alignment: .leading, spacing: 8) {
                    PopupBar(gauge: gauge, role: c.role, width: PopupGroupLayout.width - 2 * (PopupGroupLayout.inset + Self.inner))
                    HStack(spacing: 8) {
                        if let note = gauge.note {
                            Label(note, systemImage: gauge.noteSymbol).labelStyle(.titleAndIcon)
                                .font(PDType.meta).foregroundStyle(theme.secondaryInk).fixedSize(horizontal: false, vertical: true)
                        }
                        if let copy = row.copy {
                            Spacer(minLength: 0)
                            AlertCopyButton(action: copy).padding(.vertical, -4)
                        }
                    }
                }
                .padding(.bottom, 11)
            }
        }
        .padding(.horizontal, Self.inner)
        .pdCard()
        .contentShape(Rectangle())
        .onTapGesture { toggle?() }
        .accessibilityElement(children: row.snooze == nil ? .ignore : .contain)
        .accessibilityLabel(c.accessibilityLabel)
        .accessibilityValue(toggle == nil ? "" : open ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(toggle == nil ? [] : .isButton)
        .accessibilityAction { toggle?() }
        // Controls sit outside the row's expand gesture and stay separate VoiceOver buttons.
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 6) {
                if let copy { AlertCopyButton(action: copy) }
                Button(action: row.close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(theme.secondaryInk)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pdTip("Dismiss")
                .accessibilityLabel("Dismiss \(c.title)")
            }
            .padding(.trailing, Self.inner - 2)
            .frame(height: PopupGroupLayout.row)
        }
    }

    /// The title and, on a row without a bar, its text: on one line where both fit, else one under the other.
    @ViewBuilder private var words: some View {
        let lines = open ? nil : PopupGroupLayout.closedLines
        let title = Text(row.content.title).font(PDType.rowTitle).foregroundStyle(AppLook.theme.ink)
        let meta = Text(row.content.meta).font(PDType.meta).foregroundStyle(AppLook.theme.secondaryInk)
        if row.content.gauge != nil {
            title.lineLimit(lines).fixedSize(horizontal: false, vertical: true)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { title; meta }.lineLimit(1).fixedSize()
                VStack(alignment: .leading, spacing: 2) {
                    title.lineLimit(lines).fixedSize(horizontal: false, vertical: true)
                    meta.lineLimit(lines).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
