import AppKit
import Observation
import SwiftUI
import AgentsMonitorKit
import PadinaDesignSystem

/// `render scenes <folder>`: the reference pictures of the Windows twin. Everything drawn comes from vectors/scenes.json
/// (format: vectors/scenes.md), which the Windows app draws too. Made-up data, offscreen only, no Keychain, no network.

/// Draw the panel at its whole content height: the app holds the card list to 700 pt and scrolls.
nonisolated(unsafe) private var fullHeight = false
/// Shadows Swift.min for the popover's `min(700, screen room)`; every other call passes through.
func min(_ a: CGFloat, _ b: CGFloat) -> CGFloat { fullHeight && a == 700 ? 100_000 : Swift.min(a, b) }

private typealias JSON = [String: Any]

private struct LimitDTO: Decodable {
    var kind: String, percent: Int, severity: Severity?, resetsIn: Double?, model: String?, windowLength: Double?
}
private struct ResetDTO: Decodable { var id: String, label: String, left: Int, expiresIn: Double?, usableNow: Bool }
private struct SpendDTO: Decodable { var usedMinor: Int, limitMinor: Int?, exponent: Int, currency: String, percent: Int, severity: Severity, enabled: Bool }
private struct SnapshotDTO: Decodable {
    var limits: [LimitDTO], spend: SpendDTO?, resets: [ResetDTO]?, plan: String?, creditsLeft: String?, notes: [String]?, fetchedIn: Double?
}
private struct StateDTO: Decodable { var state: String, snapshot: SnapshotDTO?, error: String?, message: String?, untilIn: Double? }
private struct KeyDTO: Decodable {
    var id: String, name: String?, label: String, limit: Double?, limitRemaining: Double?, limitReset: String?
    var usage: Double?, usageDaily: Double?, usageWeekly: Double?, usageMonthly: Double?, expiresIn: Double?, error: String?
}
private struct BalanceDTO: Decodable { var totalCredits: Double, totalUsage: Double }
private struct RouterStateDTO: Decodable {
    var state: String, keys: [KeyDTO]?, balance: BalanceDTO?, managementError: String?, fetchedIn: Double?, error: String?, message: String?
}
private struct ModelDTO: Decodable { var model: String, usd: Double, requests: Int, promptTokens: Int, completionTokens: Int, reasoningTokens: Int }
private struct ActivityDTO: Decodable { var usdByDay: [Double], requestsByDay: [Int], models: [ModelDTO] }
private struct RouterDTO: Decodable { var keys: [OpenRouterKeyConfig]?, state: RouterStateDTO?, activity: [String: ActivityDTO]? }
private struct ClaudeModelDTO: Decodable { var model: String, usd: Double, inputTokens: Double, outputTokens: Double, cacheReadTokens: Double, cacheWriteTokens: Double }
private struct ClaudeKeyDTO: Decodable {
    var id: String, name: String, hint: String?, actualUSD: Double, estimatedUSD: Double, active: Bool
    var actualByDay: [Double]?, estimatedByDay: [Double]?, models: [ClaudeModelDTO]?
}
private struct AnthropicDTO: Decodable { var state: String, message: String?, keys: [ClaudeKeyDTO]?, costThroughIn: Double?, usageThroughIn: Double? }
private struct RecipeDTO: Decodable { var days: Int, stepSeconds: Int }
private struct UIDTO: Decodable { var expanded: [UUID]?, openKeys: [String]?, collapsed: [String: Bool]?, span: String?, page: String? }
private struct SceneDTO: Decodable {
    var accounts: [Account]?, emails: [String: String]?, states: [String: StateDTO]?, history: [String: RecipeDTO]?
    var settings: AgentsMonitorKit.Settings?, openRouter: RouterDTO?, anthropic: AnthropicDTO?
    var anthropicKeyPrefs: [String: KeyPrefs]?, anthropicPeriod: AnthropicPeriod?, spendRules: [SpendRule]?, spendGroups: [SpendGroup]?
    var lastRefreshIn: Double?, refreshing: Bool?, ui: UIDTO?
}
private struct GaugeDTO: Decodable { var percent: Int, threshold: Int?, resetsIn: Double?, value: String?, limit: String?, note: String? }
private struct AlertDTO: Decodable { var accountName: String, key: String, title: String, body: String, level: String, gauge: GaugeDTO? }
private struct ProfileDTO: Decodable { var path: String, email: String?, status: String }
private struct SheetDTO: Decodable {
    var profiles: [ProfileDTO]?, added: [String]?, running: Bool?, url: String?, accountId: UUID?, problem: String?, ruleId: UUID?, groupId: UUID?
}
private struct PictureDTO: Decodable {
    var name: String, view: String, scene: String?
    var page: String?, height: Double?, scroll: String?     // settings
    var scrolls: Bool?                                      // panel: the app's 700 pt cap instead of the whole content
    var sheet: String?, args: SheetDTO?                     // sheets
    var style: String?, alerts: [String]?, open: [String]?  // pop-ups
}

private func decode<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed))
}

/// A scene over its `base`: a field replaces the base's, but states, history, ui and settings merge key by key.
private func resolve(_ name: String, _ scenes: [String: JSON]) -> JSON {
    var own = scenes[name]!
    guard let base = own.removeValue(forKey: "base") as? String else { return own }
    var out = resolve(base, scenes)
    for (key, value) in own {
        if ["states", "history", "ui", "settings"].contains(key), let new = value as? JSON, let old = out[key] as? JSON {
            out[key] = old.merging(new) { _, n in n }
        } else {
            out[key] = value
        }
    }
    return out
}

private func snapshot(_ d: SnapshotDTO, _ now: Date) -> UsageSnapshot {
    var s = UsageSnapshot(limits: d.limits.map { l in
        LimitInfo(kind: l.kind, group: nil, percent: l.percent, severity: l.severity ?? .normal,
                  resetsAt: l.resetsIn.map { now.addingTimeInterval($0) }, modelDisplayName: l.model, isActive: true, windowSeconds: l.windowLength)
    }, spend: d.spend.map { SpendInfo(usedMinor: $0.usedMinor, limitMinor: $0.limitMinor, exponent: $0.exponent, currency: $0.currency, percent: $0.percent, severity: $0.severity, enabled: $0.enabled) }, fetchedAt: now.addingTimeInterval(d.fetchedIn ?? 0))
    s.resets = (d.resets ?? []).map { LimitReset(id: $0.id, label: $0.label, left: $0.left, expiresAt: $0.expiresIn.map { now.addingTimeInterval($0) }, usableNow: $0.usableNow) }
    s.plan = d.plan
    s.creditsLeft = d.creditsLeft
    s.notes = d.notes ?? []
    return s
}

private func state(_ d: StateDTO, _ now: Date) -> AccountState {
    switch d.state {
    case "idle": .idle
    case "ok": .ok(snapshot(d.snapshot!, now))
    case "stale": .stale(snapshot(d.snapshot!, now), error: d.error!)
    case "notLoggedIn": .notLoggedIn
    case "denied": .keychainDenied
    case "needsReauth": .needsReauth
    case "needsSignIn": .needsCredentialsRepaste
    case "rateLimited": .rateLimited(until: now.addingTimeInterval(d.untilIn!))
    case "failed": .failed(d.message!)
    default: fatalError("unknown state \(d.state)")
    }
}

/// The history recipe of vectors/scenes.md.
private func samples(_ id: UUID, _ s: UsageSnapshot, _ recipe: RecipeDTO, _ now: Date) -> [UsageSample] {
    let step = Double(recipe.stepSeconds), span = Double(recipe.days) * 86400
    let weights = [2, 1, 5, 3, 1, 4, 2]
    let total = (0..<recipe.days).reduce(0) { $0 + weights[$1 % 7] }
    return (0...Int(span / step)).reversed().map { i in
        let age = Double(i) * step
        let limits = s.limits.map { l in
            var percent = l.percent
            if let resetsAt = l.resetsAt, l.windowLength > 0 {
                let window = l.windowLength, elapsed = window - resetsAt.timeIntervalSince(now)
                var x = (elapsed - age).truncatingRemainder(dividingBy: window)
                if x < 0 { x += window }
                percent = Int(Double(l.percent) * Swift.min(x / Swift.max(elapsed, 1), 1))
            }
            return LimitInfo(kind: l.kind, group: nil, percent: percent, severity: .normal, resetsAt: nil,
                             modelDisplayName: l.modelDisplayName, isActive: true, windowSeconds: l.windowLength)
        }
        let spend = s.spend.map { sp in
            let day = Int(age / 86400)
            let sum = (Swift.min(day, recipe.days)..<recipe.days).reduce(0) { $0 + weights[$1 % 7] }
            return SpendInfo(usedMinor: sp.usedMinor * sum / total, limitMinor: sp.limitMinor, exponent: sp.exponent,
                             currency: sp.currency, percent: 0, severity: .normal, enabled: true)
        }
        return UsageSample(account: id, snapshot: UsageSnapshot(limits: limits, spend: spend), at: now.addingTimeInterval(-age))
    }
}

private func utcDay(_ now: Date) -> Date { Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 86400).rounded(.down) * 86400) }

private func router(_ d: RouterStateDTO, _ now: Date) -> OpenRouterState {
    let at = now.addingTimeInterval(d.fetchedIn ?? 0)
    let keys = (d.keys ?? []).map { k in
        OpenRouterKeyUsage(id: k.id, name: k.name, label: k.label, expiresAt: k.expiresIn.map { now.addingTimeInterval($0) },
                           limit: k.limit, limitRemaining: k.limitRemaining, limitReset: k.limitReset, usage: k.usage ?? 0,
                           usageDaily: k.usageDaily ?? 0, usageWeekly: k.usageWeekly ?? 0, usageMonthly: k.usageMonthly ?? 0, error: k.error)
    }
    let snap = OpenRouterSnapshot(keys: keys, balance: d.balance.map { OpenRouterBalance(totalCredits: $0.totalCredits, totalUsage: $0.totalUsage) }, managementError: d.managementError, fetchedAt: at)
    switch d.state {
    case "idle": return .idle
    case "ok": return .ok(snap)
    case "stale": return .stale(snap, error: d.error!)
    case "failed": return .failed(d.message!)
    default: fatalError("unknown OpenRouter state \(d.state)")
    }
}

private func anthropic(_ d: AnthropicDTO, _ now: Date) -> AnthropicSpendState {
    func days(_ actual: [Double], _ estimated: [Double]) -> [AnthropicDaySpend] {
        actual.indices.map { AnthropicDaySpend(day: utcDay(now).addingTimeInterval(Double($0 - actual.count + 1) * 86400), actualUSD: actual[$0], estimatedUSD: estimated[$0]) }
    }
    let keys = (d.keys ?? []).map { k in
        AnthropicKeySpend(id: k.id, name: k.name, hint: k.hint, actualUSD: k.actualUSD, estimatedUSD: k.estimatedUSD, active: k.active,
                          daily: k.actualByDay.map { days($0, k.estimatedByDay!) } ?? [],
                          models: (k.models ?? []).map { AnthropicModelUse(model: $0.model, usd: $0.usd, inputTokens: $0.inputTokens, outputTokens: $0.outputTokens,
                                                                           cacheReadTokens: $0.cacheReadTokens, cacheWriteTokens: $0.cacheWriteTokens) })
    }
    var daily: [Date: (Double, Double)] = [:]
    for day in keys.flatMap(\.daily) { daily[day.day, default: (0, 0)].0 += day.actualUSD; daily[day.day, default: (0, 0)].1 += day.estimatedUSD }
    let snap = AnthropicSpendSnapshot(keys: keys, costThrough: now.addingTimeInterval(d.costThroughIn ?? -86400),
                                      usageThrough: d.usageThroughIn.map { now.addingTimeInterval($0) }, fetchedAt: now,
                                      daily: daily.keys.sorted().map { AnthropicDaySpend(day: $0, actualUSD: daily[$0]!.0, estimatedUSD: daily[$0]!.1) })
    switch d.state {
    case "off": return .off
    case "loading": return .loading
    case "ok": return .ok(snap)
    case "failed": return .failed(d.message!, last: keys.isEmpty ? nil : snap)
    default: fatalError("unknown Anthropic state \(d.state)")
    }
}

/// Every field of the store is set, so no scene sees the one before it.
@MainActor private func load(_ d: SceneDTO) {
    let store = AppStore.shared, now = Date()
    store.settings = d.settings ?? AgentsMonitorKit.Settings()
    store.accounts = d.accounts ?? []
    store.states = [:]
    store.history = [:]
    store.accountEmails = [:]
    for account in store.accounts {
        let key = account.id.uuidString
        store.states[account.id] = d.states?[key].map { state($0, now) } ?? .idle
        store.accountEmails[account.id] = d.emails?[key]
        if let recipe = d.history?[key], case let s? = store.states[account.id].flatMap(numbers) {
            store.history[account.id] = samples(account.id, s, recipe, now)
        }
    }
    store.openRouterKeys = d.openRouter?.keys ?? []
    store.openRouterState = d.openRouter?.state.map { router($0, now) } ?? .idle
    store.openRouterActivity = (d.openRouter?.activity ?? [:]).mapValues { a in
        .ok(OpenRouterKeyActivity(days: a.usdByDay.indices.map {
            OpenRouterDaySpend(day: utcDay(now).addingTimeInterval(Double($0 - a.usdByDay.count) * 86400), usd: a.usdByDay[$0], requests: a.requestsByDay[$0])
        }, models: a.models.map { OpenRouterModelUse(model: $0.model, usd: $0.usd, requests: $0.requests, promptTokens: $0.promptTokens,
                                                      completionTokens: $0.completionTokens, reasoningTokens: $0.reasoningTokens) }, fetchedAt: now))
    }
    store.anthropicSpend = d.anthropic.map { anthropic($0, now) } ?? .off
    store.anthropicKeyPrefs = d.anthropicKeyPrefs ?? [:]
    store.anthropicPeriod = d.anthropicPeriod ?? .last30Days
    store.spendRules = d.spendRules ?? []
    store.spendGroups = d.spendGroups ?? []
    store.lastRefresh = d.lastRefreshIn.map { now.addingTimeInterval($0) }
    store.isRefreshing = d.refreshing ?? false
    RenderHooks.expanded = Set(d.ui?.expanded ?? [])
    RenderHooks.span = d.ui?.span.flatMap(GraphSpan.init(rawValue:)) ?? .day
    OpenKeys.shared.ids = Set(d.ui?.openKeys ?? [])
    for (key, name) in [(KeySectionKeys.totals, "totals"), (KeySectionKeys.openRouter, "openRouter"), (KeySectionKeys.anthropic, "anthropic")] {
        UserDefaults.standard.set(d.ui?.collapsed?[name] ?? true, forKey: key)
    }
}

private func numbers(_ state: AccountState) -> UsageSnapshot? {
    switch state {
    case .ok(let s), .stale(let s, _): s
    default: nil
    }
}

/// The Settings window of `renderSettingsWindow`, with a scroll position for the page.
@MainActor private func settingsWindow(_ page: String, height: Double, bottom: Bool, name: String, dark: Bool) {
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
    if bottom {
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        func scrolls(_ v: NSView) -> [NSScrollView] { v.subviews.flatMap(scrolls) + [v as? NSScrollView].compactMap { $0 } }
        if let page = scrolls(window.contentView!).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }), let doc = page.documentView {
            page.contentView.scroll(to: NSPoint(x: 0, y: doc.frame.height - page.contentView.bounds.height))
            page.reflectScrolledClipView(page.contentView)
        }
    }
    save(window, name)
    NSApp.appearance = nil
}

/// The sheet's flow lives in SwiftUI's lazy state, out of reach: find its instances on the heap.
private final class Found { var isa: UInt = 0; var at: [UInt] = [] }
private func instances<T: AnyObject>(of type: T.Type) -> [T] {
    let found = Found()
    found.isa = unsafeBitCast(type as AnyClass, to: UInt.self)
    found.at.reserveCapacity(64)  // no allocation while the zones are walked
    var zones: UnsafeMutablePointer<vm_address_t>?
    var count: UInt32 = 0
    malloc_get_all_zones(mach_task_self_, nil, &zones, &count)
    for i in 0..<Int(count) {
        guard let zone = UnsafeMutablePointer<malloc_zone_t>(bitPattern: UInt(zones![i])), let walk = zone.pointee.introspect?.pointee.enumerator else { continue }
        _ = walk(mach_task_self_, Unmanaged.passUnretained(found).toOpaque(), UInt32(MALLOC_PTR_IN_USE_RANGE_TYPE), zones![i], nil) { _, context, _, ranges, n in
            let found = Unmanaged<Found>.fromOpaque(context!).takeUnretainedValue()
            for r in 0..<Int(n) where ranges![r].size >= 16 && found.at.count < 64 {
                if UnsafePointer<UInt>(bitPattern: UInt(ranges![r].address))!.pointee & 0x007f_ffff_ffff_fff8 == found.isa { found.at.append(UInt(ranges![r].address)) }
            }
        }
    }
    return found.at.map { Unmanaged<T>.fromOpaque(UnsafeRawPointer(bitPattern: $0)!).takeUnretainedValue() }
}

/// Puts the sheet on screen (of the renderer) into a running sign-in without starting one: a start would run `claude auth login`.
@MainActor private func markRunning(url: String?) {
    let flows = instances(of: ClaudeSignInFlow.self)
    precondition(!flows.isEmpty, "no sign-in flow found")
    for flow in flows {
        let registrar = Mirror(reflecting: flow).descendant("_$observationRegistrar") as! ObservationRegistrar
        func set<V>(_ keyPath: KeyPath<ClaudeSignInFlow, V>, _ ivar: String, _ value: V) {
            registrar.willSet(flow, keyPath: keyPath)
            let base = Unmanaged.passUnretained(flow).toOpaque() + ivar_getOffset(class_getInstanceVariable(ClaudeSignInFlow.self, ivar)!)
            base.assumingMemoryBound(to: V.self).pointee = value
            registrar.didSet(flow, keyPath: keyPath)
        }
        set(\.url, "_url", url.flatMap(URL.init(string:)))
        set(\.running, "_running", true)
    }
}

@MainActor private func draw(_ p: PictureDTO, _ alerts: [String: AlertDTO], name: String, dark: Bool) {
    let store = AppStore.shared
    switch p.view {
    case "panel":
        fullHeight = p.scrolls != true
        defer { fullHeight = false }
        render(PopoverView(), size: CGSize(width: CGFloat(store.settings.look.popoverWidth), height: 0), name: name, dark: dark)
    case "more":
        render(MorePage(onBack: {}, onRepaste: { _ in }).frame(width: CGFloat(store.settings.look.popoverWidth)).background(AppLook.theme.window).windowLook(),
               size: CGSize(width: CGFloat(store.settings.look.popoverWidth), height: 0), name: name, dark: dark)
    case "settings":
        settingsWindow(p.page!, height: p.height ?? 660, bottom: p.scroll == "bottom", name: name, dark: dark)
    case "sheet":
        let a = p.args
        func sheet(_ view: some View, _ width: CGFloat) { render(view, size: CGSize(width: width, height: 0), name: name, dark: dark, front: true) }
        switch p.sheet! {
        case "addClaude":
            let view = AddClaudeAccountSheet(preset: a!.profiles!.map {
                (ClaudeProfiles.Profile(path: $0.path, email: $0.email), $0.status == "live" ? .live : $0.status == "stale" ? .stale : .none)
            }, addedPaths: Set(a!.added ?? []))
            // After the sheet's first draw, during render's own wait.
            if a!.running == true { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { markRunning(url: a!.url) } }
            sheet(view, 540)
        case "addGemini": sheet(AddGeminiAccountSheet(problem: a?.problem), 440)
        case "addOther": sheet(RemoteCredentialsSheet(mode: .add, credentialStore: CredentialStore()), 440)
        case "signInAgain":
            let account = store.accounts.first { $0.id == a!.accountId }!
            sheet(RemoteCredentialsSheet(mode: .repaste(accountId: account.id, accountName: account.name), credentialStore: CredentialStore()), 440)
        case "rename": sheet(RenameAccountSheet(account: store.accounts.first { $0.id == a!.accountId }!), 340)
        case "addKey": sheet(AddOpenRouterKeySheet(), 400)
        case "rule":
            let rule = store.spendRules.first { $0.id == a?.ruleId }
            sheet(SpendRuleSheet(rule: rule ?? SpendRule(scope: .allKeys, window: .utcWeek, threshold: 20), isNew: rule == nil), 440)
        case "total": sheet(TotalEditSheet(group: store.spendGroups.first { $0.id == a!.groupId }!), 440)
        default: fatalError("unknown sheet \(p.sheet!)")
        }
    case "popup", "group":
        let list = p.alerts!.map { key -> (id: String, alert: AgentsMonitorKit.Alert) in
            let a = alerts[key]!
            return (key, AgentsMonitorKit.Alert(accountId: UUID(), accountName: a.accountName, key: a.key, title: a.title, body: a.body,
                                                level: a.level == "critical" ? .critical : .warning,
                                                gauge: a.gauge.map { AlertGauge(percent: $0.percent, threshold: $0.threshold, resetsAt: $0.resetsIn.map { Date(timeIntervalSinceNow: $0) },
                                                                                value: $0.value, limit: $0.limit, note: $0.note) }))
        }
        if p.view == "popup" {
            let style = PopupStyle(rawValue: p.style!)!
            render(ToastContent(alert: list[0].alert, style: style, forceExpanded: p.open != nil).inPanel(),
                   size: style.panelSize, name: name, dark: dark, backdrop: false)
        } else {
            let group = PopupGroupState()
            group.expanded = p.open?.first
            render(ToastGroup(alerts: list, state: group).padding(16), size: CGSize(width: PopupGroupLayout.width + 32, height: 0), name: name, dark: dark, backdrop: false)
        }
    default: fatalError("unknown view \(p.view)")
    }
}

@MainActor func renderScenes() {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../vectors/scenes.json").standardized
    let root = try! JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! JSON
    let scenes = root["scenes"] as! [String: JSON]
    let alerts = try! decode([String: AlertDTO].self, root["alerts"]!)
    let pictures = try! decode([PictureDTO].self, root["pictures"]!)
    RenderHooks.still = true
    NSApp.setActivationPolicy(.prohibited)
    // What the About page reads from the app bundle, which a command line tool does not have.
    NSApp.applicationIconImage = PDApp.icon
    let info = CFBundleGetInfoDictionary(CFBundleGetMainBundle()) as NSDictionary as! NSMutableDictionary
    info["CFBundleShortVersionString"] = root["appVersion"]
    info["CFBundleVersion"] = "1"
    UsageData.endpoint = { "http://127.0.0.1:8787" }
    let only = ProcessInfo.processInfo.environment["RENDER_ONLY"]?.split(separator: ",")
    for p in pictures where only?.contains(where: { p.name.hasPrefix($0) }) ?? true {
        for dark in [false, true] {
            load(p.scene.map { try! decode(SceneDTO.self, resolve($0, scenes)) } ?? SceneDTO())
            draw(p, alerts, name: "\(p.name)-\(dark ? "dark" : "light")", dark: dark)
        }
    }
}
