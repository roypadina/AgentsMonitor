import AgentsMonitorKit
import AppKit
import Sparkle
import SwiftUI

/// Sparkle updater: feed URL + public key come from Info.plist.
@MainActor enum Updates {
    static let notice = UpdateNotice(name: "Agents Monitor", theme: AppLook.theme,
                                     releaseNotes: URL(string: "https://github.com/roypadina/AgentsMonitor/blob/main/CHANGELOG.md")!,
                                     isBusy: { WelcomeWindow.isShowing || GuideWindow.isShowing || NSApp.windows.contains { $0.attachedSheet != nil } },
                                     makeWay: makeWay)
    static let controller: SPUStandardUpdaterController = {
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: presenter, userDriverDelegate: presenter)
        notice.observer = { MonitorNotices.shared.recordUpdate($0, $1) }
        notice.bind(controller.updater)
        return controller
    }()
    private static let presenter = Presenter()
    static var isPresenting: Bool { presenter.showedUpdate }

    static var settings: some View { UpdateSettingsGroup(notice: notice) }
    static var example: some View { UpdateSettingsRows.example }

    static func check() { notice.checkForUpdates() }
    static func installOrCheck() {
        if notice.offeredVersion != nil { notice.showWhatsNew() } else { check() }
    }
    static var menuTitle: String { notice.offeredVersion.map { "Install Update \($0)…" } ?? "Check for Updates…" }

    private static func makeWay() {
        StatusMenu.closePopover()
        SupportPrompt.shared.makeWay()
    }

    @MainActor
    private final class Presenter: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
        private(set) var showedUpdate = false

        func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem, updateCheck: SPUUpdateCheck) throws {
            try notice.updater(updater, shouldProceedWithUpdate: item, updateCheck: updateCheck)
        }

        func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
            notice.updaterDidNotFindUpdate(updater, error: error)
        }

        func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
            notice.updater(updater, didFinishUpdateCycleFor: updateCheck, error: error)
        }

        func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
            notice.updater(updater, userDidMake: choice, forUpdate: item, state: state)
        }

        nonisolated func standardUserDriverWillShowReleaseNotesText(_ original: NSAttributedString, forUpdate item: SUAppcastItem,
                                                                  withBundleDisplayVersion installed: String, bundleVersion: String) -> NSAttributedString? {
            guard let notes = item.itemDescription else { return nil }
            return UpdateNotice.releaseNotes(notes, newerThan: installed, upTo: item.displayVersionString)
        }

        /// The app goes on until every renewed login is in the Keychain; only then does the update quit it.
        func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
            Task { @MainActor in
                await AppStore.shared.credentialStore.allSaved()
                installHandler()
            }
            return true
        }

        nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

        nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
            guard handleShowingUpdate else { return }
            let userInitiated = state.userInitiated
            MainActor.assumeIsolated {
                notice.standardUserDriverWillHandleShowingUpdate(true, forUpdate: update, state: state)
                makeWay()
                showedUpdate = true
                NSApp.setActivationPolicy(.regular)
                // A "Check for Updates…" click forces it and guards the hand-back after the .regular switch (macOS 14+); scheduled reminders never steal focus.
                if userInitiated { NSApp.activate(ignoringOtherApps: true); AccessoryWindows.shared.keepFront(nil) } else { NSApp.activate() }
            }
        }

        nonisolated func standardUserDriverWillFinishUpdateSession() {
            DispatchQueue.main.async { [weak self] in  // after Sparkle's window has closed
                guard let self, self.showedUpdate else { return }
                self.showedUpdate = false
                if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
    }
}


extension UpdateSettingsRows {
    static var example: some View {
        UpdateSettingsRows(checks: .constant(true), choice: .constant(.weekly), automaticInstall: false,
                           version: "2.0", canCheck: true, showWhatsNew: {}, openReleaseNotes: {}, check: {})
    }
}
