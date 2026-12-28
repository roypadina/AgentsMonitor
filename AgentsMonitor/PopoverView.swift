import SwiftUI
import AppKit
import AgentsMonitorKit
import PadinaDesignSystem

/// One instance shared by every write here (Popover repaste + Settings' add/repaste flows) —
/// it's a stateless keychain writer, cheap to create once instead of per view instantiation.
private let credentialStore = CredentialStore()

@MainActor
struct PopoverView: View {
    private let store = AppStore.shared
    @State private var repasteAccount: Account?
    // Reset when the popover hides (MBX-23); Back (⌘[) returns to Main.
    @State private var page: Page = .main
    /// Expanded cards; every one collapses when the popover hides.
    @State private var expanded: Set<UUID> = RenderHooks.expanded
    @State private var span: GraphSpan = RenderHooks.span
    @State private var extraMonth = false

    private enum Page { case main, more }

    var body: some View {
        VStack(spacing: 0) {
            if page == .main { header }
            if page == .more {
                MorePage(onBack: { page = .main }, onRepaste: { repasteAccount = $0 })
            } else if store.accounts.isEmpty && !store.showsMoreEntry {
                emptyState
            } else {
                // Taller than the screen allows, the cards scroll under the header.
                CappedScroll(maxHeight: min(700, (NSScreen.main?.visibleFrame.height ?? 900) - PDHeaderHeight.full - 40)) { allPage }
            }
        }
        .frame(width: CGFloat(store.settings.look.popoverWidth))
        .background { shortcuts }
        .background(AppLook.theme.window)
        .windowLook()
        .background(PopoverWindowReader())  // the Ko-fi card's moment is this window closing (SupportPrompt.swift)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            // Hidden = back to the main page: expanded and detail state never survives a close.
            guard let w = note.object as? NSWindow, w === SupportPrompt.shared.popover, !w.occlusionState.contains(.visible) else { return }
            page = .main; expanded = []; span = RenderHooks.span; extraMonth = false
            PopoverExpansion.collapseShared()
        }
        .sheet(item: $repasteAccount) { account in
            RemoteCredentialsSheet(
                mode: .repaste(accountId: account.id, accountName: account.name),
                credentialStore: credentialStore
            )
        }
    }

    // MARK: All page

    /// Accounts, a card each, then Totals, OpenRouter, Anthropic API and the More entry, a card per section shown.
    private var allPage: some View {
        VStack(alignment: .leading, spacing: max(CGFloat(store.settings.look.cardGap), PDSpace.gap)) {
            if !store.popoverAccounts.isEmpty {
                AccountList(accounts: store.popoverAccounts, expanded: $expanded, span: $span, extraMonth: $extraMonth) { repasteAccount = $0 }
            }
            if TotalsSection.isShown(store) { section { TotalsSection() } }
            if store.openRouterConfigured { section { OpenRouterSection() } }
            if store.anthropicSpend != .off { section { AnthropicSpendSection() } }
            if !store.moreAccounts.isEmpty { section { MoreEntryRow { page = .more } } }
        }
        .padding(.horizontal, PDSpace.edge)
        .padding(.vertical, 12)
    }

    private func section(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content).padding(.vertical, 5).frame(maxWidth: .infinity).pdCard()
    }

    private var emptyState: some View {
        PDEmpty("No accounts yet", text: "Agents Monitor looks for Claude Code and Codex logins on this Mac. Add Gemini in Settings › Accounts.", icon: "person.crop.circle.badge.plus", role: .news) {
            Button("Add Account…") { SettingsWindow.shared.show(tab: "Accounts") }.pdButton(.filled, tip: "Open Settings › Accounts")
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }

    /// The whole state in one sentence, a ring of the accounts by how much room they have, and how fresh the numbers are (a click refreshes).
    private var header: some View {
        let standing = Standing(store.accounts.filter { $0.placement != .hidden }.compactMap { store.states[$0.id] }, look: store.settings.look)
        return PDHeader(standing.sentence, counts: standing.counts(narrow: store.settings.look.popoverWidth < 460), tip: standing.tip, status: status, refresh: refresh) {
            Text("Agents Monitor").font(PDType.heading).foregroundStyle(AppLook.theme.accent)
        } more: {
            menu
        }
    }

    private var status: PDStatus {
        if store.isRefreshing { return PDStatus("Refreshing…") }
        guard let last = store.lastRefresh else { return PDStatus("Never refreshed") }
        let snapshots = store.accounts.compactMap { store.states[$0.id] }
        let old = snapshots.compactMap { state -> Date? in if case .stale(let s, _) = state { s.fetchedAt } else { nil } }
        let fresh = snapshots.contains { if case .ok = $0 { true } else { false } }
        if !fresh, let from = old.max() { return PDStatus("Can't refresh · numbers from \(clockTime(from))", problem: true, tip: "Try again (⌘R)") }
        return PDStatus("Updated \(last.formatted(date: .omitted, time: .shortened))")
    }

    private var menu: some View {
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
            Image(systemName: "ellipsis.circle").font(.system(size: 16, weight: .semibold)).foregroundStyle(AppLook.theme.accent)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .pdTip("Settings, About, Support, Feedback, Quit")
        .accessibilityLabel("More: Settings, About, Support, Report a Bug, Request a Feature, Quit")
    }

    /// ⌘R, ⌘, and ⌘Q work with the menu closed too: a menu item's shortcut only fires once its menu is built.
    private var shortcuts: some View {
        Group {
            Button("Refresh") { refresh() }.keyboardShortcut("r")
            Button("Settings") { SettingsWindow.shared.show() }.keyboardShortcut(",")
            Button("Quit") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func refresh() { UsageData.count("refreshes"); Task { await store.refresh(); await store.refreshAnthropicSpendNow() } }
}

/// Expand/collapse state that lives outside PopoverView's own @State, put back to collapsed when the popover hides (one
/// place with the handler above, rule: menu-bar popovers close themselves): the open API key and total cards and the
/// Totals, OpenRouter and Anthropic API sections (kept in UserDefaults, so they would otherwise survive every close and
/// even a relaunch). A new expandable part
/// outside PopoverView must be reset here, and the hide test in CappedScrollTests must open it.
@MainActor
enum PopoverExpansion {
    static func collapseShared() {
        OpenKeys.shared.ids = []  // key cards and "total:" cards
        for key in KeySectionKeys.all { UserDefaults.standard.set(true, forKey: key) }
    }
}

/// Content at its own height, up to `maxHeight`, then it scrolls — whatever height it is offered. The height must not
/// follow the proposal: a MenuBarExtra window can lay the popover out with a zero (or stale, short) height on first open,
/// and 1.22.1's ViewThatFits fell back to its ScrollView, which takes exactly what it is offered: 0 pt, an empty popover.
/// Here the minimum size equals the ideal size, so the window has to fit the rows.
struct CappedScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        CappedHeight(maxHeight: maxHeight) { ScrollView { content.background(OverlayScroller()) } }
    }
}

/// One subview at its ideal height for the offered width (a ScrollView reports its content's), capped at `maxHeight`.
struct CappedHeight: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// A thin scroller that floats over the content and shows only while scrolling, whatever the system setting. With a mouse
/// attached (or "Show scroll bars: Always") macOS draws the wide legacy bar, which sits in the popover as a grey slab.
/// Placed in a ScrollView's content: it finds the NSScrollView around it and switches that one to the overlay style.
struct OverlayScroller: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ScrollerFinder() }
    func updateNSView(_ view: NSView, context: Context) { (view as? ScrollerFinder)?.apply() }

    final class ScrollerFinder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
            // The system setting flips (mouse plugged in): AppKit puts the scroll view back to it.
            NotificationCenter.default.removeObserver(self)
            NotificationCenter.default.addObserver(self, selector: #selector(apply), name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        }

        @objc func apply() {
            // SwiftUI may not have wrapped the content in its NSScrollView yet: look again after this layout pass.
            guard let scroll = enclosingScrollView else { DispatchQueue.main.async { [weak self] in self?.applyNow() }; return }
            Self.style(scroll)
        }

        private func applyNow() { if let scroll = enclosingScrollView { Self.style(scroll) } }

        static func style(_ scroll: NSScrollView) {
            scroll.scrollerStyle = .overlay
            scroll.autohidesScrollers = true
            scroll.hasHorizontalScroller = false
            scroll.verticalScroller?.controlSize = .small
            // Light knob on the dark card; the default knob follows the appearance on light.
            let dark = scroll.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            scroll.scrollerKnobStyle = dark ? .light : .default
        }
    }
}
