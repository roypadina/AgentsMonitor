import AppKit
import SwiftUI
import AgentsMonitorKit
import PadinaDesignSystem

// Sources/render/*.swift (except this file) are symlinks to the app's views.
// `render guide`: only the Guide and What's New pages, light and dark, into $RENDER_GUIDE (default $TMPDIR/guide-renders/AgentsMonitor).
// `render styles`: every toast style × case, the group block, Settings › Alert Style and the alert-style Guide pages,
// into build/popup-styles (gitignored) with an index.html. Run from the repo root.
// `render feedback`: the feedback card, the report form (bug, feature, sent, failed) and Settings › General with the Usage Data
// switch, light and dark, into build/feedback (gitignored).
// `render resets`: the All accounts popover with reset times, light and dark, into build/reset-times (gitignored).
// `render redesign`: the 1.23 cards popover, menu bar, API graph and Settings › Appearance, into build/redesign (gitignored).
// `render accounts`: Settings › Accounts (both login kinds), Add Claude Account and Sign in again, into build/accounts (gitignored).
// `render account-files <folder>`: the account export and import sheets, light and dark.
// `render keys`: the API key cards (Anthropic API, OpenRouter), closed and open, into build/keys (gitignored).
// `render scenes <folder>`: the Windows twin's reference pictures from vectors/scenes.json (Scenes.swift, vectors/scenes.md).
// `render live`: real toasts on screen from a fixed script (Live.swift); runs until killed.
if CommandLine.arguments.dropFirst().first == "live" { MainActor.assumeIsolated { runLive() } }
let copyOnly = CommandLine.arguments.dropFirst().first == "copy-for-agent"
let guideOnly = CommandLine.arguments.dropFirst().first == "guide"
let stylesOnly = CommandLine.arguments.dropFirst().first == "styles"
let feedbackOnly = CommandLine.arguments.dropFirst().first == "feedback"
let resetsOnly = CommandLine.arguments.dropFirst().first == "resets"
let redesignOnly = CommandLine.arguments.dropFirst().first == "redesign"
let keysOnly = CommandLine.arguments.dropFirst().first == "keys"
let emptyOnly = CommandLine.arguments.dropFirst().first == "emptypopover"
let providersOnly = CommandLine.arguments.dropFirst().first == "providers"
if CommandLine.arguments.dropFirst().first == "settingsdump" { _ = NSApplication.shared; MainActor.assumeIsolated { dumpSettings(to: CommandLine.arguments[2]) }; exit(0) }
let settingsOnly = CommandLine.arguments.dropFirst().first == "settings"
let accountsOnly = CommandLine.arguments.dropFirst().first == "accounts"
let scenesOnly = CommandLine.arguments.dropFirst().first == "scenes"
let accountFilesOnly = CommandLine.arguments.dropFirst().first == "account-files"
let outDir = URL(fileURLWithPath: scenesOnly || accountFilesOnly || copyOnly ? CommandLine.arguments[2] : guideOnly
    ? ProcessInfo.processInfo.environment["RENDER_GUIDE"] ?? NSTemporaryDirectory() + "guide-renders/AgentsMonitor"
    : stylesOnly ? "build/popup-styles" : feedbackOnly ? "build/feedback" : resetsOnly ? "build/reset-times" : redesignOnly ? "build/redesign" : keysOnly ? "build/keys" : emptyOnly ? "build/empty-popover" : accountsOnly ? "build/accounts" : providersOnly ? "build/providers" : settingsOnly ? ProcessInfo.processInfo.environment["RENDER_SETTINGS"] ?? "build/settings" : CommandLine.arguments.dropFirst().first ?? "docs/screenshots")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
_ = NSApplication.shared
// A renderer has no app icon: the pop-up tag shows Agents Monitor's.
MainActor.assumeIsolated { PDApp.icon = NSImage(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../AgentsMonitor/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png")) }
MainActor.assumeIsolated { PDApp.name = "Agents Monitor" }

// Controls draw in their grey "inactive" look in a window that is not key; claim to be key (never shown).
final class ActiveWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

/// `backdrop: false` keeps the transparent pixels around a toast (click-through check, real panel look).
@discardableResult
@MainActor func render<V: View>(_ view: V, size: CGSize, name: String, dark: Bool = true, backdrop: Bool = true, front: Bool = false) -> NSBitmapImageRep {
    // RENDER_ONLY=popover,menubar: only the pictures whose name starts with one of these.
    if let only = ProcessInfo.processInfo.environment["RENDER_ONLY"], !only.split(separator: ",").contains(where: { name.hasPrefix($0) }) {
        return NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    }
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let host = NSHostingView(rootView:
        ZStack { if backdrop { Color(nsColor: .windowBackgroundColor) }; view }
            .environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.controlActiveState, .key))
    let window: NSWindow = front ? FrontWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        : ActiveWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
    window.appearance = appearance
    window.contentView = host
    host.frame = CGRect(origin: .zero, size: size)
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    host.layoutSubtreeIfNeeded()
    // height 0 = fit the content
    let size = size.height == 0 ? CGSize(width: size.width, height: host.fittingSize.height) : size
    window.setContentSize(size)
    host.frame = CGRect(origin: .zero, size: size)
    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    host.layoutSubtreeIfNeeded()
    let scale = 2
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    host.cacheDisplay(in: host.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: outDir.appendingPathComponent("\(name).png"))
    print("wrote \(name).png")
    return rep
}

@MainActor func guidePages(_ list: [GuidePage], _ prefix: String, labels: [GuidePageLabel]? = nil) {
    for (i, page) in list.enumerated() {
        let model = GuideModel(pages: list, labels: labels, isNews: prefix == "news")
        model.page = i
        render(GuideView(model: model, close: {}), size: CGSize(width: 560, height: 520), name: "\(prefix)-\(page.id)", dark: false)
        render(GuideView(model: model, close: {}), size: CGSize(width: 560, height: 520), name: "\(prefix)-\(page.id)-dark")
    }
}

if scenesOnly {
    MainActor.assumeIsolated { renderScenes() }
    exit(0)
}

if accountFilesOnly {
    try MainActor.assumeIsolated { try renderAccountFiles() }
    exit(0)
}

if guideOnly {
    MainActor.assumeIsolated {
        RenderHooks.still = true  // pills and graphs drawn filled, not caught mid-animation
        guidePages(GuideApp.tour, "tour")
        guidePages(GuideApp.news, "news", labels: GuideApp.news.map { GuidePageLabel(badge: GuideSchedule.badge($0, seen: "0").text) })
    }
    exit(0)
}

if copyOnly {
    MainActor.assumeIsolated { renderAlertCopies() }
    exit(0)
}

if stylesOnly {
    MainActor.assumeIsolated { renderStyles() }
    exit(0)
}

if resetsOnly {
    MainActor.assumeIsolated { renderResets() }
    exit(0)
}

if emptyOnly {
    MainActor.assumeIsolated { renderEmptyPopover(tag: CommandLine.arguments.dropFirst(2).first ?? "main") }
    exit(0)
}

if keysOnly {
    MainActor.assumeIsolated { renderKeys() }
    exit(0)
}

if settingsOnly {
    MainActor.assumeIsolated { renderSettings() }
    exit(0)
}

if accountsOnly {
    MainActor.assumeIsolated { renderAccounts() }
    exit(0)
}

if redesignOnly {
    MainActor.assumeIsolated { renderRedesign() }
    exit(0)
}
if providersOnly {
    MainActor.assumeIsolated { renderProviders() }
    exit(0)
}

if feedbackOnly {
    MainActor.assumeIsolated {
        let app = FeedbackApp(name: "Agents Monitor", slug: "agentsmonitor", repo: "roypadina/AgentsMonitor", compiledEndpoint: "http://127.0.0.1:8787",
                              diagnostics: { ["Accounts: 3 Claude, 1 Codex", "Alerts: on"] },
                              supporterNote: "Tipped on Ko-fi? Add your Ko-fi name and your request goes to the front of my queue.")
        UsageData.endpoint = { "http://127.0.0.1:8787" }
        for dark in [false, true] {
            let mode = dark ? "dark" : "light"
            render(FeedbackCardView(appName: "Agents Monitor", accent: Theme.feedback, onAccent: Theme.onSignal),
                   size: CGSize(width: 396, height: 250), name: "card-\(mode)", dark: dark)
            for kind in FeedbackKind.allCases {
                let model = FeedbackFormModel(app: app, kind: kind)
                if kind == .bug { model.title = "Menu bar shows 0% after wake"; model.details = "After the Mac wakes the numbers stay at 0% until I click Refresh." }
                render(FeedbackForm(model: model), size: CGSize(width: 500, height: 480), name: "form-\(kind.rawValue)-\(mode)", dark: dark)
            }
            let sent = FeedbackFormModel(app: app, kind: .bug)
            sent.phase = .sent(42, URL(string: "https://github.com/roypadina/AgentsMonitor/issues/42")!)
            render(FeedbackForm(model: sent), size: CGSize(width: 500, height: 220), name: "form-sent-\(mode)", dark: dark)
            let failed = FeedbackFormModel(app: app, kind: .bug)
            failed.title = "Crash on wake"; failed.details = "x"; failed.phase = .failed(.offline)
            render(FeedbackForm(model: failed), size: CGSize(width: 500, height: 480), name: "form-failed-\(mode)", dark: dark)
            render(GeneralTab().frame(width: SettingsWindow.paneWidth, height: 960), size: CGSize(width: SettingsWindow.paneWidth, height: 960), name: "settings-general-\(mode)", dark: dark)
        }
    }
    exit(0)
}

// MARK: fake data
let now = Date()
func limit(_ kind: String, _ pct: Int, resetsIn: TimeInterval, model: String? = nil, window: TimeInterval? = nil) -> LimitInfo {
    LimitInfo(kind: kind, group: nil, percent: pct,
              severity: pct >= 95 ? .critical : pct >= 80 ? .warning : .normal,
              resetsAt: now.addingTimeInterval(resetsIn), modelDisplayName: model, isActive: true, windowSeconds: window)
}
func spend(_ usedUSD: Int, _ limitUSD: Int) -> SpendInfo {
    let pct = usedUSD * 100 / limitUSD
    return SpendInfo(usedMinor: usedUSD * 100 + 40, limitMinor: limitUSD * 100, exponent: 2, currency: "USD",
                     percent: pct, severity: pct >= 95 ? .critical : pct >= 80 ? .warning : .normal, enabled: true)
}
let h = 3600.0
func claude(_ name: String, _ dir: String) -> Account { Account(name: name, kind: .local(configDirPath: dir), provider: .claude) }
let work = claude("Work", "/Users/example/.claude")
let personal = claude("Personal", "/Users/example/.claude-personal")
let side = claude("Side project", "/Users/example/.claude-side")
let gemini = Account(name: "Gemini", kind: .local(configDirPath: "/Users/example/.gemini/antigravity-cli"), provider: .gemini)
let codex = Account(name: "OpenAI", kind: .local(configDirPath: "/Users/example/.codex"), provider: .codex)

let snaps: [(Account, UsageSnapshot)] = [
    (work, UsageSnapshot(limits: [limit("session", 64, resetsIn: 2.6 * h), limit("weekly_all", 41, resetsIn: 96 * h),
                                  limit("weekly_scoped", 22, resetsIn: 96 * h, model: "Fable")], spend: spend(212, 800))),
    (personal, UsageSnapshot(limits: [limit("session", 12, resetsIn: 4.1 * h), limit("weekly_all", 93, resetsIn: 31 * h),
                                      limit("weekly_scoped", 84, resetsIn: 31 * h, model: "Fable")], spend: nil)),
    (side, UsageSnapshot(limits: [limit("session", 3, resetsIn: 4.8 * h), limit("weekly_all", 18, resetsIn: 140 * h),
                                  limit("weekly_scoped", 9, resetsIn: 140 * h, model: "Fable")], spend: nil)),
    (codex, { var s = UsageSnapshot(limits: [limit("session", 37, resetsIn: 3.2 * h, window: 5 * h), limit("weekly_all", 15, resetsIn: 120 * h, window: 7 * 86400)], spend: nil)
        s.plan = "team"; return s }()),
]

// 30 days of samples every 30 min: session saw-tooth, weekly ramp, spend creep.
func mod(_ a: Double, _ m: Double) -> Double { let r = a.truncatingRemainder(dividingBy: m); return r < 0 ? r + m : r }
func samples(for account: Account, snap: UsageSnapshot) -> [UsageSample] {
    let step = 1800.0
    let n = Int(30 * 86400 / step)
    return (0...n).map { i in
        let age = Double(n - i) * step
        let limits: [LimitInfo] = snap.limits.map { l in
            let win = l.windowLength
            let elapsedNow = win - l.resetsAt!.timeIntervalSince(now)
            let x = mod(elapsedNow - age, win)
            let peak = min(97.0, Double(l.percent) * win / max(elapsedNow, 1800))
            let pct = l.kind == "session" ? min(peak, peak * x / win * 1.0) : Double(l.percent) * min(x / max(elapsedNow, 1), 1.0)
            return LimitInfo(kind: l.kind, group: nil, percent: Int(pct), severity: .normal, resetsAt: nil,
                             modelDisplayName: l.modelDisplayName, isActive: true, windowSeconds: win)
        }
        let sp = snap.spend.map {
            SpendInfo(usedMinor: Int(Double($0.usedMinor) * (1 - age / (30 * 86400))), limitMinor: $0.limitMinor, exponent: 2,
                      currency: "USD", percent: 0, severity: .normal, enabled: true)
        }
        return UsageSample(account: account.id, snapshot: UsageSnapshot(limits: limits, spend: sp), at: now.addingTimeInterval(-age))
    }
}

MainActor.assumeIsolated {
    let store = AppStore.shared
    store.accounts = snaps.map(\.0)
    for (a, s) in snaps { store.states[a.id] = .ok(s); store.history[a.id] = samples(for: a, snap: s) }
    store.lastRefresh = now
    store.accountEmails[work.id] = "work@example.com"
    RenderHooks.still = true  // pills, bars and graphs drawn filled: an offscreen render would catch the fill-in
    // The Work account's page: limits with pace, History, extra usage per day.
    RenderHooks.expanded = [work.id]
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "graphs")
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover-account-light", dark: false)
    RenderHooks.expanded = [codex.id]
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover-account-codex")
    RenderHooks.expanded = []
    // One of each placement in the Show in pop-ups.
    store.accounts = zip(snaps.map(\.0), [Placement.menuBar, .popover, .more, .menuBar]).map { var a = $0; a.placement = $1; return a }
    renderSettingsWindow("Accounts", name: "settings-accounts", dark: true)

    // Compact popover: four Claude accounts (one with an expired login) and Codex, collapsed, then one expanded.
    let client = claude("Client", "/Users/example/.claude-client")
    store.accounts = [work, personal, client, side, codex, gemini]
    store.states[gemini.id] = .ok(UsageSnapshot(limits: [limit("session", 19, resetsIn: 2.2 * h), limit("weekly_all", 53, resetsIn: 90 * h),
                                                         limit("weekly_scoped", 31, resetsIn: 50 * h, model: "Claude and GPT")], spend: nil))
    store.states[client.id] = .needsReauth
    store.states[side.id] = .ok(UsageSnapshot(limits: [limit("session", 0, resetsIn: 4.8 * h), limit("weekly_all", 100, resetsIn: 2.6 * h),
                                                       limit("weekly_scoped", 36, resetsIn: 2.6 * h, model: "Fable")], spend: nil))
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover-compact")
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover-compact-light", dark: false)
    RenderHooks.expanded = [personal.id]  // a page with a limit past the warning line
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover-account-warning")
    RenderHooks.expanded = [client.id]
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover-account-error", dark: false)
    store.states[client.id] = .needsCredentialsRepaste
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover-account-expired")
    RenderHooks.expanded = []
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover-compact-expired")
    store.states[client.id] = .needsReauth

    // OpenRouter: two keys pinned to the popover, the rest on the More page (one failing, two hidden).
    func key(_ name: String, _ tail: String, day: Double, week: Double, month: Double,
             limit: Double? = nil, left: Double? = nil, reset: String? = nil, error: String? = nil) -> OpenRouterKeyUsage {
        OpenRouterKeyUsage(id: "hash-\(name)", name: name, label: "sk-or-v1-\(tail)...\(tail)", limit: limit, limitRemaining: left,
                           limitReset: reset, usage: month * 3, usageDaily: day, usageWeekly: week, usageMonthly: month, error: error)
    }
    let usages = [
        key("prod-agent", "c3f", day: 3.2, week: 18.4, month: 61.1, limit: 20, left: 8, reset: "daily"),
        key("research", "9a1", day: 0, week: 2.1, month: 9.8),
        key("ci-runner", "77b", day: 0.41, week: 3.9, month: 14.02, limit: 100, left: 100),
        key("staging", "4d2", day: 1.08, week: 1.08, month: 1.08),
        key("eval-batch", "e5a", day: 12.5, week: 88.2, month: 240.75, limit: 300, left: 59.25, reset: "monthly"),
        key("docs-bot", "0f9", day: 0.02, week: 0.31, month: 1.2),
        key("nightly-etl", "b18", day: 2.75, week: 19.6, month: 70.4),
        key("support-bot", "a70", day: 0.88, week: 5.12, month: 21.9),
        key("demo-app", "3c6", day: 0, week: 0, month: 0.5),
        key("load-test", "d41", day: 0, week: 41.0, month: 41.0, limit: 50, left: 9, reset: "weekly"),
        key("my-laptop", "e21", day: 0, week: 0, month: 0, error: "Key rejected — paste a new one in Settings"),
        key("playground", "71c", day: 0, week: 0, month: 0.1),
        key("old-scripts", "2b0", day: 0, week: 0, month: 0),
    ]
    store.openRouterKeys = usages.enumerated().map { index, usage in
        OpenRouterKeyConfig(id: usage.id, source: usage.error == nil ? .managed : .pasted,
                            placement: index == 0 ? .popover : index == 1 ? .menuBar : index >= 11 ? .hidden : .more,
                            lastName: usage.name, lastLabel: usage.label)
    }
    store.settings.openRouter.managementKeyConfigured = true
    store.openRouterState = .ok(OpenRouterSnapshot(keys: usages, balance: OpenRouterBalance(totalCredits: 100, totalUsage: 57.83)))
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover")
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover-openrouter-light", dark: false)
    var archive = claude("Archive", "/Users/example/.claude-archive")
    archive.placement = .more
    store.accounts.append(archive)
    store.states[archive.id] = .ok(snaps[2].1)
    render(MorePage(onBack: {}, onRepaste: { _ in }).background(AppLook.theme.window), size: CGSize(width: 500, height: 0), name: "popover-more")
    store.openRouterState = .stale(OpenRouterSnapshot(keys: usages, balance: OpenRouterBalance(totalCredits: 100, totalUsage: 57.83),
                                                      fetchedAt: now.addingTimeInterval(-720)),
                                   error: "Can't reach OpenRouter: timed out")
    render(MorePage(onBack: {}, onRepaste: { _ in }).background(AppLook.theme.window), size: CGSize(width: 500, height: 0), name: "more-page-stale", dark: false)
    store.openRouterState = .ok(OpenRouterSnapshot(keys: [], managementError: "Management key expired — paste a new one in Settings"))
    store.openRouterKeys = []
    store.accounts.removeLast()
    render(PopoverView(), size: CGSize(width: 500, height: 0), name: "popover-openrouter-error")
    render(MorePage(onBack: {}, onRepaste: { _ in }).background(AppLook.theme.window), size: CGSize(width: 500, height: 0), name: "more-page-empty")

    // Settings → OpenRouter, high enough for four keys (one pasted) and the four example rules, then the two sheets.
    let settingsKeys = [0, 1, 4, 10].map { usages[$0] }
    store.openRouterKeys = settingsKeys.enumerated().map { index, usage in
        OpenRouterKeyConfig(id: usage.id, source: usage.error == nil ? .managed : .pasted,
                            placement: index == 0 ? .popover : index == 1 ? .menuBar : .more,
                            lastName: usage.name, lastLabel: usage.label)
    }
    store.openRouterState = .ok(OpenRouterSnapshot(keys: settingsKeys, balance: OpenRouterBalance(totalCredits: 100, totalUsage: 57.83)))
    store.spendRules = [
        SpendRule(scope: .allKeys, window: .utcWeek, threshold: 20),
        SpendRule(scope: .eachKey, window: .lastHour, threshold: 5),
        SpendRule(kind: .capRemaining, scope: .key("hash-prod-agent"), unit: .percent, threshold: 10, level: .critical),
        SpendRule(kind: .balance, threshold: 10),
    ]
    renderSettingsWindow("OpenRouter", height: 780, name: "settings-openrouter", dark: true)
    renderSettingsWindow("OpenRouter", height: 780, name: "settings-openrouter-light", dark: false)
    render(AddOpenRouterKeySheet(), size: CGSize(width: 400, height: 0), name: "add-key-sheet")
    render(SpendRuleSheet(rule: SpendRule(scope: .allKeys, window: .utcWeek, threshold: 20), isNew: true),
           size: CGSize(width: 440, height: 0), name: "spend-rule")
    render(SpendRuleSheet(rule: store.spendRules[2], isNew: false), size: CGSize(width: 440, height: 0), name: "spend-rule-sheet-cap", dark: false)
    store.openRouterKeys = []
    store.spendRules = []
    store.settings.openRouter.managementKeyConfigured = false
    store.openRouterState = .idle
    renderSettingsWindow("OpenRouter", height: 780, name: "settings-openrouter-empty", dark: true)

    let alerts = [
        Alert(accountId: personal.id, accountName: "Personal", key: "weekly_all", title: "Personal — Week", body: "96% used", level: .critical,
              gauge: AlertGauge(percent: 96, threshold: 95, resetsAt: Date(timeIntervalSinceNow: 31 * 3600 + 30))),
        Alert(accountId: work.id, accountName: "Work", key: "spendBurst", title: "Work — extra usage",
              body: "$4.10 just used · $212.40 of $800.00 this month", level: .warning,
              gauge: AlertGauge(percent: 26, threshold: nil, resetsAt: nil, value: "$212.40", limit: "$800.00", note: "$4.10 just used")),
        Alert(accountId: codex.id, accountName: "OpenAI", key: "session", title: "OpenAI — Session", body: "80% used", level: .warning,
              gauge: AlertGauge(percent: 80, threshold: 80, resetsAt: Date(timeIntervalSinceNow: 65 * 60 + 30))),
    ]
    // Three at once: one group block, newest first; the critical row starts open.
    let group = ToastGroup(alerts: alerts.indices.map { (id: "\($0)", alert: alerts[$0]) }, state: PopupGroupState()).padding(16)
    render(group, size: CGSize(width: PopupGroupLayout.width + 32, height: 0), name: "toasts")
}
