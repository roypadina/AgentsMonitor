import SwiftUI
import AgentsMonitorKit

/// Agents Monitor's side of the guide kit (GuideState.swift + GuideWindow.swift are vendored and identical in every
/// app): the adapter, the pages and their pictures. A change users can see updates this file in the same change: a
/// `news` page stamped NEXT (or, for a feature that has one, an updated stamp of NEXT plus a changed line), every
/// `tour` page that describes it, and the CHANGELOG.
@MainActor
enum GuideApp {
    static let name = "Agents Monitor"
    static let releaseNotes = URL(string: "https://apps.roypadina.synology.me/apps/agents-monitor/")!
    static var version: String { AboutInfo.version }
    /// Other windows the guide waits for: Welcome, the Ko-fi card, the popover, a sheet in Settings.
    static var isBusy: Bool {
        WelcomeWindow.isShowing || SupportPrompt.shared.showing || SupportPrompt.shared.popover?.isVisible == true
            || NSApp.windows.contains { $0.attachedSheet != nil }
    }
    /// The app's other windows go the same way: Dock icon while open, forceful activate, keepFront.
    static func present(_ window: NSWindow) { AccessoryWindows.shared.show(window) }

    /// A release with Added/Changed entries that deliberately gets no What's New page: set to that version.
    static let reviewedFor = "1.16.0"

    static let tour: [GuidePage] = [
        GuidePage(tour: "menu-bar", introduced: "1.16.0",
                  title: "Agents Monitor lives in the menu bar",
                  text: "Its dots and numbers show how much of each account's limits you've used, green through red. Click them to open the popover with all your accounts.",
                  picture: "The menu bar with three usage dots and percents, and the popover open below it.", art: .menuBar),
        GuidePage(tour: "popover", introduced: "1.16.0",
                  title: "Every limit at a glance",
                  text: "Each account is one row with small bars for its Session, Week and per-model limits. A second line shows only when an account needs you. Click a row for reset times and pacing.",
                  picture: "Three account rows with meter chips, one with a warning line.", art: .rows),
        GuidePage(tour: "graphs", introduced: "1.16.0",
                  title: "See how fast you use it",
                  text: "Click the chart button in an open card to turn it over to graphs of each limit. Click the 24h chip to switch to 7 days or 30 days.",
                  picture: "An account card turned over to its usage graphs.", art: .graphs),
        GuidePage(tour: "alerts", introduced: "1.16.0",
                  title: "Warned before a limit runs out",
                  text: "At 80% and again at 95%, you get a notification and a toast with sound, or an ntfy push to your phone. Change both in Settings › Alerts, and pick Mac alerts or ntfy alerts per account.",
                  picture: "Two alert toasts, one critical and one warning.", art: .alerts),
        GuidePage(tour: "accounts", introduced: "1.16.0",
                  title: "Your accounts are found for you",
                  text: "Claude Code and Codex logins on this Mac are added by themselves. In Settings › Accounts, click + to add another, rename one, or choose where it shows with Show in.",
                  picture: "The accounts list in Settings with one account selected and its Show in setting.", art: .accounts),
        GuidePage(tour: "api-spend", introduced: "1.16.0",
                  title: "Watch API spend too",
                  text: "Settings › OpenRouter tracks your OpenRouter keys and credit balance, with spend alerts. Settings › Anthropic API lists each Claude Console API key with its last 30 days of spend.",
                  picture: "OpenRouter balance and key spend, and Anthropic API spend per key.", art: .apiSpend),
        GuidePage(tour: "menu", introduced: "1.16.0",
                  title: "Right-click for the rest",
                  text: "Right-click the menu-bar icon for Check for Updates, Settings, About and this guide. The Agents Monitor Guide is also in Settings › General and in About.",
                  picture: "The menu-bar icon's right-click menu.", art: .menu)
    ]

    /// What's New pages, one per feature worth showing after an update.
    static let news: [GuidePage] = [
        GuidePage(news: "guide", introduced: "1.16.0",
                  title: "New: the Agents Monitor Guide",
                  text: "A short guide walks through the menu bar, the popover, alerts and accounts. Open it any time from the menu-bar icon's right-click menu, Settings › General or About.",
                  picture: "The first page of the Agents Monitor Guide.", art: .menuBar, guide: "menu-bar")
    ]
}

/// One picture per page; a What's New page adds its case here and its view in `GuidePicture`.
enum GuideArt: CaseIterable { case menuBar, rows, graphs, alerts, accounts, apiSpend, menu }

/// One page's picture: the app's own rows, chips, graphs and toasts fed made-up accounts and numbers (the live store's
/// accounts never show), plus drawn mocks where the real view reads the store. Dates are offsets from now, built on
/// each draw, so countdowns stay put.
@MainActor
struct GuidePicture: View {
    let art: GuideArt

    var body: some View {
        switch art {
        case .menuBar: menuBar
        case .rows: card(width: 440) { rows(Sample.all).padding(8) }
        case .graphs: graphs
        case .alerts: alerts
        case .accounts: accounts
        case .apiSpend: apiSpend
        case .menu: menu
        }
    }

    /// Made-up accounts; their ids are in no store, so no email or history attaches to them.
    private enum Sample {
        static let claude = Account(name: "Claude", kind: .local(configDirPath: "/Users/example/.claude"), provider: .claude)
        static let claude2 = Account(name: "Claude 2", kind: .local(configDirPath: "/Users/example/.claude-2"), provider: .claude)
        static let codex = Account(name: "Codex", kind: .local(configDirPath: "/Users/example/.codex"), provider: .codex)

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

    private func card<C: View>(width: CGFloat, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(width: width)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
    }

    private func rows(_ accounts: [(Account, AccountState)]) -> some View {
        VStack(spacing: 6) {
            ForEach(accounts, id: \.0.id) { AccountRow(account: $0.0, state: $0.1, onToggle: {}, onRepaste: {}) }
        }
        .fixedSize(horizontal: false, vertical: true)  // rows keep their popover height
    }

    private var menuBar: some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 14) {
                Image(systemName: "wifi")
                Image(systemName: "battery.75percent")
                HStack(spacing: 4) {
                    Image(nsImage: UsageDot.composite(percents: [64, 93, 37], diameter: 9))
                    Text("c 64% · c2 93% · x 37%")
                }
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
            }
            .font(.callout)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .frame(width: 440, alignment: .trailing)
            .background(.bar, in: RoundedRectangle(cornerRadius: 6))
            card(width: 440) { rows(Array(Sample.all.prefix(2))).padding(8) }
        }
    }

    private var graphs: some View {
        let now = Date()
        // Made-up shapes: a session that climbs and resets every 5 hours, a week that creeps up.
        let session = stride(from: 0.0, through: 86400, by: 1800).map { age in
            (date: now.addingTimeInterval(-age), value: (18000 - age.truncatingRemainder(dividingBy: 18000)) / 18000 * 70)
        }
        let week = stride(from: 0.0, through: 86400, by: 1800).map { age in (date: now.addingTimeInterval(-age), value: 41 - age / 86400 * 12) }
        return card(width: 420) {
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    Text("Claude").font(.headline)
                    ProviderBadge(provider: .claude)
                    Spacer()
                    Text("24h").font(.caption2)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                    Image(systemName: "chart.bar.xaxis").font(.caption).foregroundStyle(.tint)
                }
                LimitGraphRow(label: "Session", value: "64%", color: .green, points: session, since: now.addingTimeInterval(-86400))
                    .frame(height: 56)
                LimitGraphRow(label: "Week", value: "41%", color: .green, points: week, since: now.addingTimeInterval(-86400))
                    .frame(height: 56)
            }
            .padding(12)
        }
    }

    private var alerts: some View {
        VStack(spacing: 8) {
            ToastContent(alert: AgentsMonitorKit.Alert(accountId: Sample.claude2.id, accountName: "Claude 2", key: "weekly_all", title: "Claude 2: Week at 95%",
                                      body: "Resets in 31h. Consider switching account.", level: .critical))
            ToastContent(alert: AgentsMonitorKit.Alert(accountId: Sample.codex.id, accountName: "Codex", key: "session", title: "Codex: Session at 80%",
                                      body: "Resets in 1h 05m", level: .warning))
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

    private var accounts: some View {
        card(width: 440) {
            VStack(spacing: 2) {
                accountLine(Sample.claude, "Local")
                accountLine(Sample.claude2, "Remote", selected: true)
                accountLine(Sample.codex, "Local")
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
                    HStack {
                        Text("OpenRouter").font(.subheadline.weight(.semibold))
                        Text("· balance $42.00 · $3.20 today · 6 keys").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    spendLine("example-agent", "$3.20 · $18.40 · $61.10")
                }
                .padding(10)
            }
            card(width: 420) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Anthropic API").font(.subheadline.weight(.semibold))
                        Text("last 30 days").font(.caption).foregroundStyle(.secondary)
                    }
                    spendLine("ci-runner", "$12.40")
                    spendLine("eval-batch", "$48.10")
                    Divider()
                    spendLine("Total", "$60.50")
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
                Image(nsImage: UsageDot.composite(percents: [64, 93, 37], diameter: 9))
                Text("c 64% · c2 93% · x 37%")
            }
            .font(.callout)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
            card(width: 240) {
                VStack(alignment: .leading, spacing: 1) {
                    menuRow("Check for Updates…")
                    Divider().padding(.vertical, 2)
                    menuRow("Settings…", key: "⌘,")
                    menuRow("About Agents Monitor")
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
