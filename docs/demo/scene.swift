// Agents Monitor demo: the real PopoverView (All accounts, an account page, History span), ToastContent and UsageDot (AgentsMonitor/*.swift,
// compiled unchanged) over fake data, filled through the app's own AppStore.shared. Status text = AppStore.menuBarSegments; the toast alert
// comes out of the real AlertEngine. Nothing reads a credential or the Keychain and the app is never launched: the views are only drawn into bitmaps.
import AppKit
import SwiftUI
import AgentsMonitorKit

private let W = Demo.size.width, H = Demo.size.height
private let hr = 3600.0

// MARK: fake data (fixtures follow Scripts/render-screenshots/Sources/render/main.swift)

/// The app's view files call `Date()` themselves ("resets in", reset clock times, History's span): left alone, every render could differ by a
/// minute digit. This initializer shadows Foundation's for this module (a same-signature declaration in the current module wins) and returns
/// `pinned` while a view is being drawn.
private var pinned: Double?
extension Date {
    init() { self.init(timeIntervalSinceReferenceDate: pinned ?? CFAbsoluteTimeGetCurrent()) }
}

/// Fixtures hang off one anchor, the wall clock at launch: while a view is drawn its `Date()` is exactly `base`. (The Kit's own default-argument
/// `Date()`s stay real — "resets in", pace, extra usage per day — so every reset carries +30 s and its countdown's minute digit cannot flip; the
/// clock times on screen follow the render's own time, so two renders match only within the same minute.)
private let base = Date()

/// `warnAt`: where the provider grades "warning" (Anthropic sends 81 % as warning, Codex.swift:191 grades Codex from 75 %).
private func limit(_ kind: String, _ pct: Int, resetsIn: TimeInterval, model: String? = nil, window: TimeInterval? = nil, warnAt: Int = 80) -> LimitInfo {
    LimitInfo(kind: kind, group: nil, percent: pct, severity: pct >= 95 ? .critical : pct >= warnAt ? .warning : .normal,
              resetsAt: base.addingTimeInterval(resetsIn + 30), modelDisplayName: model, isActive: true, windowSeconds: window)
}

private let work = Account(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!, name: "Work",
                           kind: .local(configDirPath: "/Users/example/.claude"), provider: .claude)
private let personal = Account(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000A3")!, name: "Personal",
                               kind: .local(configDirPath: "/Users/example/.claude-personal"), provider: .claude)
private let codex = Account(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000A2")!, name: "Codex",
                            kind: .local(configDirPath: "/Users/example/.codex"), provider: .codex)

private func workSnap() -> UsageSnapshot {
    UsageSnapshot(limits: [limit("session", 64, resetsIn: 156 * 60), limit("weekly_all", 41, resetsIn: 96 * hr),
                           limit("weekly_scoped", 22, resetsIn: 96 * hr, model: "Fable")],
                  spend: SpendInfo(usedMinor: 21_240, limitMinor: 80_000, exponent: 2, currency: "USD", percent: 26, severity: .normal, enabled: true))
}
private func personalSnap() -> UsageSnapshot {
    UsageSnapshot(limits: [limit("session", 12, resetsIn: 246 * 60), limit("weekly_all", 93, resetsIn: 31 * hr),
                           limit("weekly_scoped", 84, resetsIn: 31 * hr, model: "Fable")], spend: nil)
}
private func codexSnap(_ session: Int) -> UsageSnapshot {
    UsageSnapshot(limits: [limit("session", session, resetsIn: 192 * 60, window: 5 * hr, warnAt: 75),
                           limit("weekly_all", 38, resetsIn: 120 * hr, window: 7 * 86400, warnAt: 75)], spend: nil)
}

/// 30 days of samples every 30 min up to `base` (render-screenshots' generator): session saw-tooth, weekly ramp, spend creep.
private func samples(for account: Account, snap: UsageSnapshot) -> [UsageSample] {
    func mod(_ a: Double, _ m: Double) -> Double { let r = a.truncatingRemainder(dividingBy: m); return r < 0 ? r + m : r }
    let step = 1800.0, n = Int(30 * 86400 / step)
    return (0...n).map { i in
        let age = Double(n - i) * step
        let limits: [LimitInfo] = snap.limits.map { l in
            let win = l.windowLength
            let elapsedNow = win - l.resetsAt!.timeIntervalSince(base)
            let x = mod(elapsedNow - age, win)
            let peak = min(97.0, Double(l.percent) * win / max(elapsedNow, 1800))
            let pct = l.kind == "session" ? min(peak, peak * x / win) : Double(l.percent) * min(x / max(elapsedNow, 1), 1.0)
            return LimitInfo(kind: l.kind, group: nil, percent: Int(pct), severity: .normal, resetsAt: nil,
                             modelDisplayName: l.modelDisplayName, isActive: true, windowSeconds: win)
        }
        let sp = snap.spend.map {
            SpendInfo(usedMinor: Int(Double($0.usedMinor) * (1 - age / (30 * 86400))), limitMinor: $0.limitMinor, exponent: 2,
                      currency: "USD", percent: 0, severity: .normal, enabled: true)
        }
        return UsageSample(account: account.id, snapshot: UsageSnapshot(limits: limits, spend: sp), at: base.addingTimeInterval(-age))
    }
}

/// OpenRouter keys: two pinned to the popover (the rest live on the More page). Caps carry no reset period, because the "resets daily in …"
/// countdown runs to the next UTC midnight from the wall clock and would change between renders.
private func key(_ name: String, _ tail: String, day: Double, week: Double, month: Double, limit: Double? = nil, left: Double? = nil) -> OpenRouterKeyUsage {
    OpenRouterKeyUsage(id: "hash-\(name)", name: name, label: "sk-or-v1-\(tail)...\(tail)", limit: limit, limitRemaining: left,
                       usage: month * 3, usageDaily: day, usageWeekly: week, usageMonthly: month)
}
private let keys = [
    key("prod-agent", "c3f", day: 3.2, week: 18.4, month: 61.1, limit: 100, left: 38.9),
    key("research", "9a1", day: 0.65, week: 2.1, month: 9.8),
    key("ci-runner", "77b", day: 0.41, week: 3.9, month: 14.02),
    key("eval-batch", "e5a", day: 12.5, week: 88.2, month: 240.75, limit: 300, left: 59.25),
]

@MainActor private func setCodex(_ session: Int) {
    AppStore.shared.states[codex.id] = .ok(codexSnap(session))
}

/// The store as the popover finds it: three accounts with 30 days of history, OpenRouter set up.
@MainActor private func freshFixtures() {
    let store = AppStore.shared
    store.accounts = [work, personal, codex]
    RenderHooks.tab = nil                                                  // the popover opens on All accounts
    RenderHooks.span = .day
    store.states[work.id] = .ok(workSnap())
    store.states[personal.id] = .ok(personalSnap())
    setCodex(74)
    for (account, snap) in [(work, workSnap()), (personal, personalSnap()), (codex, codexSnap(74))] {
        store.history[account.id] = samples(for: account, snap: snap)
    }
    store.openRouterKeys = keys.enumerated().map { i, k in
        OpenRouterKeyConfig(id: k.id, source: .managed, placement: i < 2 ? .popover : .more, lastName: k.name, lastLabel: k.label)
    }
    store.settings.openRouter.managementKeyConfigured = true
    store.openRouterState = .ok(OpenRouterSnapshot(keys: keys, balance: OpenRouterBalance(totalCredits: 100, totalUsage: 57.83)))
    store.lastRefresh = base                                               // footer: "Updated <the menu bar clock's time>"
}

// MARK: drawing a SwiftUI view into a bitmap the way a window would (AppKit controls included), transparent, at the kit's pixel scale

private final class ActiveWindow: NSWindow {  // controls draw their grey "inactive" look in a window that is not key; claim to be key
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

@MainActor private func capture<V: View>(_ view: V, width: CGFloat, at: Date? = nil) -> CGImage {
    pinned = (at ?? base).timeIntervalSinceReferenceDate; defer { pinned = nil }
    func settle(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceReferenceDate: CFAbsoluteTimeGetCurrent() + seconds)) }  // real time, not the pinned one
    let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark).environment(\.controlActiveState, .key))
    let w = ActiveWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .darkAqua)
    w.isOpaque = false; w.backgroundColor = .clear
    w.contentView = host
    host.frame = CGRect(x: 0, y: 0, width: width, height: 100)
    settle(0.3)
    host.layoutSubtreeIfNeeded()
    let size = CGSize(width: width, height: host.fittingSize.height)
    w.setContentSize(size); host.frame = CGRect(origin: .zero, size: size)
    settle(0.4)
    host.layoutSubtreeIfNeeded()
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((size.width * Demo.scale).rounded()), pixelsHigh: Int((size.height * Demo.scale).rounded()),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    host.cacheDisplay(in: host.bounds, to: rep)
    return rep.cgImage!
}

private func context(_ w: Int, _ h: Int) -> CGContext {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    return c
}

// MARK: click targets: where two captures that differ only in one control differ (points, y-down, popover-local)

/// The pixel rows (in points) where `a` and `b` differ, as runs separated by at least 4 pt of equal rows; with each run's x extent.
private func differences(_ a: CGImage, _ b: CGImage) -> [CGRect] {
    let w = min(a.width, b.width), h = min(a.height, b.height)
    let ca = context(w, h), cb = context(w, h)
    ca.draw(a, in: CGRect(x: 0, y: h - a.height, width: a.width, height: a.height))   // top-aligned: CG draws y-up
    cb.draw(b, in: CGRect(x: 0, y: h - b.height, width: b.width, height: b.height))
    let pa = ca.data!.assumingMemoryBound(to: UInt8.self), pb = cb.data!.assumingMemoryBound(to: UInt8.self), bpr = ca.bytesPerRow
    var runs: [CGRect] = [], current: (y0: Int, y1: Int, x0: Int, x1: Int)?
    let gap = Int(4 * Demo.scale)
    for row in 0..<h {   // CG memory is top row first
        var x0 = Int.max, x1 = -1
        for x in 0..<w {
            let i = row * bpr + x * 4
            if abs(Int(pa[i]) - Int(pb[i])) + abs(Int(pa[i + 1]) - Int(pb[i + 1])) + abs(Int(pa[i + 2]) - Int(pb[i + 2])) > 24 { x0 = min(x0, x); x1 = x }
        }
        guard x1 >= 0 else { continue }
        if var c = current, row - c.y1 <= gap { c.y1 = row; c.x0 = min(c.x0, x0); c.x1 = max(c.x1, x1); current = c; continue }
        if let c = current { runs.append(CGRect(x: c.x0, y: c.y0, width: c.x1 - c.x0 + 1, height: c.y1 - c.y0 + 1)) }
        current = (row, row, x0, x1)
    }
    if let c = current { runs.append(CGRect(x: c.x0, y: c.y0, width: c.x1 - c.x0 + 1, height: c.y1 - c.y0 + 1)) }
    let s = 1 / Demo.scale
    return runs.map { CGRect(x: $0.minX * s, y: $0.minY * s, width: $0.width * s, height: $0.height * s) }
}

// MARK: status item (MenuBarLabel.swift: usage dots, then the segments' text)

@MainActor private struct StatusLook {
    let dots: CGImage, dotsSize: CGSize, item: StatusItem
    init() {
        let segments = AppStore.shared.menuBarSegments
        let shown = segments.filter(\.showDot)
        let text = segments.compactMap { s -> String? in                       // MenuBarLabel.swift:19-22
            let parts = [s.tag, s.text.isEmpty ? nil : s.text].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }.joined(separator: " · ")
        let image = UsageDot.composite(percents: shown.map(\.dotPercent), diameter: text.isEmpty ? 11 : 9)   // MenuBarLabel.swift:25
        dotsSize = image.size
        let c = context(Int((image.size.width * Demo.scale).rounded(.up)), Int((image.size.height * Demo.scale).rounded(.up)))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        image.draw(in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
        NSGraphicsContext.restoreGraphicsState()
        dots = c.makeImage()!
        // The kit's bar takes one symbol/text item: reserve a blank slot for the dots (+ the HStack's 4 pt gap) and draw the real dots in it.
        let space = NSAttributedString(string: " ", attributes: [.font: NSFont.systemFont(ofSize: 13)]).size().width
        item = StatusItem(text: String(repeating: " ", count: Int(((image.size.width + 4) / space).rounded())) + text)
    }
}

// MARK: scenes

@MainActor func agentsMonitorScenes() -> [Scene] {
    let store = AppStore.shared
    freshFixtures()

    // status item before / after the 80 % poll
    let look74 = StatusLook()
    setCodex(80)
    let look80 = StatusLook()
    var engine = AlertEngine()                                             // the real engine: 74 % raises nothing, 80 % crosses the default warning threshold
    setCodex(74)
    _ = engine.evaluate(account: codex, state: store.states[codex.id]!)
    setCodex(80)
    let alert = engine.evaluate(account: codex, state: store.states[codex.id]!).first!
    setCodex(74)
    let atPoll = base.addingTimeInterval(5 * 60)                            // the next poll, 5 min on: the Meter prints the reset as a clock time
    let toast = capture(ToastContent(alert: alert), width: 360, at: atPoll)

    // The popover's pages: All accounts, the Work account's page (a click on its row) with History on Day, then on Week.
    freshFixtures()
    RenderHooks.still = true                                               // pills, bars and graphs drawn filled, not caught mid-animation
    let all = capture(PopoverView(), width: 400)
    RenderHooks.tab = work.id
    let page = capture(PopoverView(), width: 400)
    RenderHooks.span = .week
    let pageWeek = capture(PopoverView(), width: 400)
    RenderHooks.span = .day
    RenderHooks.tab = nil
    // Targets: the Work row (its pills change when its numbers do), the History span picker (the first band where Day and Week differ).
    store.states[work.id] = .ok(UsageSnapshot(limits: [limit("session", 5, resetsIn: 156 * 60), limit("weekly_all", 95, resetsIn: 96 * hr),
                                                         limit("weekly_scoped", 70, resetsIn: 96 * hr, model: "Fable")], spend: workSnap().spend))
    let allChanged = capture(PopoverView(), width: 400)
    store.states[work.id] = .ok(workSnap())
    let workBand = differences(all, allChanged).first!
    let spanBand = differences(page, pageWeek).first!
    FileHandle.standardError.write("popover: all \(CGFloat(all.height) / Demo.scale) pt, page \(CGFloat(page.height) / Demo.scale) pt, week \(CGFloat(pageWeek.height) / Demo.scale) pt; work row \(workBand); span picker \(spanBand)\n".data(using: .utf8)!)

    func bar(_ look: StatusLook, clock: String, pressed: Bool = false) -> (Canvas, CGRect) {
        let c = Canvas()
        let frame = c.menuBar(app: look.item, appActive: pressed, clock: clock)
        c.draw(look.dots, in: CGRect(x: frame.minX + 8, y: (Demo.barHeight - look.dotsSize.height) / 2, width: look.dotsSize.width, height: look.dotsSize.height))
        return (c, frame)
    }
    let clockFormat = DateFormatter()                                      // the menu bar clock in Demo.clock's form ("Thu Oct 30 9:41 AM") at `base`
    clockFormat.locale = Locale(identifier: "en_US"); clockFormat.dateFormat = "EEE MMM d h:mm a"
    let clockNow = clockFormat.string(from: base), clockPoll = clockFormat.string(from: atPoll)
    let item = bar(look74, clock: clockNow).1
    let itemCenter = CGPoint(x: item.midX, y: Demo.barHeight / 2)
    let popOrigin = CGPoint(x: min(item.midX - 200, W - 400 - 8), y: Demo.barHeight + 6)
    let panelRadius: CGFloat = 16
    func at(_ p: CGPoint) -> CGPoint { CGPoint(x: popOrigin.x + p.x, y: popOrigin.y + p.y) }
    let workRow = at(CGPoint(x: 60, y: workBand.midY))                     // on the account's name: the whole row is its button (AccountPillRow)
    let weekSegment = at(CGPoint(x: spanBand.minX + spanBand.width * 0.75, y: spanBand.midY))  // Day | Week | Month: the band spans Day + Week
    let title = at(CGPoint(x: 12 + 22, y: 8 + 10))                         // PopoverView.titleRow: the account menu's label, 12 pt inset, 8 pt top

    // The title row's account menu, typed out: PopoverView.swift:86 "All accounts", a divider, PopoverView.swift:90 "<name> — <menuDetail>"
    // (PopoverView.swift:139: the fullest limit), the open account checked.
    let menuRows: [MenuMock.Row] = [.item("All accounts"), .separator, .item("Work — 64%", symbol: "checkmark"),
                                    .item("Personal — 93%"), .item("Codex — 74%")]
    let menuOrigin = at(CGPoint(x: 6, y: 30))
    let menuImage = MenuMock.render(menuRows, highlight: nil)!
    let menuHover = MenuMock.render(menuRows, highlight: 0)!
    let allRow = CGPoint(x: menuOrigin.x + 50, y: menuOrigin.y + MenuMock.frames(menuRows)[0].midY)
    let toastOrigin = CGPoint(x: W - 12 - 360, y: Demo.barHeight + 12)                      // ToastPanel.frame(forIndex:): 12 pt margin, top right

    // 1. the status item: one dot per account, then the numbers (MenuBarLabel)
    let s1 = Scene(name: "menu bar", duration: 1.6, caption: "Every account's usage sits in the menu bar") { _ in
        bar(look74, clock: clockNow).0.image
    }

    // 2. a click opens the popover on All accounts: a row of fill pills per account, then the OpenRouter row and its pinned keys
    let path2 = CursorPath(start: CGPoint(x: W * 0.74, y: H * 0.44), moves: [.init(t0: 0.10, t1: 0.60, to: itemCenter)], clicks: [0.75])
    let s2 = Scene(name: "popover", duration: 2.2, caption: "A row of pills per account") { t in
        let open = t >= 0.75
        let (c, _) = bar(look74, clock: clockNow, pressed: open)
        if open { c.panel(all, at: popOrigin, radius: panelRadius, alpha: CGFloat(ramp(t, 0.75, 0.87))) }
        let click = path2.click(t)
        c.cursor(at: path2.position(t), alpha: CGFloat(ramp(t, 0.0, 0.25)), press: click.press, pulse: click.pulse)
        return c.image
    }

    // 3. a click on the Work row opens its page: limits with reset times and pace, History, extra usage per day
    let path3 = CursorPath(start: itemCenter, moves: [.init(t0: 0.10, t1: 0.70, to: workRow)], clicks: [0.85])
    let s3 = Scene(name: "page", duration: 2.2, caption: "Click an account for its own page") { t in
        let (c, _) = bar(look74, clock: clockNow, pressed: true)
        c.panel(t >= 0.85 ? page : all, at: popOrigin, radius: panelRadius)
        let click = path3.click(t)
        c.cursor(at: path3.position(t), press: click.press, pulse: click.pulse)
        return c.image
    }

    // 4. Week in the History span picker redraws the graphs over seven days
    let path4 = CursorPath(start: workRow, moves: [.init(t0: 0.10, t1: 0.65, to: weekSegment)], clicks: [0.80])
    let s4 = Scene(name: "span", duration: 2.0, caption: "History over a day, week or month") { t in
        let (c, _) = bar(look74, clock: clockNow, pressed: true)
        c.panel(t >= 0.80 ? pageWeek : page, at: popOrigin, radius: panelRadius)
        let click = path4.click(t)
        c.cursor(at: path4.position(t), press: click.press, pulse: click.pulse)
        return c.image
    }

    // 5. the account menu at the top: All accounts goes back to every account (the page keeps its span; All has no graphs)
    let path5 = CursorPath(start: weekSegment, moves: [.init(t0: 0.05, t1: 0.40, to: title), .init(t0: 0.70, t1: 1.05, to: allRow)],
                           clicks: [0.50, 1.20])
    let s5 = Scene(name: "back", duration: 2.6, caption: "Pick any account, or all, at the top") { t in
        let (c, _) = bar(look74, clock: clockNow, pressed: true)
        c.panel(t >= 1.20 ? all : pageWeek, at: popOrigin, radius: panelRadius)
        if t >= 0.50 && t < 1.20 {                                         // NSMenu: opens on the click, the row under the pointer highlighted
            let hover = t >= 1.05
            c.panel(hover ? menuHover : menuImage, at: menuOrigin, radius: MenuMock.radius)
        }
        let click = path5.click(t)
        c.cursor(at: path5.position(t), alpha: CGFloat(1 - ramp(t, 2.0, 2.3)), press: click.press, pulse: click.pulse)
        return c.image
    }

    // 6. a click elsewhere closes the popover at once; the next poll sees Codex at 80 %: dot + number change, the toast slides in
    let path6 = CursorPath(start: allRow, moves: [.init(t0: 0.05, t1: 0.40, to: CGPoint(x: W * 0.30, y: H * 0.62))], clicks: [0.50])
    let pollAt = 0.85, toastAt = 0.95
    let s6 = Scene(name: "toast", duration: 2.4, caption: "Warns near the limit: toast, notification, phone push") { t in
        let polled = t >= pollAt
        let closing = 1 - ramp(t, 0.50, 0.62)
        let (c, _) = polled ? bar(look80, clock: clockPoll) : bar(look74, clock: clockNow, pressed: closing > 0)
        if closing > 0 { c.panel(all, at: popOrigin, radius: panelRadius, alpha: CGFloat(closing)) }
        if t >= toastAt {  // ToastPanel.show: 0.25 s slide in from the right (width + margin) while fading in
            let k = ease((t - toastAt) / 0.25)
            c.panel(toast, at: CGPoint(x: toastOrigin.x + (360 + 12) * (1 - k), y: toastOrigin.y), radius: 10, alpha: CGFloat(k))
        }
        let click = path6.click(t)
        c.cursor(at: path6.position(t), alpha: CGFloat(ramp(t, 0.0, 0.2) * (1 - ramp(t, 0.65, 0.9))), press: click.press, pulse: click.pulse)
        return c.image
    }
    return [s1, s2, s3, s4, s5, s6]
}

@main struct AgentsMonitorDemo {
    @MainActor static func main() {
        _ = NSApplication.shared
        Demo.run(scenes: agentsMonitorScenes())
    }
}
