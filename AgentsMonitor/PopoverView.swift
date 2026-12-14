import SwiftUI
import AppKit
import AgentsMonitorKit

/// One instance shared by every write here (Popover repaste + Settings' add/repaste flows) —
/// it's a stateless keychain writer, cheap to create once instead of per view instantiation.
private let credentialStore = CredentialStore()

@MainActor
struct PopoverView: View {
    private let store = AppStore.shared
    @State private var repasteAccount: Account?
    // Reset when the popover hides (MBX-23); Back (⌘[) returns to Main.
    @State private var page: Page = .main
    @State private var filter = ""
    /// The account page showing in place of All (nil = All); reset like `page` when the popover hides.
    @State private var tab: UUID? = RenderHooks.tab
    @State private var span: GraphSpan = RenderHooks.span
    @State private var extraMonth = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Page { case main, more }

    var body: some View {
        VStack(spacing: 0) {
            if page == .more {
                MorePage(filter: $filter, onBack: { page = .main }, onRepaste: { repasteAccount = $0 }, onOpen: { open($0.id) })
            } else if store.accounts.isEmpty && !store.showsMoreEntry {
                emptyState
            } else {
                titleRow
                // Taller than the screen allows, the rows scroll so the footer (Settings, Quit) stays on it.
                CappedScroll(maxHeight: min(700, (NSScreen.main?.visibleFrame.height ?? 900) - 160)) {
                    ZStack(alignment: .top) {  // the page leaving and the one arriving overlap while they swap
                        if let current {
                            AccountDetailView(account: current, state: store.states[current.id] ?? .idle,
                                              span: $span, extraMonth: $extraMonth, onRepaste: { repasteAccount = current })
                                .id(current.id)
                                .transition(pageSwap)
                        } else {
                            allPage.transition(pageSwap)
                        }
                    }
                }
            }
            Divider()
            footer
        }
        .frame(width: 400)
        .background(PopoverWindowReader())  // the Ko-fi card's moment is this window closing (SupportPrompt.swift)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            // Hidden = back to the main page: expanded and detail state never survives a close.
            guard let w = note.object as? NSWindow, w === SupportPrompt.shared.popover, !w.occlusionState.contains(.visible) else { return }
            page = .main; filter = ""; tab = RenderHooks.tab; span = RenderHooks.span; extraMonth = false
        }
        .sheet(item: $repasteAccount) { account in
            RemoteCredentialsSheet(
                mode: .repaste(accountId: account.id, accountName: account.name),
                credentialStore: credentialStore
            )
        }
    }

    /// Every account the title menu and the ‹ › buttons go through: all but the hidden ones, More-page ones included.
    private var tabs: [Account] { store.accounts.filter { $0.placement != .hidden } }
    /// The open account page; nil (or an account since hidden or removed) = All.
    private var current: Account? { tab.flatMap { id in tabs.first { $0.id == id } } }

    private var pageSwap: AnyTransition { reduceMotion ? .identity : .opacity.combined(with: .offset(y: 4)) }

    private func open(_ id: UUID?) {
        page = .main
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) { tab = id }
    }

    /// ‹ › wrap around; from All, ‹ is the last account and › the first.
    private func step(_ by: Int) {
        guard !tabs.isEmpty else { return }
        let index = current.flatMap { tabs.firstIndex(of: $0) }
        let next = index.map { ($0 + by + tabs.count) % tabs.count } ?? (by < 0 ? tabs.count - 1 : 0)
        open(tabs[next].id)
    }

    // MARK: Title row

    /// The account pop-up (All accounts, then each account with its fullest limit or its status, the open one
    /// checked), the Local capsule, and ‹ › through the accounts.
    private var titleRow: some View {
        HStack(spacing: 6) {
            Menu {
                Toggle("All accounts", isOn: selection(nil))
                Divider()
                ForEach(tabs) { account in
                    Toggle(isOn: selection(account.id)) {
                        Label("\(account.name) — \(menuDetail(account))", systemImage: account.provider.iconSystemName)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    if let current { ProviderGlyph(provider: current.provider, size: 12) }
                    Text(current?.name ?? "All accounts").font(.headline).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose an account")
            .accessibilityLabel("Account: \(current?.name ?? "All accounts")")
            if let current, current.isLocal { LocalCapsule() }
            Spacer(minLength: 0)
            if !tabs.isEmpty {
                Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 20, height: 20) }
                    .help(stepName(-1).map { "Previous account: \($0)" } ?? "")
                    .accessibilityLabel(stepName(-1).map { "Previous account: \($0)" } ?? "Previous account")
                Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 20, height: 20) }
                    .help(stepName(1).map { "Next account: \($0)" } ?? "")
                    .accessibilityLabel(stepName(1).map { "Next account: \($0)" } ?? "Next account")
            }
        }
        .buttonStyle(.borderless)
        .padding(.leading, popoverInset)
        .padding(.trailing, popoverInset - 4)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func selection(_ id: UUID?) -> Binding<Bool> {
        Binding(get: { current?.id == id }, set: { if $0 { open(id) } })
    }

    private func stepName(_ by: Int) -> String? {
        guard !tabs.isEmpty else { return nil }
        let index = current.flatMap { tabs.firstIndex(of: $0) }
        return tabs[index.map { ($0 + by + tabs.count) % tabs.count } ?? (by < 0 ? tabs.count - 1 : 0)].name
    }

    /// "49%" for an account with numbers, else its status ("Credentials expired").
    private func menuDetail(_ account: Account) -> String {
        let state = store.states[account.id] ?? .idle
        switch state {
        case .ok(let s), .stale(let s, _): return s.worstPercent.map { "\($0)%" } ?? "no limits"
        default: return compactNote(account: account, state: state)?.text ?? ""
        }
    }

    // MARK: All page

    private var allPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !store.popoverAccounts.isEmpty {
                AccountList(accounts: store.popoverAccounts, onOpen: { open($0.id) }) { repasteAccount = $0 }
                if store.showsMoreEntry || store.anthropicSpend != .off { PopoverDivider() }
            }
            if store.showsMoreEntry {
                OpenRouterHeaderRow { page = .more }
                ForEach(store.popoverKeys) { OpenRouterKeyRow(config: $0) }
                if store.anthropicSpend != .off { PopoverDivider() }
            }
            AnthropicSpendSection()
        }
        .padding(.bottom, 6)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No accounts yet", systemImage: "person.crop.circle.badge.plus")
        } description: {
            Text("Agents Monitor looks for Claude Code and Codex logins on this Mac.")
        } actions: {
            Button("Add Account…") { SettingsWindow.shared.show() }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }

    private var footer: some View {
        HStack(spacing: 4) {
            // Drops the word before it would cut the time to "Update…".
            Group {
                if let last = store.lastRefresh {
                    let time = last.formatted(date: .omitted, time: .shortened)
                    ViewThatFits {
                        Text("Updated \(time)")
                        Text(time)
                    }
                } else {
                    Text("Never refreshed")
                }
            }
            .lineLimit(1)
            .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button { refresh() } label: { Image(systemName: "arrow.clockwise").frame(width: 22, height: 22) }
                .buttonStyle(.borderless)
                .keyboardShortcut("r")
                .disabled(store.isRefreshing)
                .help("Refresh (⌘R)")
                .accessibilityLabel("Refresh")
            Menu {
                Button("Settings…") { SettingsWindow.shared.show() }.keyboardShortcut(",")
                Button("About") { AboutInfo.showWindow() }
                Button("Support ☕") { SupportPrompt.shared.openKofi() }
                Divider()
                Button(FeedbackKind.bug.menuTitle) { FeedbackWindow.show(.bug) }
                Button(FeedbackKind.feature.menuTitle) { FeedbackWindow.show(.feature) }
                Divider()
                Button("Quit") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Settings, About, Support, Feedback, Quit")
            .accessibilityLabel("More: Settings, About, Support, Report a Bug, Request a Feature, Quit")
        }
        // ⌘, and ⌘Q work with the menu closed too: a menu item's shortcut only fires once its menu is built.
        .background {
            Group {
                Button("Settings") { SettingsWindow.shared.show() }.keyboardShortcut(",")
                Button("Quit") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
            }
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
        }
        .font(.caption)
        .padding(.leading, popoverInset)
        .padding(.trailing, popoverInset - 4)
        .padding(.vertical, 6)
    }

    private func refresh() { UsageData.count("refreshes"); Task { await store.refresh(); await store.refreshAnthropicSpendNow() } }
}

// MARK: - Account list

/// Fill-pill rows under their "5h 7d F" heads; a row opens that account's page.
@MainActor
struct AccountList: View {
    let accounts: [Account]
    var onOpen: (Account) -> Void
    var onRepaste: (Account) -> Void
    private let store = AppStore.shared

    var body: some View {
        PillHeader(accounts: accounts, states: store.states)
        ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
            AccountPillRow(account: account, state: store.states[account.id] ?? .idle, index: index,
                           onOpen: { onOpen(account) }, onRepaste: { onRepaste(account) })
        }
    }
}

/// Content at its own height up to `maxHeight`; when the window gives it less, it scrolls instead of squeezing its
/// rows. Stateless on purpose: the first layout pass already sees the real content (a measured-height @State starts
/// at 0 and a MenuBarExtra window may never grow back), and a bare ScrollView collapses to zero height in one.
struct CappedScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(maxHeight: maxHeight)
    }
}
