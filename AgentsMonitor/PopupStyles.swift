import SwiftUI

// App-neutral: no app types here, so this file can be copied unchanged into a shared kit. Colours, fonts and
// radii come only from `PopupTheme` (PopupTheme.swift), read through `@Environment(\.popupTheme)`.

/// A pop-up's shape. A new shape = one case here, its geometry below, one view and one line in `PopupView.body`.
enum PopupStyle: String, CaseIterable, Sendable {
    case meter, hairline, capsule, island

    /// Open size. Compact shapes (Capsule, Island) keep a fixed, always-open panel frame plus a transparent
    /// inset for their own shadow and open inside it: the window server passes clicks through fully
    /// transparent pixels only, so nothing may paint in the open-only area while collapsed.
    var expanded: CGSize {
        switch self {
        case .meter: CGSize(width: 360, height: 132)
        case .hairline: CGSize(width: 360, height: 96)
        case .capsule: CGSize(width: 360, height: 88)
        case .island: CGSize(width: 360, height: 84)
        }
    }

    /// Resting size; nil = always open.
    var collapsed: CGSize? {
        switch self {
        case .meter, .hairline: nil
        case .capsule: CGSize(width: 360, height: 40)
        case .island: CGSize(width: 360, height: 36)
        }
    }

    var inset: CGFloat { collapsed == nil ? 0 : 28 }  // sides and bottom; the top edge stays put
    /// The panel frame: the open size (plus the action row) and the inset.
    func panelSize(actions: Bool = false) -> CGSize {
        CGSize(width: expanded.width + 2 * inset, height: expanded.height + inset + (actions ? PopupView.actionRowHeight : 0))
    }
    var name: String { rawValue.capitalized }
}

/// A button on a pop-up. Shown in the open state only.
struct PopupAction: Identifiable {
    let title: String
    var prominent = false
    let perform: () -> Void
    var id: String { title }
}

/// What a pop-up says, in plain values: apps map their own models onto this.
struct PopupContent {
    var title: String
    var meta: String                 // one secondary line
    var word: String                 // state word: the state never rests on colour alone
    var symbol: String               // SF Symbol beside the word
    var level: PopupLevel
    var badge: String? = nil         // short trailing text, e.g. a countdown
    var gauge: PopupGauge? = nil     // drawn by shapes with a bar (Meter); the others show `meta`
    var actions: [PopupAction] = []

    var accessibilityLabel: String {
        [word + ": " + title, meta, badge, gauge?.note].compactMap { $0 }.joined(separator: ", ")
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

/// One pop-up in one shape. Click calls `onClick`; pointing at it reports hover and opens a compact shape.
struct PopupView: View {
    let content: PopupContent
    let style: PopupStyle
    var forceExpanded = false             // renders only
    var onHover: (Bool) -> Void = { _ in }
    var onClick: () -> Void = {}

    static let actionRowHeight: CGFloat = 38

    @State private var hovering = false
    @State private var hoverGeneration = 0
    @Environment(\.popupTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.self) private var environment

    private var expanded: Bool { forceExpanded || hovering }
    private var opaque: Bool { contrast == .increased || reduceTransparency }
    private var extra: CGFloat { content.actions.isEmpty ? 0 : Self.actionRowHeight }
    private var size: CGSize {
        let s = expanded ? style.expanded : (style.collapsed ?? style.expanded)
        return CGSize(width: s.width, height: s.height + (expanded ? extra : 0))
    }

    var body: some View {
        switch style {
        case .meter: meter
        case .hairline: hairline
        case .capsule: capsule
        case .island: island
        }
    }

    /// In its panel frame: top-aligned and centred in the transparent inset.
    func inPanel() -> some View {
        let panel = style.panelSize(actions: !content.actions.isEmpty)
        return frame(width: panel.width, height: panel.height, alignment: .top)
    }

    /// In a VStack (pictures, review renders), laid out at the shape's own size. Live, the panel cuts the
    /// shadow at the shape's top edge; here it fades out over the 8 pt gap, so it never darkens the one above.
    func inStack() -> some View {
        inPanel()
            .mask(alignment: .top) {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
                    Rectangle()
                }
                .padding(.top, -8)
            }
            .frame(width: size.width, height: size.height, alignment: .top)
    }

    // MARK: Meter

    private var meter: some View {
        let shape = RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                PopupSourceTag()
                PopupSourceTag.dot(12)
                Image(systemName: content.symbol).font(theme.smallSymbolFont).foregroundStyle(theme.signal(content.level))
                Text(content.word).font(theme.smallWordFont).foregroundStyle(theme.signal(content.level)).fixedSize()
                Spacer(minLength: 0)
                badge(theme.secondaryInk)
            }
            if let gauge = content.gauge {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(content.title).font(theme.titleFont).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(gauge.value).font(theme.numeralFont)
                        + Text(gauge.unit).font(theme.smallWordFont).foregroundStyle(theme.secondaryInk)
                }
                .foregroundStyle(theme.ink)
                .padding(.top, 4)
                PopupBar(gauge: gauge, level: content.level, width: size.width - 30).padding(.top, 6)
                if let note = gauge.note {
                    Label(note, systemImage: gauge.noteSymbol).labelStyle(.titleAndIcon)
                        .font(theme.bodyFont).foregroundStyle(theme.secondaryInk).lineLimit(1).padding(.top, 8)
                }
            } else {  // no numbers: a card like Hairline's (an app may rather resolve such content to another shape)
                Text(content.title).font(theme.cardTitleFont).foregroundStyle(theme.ink).lineLimit(1).padding(.top, 5)
                Text(content.meta).font(theme.bodyFont).foregroundStyle(theme.secondaryInk).lineLimit(2).padding(.top, 2)
            }
            actionRow(theme.ink)
        }
        .padding(.horizontal, 15).padding(.vertical, 12)
        .frame(width: size.width, height: size.height, alignment: .leading)
        .background(surface(shape))
        .clipShape(shape)
        .modifier(card(shape))
    }

    // MARK: Hairline

    private var hairline: some View {
        let shape = RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                PopupSourceTag()
                PopupSourceTag.dot(12)
                Image(systemName: content.symbol).font(theme.smallSymbolFont).foregroundStyle(theme.signal(content.level))
                Text(content.word).font(theme.smallWordFont).foregroundStyle(theme.signal(content.level)).fixedSize()
                Spacer(minLength: 0)
                badge(theme.secondaryInk)
            }
            Text(content.title).font(theme.cardTitleFont).foregroundStyle(theme.ink).lineLimit(1).padding(.top, 5)
            Text(content.meta).font(theme.bodyFont).foregroundStyle(theme.secondaryInk).lineLimit(2).padding(.top, 2)
            actionRow(theme.ink)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(width: size.width, height: size.height, alignment: .leading)  // centred: no dead band under a 1-line meta
        .background(surface(shape))
        .clipShape(shape)
        .modifier(card(shape))
    }

    // MARK: Capsule

    private var capsule: some View {
        let shape = RoundedRectangle(cornerRadius: theme.pillRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {  // the name goes first when a long title would be squeezed to a sliver
                capsuleRow(iconOnly: false)
                capsuleRow(iconOnly: true)
            }
            .frame(height: style.collapsed!.height)
            if expanded {
                Group {
                    Text(content.meta).font(theme.bodyFont).foregroundStyle(theme.secondaryInk).lineLimit(2)
                    actionRow(theme.ink)
                }
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(surface(shape))
        .clipShape(shape)
        .shadow(color: theme.shadow, radius: 14, y: 8)
        .modifier(card(shape))
        .animation(reduceMotion ? nil : .spring(duration: 0.3), value: expanded)
    }

    @ViewBuilder private func capsuleRow(iconOnly: Bool) -> some View {
        HStack(spacing: 8) {
            PopupSourceTag(iconOnly: iconOnly)
            PopupSourceTag.divider(22)
            HStack(spacing: 5) {
                Image(systemName: content.symbol).font(theme.symbolFont)
                Text(content.word.uppercased()).font(theme.capsWordFont).tracking(theme.capsTracking)
            }
            .foregroundStyle(theme.signal(content.level))
            .fixedSize()
            Text(content.title).font(theme.titleFont).foregroundStyle(theme.ink).lineLimit(1).layoutPriority(1)
            if !expanded {  // open, the meta line has its own line below
                Text(content.meta).font(theme.bodyFont).foregroundStyle(theme.secondaryInk).lineLimit(1).frame(idealWidth: 0)
            }
            Spacer(minLength: 0)
            badge(theme.secondaryInk)
        }
    }

    // MARK: Island

    private var island: some View {
        let radius = expanded ? theme.openTabRadius : theme.tabRadius
        let shape = UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: radius,
                                           bottomTrailingRadius: radius, topTrailingRadius: 0, style: .continuous)
        // SF Symbols tint with the window's appearance, not the view's dark override: resolve the hue as dark.
        var dark = environment
        dark.colorScheme = .dark
        let signal = Color(theme.signal(content.level).resolve(in: dark))
        return VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                islandRow(iconOnly: false, signal: signal)
                islandRow(iconOnly: true, signal: signal)
            }
            .frame(height: style.collapsed!.height)
            if expanded {
                Group {
                    Text(content.meta).font(theme.bodyFont).foregroundStyle(theme.darkSecondaryInk).lineLimit(2)
                    actionRow(theme.darkInk)
                }
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 18)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(shape.fill(theme.darkSurface))
        .clipShape(shape)
        .overlay {
            if contrast == .increased { shape.strokeBorder(theme.darkContrastStroke, lineWidth: theme.contrastStrokeWidth) }
        }
        .shadow(color: theme.darkShadow, radius: 14, y: 8)
        // Always dark, set in the view (not on the window) so offscreen renders match too.
        .environment(\.colorScheme, .dark)
        .modifier(card(shape))
        .animation(reduceMotion ? nil : .spring(duration: 0.3), value: expanded)
    }

    @ViewBuilder private func islandRow(iconOnly: Bool, signal: Color) -> some View {
        HStack(spacing: 8) {
            PopupSourceTag(iconOnly: iconOnly)
            PopupSourceTag.dot(13)
            HStack(spacing: 6) {
                // Inside Text: a bare Image tints with the window's appearance (white in light mode).
                Text(Image(systemName: content.symbol)).font(theme.symbolFont)
                Text(content.word).font(theme.wordFont)
            }
            .foregroundStyle(signal)
            .fixedSize()
            Text(content.title).font(theme.titleFont).foregroundStyle(theme.darkInk).lineLimit(1).layoutPriority(1)
            if !expanded {
                Text(content.meta).font(theme.bodyFont).foregroundStyle(theme.darkSecondaryInk).lineLimit(1).frame(idealWidth: 0)
            }
            Spacer(minLength: 0)
            badge(theme.darkSecondaryInk)
        }
    }

    // MARK: Shared

    @ViewBuilder private func badge(_ ink: Color) -> some View {
        if let badge = content.badge {
            Text(badge).font(theme.bodyFont).foregroundStyle(ink).lineLimit(1).fixedSize()
        }
    }

    @ViewBuilder private func actionRow(_ ink: Color) -> some View {
        if expanded, !content.actions.isEmpty {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                ForEach(content.actions) { PopupButton(action: $0, ink: ink, signal: theme.signal(content.level)) }
            }
            .frame(height: Self.actionRowHeight, alignment: .bottom)
        }
    }

    /// Glass (tint over material) with a neutral hairline edge, never the signal hue; opaque with a thicker
    /// edge under Increase Contrast or Reduce Transparency.
    private func surface<S: InsettableShape>(_ shape: S) -> some View {
        Self.surface(shape, theme: theme, opaque: opaque)
    }

    static func surface<S: InsettableShape>(_ shape: S, theme: PopupTheme, opaque: Bool) -> some View {
        ZStack {
            if opaque {
                shape.fill(theme.opaqueSurface)
            } else {
                shape.fill(theme.material)
                shape.fill(theme.tint)
            }
        }
        .overlay(shape.strokeBorder(opaque ? theme.contrastStroke : theme.stroke,
                                    lineWidth: opaque ? theme.contrastStrokeWidth : theme.strokeWidth))
    }

    private func card<S: Shape>(_ shape: S) -> PopupCard<S> {
        PopupCard(shape: shape, label: "\(PopupSourceTag.name), \(content.accessibilityLabel)", actions: content.actions, hovering: $hovering,
                  generation: $hoverGeneration, onHover: onHover, onClick: onClick)
    }
}

/// Soft fill, a stronger fill on hover, no outline (a 1.5 pt edge only under Increase Contrast); prominent =
/// signal fill with onSignal text.
private struct PopupButton: View {
    let action: PopupAction
    let ink: Color
    let signal: Color
    @State private var hovering = false
    @Environment(\.popupTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme.buttonRadius, style: .continuous)
        Button(action: action.perform) {
            Text(action.title).font(theme.buttonFont)
                .foregroundStyle(action.prominent ? theme.onSignal : ink)
                .padding(.horizontal, 12).frame(height: 26)
                .background(shape.fill(action.prominent ? signal : ink.opacity(hovering ? theme.controlHoverFill : theme.controlFill)))
                .overlay { if contrast == .increased && !action.prominent { shape.strokeBorder(ink, lineWidth: 1.5) } }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Click closes; hover keeps the pop-up up and opens a compact shape. Hover ends 0.3 s after the pointer
/// leaves, so a pass across the edge doesn't flicker it. One VoiceOver element: its default action closes it,
/// and each button is a named action (VoiceOver's Actions menu), so a collapsed shape's buttons stay reachable.
private struct PopupCard<S: Shape>: ViewModifier {
    let shape: S
    let label: String
    let actions: [PopupAction]
    @Binding var hovering: Bool
    @Binding var generation: Int
    let onHover: (Bool) -> Void
    let onClick: () -> Void

    func body(content: Content) -> some View {
        content
            .contentShape(shape)
            .onTapGesture(perform: onClick)
            .onHover { inside in
                generation += 1
                onHover(inside)
                if inside {
                    hovering = true
                } else {
                    let mine = generation
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(300))
                        if generation == mine { hovering = false }
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Closes the alert")
            .accessibilityAction { onClick() }
            .accessibilityActions {
                ForEach(actions) { action in Button(action.title, action: action.perform) }
            }
    }
}

/// Track, signal fill, the tick, and (unless `scale` is off) a scale of 0 · tick label · end under it.
private struct PopupBar: View {
    let gauge: PopupGauge
    let level: PopupLevel
    let width: CGFloat
    var scale = true
    @Environment(\.popupTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let track = Capsule()
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .leading) {
                track.fill(theme.trackFill)
                track.fill(theme.signal(level)).frame(width: width * min(max(gauge.fraction, 0), 1))
                if let tick = gauge.tick {
                    RoundedRectangle(cornerRadius: 1).fill(theme.secondaryInk).frame(width: 2, height: scale ? 14 : 10).offset(x: width * tick - 1)
                }
            }
            .frame(width: width, height: scale ? 8 : 6)
            .overlay { if contrast == .increased || reduceTransparency { track.strokeBorder(theme.contrastStroke, lineWidth: 1) } }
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
                .font(theme.captionFont).foregroundStyle(theme.secondaryInk)
                .frame(width: width, alignment: .leading)
            }
        }
    }
}

// MARK: - Group block

/// A row's ✕: what its button and the header's "Dismiss All" run. `disabled`: it can't be dismissed right now.
struct PopupClose {
    var disabled = false
    var run: () -> Void
}

/// One row of a group block.
struct PopupGroupRow: Identifiable {
    let id: String
    var content: PopupContent
    /// The ✕ on the row, open or closed.
    var close: PopupClose?
    /// Starts open, outside the accordion (e.g. a critical alert); a click closes it.
    var urgent = false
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
    static let width: CGFloat = 360
    static let header: CGFloat = 40
    static let row: CGFloat = 40
    static let more: CGFloat = 34

    /// Rows shown (the rest go under "+N more"): at most `maxRows`, and fewer while the block (`height(n)` with n rows) is
    /// taller than `room`; at least one.
    static func shown(_ count: Int, room: CGFloat, height: (Int) -> CGFloat) -> Int {
        var n = min(count, maxRows)
        while n > 1, height(n) > room { n -= 1 }
        return n
    }

    /// Top-right, the top edge `margin` under the visible frame's top whatever the height; the height capped to the
    /// visible frame.
    static func frame(height: CGFloat, in visible: CGRect, margin: CGFloat) -> CGRect {
        let h = min(height, visible.height - 2 * margin)
        return CGRect(x: visible.maxX - margin - width, y: visible.maxY - margin - h, width: width, height: h)
    }
}

/// Several pop-ups as one card: a header (symbol + title, e.g. "3 alerts") with "Dismiss All", one row per pop-up
/// under a hairline, then "+N more". A click opens a row in place (`PopupGroupState`); hover changes nothing. The card
/// grows and shrinks downward from its top edge.
struct PopupGroupView: View {
    let title: String
    let symbol: String
    let level: PopupLevel          // the header's hue: the most urgent row's
    let rows: [PopupGroupRow]
    var shown = PopupGroupLayout.maxRows
    let state: PopupGroupState
    var onHover: (Bool) -> Void = { _ in }

    @Environment(\.popupTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
        let count = min(shown, rows.count)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                PopupSourceTag()
                PopupSourceTag.dot(13).foregroundStyle(Color(nsColor: .tertiaryLabelColor))  // not tinted by the header's signal
                Image(systemName: symbol).font(theme.symbolFont).accessibilityHidden(true)
                Text(title).font(theme.wordFont)
                Spacer(minLength: 0)
                PopupButton(action: PopupAction(title: "Dismiss All", perform: { Self.dismissAll(rows) }),
                            ink: theme.ink, signal: theme.signal(level))
            }
            .foregroundStyle(theme.signal(level))
            .padding(.horizontal, 16)
            .frame(height: PopupGroupLayout.header)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isHeader)
            ForEach(rows.prefix(count)) { row in
                divider
                PopupGroupRowView(row: row, open: state.isOpen(row),
                                  toggle: state.always ? nil : { state.toggle(row) })
            }
            if count < rows.count {
                divider
                Text("+\(rows.count - count) more").font(theme.smallWordFont).foregroundStyle(theme.secondaryInk)
                    .padding(.horizontal, 16)
                    .frame(height: PopupGroupLayout.more)
            }
        }
        .frame(width: PopupGroupLayout.width, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(PopupView.surface(shape, theme: theme, opaque: contrast == .increased || reduceTransparency))
        .clipShape(shape)
        .contentShape(shape)
        .onHover(perform: onHover)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(PopupSourceTag.name), \(title)")
    }

    /// "Dismiss All": every row's ✕, the rows that can't be dismissed right now (disabled) left alone.
    static func dismissAll(_ rows: [PopupGroupRow]) {
        for row in rows { if let close = row.close, !close.disabled { close.run() } }
    }

    private var divider: some View {
        Rectangle().fill(contrast == .increased || reduceTransparency ? theme.contrastStroke : theme.stroke)
            .frame(height: 1).accessibilityHidden(true)
    }
}

/// One row: symbol, word and title, then the value on a small bar (or the meta line); open, the full bar with its scale
/// and note (or the whole meta) and the row's buttons. One VoiceOver element: its default action opens or closes it.
private struct PopupGroupRowView: View {
    let row: PopupGroupRow
    let open: Bool
    let toggle: (() -> Void)?
    @Environment(\.popupTheme) private var theme

    var body: some View {
        let c = row.content
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: c.symbol).font(theme.smallSymbolFont)
                    Text(c.word).font(theme.smallWordFont)
                }
                .foregroundStyle(theme.signal(c.level))
                .fixedSize()
                Text(c.title).font(theme.titleFont).foregroundStyle(theme.ink).lineLimit(1).layoutPriority(1)
                if c.gauge == nil, !open {  // whole or not at all: a lone "…" says nothing
                    ViewThatFits(in: .horizontal) {
                        Text(c.meta).font(theme.bodyFont).foregroundStyle(theme.secondaryInk).lineLimit(1).fixedSize()
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
                Spacer(minLength: 0)
                if let gauge = c.gauge {
                    if !open { PopupBar(gauge: gauge, level: c.level, width: 44, scale: false) }
                    // A long unit (" of $50.00") waits for the open row's scale.
                    Text(gauge.value + (gauge.unit.count <= 1 ? gauge.unit : ""))
                        .font(theme.smallWordFont).foregroundStyle(theme.ink).fixedSize()
                }
                if toggle != nil {
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(theme.smallSymbolFont).foregroundStyle(theme.secondaryInk)
                }
                if row.close != nil { Color.clear.frame(width: 24, height: 24) }  // the ✕'s slot, drawn by the overlay below
            }
            .frame(height: PopupGroupLayout.row)
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    if let gauge = c.gauge {
                        PopupBar(gauge: gauge, level: c.level, width: PopupGroupLayout.width - 32)
                        if let note = gauge.note {
                            Label(note, systemImage: gauge.noteSymbol).labelStyle(.titleAndIcon)
                                .font(theme.bodyFont).foregroundStyle(theme.secondaryInk).lineLimit(1)
                        }
                    } else {
                        Text(c.meta).font(theme.bodyFont).foregroundStyle(theme.secondaryInk).lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !c.actions.isEmpty {
                        HStack(spacing: 8) {
                            Spacer(minLength: 0)
                            ForEach(c.actions) { PopupButton(action: $0, ink: theme.ink, signal: theme.signal(c.level)) }
                        }
                    }
                }
                .padding(.bottom, 12)
            }
        }
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
        .onTapGesture { toggle?() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(c.accessibilityLabel)
        .accessibilityValue(toggle == nil ? "" : open ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(toggle == nil ? [] : .isButton)
        .accessibilityAction { toggle?() }
        .accessibilityActions {
            ForEach(c.actions) { action in Button(action.title, action: action.perform) }
        }
        // After the one-element modifiers above, so the ✕ stays its own VoiceOver button.
        .overlay(alignment: .topTrailing) {
            if let close = row.close {
                PopupDismissButton(title: c.title, close: close).padding(.trailing, 16).frame(height: PopupGroupLayout.row)
            }
        }
    }
}

/// A row's ✕: no outline, a hover fill, a 1.5 pt edge only under Increase Contrast. The tooltip is extra: VoiceOver
/// gets "Dismiss <title>".
private struct PopupDismissButton: View {
    let title: String
    let close: PopupClose
    @State private var hovering = false
    @Environment(\.popupTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme.buttonRadius, style: .continuous)
        Button(action: close.run) {
            Image(systemName: "xmark").font(theme.smallSymbolFont).foregroundStyle(theme.secondaryInk)
                .frame(width: 24, height: 24)
                .background(shape.fill(theme.ink.opacity(hovering ? theme.controlHoverFill : theme.controlFill)))
                .overlay { if contrast == .increased { shape.strokeBorder(theme.ink, lineWidth: 1.5) } }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(close.disabled)
        .accessibilityLabel("Dismiss \(title)")
        .help("Dismiss")
        .onHover { hovering = $0 }
    }
}
