import AppKit
import SwiftUI
import AgentsMonitorKit
import PadinaDesignSystem

/// `render settings`: every Settings page in its window (title bar and sidebar too), every sheet and small window, light and dark,
/// into $RENDER_SETTINGS (default build/settings, gitignored). Invented data; nothing is read from this Mac.
@MainActor func renderSettings() {
    RenderHooks.still = true
    let store = AppStore.shared
    let work = Account(name: "work@example.com", kind: .local(configDirPath: "/Users/example/.claude"), provider: .claude)
    let side = Account(name: "side@example.com", kind: .remote, provider: .claude)
    let codex = Account(name: "OpenAI", kind: .local(configDirPath: "/Users/example/.codex"), provider: .codex)
    store.accounts = [work, side, codex]
    let limits = [LimitInfo(kind: "session", group: nil, percent: 34, severity: .normal, resetsAt: Date().addingTimeInterval(7200), modelDisplayName: nil, isActive: true),
                  LimitInfo(kind: "weekly_all", group: nil, percent: 52, severity: .normal, resetsAt: Date().addingTimeInterval(300_000), modelDisplayName: nil, isActive: true)]
    for account in store.accounts { store.states[account.id] = .ok(UsageSnapshot(limits: limits, spend: nil)) }
    store.settings.ntfyDefaultTopic = "my-alerts"
    UsageData.endpoint = { "http://127.0.0.1:8787" }
    func key(_ name: String, _ tail: String, _ day: Double, _ week: Double, _ month: Double, error: String? = nil) -> OpenRouterKeyUsage {
        OpenRouterKeyUsage(id: "hash-\(name)", name: name, label: "sk-or-v1-\(tail)...\(tail)", limit: nil, limitRemaining: nil, limitReset: nil,
                           usage: month * 3, usageDaily: day, usageWeekly: week, usageMonthly: month, error: error)
    }
    let keys = [key("website", "c3f", 3.2, 18.4, 61.1), key("research", "9a1", 0, 2.1, 9.8), key("night-jobs", "e5a", 12.5, 88.2, 240.75), key("my-laptop", "e21", 0, 0, 0)]
    func openRouter(_ on: Bool) {
        store.settings.openRouter.managementKeyConfigured = on
        store.openRouterKeys = on ? keys.enumerated().map { i, k in OpenRouterKeyConfig(id: k.id, source: i == 3 ? .pasted : .managed, placement: i == 0 ? .popover : i == 1 ? .menuBar : .more, lastName: k.name, lastLabel: k.label) } : []
        store.openRouterState = on ? .ok(OpenRouterSnapshot(keys: keys, balance: OpenRouterBalance(totalCredits: 100, totalUsage: 57.83))) : .idle
        store.spendRules = on ? [SpendRule(scope: .allKeys, window: .utcWeek, threshold: 20), SpendRule(kind: .balance, threshold: 10, level: .critical)] : []
    }
    let presets: [(ClaudeProfiles.Profile, ClaudeProfiles.LoginStatus)] = [
        (ClaudeProfiles.Profile(path: "/Users/example/.claude", email: "work@example.com"), .live),
        (ClaudeProfiles.Profile(path: "/Users/example/.claude-personal", email: "me@example.com"), .live),
        (ClaudeProfiles.Profile(path: "/Users/example/.claude-team", email: "team@example.com"), .none),
        (ClaudeProfiles.Profile(path: "/Users/example/.claude-ci", email: nil), .stale),
    ]
    let pages = ["Accounts", "OpenRouter", "Anthropic API", "API Keys", "Alerts", "Alert Style", "Appearance", "General", "About"]
    for dark in renderModes {
        let mode = dark ? "dark" : "light"
        for page in pages {
            let name = page.lowercased().replacingOccurrences(of: " ", with: "-")
            openRouter(true)
            renderSettingsWindow(page, name: "tab-\(name)-\(mode)", dark: dark)
            if page == "OpenRouter" { openRouter(false); renderSettingsWindow(page, name: "tab-\(name)-empty-\(mode)", dark: dark) }
        }
        openRouter(true)
        store.accounts = []
        renderSettingsWindow("Accounts", name: "tab-accounts-empty-\(mode)", dark: dark)
        store.accounts = [work, side, codex]
        renderSettingsWindow("Appearance", height: 1700, name: "tab-appearance-whole-\(mode)", dark: dark)
        func sheet(_ name: String, _ view: some View, _ width: CGFloat) { render(view, size: CGSize(width: width, height: 0), name: "\(name)-\(mode)", dark: dark, front: true) }
        sheet("sheet-add-claude", AddClaudeAccountSheet(preset: presets, addedPaths: ["/Users/example/.claude"]), 540)
        sheet("sheet-add-gemini", AddGeminiAccountSheet(), 440)
        sheet("sheet-add-gemini-problem", AddGeminiAccountSheet(problem: "Google's tool isn't signed in. Run agy login in Terminal, then try again"), 440)
        sheet("sheet-other-mac", RemoteCredentialsSheet(mode: .add, credentialStore: CredentialStore()), 440)
        sheet("sheet-sign-in-again", RemoteCredentialsSheet(mode: .repaste(accountId: side.id, accountName: side.name), credentialStore: CredentialStore()), 440)
        sheet("sheet-rename", RenameAccountSheet(account: side), 340)
        sheet("sheet-add-key", AddOpenRouterKeySheet(), 400)
        sheet("sheet-spend-rule", SpendRuleSheet(rule: SpendRule(scope: .allKeys, window: .utcWeek, threshold: 20), isNew: true), 440)
        sheet("sheet-custom-total", TotalEditSheet(group: SpendGroup(name: "Night jobs", members: [])), 440)
        sheet("window-welcome", WelcomeView(onOpenSettings: {}, onDone: {}), 460)
        sheet("window-about", AboutView(), 380)
    }
}

/// Draws as the front window of the front app: tinted switches, dark tab titles.
final class FrontWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var backingScaleFactor: CGFloat { 2 }
    @objc func _hasActiveAppearance() -> Bool { true }
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
    @objc func _hasKeyAppearance() -> Bool { true }
    @objc func _hasMainAppearance() -> Bool { true }
    @objc func hasKeyAppearance() -> Bool { true }
    @objc func hasMainAppearance() -> Bool { true }
}

/// The Settings window on a page, never on screen: the picture is the whole frame view, title bar too.
@MainActor func renderSettingsWindow(_ page: String, height: CGFloat = 660, name: String, dark: Bool) {
    if let only = ProcessInfo.processInfo.environment["RENDER_ONLY"], !only.split(separator: ",").contains(where: { name.hasPrefix($0) }) { return }
    // For this process only: light and dark are drawn at the same time.
    UserDefaults.standard.setVolatileDomain([SettingsRoot.pageKey: page, "AppleShowScrollBars": "WhenScrolling"], forName: UserDefaults.argumentDomain)
    let size = CGSize(width: 780, height: height)
    let window = FrontWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.appearance = NSApp.appearance
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.contentView = NSHostingView(rootView: SettingsRoot().environment(\.controlActiveState, .key))
    window.setContentSize(size)
    save(window, name)
    NSApp.appearance = nil  // the next picture brings its own
}

/// The window with its title bar, as a picture.
@MainActor func save(_ window: NSWindow, _ name: String) {
    RunLoop.current.run(until: Date().addingTimeInterval(0.8))
    let frame = window.contentView!.superview!
    frame.layoutSubtreeIfNeeded()
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(frame.bounds.width) * 2, pixelsHigh: Int(frame.bounds.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = frame.bounds.size
    frame.cacheDisplay(in: frame.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: outDir.appendingPathComponent("\(name).png"))
    print("wrote \(name).png \(frame.bounds.size)")
}

/// `RENDER_MODE=light|dark`: one of them (two processes draw both at once).
var renderModes: [Bool] { switch ProcessInfo.processInfo.environment["RENDER_MODE"] { case "light": [false]; case "dark": [true]; default: [false, true] } }
