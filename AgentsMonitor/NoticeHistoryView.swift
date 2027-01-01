#if os(macOS)
import AppKit
import PadinaDesignSystem
import SwiftUI

public struct NoticeButton: Identifiable {
    public struct MenuItem: Identifiable {
        public let id: String
        public let title: String
        public let symbol: String?
        public let disabled: Bool
        public let run: @MainActor () -> Void

        public init(id: String, title: String, symbol: String? = nil, disabled: Bool = false,
                    run: @escaping @MainActor () -> Void) {
            (self.id, self.title, self.symbol, self.disabled, self.run) = (id, title, symbol, disabled, run)
        }
    }

    public let id: String
    public let title: String
    public let symbol: String?
    public let tip: String
    public let prominent: Bool
    public let disabled: Bool
    public let menu: [MenuItem]?
    public let run: (@MainActor () -> Void)?

    public init(id: String, title: String, symbol: String? = nil, tip: String = "",
                prominent: Bool = false, disabled: Bool = false, run: @escaping @MainActor () -> Void) {
        (self.id, self.title, self.symbol, self.tip) = (id, title, symbol, tip)
        (self.prominent, self.disabled, self.menu, self.run) = (prominent, disabled, nil, run)
    }

    public init(id: String, title: String, symbol: String? = nil, tip: String = "",
                prominent: Bool = false, disabled: Bool = false, menu: [MenuItem]) {
        (self.id, self.title, self.symbol, self.tip) = (id, title, symbol, tip)
        (self.prominent, self.disabled, self.menu, self.run) = (prominent, disabled, menu, nil)
    }
}

public struct NoticeLive {
    public var buttons: [NoticeButton]
    public var why: String?
    public var showing: Bool
    public var currentFailure: Bool

    public init(buttons: [NoticeButton] = [], why: String? = nil, showing: Bool = false, currentFailure: Bool = false) {
        (self.buttons, self.why, self.showing, self.currentFailure) = (buttons, why, showing, currentFailure)
    }

    fileprivate var hasAction: Bool {
        buttons.contains { button in
            !button.disabled && (button.menu?.contains { !$0.disabled } ?? true)
        }
    }
}

@MainActor public struct NoticeHistoryApp {
    public var live: (NoticeEntry) -> NoticeLive
    public var words: (NoticeStep) -> String?
    public var icon: (String) -> PDIcon
    public var retention: (Int) -> String
    public var reload: () -> Void

    public init(live: @escaping (NoticeEntry) -> NoticeLive = { _ in NoticeLive() },
                words: @escaping (NoticeStep) -> String? = { _ in nil },
                icon: @escaping (String) -> PDIcon = { _ in "bell" },
                retention: @escaping (Int) -> String = { "Kept on this Mac for \($0) \($0 == 1 ? "day" : "days")" },
                reload: @escaping () -> Void = {}) {
        (self.live, self.words, self.icon, self.retention, self.reload) = (live, words, icon, retention, reload)
    }

    /// The rendered button carries ids only. Its closure may refer to news that has since moved on.
    @discardableResult
    func invoke(_ id: String, item: String? = nil, for entry: NoticeEntry) -> Bool {
        guard let button = live(entry).buttons.first(where: { $0.id == id }), !button.disabled else { return false }
        let run: (@MainActor () -> Void)?
        if let item { run = button.menu?.first(where: { $0.id == item && !$0.disabled })?.run }
        else { run = button.run }
        guard let run else { return false }
        run()
        return true
    }
}

@MainActor @Observable public final class NoticeFeed {
    public let history: NoticeHistory
    public private(set) var loaded = NoticeHistory.Loaded()
    public private(set) var loading = true
    public private(set) var clearProblem: String?
    public var openID: UUID?
    fileprivate private(set) var revision = 0
    @ObservationIgnored private var request = 0

    public init(history: NoticeHistory) {
        self.history = history
        history.onChange = { [weak self] in
            Task { @MainActor in self?.reload() }
        }
        reload()
    }

    public func reload() {
        request += 1
        let current = request
        history.load { [weak self] loaded in
            Task { @MainActor in
                guard let self, current == self.request else { return }
                self.loaded = loaded
                self.revision &+= 1
                self.loading = false
                if let openID = self.openID, !loaded.entries.contains(where: { $0.id == openID }) {
                    self.openID = nil
                }
            }
        }
    }

    /// Time alone can take a button away (a meeting ends).
    fileprivate func refreshLive() { revision &+= 1 }

    public func clear() async {
        clearProblem = nil
        do {
            try await Task.detached(priority: .utility) { [history] in try history.clear() }.value
            reload()
        } catch {
            clearProblem = "Could not clear the notification history. \(error.localizedDescription)"
        }
    }

    public func dismissClearProblem() { clearProblem = nil }
}

@MainActor public struct NoticeHistoryPage: View {
    private let feed: NoticeFeed
    private let app: NoticeHistoryApp
    private let days: Int
    private let toolbarSearch: Binding<String>?
    private let shows: ((NoticeEntry) -> Bool)?
    @State private var localSearch = ""
    @State private var missedOnly = false
    @State private var asksClear = false
    @State private var clearing = false
    @FocusState private var searchFocused: Bool
    @Environment(\.pdTheme) private var theme
    @Environment(\.calendar) private var calendar

    /// `shows`: only these entries, for an app that lists one account at a time. Clear still deletes them all, and says so.
    public init(feed: NoticeFeed, app: NoticeHistoryApp? = nil, days: Int = 7,
                search: Binding<String>? = nil, shows: ((NoticeEntry) -> Bool)? = nil) {
        self.feed = feed
        self.app = app ?? NoticeHistoryApp()
        self.days = days
        toolbarSearch = search
        self.shows = shows
    }

    private var query: String { (toolbarSearch?.wrappedValue ?? localSearch).trimmingCharacters(in: .whitespacesAndNewlines) }

    public var body: some View {
        VStack(spacing: 0) {
            if let problem = feed.clearProblem {
                PDBanner(problem, lines: nil) {
                    Button("Dismiss", systemImage: "xmark") { feed.dismissClearProblem() }
                        .labelStyle(.iconOnly).pdButton(tip: "Dismiss")
                }
                .padding(.horizontal, PDSpace.edge).padding(.top, 8)
            }
            if feed.loading {
                PDLoading("Loading notification history", text: "")
                    .frame(maxHeight: .infinity)
            } else if let problem = feed.loaded.problem {
                PDEmpty("Could not show notification history", text: problem, icon: "exclamationmark.triangle", role: .fix) {
                    Button("Try Again", action: reload).pdButton(tip: "Reload notification history")
                }
                .frame(maxHeight: .infinity)
            } else if feed.loaded.entries.isEmpty {
                PDEmpty("No notifications yet", text: "From now on, every notification is listed here with what happened to it. Earlier ones were not kept.",
                        icon: "clock.arrow.circlepath", role: .quiet).frame(maxHeight: .infinity)
            } else {
                contents
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.window)
        .alert("Clear notification history?", isPresented: $asksClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear History", role: .destructive, action: clear)
        } message: {
            Text(shows == nil ? "This deletes the notification history kept on this Mac."
                 : "This deletes the notification history kept on this Mac, also what this list does not show.")
        }
        .onAppear {
            if feed.history.changedOnDisk() { feed.reload() }
        }
        .onChange(of: feed.openID, initial: true) { _, id in
            // Opened from elsewhere in the app: nothing may hide it.
            guard let id, let entry = feed.loaded.entries.first(where: { $0.id == id }) else { return }
            if missedOnly, entry.outcome(showing: false) != .missed { missedOnly = false }
            if !localSearch.isEmpty, filtered([entry]).isEmpty { localSearch = "" }
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                feed.refreshLive()
            }
        }
    }

    @ViewBuilder private var contents: some View {
        let scope = shows.map { feed.loaded.entries.filter($0) } ?? feed.loaded.entries
        if scope.isEmpty {
            PDEmpty("No notifications here", text: "The history has other notifications that this list does not show.",
                    icon: "clock.arrow.circlepath", role: .quiet).frame(maxHeight: .infinity)
        } else {
            list(scope)
        }
    }

    private func list(_ scope: [NoticeEntry]) -> some View {
        let entries = filtered(scope)
        let missed = entries.filter { $0.outcome(showing: false) == .missed }
        let matching = missedOnly ? missed : entries
        let groups = grouped(matching)
        return VStack(spacing: 0) {
            filters(all: entries.count, missed: missed.count)
            if feed.loaded.limited {
                PDBanner("Only the 50,000 most recent notifications are kept.", symbol: "clock.arrow.circlepath", role: .quiet) {}
                    .padding(.horizontal, PDSpace.edge).padding(.top, 8)
            }
            if matching.isEmpty {
                if query.isEmpty {
                    PDEmpty("Nothing missed", icon: "checkmark").frame(maxHeight: .infinity)
                } else {
                    PDEmpty("No results", text: "No notifications match your search.", icon: "magnifyingglass", role: .quiet)
                        .frame(maxHeight: .infinity)
                }
            } else {
                NoticeHistoryList(feed: feed, app: app, groups: groups, matching: matching)
            }
            if !matching.isEmpty { footer }
        }
    }

    private func filtered(_ entries: [NoticeEntry]) -> [NoticeEntry] {
        let query = query
        guard !query.isEmpty else { return entries }
        return entries.filter { entry in
            entry.title.localizedStandardContains(query) || entry.place.localizedStandardContains(query)
                || entry.text?.localizedStandardContains(query) == true
        }
    }

    private func grouped(_ entries: [NoticeEntry]) -> [NoticeHistoryDay] {
        var days: [NoticeHistoryDay] = []
        for entry in entries {
            let day = calendar.startOfDay(for: entry.lastShown ?? entry.steps.first?.at ?? .distantPast)
            if let last = days.indices.last, days[last].id == day { days[last].entries.append(entry) }
            else { days.append(NoticeHistoryDay(id: day, entries: [entry])) }
        }
        return days
    }

    private func filters(all: Int, missed: Int) -> some View {
        VStack(spacing: 8) {
            if toolbarSearch == nil {
                let shape = RoundedRectangle(cornerRadius: PDRadius.chip, style: .continuous)
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(theme.secondaryInk).accessibilityHidden(true)
                    TextField("Search history", text: $localSearch).textFieldStyle(.plain)
                        .font(PDType.font(13)).focused($searchFocused)

                    if !localSearch.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") { localSearch = "" }
                            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(theme.secondaryInk)
                    }
                }
                .padding(.horizontal, 10).frame(height: 27).background(shape.fill(theme.soft))
                .overlay(shape.strokeBorder(theme.stroke, lineWidth: 1).allowsHitTesting(false))
                .background {  // Command-F wherever the focus is
                    Button("Search history") { searchFocused = true }.keyboardShortcut("f").opacity(0).accessibilityHidden(true)
                }
            }
            HStack(spacing: PDSpace.gap) {
                Button { missedOnly = false } label: { PDChip("All", count: all, chosen: !missedOnly) }.buttonStyle(.plain)
                Button { missedOnly = true } label: { PDChip("Missed", count: missed, chosen: missedOnly) }.buttonStyle(.plain)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, PDSpace.edge).padding(.top, 10).padding(.bottom, 2)
    }

    private var footer: some View {
        HStack {
            Text(verbatim: app.retention(days)).font(PDType.meta).foregroundStyle(theme.secondaryInk)
            Spacer()
            Button("Clear…") { asksClear = true }.pdButton(tip: "Clear notification history").disabled(clearing)
        }
        .padding(.horizontal, PDSpace.edge).padding(.vertical, 9)
        .overlay(alignment: .top) { Rectangle().fill(theme.stroke).frame(height: 1) }
        .background(theme.window)
    }

    private func reload() {
        app.reload()
        feed.reload()
    }

    private func clear() {
        clearing = true
        Task {
            await feed.clear()
            clearing = false
        }
    }
}

private struct NoticeHistoryDay: Identifiable {
    let id: Date
    var entries: [NoticeEntry]
}

@MainActor private struct NoticeHistoryList: View {
    let feed: NoticeFeed
    let app: NoticeHistoryApp
    let groups: [NoticeHistoryDay]
    let matching: [NoticeEntry]
    @State private var selection: UUID?
    @FocusState private var listFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.calendar) private var calendar

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: PDSpace.gap) {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.entries) { entry in
                                NoticeCard(entry: entry, app: app, open: feed.openID == entry.id,
                                           selected: selection == entry.id, revision: feed.revision) {
                                    listFocused = true
                                    toggle(entry.id)
                                } afterAction: {
                                    feed.reload()
                                }
                                .id(entry.id)
                            }
                        } header: {
                            PDHeading(dayName(group.id))
                        }
                    }
                }
                .padding(.horizontal, PDSpace.card).padding(.bottom, 12)
            }
            .focusable().focusEffectDisabled().focused($listFocused).defaultFocus($listFocused, true)
            .onChange(of: feed.openID, initial: true) { _, id in
                guard let id, id != selection else { return }  // a click here has selected it
                selection = id
                Task { proxy.scrollTo(id, anchor: .center) }  // after the list has it
            }
            .onKeyPress(keys: [.upArrow, .downArrow, .home, .end, .space, .return, .escape], phases: [.down, .repeat]) { event in
                guard listFocused else { return .ignored }
                let index = matching.firstIndex { $0.id == selection }
                switch event.key {
                case .upArrow: move(to: index.map { $0 - 1 } ?? matching.count - 1, in: matching, proxy: proxy)
                case .downArrow: move(to: index.map { $0 + 1 } ?? 0, in: matching, proxy: proxy)
                case .home: move(to: 0, in: matching, proxy: proxy)
                case .end: move(to: matching.count - 1, in: matching, proxy: proxy)
                case .return, .space:
                    if event.phase == .down {
                        let entry = matching[index ?? 0]
                        toggle(entry.id)
                        if index == nil { proxy.scrollTo(entry.id, anchor: .top) }
                    }
                case .escape:
                    guard feed.openID != nil else { return .ignored }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { feed.openID = nil }
                default: return .ignored
                }
                return .handled
            }
        }
    }

    private func move(to index: Int, in matching: [NoticeEntry], proxy: ScrollViewProxy) {
        let entry = matching[min(max(index, 0), matching.count - 1)]
        selection = entry.id
        proxy.scrollTo(entry.id)
    }

    private func toggle(_ id: UUID) {
        selection = id
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
            feed.openID = feed.openID == id ? nil : id
        }
    }

    private func dayName(_ date: Date) -> String {
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

@MainActor private struct NoticeCard: View {
    let entry: NoticeEntry
    let app: NoticeHistoryApp
    let open: Bool
    let selected: Bool
    // Reload also refreshes live buttons when the file contents did not change.
    let revision: Int
    let toggle: () -> Void
    let afterAction: () -> Void
    @Environment(\.pdTheme) private var theme

    var body: some View {
        let live = app.live(entry)
        let outcome = entry.outcome(showing: live.showing)
        let role = pillRole(outcome, live: live)
        let status = NoticeWords.pill(outcome, step: entry.outcomeStep, words: app.words)
        let row = rowContent(outcome, role: role, live: live, status: status)
        Group {
            if open {
                PDRow(row, details: details(live: live, outcome: outcome), click: toggle)
            } else {
                PDRow(row, click: toggle)
                    .accessibilityActions {
                        ForEach(live.buttons.filter { !$0.disabled }) { button in
                            if let menu = button.menu {
                                ForEach(menu.filter { !$0.disabled }) { item in
                                    Button("\(button.title), \(item.title)") { run(button.id, item: item.id) }
                                }
                            } else {
                                Button(button.title) { run(button.id) }
                            }
                        }
                    }
            }
        }
        .pdCard()
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: PDRadius.inner, style: .continuous)
                    .strokeBorder(theme.accent, lineWidth: 2).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func rowContent(_ outcome: NoticeOutcome, role: PDRole, live: NoticeLive, status: String) -> PDRowContent {
        // PDRow fills a leading pill that matches a sign needing action.
        let sign: PDRole
        switch outcome {
        case .showing, .missed: sign = .quiet
        case .failed where !live.currentFailure: sign = .quiet
        default: sign = role
        }
        var row = PDRowContent(entry.title, role: sign, kind: PDKind(entry.kind, icon: app.icon(entry.kind)))
        row.place = entry.place
        row.age = (entry.lastShown ?? entry.steps.first?.at).map { NoticeWords.time($0) } ?? ""
        row.spoken = entry.spokenSummary(showing: live.showing, words: app.words)
        if !open {
            let symbol = entry.outcomeStep.map(\.historySymbol) ?? "bell"
            row.pills = [PDPill(status, symbol: symbol, role: role, filled: outcome == .failed && live.currentFailure)]
        }
        return row
    }

    private func pillRole(_ outcome: NoticeOutcome, live: NoticeLive) -> PDRole {
        switch outcome {
        case .showing: .turn
        case .snoozed: .waiting
        case .missed: live.hasAction ? .turn : .quiet
        case .failed: .fix
        case .handled: .done
        case .quiet: .quiet
        }
    }

    private func details(live: NoticeLive, outcome: NoticeOutcome) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            if let text = entry.text {
                let right = NoticeWords.isRightToLeft(text), mark = "\u{200F}"   // for a line that starts with a Latin word
                Text(verbatim: right ? mark + text.replacingOccurrences(of: "\n", with: "\n" + mark) : text)
                    .font(PDType.font(13)).foregroundStyle(theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, right ? .rightToLeft : .leftToRight)
            }
            if !live.buttons.isEmpty || live.why != nil {
                buttons(live, outcome: outcome)
                if !entry.steps.isEmpty { Rectangle().fill(theme.stroke).frame(height: 1).accessibilityHidden(true) }
            }
            if !entry.steps.isEmpty { NoticeTimeline(entry: entry, words: app.words) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: PDRadius.inner, style: .continuous).fill(theme.soft))
    }

    private func buttons(_ live: NoticeLive, outcome: NoticeOutcome) -> some View {
        let labeled = live.buttons.prefix(3)
        let more = live.buttons.dropFirst(3)
        let mayFill: Bool
        switch outcome {
        case .showing, .snoozed, .missed, .failed: mayFill = true
        case .handled, .quiet: mayFill = false
        }
        let filled = mayFill ? labeled.first(where: { $0.prominent && !$0.disabled })?.id : nil
        return VStack(alignment: .leading, spacing: 8) {
            if !live.buttons.isEmpty {
                PDFlow(spacing: PDSpace.gap) {
                    ForEach(labeled) { button in
                        if let menu = button.menu {
                            Menu { menuItems(menu, button: button.id) } label: {
                                buttonLabel(button, menu: true)
                            }
                            .menuStyle(.button).menuIndicator(.hidden)
                            .pdButton(button.id == filled ? .filled : .quiet, tip: button.tip)
                            .fixedSize().disabled(button.disabled)
                        } else {
                            Button { run(button.id) } label: { buttonLabel(button, menu: false) }
                                .pdButton(button.id == filled ? .filled : .quiet, tip: button.tip)
                                .disabled(button.disabled)
                        }
                    }
                    if !more.isEmpty {
                        Menu {
                            ForEach(more) { button in
                                if let menu = button.menu {
                                    Menu { menuItems(menu, button: button.id) } label: { menuLabel(button.title, symbol: button.symbol) }
                                        .disabled(button.disabled)
                                } else {
                                    Button { run(button.id) } label: { menuLabel(button.title, symbol: button.symbol) }.disabled(button.disabled)
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis").accessibilityLabel("More actions")
                        }
                        .menuStyle(.button).menuIndicator(.hidden).fixedSize()
                        .pdButton(tip: "More actions")
                    }
                }
            }
            if let why = live.why {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "info.circle").font(.system(size: 11, weight: .bold)).accessibilityHidden(true)
                    Text(verbatim: why).fixedSize(horizontal: false, vertical: true)
                }
                .font(PDType.meta).foregroundStyle(theme.secondaryInk)
            }
        }
    }

    private func run(_ id: String, item: String? = nil) {
        _ = app.invoke(id, item: item, for: entry)
        afterAction()
    }

    private func menuItems(_ menu: [NoticeButton.MenuItem], button: String) -> some View {
        ForEach(menu) { item in
            Button { run(button, item: item.id) } label: { menuLabel(item.title, symbol: item.symbol) }.disabled(item.disabled)
        }
    }

    @ViewBuilder private func menuLabel(_ title: String, symbol: String?) -> some View {
        if let symbol { Label(title, systemImage: symbol) }
        else { Text(verbatim: title) }
    }

    private func buttonLabel(_ button: NoticeButton, menu: Bool) -> some View {
        HStack(spacing: 5) {
            if let icon = button.symbol { Image(systemName: icon).accessibilityHidden(true) }
            Text(verbatim: button.title)
            if menu { Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).accessibilityHidden(true) }
        }
    }
}

/// The history's own window, for an app without a main window. The app keeps one and shows it the way it shows its others
/// (`AccessoryWindows`); the content is its `NoticeHistoryPage` with its own look.
public final class NoticeHistoryWindow: NSWindow {
    public convenience init(title: String = "Notification History", _ content: some View) {
        let size = NSSize(width: 510, height: 680)
        self.init(contentRect: NSRect(origin: .zero, size: size),
                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        self.title = title
        titlebarAppearsTransparent = true  // the page's own colour, up to the top
        isReleasedWhenClosed = false
        contentViewController = NSHostingController(rootView: content)
        setContentSize(size)
        contentMinSize = NSSize(width: 400, height: 320)
        center()
        setFrameAutosaveName("NotificationHistory")
    }

    /// Esc, when the page has no open card to close.
    public override func cancelOperation(_ sender: Any?) { performClose(sender) }

    /// A menu-bar app has often no Close command.
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
              event.characters?.lowercased() == "w" else { return false }
        performClose(nil)
        return true
    }
}

@MainActor public struct NoticeDaysSetting: View {
    private let title: String
    private let days: Int
    private let countOlder: (Int) -> Int?
    private let apply: (Int) -> String?
    @State private var text: String
    @State private var pending: NoticeDaysQuestion.Change?
    @State private var problem = ""
    @FocusState private var editing: Bool

    public init(title: String = "Keep notification history", days: Int, countOlder: @escaping (Int) -> Int?, apply: @escaping (Int) -> String?) {
        self.title = title
        self.days = days
        self.countOlder = countOlder
        self.apply = apply
        _text = State(initialValue: String(days))
    }

    public var body: some View {
        Group {
            PDLine(title, problem: problem) {
                HStack(spacing: 6) {
                    TextField("\(title), in days", text: digits)
                        .labelsHidden().frame(width: 44).multilineTextAlignment(.trailing).focused($editing)
                        .onSubmit(commit)
                    Stepper("\(title), in days", value: stepper, in: 1...365).labelsHidden()
                    Text(number == 1 ? "day" : "days")
                }
                .disabled(pending != nil)
            }
            if let pending {
                NoticeDaysQuestion(change: pending) {
                    self.pending = nil
                    text = String(days)
                } confirm: {
                    self.pending = nil
                    save(pending.days)
                }
            }
        }
            .onChange(of: days) { _, value in
                pending = nil
                text = String(value)
            }
            .onChange(of: editing) { _, focused in if !focused { commit() } }
    }

    private var digits: Binding<String> {
        Binding(get: { text }, set: { value in
            if value.utf8.allSatisfy({ (48...57).contains($0) }) { text = value }
        })
    }

    private var stepper: Binding<Int> {
        Binding(get: { number }, set: { request($0) })
    }

    private var number: Int {
        guard !text.isEmpty else { return days }
        let digits = text.drop(while: { $0 == "0" })
        return min(365, max(1, Int(digits) ?? (digits.isEmpty ? 0 : 365)))
    }

    private func commit() {
        if pending == nil { request(number) }
    }

    private func request(_ value: Int) {
        guard pending == nil else { return }
        text = String(value)
        guard value != days else { return }
        problem = ""
        guard let count = value < days ? countOlder(value) : 0 else {
            problem = "The notification history could not be read, so nothing was changed."
            text = String(days)
            return
        }
        if count > 0 { pending = .init(days: value, count: count) }
        else { save(value) }
    }

    private func save(_ value: Int) {
        problem = apply(value) ?? ""
        if !problem.isEmpty { text = String(days) }
    }
}

@MainActor struct NoticeDaysQuestion: View {
    struct Change {
        let days: Int
        let count: Int
        var unit: String { count == 1 ? "entry" : "entries" }
        var question: String { "Keeping history for \(days) \(days == 1 ? "day" : "days") will delete \(count) \(unit)." }
        var confirm: String { "Delete \(count) \(unit.capitalized)" }
    }

    let change: Change
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        PDLine(change.question) {
            HStack(spacing: 6) {
                Button("Cancel", action: cancel).pdButton(tip: "Keep the current number of days")
                Button(change.confirm, role: .destructive, action: confirm).pdButton(.filled, tip: change.question)
            }
        }
    }
}
#endif
