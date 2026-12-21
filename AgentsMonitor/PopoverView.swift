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
    /// Expanded cards; every one collapses when the popover hides.
    @State private var expanded: Set<UUID> = RenderHooks.expanded
    @State private var span: GraphSpan = RenderHooks.span
    @State private var extraMonth = false
    @Environment(\.colorScheme) private var scheme

    private enum Page { case main, more }

    var body: some View {
        VStack(spacing: 0) {
            if page == .more {
                MorePage(onBack: { page = .main }, onRepaste: { repasteAccount = $0 })
            } else if store.accounts.isEmpty && !store.showsMoreEntry {
                emptyState
            } else {
                // Taller than the screen allows, the cards scroll so the footer (Settings, Quit) stays on it.
                CappedScroll(maxHeight: min(760, (NSScreen.main?.visibleFrame.height ?? 900) - 120)) { allPage }
            }
            Divider()
            footer
        }
        .frame(width: CGFloat(store.settings.look.popoverWidth))
        // Blacker than the stock material in dark mode (Roy, 2026-12-14); light mode keeps the system look.
        .background(scheme == .dark ? Color.black.opacity(0.45) : Color.clear)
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

    /// Accounts, then Totals, OpenRouter, Anthropic API and the More entry, a divider between the parts shown.
    private var allPage: some View {
        let accounts = !store.popoverAccounts.isEmpty, totals = TotalsSection.isShown(store)
        let openRouter = store.openRouterConfigured, anthropic = store.anthropicSpend != .off, more = !store.moreAccounts.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            if accounts {
                AccountList(accounts: store.popoverAccounts, expanded: $expanded, span: $span, extraMonth: $extraMonth) { repasteAccount = $0 }
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                    .padding(.bottom, 4)
            }
            if totals {
                if accounts { PopoverDivider() }
                TotalsSection()
            }
            if openRouter {
                if accounts || totals { PopoverDivider() }
                OpenRouterSection()
            }
            if anthropic {
                if accounts || totals || openRouter { PopoverDivider() }
                AnthropicSpendSection()
            }
            if more {
                if accounts || totals || openRouter || anthropic { PopoverDivider() }
                MoreEntryRow { page = .more }
            }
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
