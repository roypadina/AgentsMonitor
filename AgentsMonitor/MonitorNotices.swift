@_exported import AgentsMonitorKit
import CoreFoundation
import Observation
import PadinaDesignSystem
import SwiftUI

/// The channels share this identity. No presentation or transport decision reads the history file.
@MainActor @Observable
final class AlertNotice {
    private let history: NoticeHistory
    private weak var owner: MonitorNotices?
    private var entry: NoticeEntry
    private var began = false
    private var shown = false
    private var snoozed = false
    private var finished = false
    private var waitingForToast: Bool
    private var bannerAccepted: Date?
    private(set) var isShowing = false
    @ObservationIgnored private(set) var lastEventAt = Date()

    var id: UUID { entry.id }

    /// The lines already displayed, without secrets. No alert key, account metadata or transport details.
    init(id: UUID, kind: String, lines: (title: String, place: String), toast: Bool, owner: MonitorNotices) {
        history = owner.history
        self.owner = owner
        waitingForToast = toast
        entry = NoticeEntry(id: id, kind: kind, title: lines.title, place: lines.place)
    }

    func banner(accepted: Bool) {
        bannerAccepted = accepted ? Date() : nil
        recordBannerIfAlone()
    }

    func phone(sent: Bool) {
        // The phone answered while the toast still waits for a display: the banner came first.
        if let at = bannerAccepted, !shown { recordBanner(at) }
        record(NoticeStep(what: sent ? .phoneSent : .phoneFailed, who: .app))
    }

    func show(alert: AgentsMonitorKit.Alert, at: Date, copy: AlertCopyAction?) {
        guard !finished else { return }
        if !isShowing { isShowing = true }
        waitingForToast = false
        guard !shown || snoozed else { return }
        if shown {  // "again" when its entry is still there; it may have been cleared meanwhile
            (entry.title, entry.place) = MonitorNotices.lines(alert, store: .shared)
            history.present(entry)
        }
        else { record(NoticeStep(what: .shown, who: .app)) }
        lastEventAt = Date()
        shown = true
        snoozed = false
        owner?.remember(self, alert: alert, at: at, copy: copy)
    }

    func hide() { if isShowing { isShowing = false } }

    func snooze(at: Date, for duration: TimeInterval) {
        guard shown, !finished else { return }
        snoozed = true
        record(NoticeStep(at: at, what: .snoozed, who: .you, until: at.addingTimeInterval(duration)))
    }

    func copied() {
        guard shown else { return }
        record(NoticeStep(what: .acted, who: .you, code: "copied"))
    }

    func finish(_ what: NoticeStep.What, who: NoticeStep.Who = .app, code: String? = nil) {
        guard !finished else { return }
        finished = true
        waitingForToast = false
        if what == .resolved { owner?.forget(self) }
        if shown {
            // Back from a snooze, and no display to show it on until its time was over.
            record(NoticeStep(what: what, who: who, code: snoozed && what == .timedOut ? "noScreen" : code))
            snoozed = false
        } else {
            recordBannerIfAlone()
        }
    }

    private func recordBannerIfAlone() {
        if let at = bannerAccepted, !waitingForToast, !shown { recordBanner(at) }
    }

    private func recordBanner(_ at: Date) {
        bannerAccepted = nil
        record(NoticeStep(at: at, what: .shown, who: .app, code: "banner"))
    }

    private func record(_ step: NoticeStep) {
        lastEventAt = step.at
        if began {
            history.step(id, step)
        } else {
            began = true
            var first = entry
            first.steps = [step]
            history.begin(first)
        }
    }
}

@MainActor @Observable
final class MonitorNotices {
    static let daysKey = "historyDays"
    static let shared: MonitorNotices = {
        let place = AppStore.shared.place
        let defaults = place.isMadeUp ? UserDefaults(suiteName: place.preferenceDomain)! : .standard
        return MonitorNotices(folder: place.supportFolder, defaults: defaults)
    }()
    let history: NoticeHistory
    private let defaults: UserDefaults
    private(set) var days: Int
    private var window: NoticeHistoryWindow?
    private var dailyTrim: Timer?

    private struct KnownAlert {
        let notice: AlertNotice
        let alert: AgentsMonitorKit.Alert
        let at: Date
        let copy: AlertCopyAction?
    }
    private var known: [UUID: KnownAlert] = [:]

    init(folder: URL?, defaults: UserDefaults = .standard) {
        history = NoticeHistory(url: folder?.appendingPathComponent("notices.jsonl"))
        self.defaults = defaults
        days = Self.days(from: defaults.object(forKey: Self.daysKey))
    }

    func alert(_ alert: AgentsMonitorKit.Alert, id: UUID, toast: Bool, store: AppStore) -> AlertNotice {
        let kind: String
        if alert.accountId == OpenRouter.alertAccountId {
            let parts = alert.key.split(separator: "|", maxSplits: 2).map(String.init)
            let rule = parts.count == 3 ? store.spendRules.first { $0.id.uuidString == parts[1] } : nil
            kind = rule?.kind == .balance ? "balance" : "spend"
        } else {
            kind = alert.key == "spendBurst" || alert.key == "spend|" ? "spend" : "limit"
        }
        return AlertNotice(id: id, kind: kind, lines: Self.lines(alert, store: store), toast: toast, owner: self)
    }

    fileprivate static func lines(_ alert: AgentsMonitorKit.Alert, store: AppStore) -> (title: String, place: String) {
        var title = alert.title
        if alert.accountId == OpenRouter.alertAccountId {
            let parts = alert.key.split(separator: "|", maxSplits: 2).map(String.init)
            // The alert falls back to the provider's masked key when there is no display name.
            if parts.count == 3, let key = store.openRouterKeys.first(where: { $0.id == parts[2] }) {
                let name = key.displayName
                let containsLabel = key.lastLabel.map { !$0.isEmpty && name.contains($0) } ?? false
                if containsLabel || name.range(of: #"\b(?:sk|rk|pk)[-_][\w.-]*"#, options: [.regularExpression, .caseInsensitive]) != nil {
                    title = title.replacingOccurrences(of: "OpenRouter — \(name)", with: "OpenRouter — key")
                }
            }
        }
        return (store.withoutSecrets(title), store.withoutSecrets(alert.body))
    }

    func remember(_ notice: AlertNotice, alert: AgentsMonitorKit.Alert, at: Date, copy: AlertCopyAction?) {
        known[notice.id] = KnownAlert(notice: notice, alert: alert, at: at, copy: copy)
    }

    /// Over: the same limit reached again later is another alert.
    func forget(_ notice: AlertNotice) { known[notice.id] = nil }

    func live(_ entry: NoticeEntry, store: AppStore) -> NoticeLive {
        guard let item = known[entry.id] else { return NoticeLive() }
        let showing = item.notice.isShowing
        guard let copy = item.copy, store.currentAlert(for: item.alert, since: item.at) != nil else {
            return NoticeLive(showing: showing)
        }
        return NoticeLive(buttons: [
            NoticeButton(id: "copy", title: copy.label, symbol: copy.symbol, tip: AlertCopyAction.tip) { copy.copy() }
        ], showing: showing)
    }

    func start(at now: Date = Date()) {
        let days = days, history = history
        history.load { loaded in
            _ = try? history.trim(days: days, now: now)
            for entry in loaded.entries where Self.wasOpen(entry) {
                history.step(entry.id, NoticeStep(at: now, what: .interrupted, who: .app, code: "quit"))
            }
        }
        dailyTrim?.invalidate()
        dailyTrim = Timer.scheduledTimer(withTimeInterval: 86_400, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.trim()
            }
        }
    }

    nonisolated static func wasOpen(_ entry: NoticeEntry) -> Bool {
        // Update snoozes survive a quit. Copy and late phone results do not end a toast.
        guard entry.kind != "update", !entry.steps.contains(where: { $0.what == .interrupted }) else { return false }
        let last = entry.steps.last {
            $0.what != .phoneSent && $0.what != .phoneFailed && !($0.what == .acted && $0.code == "copied")
        }
        return last?.what == .snoozed || last?.what == .shownAgain || (last?.what == .shown && last?.code != "banner")
    }

    private func trim(at now: Date = Date()) {
        let history = history, days = days
        // Keep live buttons for entries recorded in this run, including open toasts spanning a trim.
        known = known.filter { $0.value.notice.isShowing || now.timeIntervalSince($0.value.notice.lastEventAt) <= Double(days) * 86_400 }
        Task.detached(priority: .utility) { _ = try? history.trim(days: days, now: now) }
    }

    static func days(from raw: Any?) -> Int {
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return 7 }
        let value = number.doubleValue
        guard value.isFinite, value.rounded(.towardZero) == value else { return 7 }
        return Int(min(max(1, value), 365))
    }

    func setDays(_ value: Int, at now: Date = Date()) -> String? {
        let value = Self.days(from: value)
        if value < days {
            do { try history.trim(days: value, now: now) }
            catch { return "Could not trim the notification history. \(error.localizedDescription)" }
        }
        days = value
        defaults.set(value, forKey: Self.daysKey)
        return nil
    }

    func show() {
        if window == nil { window = NoticeHistoryWindow(MonitorNoticePage(notices: self, feed: NoticeFeed(history: history))) }
        if let window { AccessoryWindows.shared.show(window) }
    }

    func recordUpdate(_ version: String, _ event: UpdateNotice.Event, at date: Date = Date()) {
        let entry = NoticeEntry(id: Self.updateID(version), kind: "update",
                                title: "Version \(version) is ready", refs: ["version": version])
        switch event {
        case .shown: history.present(entry, code: "updateShown", at: date)
        case .later(let until):
            history.step(entry.id, NoticeStep(at: date, what: .snoozed, who: .you, code: "updateLater", until: until))
        case .closed: history.step(entry.id, NoticeStep(at: date, what: .closed, who: .you, code: "updateClosed"))
        case .openedWhatsNew: history.step(entry.id, NoticeStep(at: date, what: .acted, who: .you, code: "updateOpened"))
        }
    }

    private static func updateID(_ version: String) -> UUID { NoticeHistory.id(from: "update@\(version)") }

    static func updateActions(_ entry: NoticeEntry, offered: String?, canOpen: Bool, showing: Bool,
                              open: @escaping @MainActor () -> Void) -> NoticeLive {
        guard let version = entry.refs["version"], version == offered, entry.id == updateID(version) else { return NoticeLive() }
        return NoticeLive(buttons: [
            NoticeButton(id: "whatsNew", title: "What's New…", symbol: "sparkles",
                         tip: "See what changed in version \(version)", disabled: !canOpen, run: open)
        ], showing: showing)
    }

    static func words(_ step: NoticeStep) -> String? {
        switch step.code {
        case "banner": return "Shown as a macOS notification"
        case "over": return "It did not come back after the snooze"
        case "noScreen": return "No display was on when it came back"
        case "updateShown": return "Shown: the update was ready"
        case "updateOpened": return "You opened What’s New"
        case "updateClosed": return "You closed the update notice"
        case "updateLater":
            guard let until = step.until else { return "You chose Later" }
            return "You chose Later, until \(until.formatted(date: .abbreviated, time: .shortened))"
        default: return nil
        }
    }

    static func icon(_ kind: String) -> PDIcon {
        switch kind {
        case "spend": return "creditcard.fill"
        case "balance": return "dollarsign.circle"
        case "update": return "arrow.down.circle"
        default: return "bell"
        }
    }
}

@MainActor
struct MonitorNoticePage: View {
    let notices: MonitorNotices
    let feed: NoticeFeed
    @ObservedObject var updates: UpdateNotice = Updates.notice

    var body: some View {
        NoticeHistoryPage(feed: feed, app: NoticeHistoryApp(live: live, words: MonitorNotices.words, icon: MonitorNotices.icon),
                          days: notices.days)
            .environment(\.pdTheme, AppLook.theme)
            .windowLook()
    }

    private func live(_ entry: NoticeEntry) -> NoticeLive {
        if entry.kind == "update" {
            return MonitorNotices.updateActions(entry, offered: updates.offeredVersion, canOpen: updates.canCheck,
                                                showing: updates.isShowing, open: updates.showWhatsNew)
        }
        return notices.live(entry, store: AppStore.shared)
    }
}

@MainActor
struct HistorySettingsGroup: View {
    var notices: MonitorNotices = .shared
    var exampleQuestion: NoticeDaysQuestion.Change?

    var body: some View {
        PDGroup("Notification History", caption: "Kept on this Mac.") {
            NoticeDaysSetting(days: exampleQuestion?.days ?? notices.days,
                              countOlder: { notices.history.count(olderThanDays: $0) }, apply: { notices.setDays($0) })
                .disabled(exampleQuestion != nil)
            if let exampleQuestion {
                NoticeDaysQuestion(change: exampleQuestion, cancel: {}, confirm: {})
            }
        }
    }
}
