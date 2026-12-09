import AppKit
import SwiftUI
import AgentsMonitorKit

/// Toast geometry per style (Settings › Alert Style). Capsule and Island keep a fixed, always-expanded panel
/// frame plus a transparent inset for their own shadow; the shape opens inside it. The window server passes
/// clicks through fully transparent pixels only, so nothing may paint in the expanded-only area while collapsed.
extension AlertStyle {
    var expanded: CGSize {
        switch self {
        case .hairline: CGSize(width: 360, height: 96)
        case .capsule: CGSize(width: 360, height: 88)
        case .island: CGSize(width: 360, height: 84)
        }
    }

    var collapsed: CGSize? {
        switch self {
        case .hairline: nil
        case .capsule: CGSize(width: 360, height: 40)
        case .island: CGSize(width: 360, height: 36)
        }
    }

    var inset: CGFloat { collapsed == nil ? 0 : 28 }  // sides and bottom; the top edge stays put
    var panelSize: CGSize { CGSize(width: expanded.width + 2 * inset, height: expanded.height + inset) }
    var name: String { rawValue.capitalized }
}

/// Symbol + word for each level: the state never rests on colour alone.
extension AlertLevel {
    var symbol: String { self == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill" }
    var word: String { self == .critical ? "Critical" : "Warning" }
    var hue: Color { self == .critical ? Theme.critical : Theme.warning }
}

/// One alert toast in one of the three styles. No buttons and no keys: a click closes it, pointing at it
/// keeps it on screen and opens a Capsule or Island.
struct ToastContent: View {
    let alert: AgentsMonitorKit.Alert
    var style: AlertStyle? = nil          // nil = the level's default (guide pictures, demo: never the user's settings)
    var forceExpanded = false             // renders only
    var onHover: (Bool) -> Void = { _ in }
    var onClick: () -> Void = {}

    @State private var hovering = false
    @State private var hoverGeneration = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.self) private var environment

    var resolved: AlertStyle { style ?? AlertCase(alert.level).defaultStyle }
    private var expanded: Bool { forceExpanded || hovering }
    private var opaque: Bool { contrast == .increased || reduceTransparency }
    /// `.secondary` misses 4.5:1 on the light glass.
    private let bodyColor = Color.primary.opacity(0.72)

    var body: some View {
        switch resolved {
        case .hairline: hairline
        case .capsule: capsule
        case .island: island
        }
    }

    /// The toast in its panel frame: top-aligned and centred in the transparent inset.
    func inPanel() -> some View {
        frame(width: resolved.panelSize.width, height: resolved.panelSize.height, alignment: .top)
    }

    /// In a VStack (Guide pictures, review renders), laid out at the card's own size. Live, the panel cuts the
    /// shadow at the card's top edge; here it fades out over the 8 pt gap, so it never darkens the toast above.
    func inStack() -> some View {
        let size = forceExpanded ? resolved.expanded : (resolved.collapsed ?? resolved.expanded)
        return inPanel()
            .mask(alignment: .top) {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
                    Rectangle()
                }
                .padding(.top, -8)
            }
            .frame(width: size.width, height: size.height, alignment: .top)
    }

    // MARK: Hairline

    private var hairline: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: alert.level.symbol).font(.system(size: 11, weight: .semibold))
                Text(alert.level.word).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(alert.level.hue)
            Text(alert.title).font(.system(size: 14, weight: .medium)).lineLimit(1).padding(.top, 5)
            Text(alert.body).font(.system(size: 12)).foregroundStyle(bodyColor).lineLimit(2).padding(.top, 2)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(width: resolved.expanded.width, height: resolved.expanded.height, alignment: .leading)  // centred: no dead band under a 1-line body
        .background(surface(shape))
        .clipShape(shape)
        .modifier(card(shape))
    }

    // MARK: Capsule

    private var capsule: some View {
        let size = expanded ? resolved.expanded : resolved.collapsed!
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: alert.level.symbol).font(.system(size: 13, weight: .semibold))
                    Text(alert.level.word.uppercased()).font(.system(size: 11, weight: .semibold, design: .rounded)).tracking(0.9)
                }
                .foregroundStyle(alert.level.hue)
                .fixedSize()
                Text(alert.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).layoutPriority(1)
                if !expanded {  // open, the body has its own line below
                    Text(alert.body).font(.system(size: 12)).foregroundStyle(bodyColor).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 40)
            if expanded {
                Text(alert.body).font(.system(size: 12)).foregroundStyle(bodyColor).lineLimit(2)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(surface(shape))
        .clipShape(shape)
        .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
        .modifier(card(shape))
        .animation(reduceMotion ? nil : .spring(duration: 0.3), value: expanded)
    }

    // MARK: Island

    private var island: some View {
        let size = expanded ? resolved.expanded : resolved.collapsed!
        let radius: CGFloat = expanded ? 18 : 16
        let shape = UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: radius,
                                           bottomTrailingRadius: radius, topTrailingRadius: 0, style: .continuous)
        // SF Symbols tint with the window's appearance, not the view's dark override: resolve the hue as dark.
        var dark = environment
        dark.colorScheme = .dark
        let signal = Color(alert.level.hue.resolve(in: dark))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    // Inside Text: a bare Image tints with the window's appearance (white in light mode).
                    Text(Image(systemName: alert.level.symbol)).font(.system(size: 13, weight: .semibold))
                    Text(alert.level.word).font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(signal)
                .fixedSize()
                Text(alert.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(1).layoutPriority(1)
                if !expanded {
                    Text(alert.body).font(.system(size: 12)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 36)
            if expanded {
                Text(alert.body).font(.system(size: 12)).foregroundStyle(.white.opacity(0.72)).lineLimit(2)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 18)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(shape.fill(Color.black))
        .clipShape(shape)
        .overlay {
            if contrast == .increased { shape.strokeBorder(Color.white, lineWidth: 2) }
        }
        .shadow(color: .black.opacity(0.45), radius: 14, y: 8)
        // Always dark, set in the view (not panel.appearance) so offscreen renders match too.
        .environment(\.colorScheme, .dark)
        .modifier(card(shape))
        .animation(reduceMotion ? nil : .spring(duration: 0.3), value: expanded)
    }

    // MARK: Shared

    /// Glass surface (Theme.ink over material) with a neutral 1 pt edge, never the alert hue; opaque with a
    /// 2 pt edge under Increase Contrast or Reduce Transparency.
    private func surface<S: InsettableShape>(_ shape: S) -> some View {
        ZStack {
            if opaque {
                shape.fill(Color(nsColor: .windowBackgroundColor))
            } else {
                shape.fill(.regularMaterial)
                shape.fill(Theme.ink)
            }
        }
        .overlay(shape.strokeBorder(opaque ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.primary.opacity(0.12)),
                                    lineWidth: opaque ? 2 : Theme.strokeWidth))
    }

    private func card<S: Shape>(_ shape: S) -> ToastCard<S> {
        ToastCard(shape: shape, label: "\(alert.level.word): \(alert.title), \(alert.body)", hovering: $hovering,
                  generation: $hoverGeneration, onHover: onHover, onClick: onClick)
    }
}

/// Click closes; hover keeps the toast up and opens a compact style. Hover ends 0.3 s after the pointer
/// leaves, so a pass across the edge doesn't flicker it. One VoiceOver element with a close action.
private struct ToastCard<S: Shape>: ViewModifier {
    let shape: S
    let label: String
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
    }
}
