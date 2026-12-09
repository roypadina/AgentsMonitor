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
                Image(systemName: content.symbol).font(theme.smallSymbolFont)
                Text(content.word).font(theme.smallWordFont)
                Spacer(minLength: 0)
                badge(theme.secondaryInk)
            }
            .foregroundStyle(theme.signal(content.level))
            if let gauge = content.gauge {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(content.title).font(theme.titleFont).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(gauge.value).font(theme.numeralFont)
                        + Text(gauge.unit).font(theme.smallWordFont).foregroundStyle(theme.secondaryInk)
                }
                .foregroundStyle(theme.ink)
                .padding(.top, 4)
                bar(gauge, width: size.width - 30).padding(.top, 6)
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

    /// Track, signal fill, the tick, and a scale of 0 · tick label · end under it.
    private func bar(_ gauge: PopupGauge, width: CGFloat) -> some View {
        let track = Capsule()
        return VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .leading) {
                track.fill(theme.trackFill)
                track.fill(theme.signal(content.level)).frame(width: width * min(max(gauge.fraction, 0), 1))
                if let tick = gauge.tick {
                    RoundedRectangle(cornerRadius: 1).fill(theme.secondaryInk).frame(width: 2, height: 14).offset(x: width * tick - 1)
                }
            }
            .frame(width: width, height: 8)
            .overlay { if opaque { track.strokeBorder(theme.contrastStroke, lineWidth: 1) } }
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

    // MARK: Hairline

    private var hairline: some View {
        let shape = RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: content.symbol).font(theme.smallSymbolFont)
                Text(content.word).font(theme.smallWordFont)
                Spacer(minLength: 0)
                badge(theme.secondaryInk)
            }
            .foregroundStyle(theme.signal(content.level))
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
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: content.symbol).font(theme.symbolFont)
                    Text(content.word.uppercased()).font(theme.capsWordFont).tracking(theme.capsTracking)
                }
                .foregroundStyle(theme.signal(content.level))
                .fixedSize()
                Text(content.title).font(theme.titleFont).foregroundStyle(theme.ink).lineLimit(1).layoutPriority(1)
                if !expanded {  // open, the meta line has its own line below
                    Text(content.meta).font(theme.bodyFont).foregroundStyle(theme.secondaryInk).lineLimit(1)
                }
                Spacer(minLength: 0)
                badge(theme.secondaryInk)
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
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    // Inside Text: a bare Image tints with the window's appearance (white in light mode).
                    Text(Image(systemName: content.symbol)).font(theme.symbolFont)
                    Text(content.word).font(theme.wordFont)
                }
                .foregroundStyle(signal)
                .fixedSize()
                Text(content.title).font(theme.titleFont).foregroundStyle(theme.darkInk).lineLimit(1).layoutPriority(1)
                if !expanded {
                    Text(content.meta).font(theme.bodyFont).foregroundStyle(theme.darkSecondaryInk).lineLimit(1)
                }
                Spacer(minLength: 0)
                badge(theme.darkSecondaryInk)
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
        PopupCard(shape: shape, label: content.accessibilityLabel, actions: content.actions, hovering: $hovering,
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
