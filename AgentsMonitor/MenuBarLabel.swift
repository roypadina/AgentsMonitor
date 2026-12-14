import SwiftUI
import AppKit
import AgentsMonitorKit

/// The menu bar label: one mark per account (a single composite image), then one number for one account and any
/// extras as text.
///
/// Two children, deliberately: a `MenuBarExtra` label renders at most one image and one text —
/// verified on screen, where a `ForEach` of per-account groups silently collapsed to the first
/// image and first text. So every mark (and the optional glyph before the number) goes into one image.
/// No tooltip on the status item (it sticks on macOS 27): the state is in the accessibility label.
@MainActor
struct MenuBarLabel: View {
    var body: some View {
        let store = AppStore.shared
        let model = store.menuBarModel
        let look = store.settings.look
        let text = model.text
        HStack(spacing: 4) {
            if let image = UsageMarks.image(model, look: look) {
                Image(nsImage: image)
            } else if text.isEmpty {
                Image(systemName: "gauge")   // never leave the item invisible/unclickable
            }
            if !text.isEmpty {
                Text(text)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(UsageMarks.spoken(model, look: look))
    }
}

/// Draws the menu-bar marks (Settings › Appearance › Menu bar).
enum UsageMarks {
    /// Mark colour by percent. Not a template image: a template would flatten the colours to one mask.
    static func color(_ percent: Int, severity: Severity = .normal, look: Look) -> NSColor {
        let level = look.level(percent, severity: severity)
        switch look.markColor {
        case .gradient:
            let fraction = min(max(Double(percent) / 100, 0), 1)
            return NSColor(hue: 0.33 * (1 - fraction), saturation: 0.95, brightness: 0.9, alpha: 1)
        case .steps:
            return [NSColor.systemGreen, .systemOrange, .systemRed][level]
        case .mono:
            return [NSColor.secondaryLabelColor, .systemOrange, .systemRed][level]
        }
    }

    /// nil when there are no marks and no glyph. Drawn lazily, so the label colour (track, glyph) follows the menu bar.
    static func image(_ model: AppStore.MenuBarModel, look: Look) -> NSImage? {
        let glyph: String? = look.numberGlyph ? model.number.flatMap { [nil, "exclamationmark.triangle.fill", "nosign"][look.level($0)] } : nil
        guard !model.marks.isEmpty || glyph != nil else { return nil }
        let size = CGFloat(look.markSize), gap = CGFloat(look.markGap)
        let height = max(size * (look.markStyle == .bar ? 1.4 : 1), 12) + 4
        // Layout pass: x and width per mark (a bar is narrower than tall; the followed mark may be larger).
        var x: CGFloat = 0
        var frames: [CGRect] = []
        for (index, mark) in model.marks.enumerated() {
            if look.markProviderGap, index > 0, model.marks[index - 1].provider != mark.provider { x += gap * 2 }
            let scale: CGFloat = mark.followed && look.markFollowed == .larger ? 1.25 : 1
            let w = (look.markStyle == .bar ? size * 0.65 : size) * scale
            let h = (look.markStyle == .bar ? size * 1.4 : size) * scale
            frames.append(CGRect(x: x, y: (height - h) / 2, width: w, height: h))
            x += w + gap
        }
        let glyphWidth: CGFloat = glyph == nil ? 0 : 13
        let width = max(x - (model.marks.isEmpty ? 0 : gap), 0) + (glyph == nil ? 0 : (model.marks.isEmpty ? 0 : gap) + glyphWidth)
        let image = NSImage(size: NSSize(width: max(width, 1), height: height), flipped: false) { _ in
            for (mark, box) in zip(model.marks, frames) { draw(mark, in: box, look: look) }
            if let glyph, let symbol = NSImage(systemSymbolName: glyph, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [.labelColor]))) {
                let s = symbol.size
                symbol.draw(in: NSRect(x: width - glyphWidth + (glyphWidth - s.width) / 2, y: (height - s.height) / 2, width: s.width, height: s.height))
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = spoken(model, look: look)
        return image
    }

    private static func draw(_ mark: AppStore.MenuBarMark, in box: CGRect, look: Look) {
        let fill = color(mark.percent, severity: mark.severity, look: look)
        let blocked = look.level(mark.percent, severity: mark.severity) == 2
        let track = NSColor.labelColor.withAlphaComponent(0.28)
        switch look.markStyle {
        case .bar:
            let radius = box.width * 0.3
            track.setFill()
            NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius).fill()
            let h = blocked ? box.height : max(1.5, box.height * CGFloat(min(mark.percent, 100)) / 100)
            fill.setFill()
            NSBezierPath(roundedRect: CGRect(x: box.minX, y: box.minY, width: box.width, height: h), xRadius: radius, yRadius: radius).fill()
        case .ring:
            let line = max(1.6, box.width * 0.2)
            let ring = box.insetBy(dx: line / 2, dy: line / 2)
            track.setStroke()
            let back = NSBezierPath(ovalIn: ring); back.lineWidth = line; back.stroke()
            let arc = NSBezierPath()
            arc.appendArc(withCenter: CGPoint(x: ring.midX, y: ring.midY), radius: ring.width / 2,
                          startAngle: 90, endAngle: 90 - 360 * CGFloat(max(min(mark.percent, 100), 4)) / 100, clockwise: true)
            arc.lineWidth = line
            fill.setStroke(); arc.stroke()
        case .dot, .square:
            let path = look.markStyle == .dot ? NSBezierPath(ovalIn: box.insetBy(dx: 0.5, dy: 0.5))
                : NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: box.width * 0.28, yRadius: box.width * 0.28)
            if blocked && look.markBlocked == .hollow {
                let inner = look.markStyle == .dot ? NSBezierPath(ovalIn: box.insetBy(dx: 1.25, dy: 1.25))
                    : NSBezierPath(roundedRect: box.insetBy(dx: 1.25, dy: 1.25), xRadius: box.width * 0.25, yRadius: box.width * 0.25)
                inner.lineWidth = 1.5
                fill.setStroke(); inner.stroke()
            } else {
                fill.setFill(); path.fill()
            }
        }
        if blocked && look.markBlocked == .slash {
            let slash = NSBezierPath()
            slash.move(to: CGPoint(x: box.minX + box.width * 0.15, y: box.minY + box.height * 0.15))
            slash.line(to: CGPoint(x: box.maxX - box.width * 0.15, y: box.maxY - box.height * 0.15))
            slash.lineWidth = 1.6
            slash.lineCapStyle = .round
            NSColor.windowBackgroundColor.setStroke(); slash.stroke()
        }
        if mark.followed {
            switch look.markFollowed {
            case .underline:
                let line = NSBezierPath()
                line.move(to: CGPoint(x: box.minX, y: 0.75)); line.line(to: CGPoint(x: box.maxX, y: 0.75))
                line.lineWidth = 1.5; line.lineCapStyle = .round
                NSColor.labelColor.setStroke(); line.stroke()
            case .outline:
                let ring = NSBezierPath(ovalIn: box.insetBy(dx: -1.5, dy: -1.5))
                ring.lineWidth = 1
                NSColor.labelColor.setStroke(); ring.stroke()
            case .none, .larger:
                break
            }
        }
    }

    /// "Agents Monitor: number 28% for claude2. royp 100%, limit reached; claudroy 16%" — state never by colour alone.
    static func spoken(_ model: AppStore.MenuBarModel, look: Look) -> String {
        var parts = ["Agents Monitor"]
        if let number = model.number {
            parts.append("\(number)%\(model.numberAccount.map { " for \($0)" } ?? "")\(level(number, look: look))")
        }
        if !model.marks.isEmpty {
            parts.append(model.marks.map { "\($0.name) \($0.percent)%\(level($0.percent, severity: $0.severity, look: look))" }.joined(separator: ", "))
        }
        if !model.extras.isEmpty { parts.append(model.extras.joined(separator: ", ")) }
        return parts.joined(separator: ". ")
    }

    private static func level(_ percent: Int, severity: Severity = .normal, look: Look) -> String {
        ["", ", warning", ", limit reached"][look.level(percent, severity: severity)]
    }
}
