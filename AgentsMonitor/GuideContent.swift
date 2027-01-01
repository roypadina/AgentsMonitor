import SwiftUI
import AgentsMonitorKit
import PadinaDesignSystem

/// Agents Monitor's side of the guide kit (GuideState.swift + GuideWindow.swift are vendored and identical in every
/// app): the adapter, the pages and their pictures. A change users can see updates this file in the same change: a
/// `news` page stamped NEXT (or, for a feature that has one, an updated stamp of NEXT plus a changed line), every
/// `tour` page that describes it, and the CHANGELOG.
@MainActor
enum GuideApp {
    static let name = "Agents Monitor"
    /// The shared look with the app's accent: the guide window's colours.
    static let theme = AppLook.theme
    static let releaseNotes = URL(string: "https://apps.roypadina.synology.me/apps/agents-monitor/")!
    static var version: String { AboutInfo.version }
    /// Other windows the guide waits for: Welcome, the Ko-fi card, the popover, a sheet in Settings.
    static var isBusy: Bool {
        Updates.isPresenting || WelcomeWindow.isShowing || SupportPrompt.shared.showing || SupportPrompt.shared.feedbackShowing
            || SupportPrompt.shared.popover?.isVisible == true
            || NSApp.windows.contains { $0.attachedSheet != nil }
    }
    /// The app's other windows go the same way: Dock icon while open, forceful activate, keepFront.
    static func present(_ window: NSWindow) { AccessoryWindows.shared.show(window) }

    /// A release with Added/Changed entries that deliberately gets no What's New page: set to that version.
    static let reviewedFor = "1.26.0"

    static let tour: [GuidePage] = [
        GuidePage(tour: "menu-bar", introduced: "1.16.0", updated: "1.23.0",
                  changed: "One mark per account, then one number.",
                  title: "Agents Monitor lives in the menu bar",
                  text: "One mark per account fills as you use its limits: green, orange from your warning level, red at the limit. The number is one account's, by default the one with the most room. Click to open the popover with all your accounts.",
                  picture: "The menu bar with three usage marks and one percent, and the popover open below it.", art: .menuBar),
        GuidePage(tour: "popover", introduced: "1.16.0", updated: "1.23.0",
                  changed: "Accounts are cards again, with three small bars and their reset times.",
                  title: "Every limit at a glance",
                  text: "Each account is a card with small bars for its 5h, 7d and per-model limits and the reset time under each: orange from your warning level, red at the limit. An account that needs you shows why in place of its bars.",
                  picture: "Three account cards with 5h, 7d and F bars and reset times, one bar orange.", art: .rows),
        GuidePage(tour: "graphs", introduced: "1.16.0", updated: "1.23.0",
                  changed: "Details now open inside the account's card.",
                  title: "Details in the card",
                  text: "Click an account's card to open it in place: each limit with its reset date and pace, History over a day, week or month, and extra usage per day or month. Every card closes again when the popover closes.",
                  picture: "An open card: the account's name, then History with Day, Week and Month.", art: .graphs),
        GuidePage(tour: "alerts", introduced: "1.16.0", updated: "1.19.0",
                  changed: "Several alerts at once now arrive as one group; click a row to open it.",
                  title: "Warned before a limit runs out",
                  text: "At 80% and again at 95%, you get a notification and a toast with sound, or an ntfy push to your phone. Change both in Settings › Alerts, and pick Mac alerts or ntfy alerts per account. Several at once arrive as one group.",
                  picture: "A group of two alerts: a critical one open, a warning below it.", art: .alerts),
        GuidePage(tour: "alert-style", introduced: "1.17.0", updated: "1.27.0",
                  changed: "Drag alerts to move them, or choose Snooze.",
                  title: "Choose how alerts look",
                  text: "Settings › Alert Style picks how warnings and critical alerts look. Point at an alert to keep it open, drag it to move it, or choose Snooze to see it later if the limit still applies. Copy for Agent is beside Snooze.",
                  picture: "A warning Meter and a critical Meter, next to Settings › Alert Style.", art: .ladderSettings),
        GuidePage(tour: "notification-history", introduced: "NEXT",
                  title: "See what happened to an alert",
                  text: "Open Notification History (⌘Y) from the popover’s More menu or by right-clicking the menu-bar icon. Expand a row for its timeline. Settings › About lets you choose how long to keep it.",
                  picture: "Notification History with missed, snoozed, closed and phone alerts.", art: .notificationHistory),
        GuidePage(tour: "accounts", introduced: "1.16.0", updated: "1.24.0",
                  changed: "+ › Claude Account… lists your Claude Code profiles, with Add or Sign In for each.",
                  title: "Your accounts are found for you",
                  text: "Claude Code and Codex logins on this Mac are added by themselves. In Settings › Accounts, + › Claude Account… lists your other Claude Code profiles. Rename an account, or choose where it shows with Show in.",
                  picture: "The accounts list in Settings with one account selected and its Show in setting.", art: .accounts),
        GuidePage(tour: "account-file", introduced: "1.26.0",
                  title: "Take your account list with you",
                  text: "In Settings › Accounts, choose Export… and copy the file to the other computer. There, choose Import from File… and review the changes. Sign in there as needed. Agents Monitor and AgentsSessionHopper use separate files.",
                  picture: "An import preview showing a new Claude account and an account that stays.", art: .accountFile),
        GuidePage(tour: "api-spend", introduced: "1.16.0", updated: "1.24.0",
                  changed: "Settings › API Keys picks which keys show and count, and adds custom totals.",
                  title: "Watch API spend too",
                  text: "Settings › OpenRouter tracks your OpenRouter keys and balance, with spend alerts; Settings › Anthropic API your Console keys. Click a section or a key to open it. Settings › API Keys picks which keys show, also for new ones.",
                  picture: "OpenRouter balance and key spend, and the Anthropic API section collapsed to its total.", art: .apiSpend),
        GuidePage(tour: "menu", introduced: "1.16.0",
                  title: "Right-click for the rest",
                  text: "Right-click the menu-bar icon for Notification History, updates, Settings and this guide. Choose when to hear about updates in Settings › About.",
                  picture: "The menu-bar icon's right-click menu.", art: .menu)
    ]

    /// What's New pages, one per feature worth showing after an update.
    static let news: [GuidePage] = [
        GuidePage(news: "cards", introduced: "1.23.0",
                  title: "Cards, and a look of your own",
                  text: "Each account is a card again, with 5h, 7d and per-model bars and when each resets; click one to open it. The menu bar shows a mark per account and one number. Settings › Appearance lets you set how both look.",
                  picture: "Three account cards with bars and reset times.", art: .rows, guide: "popover"),
        GuidePage(news: "claude-accounts", introduced: "1.24.0",
                  title: "Add any Claude profile in one click",
                  text: "Settings › Accounts › + › Claude Account… lists every Claude Code profile on this Mac. Add reads a login Claude Code keeps fresh; Sign In… opens your browser for a profile on a setup-token or API key.",
                  picture: "The Add Claude Account list: one profile added, one with Add, two with Sign In.",
                  art: .addAccount, guide: "accounts"),
        GuidePage(news: "key-totals", introduced: "1.24.0",
                  title: "Your keys, your totals",
                  text: "Settings › API Keys lists every OpenRouter and Anthropic key: hide a key, leave it out of the Total, or keep it shown when collapsed. Custom totals add up the keys you pick from both providers, in the new Totals section.",
                  picture: "OpenRouter key spend, and the Anthropic API section collapsed to its total.", art: .apiSpend, guide: "api-spend"),
        GuidePage(news: "new-look", introduced: "1.25.0",
                  title: "A new look",
                  text: "The popover opens with one sentence, such as \u{201C}3 of 5 have room\u{201D}, and a ring that shows how your accounts stand. Cards, alerts and windows have the same new colours and type. The Meter stays; Settings › Appearance still sets the cards.",
                  picture: "Three account cards with bars and reset times.", art: .rows, guide: "popover"),
        GuidePage(news: "openai-limits", introduced: "1.25.0",
                  title: "ChatGPT, Codex and Skydive in one place",
                  text: "On some OpenAI plans chat, Codex and Skydive share one allowance. The card shows it once and says what it covers. Open it for credits left, saved resets and limits for one model, when OpenAI sends them.",
                  picture: "Cards for a Claude, an OpenAI account marked Chat, Codex, Skydive and a Gemini account.", art: .providers, guide: "accounts"),
        GuidePage(news: "gemini", introduced: "1.25.0",
                  title: "Gemini limits too",
                  text: "Settings › Accounts › + › Gemini Account… adds Google's Antigravity limits: Gemini models, and Claude and GPT models. It asks Google's own agy tool, which you install and sign in to once. Gemini app chats have their own limit.",
                  picture: "Cards for a Claude, an OpenAI account marked Chat, Codex, Skydive and a Gemini account.", art: .providers, guide: "accounts"),
        GuidePage(news: "account-file", introduced: "1.26.0",
                  title: "Export and import your accounts",
                  text: "Settings › Accounts can export a list for another computer. Import from File… shows what will change. Take over the settings too is optional. Sign-ins stay on each computer, and Undo Import can reverse the last import.",
                  picture: "An import preview showing a new Claude account and an account that stays.", art: .accountFile, guide: "account-file"),
        GuidePage(news: "command-line", introduced: "1.26.0",
                  title: "A command for you and your agents",
                  text: "agents-monitor room says where there is room left; other commands show history and alerts and change accounts and settings, with JSON for scripts. Settings › General › Command line shows how to put it on your path.",
                  picture: "Three account cards with bars and reset times.", art: .rows),
        GuidePage(news: "update-choice", introduced: "1.27.0",
                  title: "Updates and alerts on your terms",
                  text: "Choose when to hear about new versions in Settings › About. Drag alerts to move them or choose Snooze to see them later if they still apply.",
                  picture: "The Updates settings with Once a week selected and an update ready.", art: .updates, guide: "alert-style"),
        GuidePage(news: "copy-for-agent", introduced: "NEXT",
                  title: "Copy for Agent",
                  text: "Click Copy for Agent beside Snooze, then paste into an agent session you already have open. It holds the alert and how the agent can read more. Copying changes nothing. In a group, open the row first.",
                  picture: "A warning Meter with the Copy for Agent button beside Snooze.", art: .copyForAgent, guide: "alert-style"),
        GuidePage(news: "notification-history", introduced: "NEXT",
                  title: "Notification History",
                  text: "See what you missed, what you snoozed and which alerts were sent to your phone. Open Notification History with ⌘Y. It starts with this update and stays on this Mac.",
                  picture: "Notification History with missed, snoozed, closed and phone alerts.",
                  art: .notificationHistory, guide: "notification-history"),
        GuidePage(news: "fixes", introduced: "1.23.2", updated: "1.26.0", changed: "Lists the fixes in this update",
                  title: "Fixes in this update",
                  text: "A report or a request you typed but did not send is back after a quit, an update or a crash. Long account names use the free room in the popover. An OpenRouter key that comes back keeps its name and switches.",
                  picture: "Several alerts in one pop-up, one of them open.", art: .group)
    ]
}

/// One picture per page; a What's New page adds its case here and its view in `GuidePicture`.
enum GuideArt: CaseIterable { case menuBar, rows, graphs, alerts, accounts, apiSpend, menu, ladderSettings, group, addAccount, providers, accountFile, updates, copyForAgent, notificationHistory }

/// One page's picture: the app's own rows, chips, graphs and toasts fed made-up accounts and numbers (the live store's
/// accounts never show), plus drawn mocks where the real view reads the store. Dates are offsets from now, built on
/// each draw, so countdowns stay put.
@MainActor
struct GuidePicture: View {
    let art: GuideArt

    var body: some View {
        switch art {
        case .notificationHistory: NoticeHistoryPicture()
        case .updates: Updates.example.frame(width: 474).environment(\.pdTheme, GuideApp.theme)
        case .menuBar: menuBar
        case .rows: card(width: 460) { rows(Sample.all).padding(.vertical, 8) }
        case .graphs: graphs
        case .alerts: alerts
        case .copyForAgent: Self.meter(.warning, scale: 0.94, copyForAgent: true)
        case .accounts: accounts
        case .apiSpend: apiSpend
        case .menu: menu
        case .ladderSettings: ladderSettings
        case .group: group
        case .addAccount: addAccount
        case .accountFile: accountFile
        case .providers: card(width: 460) { rows(Sample.providers).padding(.vertical, 8) }
        }
    }

    /// Made-up accounts; their ids are in no store, so no email or history attaches to them.
    private enum Sample {
        static let claude = Account(name: "Claude", kind: .local(configDirPath: "/Users/example/.claude"), provider: .claude)
        static let claude2 = Account(name: "Claude 2", kind: .local(configDirPath: "/Users/example/.claude-2"), provider: .claude)
        static let codex = Account(name: "Codex", kind: .local(configDirPath: "/Users/example/.codex"), provider: .codex)

        static let openAI = Account(name: "OpenAI", kind: .local(configDirPath: "/Users/example/.codex"), provider: .codex)
        static let gemini = Account(name: "Gemini", kind: .local(configDirPath: "/Users/example/.gemini"), provider: .gemini)

        static var providers: [(Account, AccountState)] {
            var shared = UsageSnapshot(limits: [limit("weekly_all", 34, hours: 80, window: 7 * 86400)], spend: nil)
            shared.plan = "pro"  // the card says "Chat, Codex, Skydive"
            return [all[0], (openAI, .ok(shared)),
                    (gemini, .ok(UsageSnapshot(limits: [limit("session", 19, hours: 2.2), limit("weekly_all", 53, hours: 90)], spend: nil)))]
        }

        static func limit(_ kind: String, _ percent: Int, hours: Double, model: String? = nil, window: TimeInterval? = nil) -> LimitInfo {
            // + 30 s: never on a minute boundary, so the countdown text is the same on every draw
            LimitInfo(kind: kind, group: nil, percent: percent, severity: percent >= 95 ? .critical : percent >= 80 ? .warning : .normal,
                      resetsAt: Date().addingTimeInterval(hours * 3600 + 30), modelDisplayName: model, isActive: true, windowSeconds: window)
        }

        static var all: [(Account, AccountState)] {
            [(claude, .ok(UsageSnapshot(limits: [limit("session", 64, hours: 2.6), limit("weekly_all", 41, hours: 96),
                                                 limit("weekly_scoped", 22, hours: 96, model: "Fable")], spend: nil))),
             (claude2, .ok(UsageSnapshot(limits: [limit("session", 12, hours: 4.1), limit("weekly_all", 93, hours: 31),
                                                  limit("weekly_scoped", 70, hours: 31, model: "Fable")], spend: nil))),
             (codex, .ok(UsageSnapshot(limits: [limit("session", 37, hours: 3.2, window: 5 * 3600),
                                                limit("weekly_all", 15, hours: 120, window: 7 * 86400)], spend: nil)))]
        }
    }

    private var accountFile: some View {
        let home = "/Users/example"
        let account = Account(name: "Research", kind: .remote)
        let present = Account(name: "Personal", kind: .remote)
        let settings = AgentsMonitorKit.Settings()
        let plan = (try? AccountFile.export(accounts: [account, present], settings: settings, home: home))
            .flatMap { try? AccountFile.read($0.data) }
            .map { AccountImportPlan(file: $0, accounts: [present], settings: settings, home: home, folderFacts: [:]) }
        return card(width: 440) {
            if let plan {
                PDSheet("Import Accounts", icon: "square.and.arrow.down") {
                    PDToggle("Take over the settings too", isOn: .constant(false))
                    AccountImportLists(plan: plan)
                } buttons: {
                    Button("Cancel") {}.pdButton(tip: "Close without importing")
                    Button("Import") {}.pdButton(.filled, tip: "Apply the changes shown here")
                }
            }
        }
        .fixedSize()
        .scaleEffect(0.78)
    }

    private func card<C: View>(width: CGFloat, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(width: width)
            .background(AppLook.theme.window, in: RoundedRectangle(cornerRadius: PDRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: PDRadius.card, style: .continuous).strokeBorder(AppLook.theme.stroke, lineWidth: 0.5))
            .windowLook()
            .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
    }

    private func rows(_ accounts: [(Account, AccountState)]) -> some View {
        VStack(spacing: 8) {
            ForEach(accounts, id: \.0.id) { row in
                AccountCard(account: row.0, state: row.1, expanded: false, nameWidth: CGFloat(Look().nameWidth), span: .constant(.day), extraMonth: .constant(false),
                            onToggle: {}, onRepaste: {})
            }
        }
        .padding(.horizontal, 10)
        .fixedSize(horizontal: false, vertical: true)  // cards keep their popover height
        .allowsHitTesting(false)
    }

    /// The menu-bar item as the app draws it: marks for 64, 93 and 37, then the number with the most room.
    private static var marks: some View {
        var model = AppStore.MenuBarModel()
        model.marks = [(Sample.claude, 64), (Sample.claude2, 93), (Sample.codex, 37)].map {
            AppStore.MenuBarMark(id: $0.0.id, name: $0.0.name, provider: $0.0.provider, percent: $0.1, followed: $0.1 == 37)
        }
        model.number = 37
        return HStack(spacing: 4) {
            if let image = UsageMarks.image(model, look: Look()) { Image(nsImage: image) }
            Text(model.text)
        }
    }

    private var menuBar: some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 14) {
                Image(systemName: "wifi")
                Image(systemName: "battery.75percent")
                HStack(spacing: 4) {
                    Self.marks
                }
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
            }
            .font(.callout)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .frame(width: 440, alignment: .trailing)
            .background(.bar, in: RoundedRectangle(cornerRadius: 6))
            card(width: 460) { rows(Array(Sample.all.prefix(2))).padding(.vertical, 8) }
        }
    }

    private var graphs: some View {
        let now = Date()
        // Made-up shapes: a session that climbs and resets every 5 hours, a week that creeps up.
        let session = stride(from: 0.0, through: 86400, by: 1800).map { age in
            (date: now.addingTimeInterval(-age), value: (18000 - age.truncatingRemainder(dividingBy: 18000)) / 18000 * 70)
        }
        let week = stride(from: 0.0, through: 86400, by: 1800).map { age in (date: now.addingTimeInterval(-age), value: 41 - age / 86400 * 12) }
        return card(width: 460) {
            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    ProviderGlyph(provider: .claude, size: 12)
                    Text("Claude").font(.system(size: 13, weight: .semibold))
                    Image(systemName: "laptopcomputer").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                }
                .padding(.bottom, 6)
                HStack {
                    Text("History").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Picker("History span", selection: .constant(GraphSpan.day)) {
                        ForEach(GraphSpan.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                }
                LimitGraphRow(label: "5h", value: "64%", color: .secondary, points: session, since: now.addingTimeInterval(-86400))
                LimitGraphRow(label: "7d", value: "41%", color: .secondary, points: week, since: now.addingTimeInterval(-86400))
            }
            .padding(12)
        }
    }

    private var alerts: some View {
        Self.group([Self.alert(.warning), Self.alert(.critical)], scale: 0.7)
    }

    /// News: an accordion with one warning row clicked open.
    private var group: some View {
        let codex = AgentsMonitorKit.Alert(accountId: Sample.codex.id, accountName: "Codex", key: "session", title: "Codex — Session",
                                           body: "86% used", level: .warning, gauge: Self.gauge(86, 80, in: 7_200))
        let spend = AgentsMonitorKit.Alert(accountId: Sample.claude.id, accountName: "Claude", key: "spendBurst",
                                           title: "Claude — extra usage started", body: "$4.10 just used · $212.40 this month", level: .warning)
        return Self.group([Self.alert(.warning), spend, Self.alert(.critical), codex], open: "3", scale: 0.56)
    }

    /// A real group block (the toast panel's own view), scaled down and inert. `alerts` oldest first; `open`: a clicked row.
    private static func group(_ alerts: [AgentsMonitorKit.Alert], open: String? = nil, scale: CGFloat) -> some View {
        let state = PopupGroupState()
        state.expanded = open
        let view = ToastGroup(alerts: alerts.indices.map { (id: "\($0)", alert: alerts[$0]) }, state: state)
        let height = NSHostingView(rootView: view).fittingSize.height
        return view
            .allowsHitTesting(false)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: PopupGroupLayout.width * scale, height: height * scale, alignment: .topLeading)
    }

    private static func alert(_ level: AlertLevel) -> AgentsMonitorKit.Alert {
        level == .critical
            ? AgentsMonitorKit.Alert(accountId: Sample.claude2.id, accountName: "Claude 2", key: "weekly_all", title: "Claude 2 — Week",
                                     body: "96% used", level: .critical, gauge: gauge(96, 95, in: 213_000))
            : AgentsMonitorKit.Alert(accountId: Sample.claude.id, accountName: "Claude", key: "session", title: "Claude — Session",
                                     body: "82% used", level: .warning, gauge: gauge(82, 80, in: 4_350))
    }

    private static func gauge(_ percent: Int, _ threshold: Int, in seconds: TimeInterval) -> AlertGauge {
        AlertGauge(percent: percent, threshold: threshold, resetsAt: Date(timeIntervalSinceNow: seconds))
    }

    /// A real Meter with made-up numbers, scaled down and inert.
    private static func meter(_ level: AlertLevel, scale: CGFloat, copyForAgent: Bool = false) -> some View {
        let view = ToastContent(alert: alert(level), onSnooze: copyForAgent ? { _ in } : nil,
                                copy: copyForAgent ? AlertCopyAction(prompt: "") : nil)
        let size = view.panelSize
        return view.inPanel()
            .allowsHitTesting(false)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: size.width * scale, height: size.height * scale, alignment: .topLeading)
    }

    /// The default ladder, as each toast first appears, beside the real Alert Style form with default settings.
    private var ladderSettings: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(AlertCase.allCases, id: \.self) { alertCase in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(AlertStyleForm.label(alertCase)) · \(alertCase.defaultStyle.name)")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Self.meter(alertCase == .critical ? .critical : .warning, scale: 0.48)
                    }
                }
            }
            AlertStyleForm(settings: .constant(AgentsMonitorKit.Settings()), preview: { _, _, _ in })
                .allowsHitTesting(false)
                .frame(width: 440, height: 205)  // all of it: no scroller
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .scaleEffect(0.62, anchor: .topLeading)
                .frame(width: 440 * 0.62, height: 205 * 0.62, alignment: .topLeading)
        }
    }

    private func accountLine(_ account: Account, _ kind: String, selected: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(account.name).lineLimit(1)
            ProviderBadge(provider: account.provider, style: .icon)
            Spacer()
            Text(kind).font(.caption).foregroundStyle(selected ? .white : .secondary)
        }
        .font(.callout)
        .foregroundStyle(selected ? .white : .primary)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 5))
    }

    /// Settings › Accounts › + › Claude Account…, drawn: made-up folders with the sheet's own labels.
    private var addAccount: some View {
        card(width: 440) {
            VStack(spacing: 0) {
                Text("Add Claude Account").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                Divider()
                ForEach(Array([("work@example.com", "~/.claude", "Added"), ("me@example.com", "~/.claude-personal", "Add"),
                               ("team@example.com", "~/.claude-team", "Sign In…"), ("ci@example.com", "~/.claude-ci", "Sign In…")]
                    .enumerated()), id: \.offset) { _, row in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.0).font(.callout)
                            Text(row.1).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if row.2 == "Added" { Text("Added").font(.callout).foregroundStyle(.secondary) }
                        else { Button(row.2) {}.controlSize(.small) }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                }
            }
            .padding(.bottom, 6)
        }
        .allowsHitTesting(false)
    }

    private var accounts: some View {
        card(width: 440) {
            VStack(spacing: 2) {
                accountLine(Sample.claude, "Claude Code login")
                accountLine(Sample.claude2, "Own login", selected: true)
                accountLine(Sample.codex, "Codex login")
                HStack(spacing: 12) {
                    Image(systemName: "plus")
                    Image(systemName: "minus")
                    Spacer()
                }
                .font(.callout).foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.top, 4)
            }
            .padding(8)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Show in")
                    Spacer()
                    Text("Menu Bar and Popover").padding(.horizontal, 8).padding(.vertical, 2)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                }
                Toggle("Mac alerts", isOn: .constant(true))
                Toggle("ntfy alerts", isOn: .constant(false))
            }
            .toggleStyle(.switch).controlSize(.small)
            .font(.callout)
            .padding(12)
        }
    }

    private func spendLine(_ name: String, _ amount: String, detail: String? = nil) -> some View {
        HStack {
            Text(name)
            if let detail { Text(detail).foregroundStyle(.secondary) }
            Spacer()
            Text(amount).monospacedDigit()
        }
        .font(.callout)
    }

    private var apiSpend: some View {
        VStack(spacing: 10) {
            card(width: 420) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {  // expanded in place, like the Anthropic API section (KeySection.swift header)
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        Text("OpenRouter").font(.subheadline.weight(.semibold))
                        Text("balance $42.00 · 6 keys").font(.caption).foregroundStyle(.secondary)
                    }
                    spendLine("example-agent", "$3.20 · $18.40 · $61.10")
                }
                .padding(10)
            }
            card(width: 420) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {  // collapsed, as the popover starts (AnthropicSpendViews.swift header)
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        Text("Anthropic API").font(.subheadline.weight(.semibold))
                        Text("last 30 days").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("2 more").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text("Total $60.50").font(.caption.weight(.semibold).monospacedDigit())
                    }
                }
                .padding(10)
            }
        }
    }

    private func menuRow(_ text: String, key: String? = nil, selected: Bool = false) -> some View {
        HStack {
            Text(text)
            Spacer()
            if let key { Text(key).foregroundStyle(selected ? .white : .secondary) }
        }
        .font(.callout)
        .foregroundStyle(selected ? .white : .primary)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 5))
    }

    private var menu: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Self.marks
            }
            .font(.callout)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
            card(width: 240) {
                VStack(alignment: .leading, spacing: 1) {
                    menuRow("Check for Updates…")
                    Divider().padding(.vertical, 2)
                    menuRow("Notification History", key: "⌘Y")
                    menuRow("Settings…", key: "⌘,")
                    menuRow("About Agents Monitor")
                    menuRow("Report a Bug…")
                    menuRow("Request a Feature…")
                    menuRow("Support on Ko-fi ☕")
                    menuRow("Agents Monitor Guide", selected: true)
                    menuRow("What's New in Agents Monitor")
                    Divider().padding(.vertical, 2)
                    menuRow("Quit Agents Monitor", key: "⌘Q")
                }
                .padding(6)
            }
        }
    }
}

/// The actual history page, fed only made-up entries. Its store is entirely in memory.
@MainActor
struct NoticeHistoryPicture: View {
    @State private var feed = NoticeFeed(history: Self.sample().history)

    var body: some View {
        Self.page(feed)
            .frame(width: 510, height: 470, alignment: .top)
            .scaleEffect(0.52, anchor: .top)
            .frame(width: 265, height: 245, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: PDRadius.card))
    }

    static func page(_ feed: NoticeFeed) -> some View {
        NoticeHistoryPage(feed: feed, app: NoticeHistoryApp(words: MonitorNotices.words, icon: MonitorNotices.icon))
            .environment(\.pdTheme, AppLook.theme)
            .windowLook()
    }

    static func sample(now: Date = Date(), defaults: UserDefaults = .standard) -> MonitorNotices {
        let sample = MonitorNotices(folder: nil, defaults: defaults)
        func record(_ kind: String, _ title: String, _ place: String, minutesAgo: Double, last: NoticeStep.What,
                    who: NoticeStep.Who = .app, until: Date? = nil, code: String? = nil) {
            let at = now.addingTimeInterval(-60 * minutesAgo)
            sample.history.beginNow(NoticeEntry(kind: kind, title: title, place: place, steps: [
                NoticeStep(at: at, what: .shown, who: .app, code: code),
                NoticeStep(at: at.addingTimeInterval(4), what: last, who: who, until: until)
            ]))
        }
        record("limit", "Studio — Session", "82% used", minutesAgo: 2, last: .timedOut)
        record("limit", "Research — Week", "95% used", minutesAgo: 6, last: .snoozed,
               who: .you, until: now.addingTimeInterval(540))
        record("spend", "Studio — extra usage started", "$1.20 just used · $7.40 this month", minutesAgo: 12, last: .closed, who: .you)
        record("balance", "OpenRouter — balance", "$8.70 left · below $10.00", minutesAgo: 27, last: .phoneSent, code: "banner")
        return sample
    }
}
