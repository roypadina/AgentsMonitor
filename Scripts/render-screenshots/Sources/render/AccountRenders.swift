import AppKit
import SwiftUI
import AgentsMonitorKit

/// `render accounts`: Settings › Accounts with a Claude Code login and an own login selected, the Add Claude
/// Account sheet and the Sign in again sheet, light and dark, into build/accounts (gitignored).
/// Fake folders and states; no Keychain, no claude run.
@MainActor func renderAccounts() {
    let store = AppStore.shared
    let local = Account(name: "work@example.com", kind: .local(configDirPath: "/Users/example/.claude"), provider: .claude)
    let own = Account(name: "side@example.com", kind: .remote, provider: .claude)
    let codex = Account(name: "Codex", kind: .local(configDirPath: "/Users/example/.codex"), provider: .codex)

    store.accounts = [local, own, codex]
    render(AccountsTab().frame(width: SettingsWindow.paneWidth, height: 540), size: CGSize(width: SettingsWindow.paneWidth, height: 540), name: "settings-accounts-claude-code")
    store.accounts = [own, local, codex]
    render(AccountsTab().frame(width: SettingsWindow.paneWidth, height: 540), size: CGSize(width: SettingsWindow.paneWidth, height: 540), name: "settings-accounts-own-login")
    render(AccountsTab().frame(width: SettingsWindow.paneWidth, height: 540), size: CGSize(width: SettingsWindow.paneWidth, height: 540), name: "settings-accounts-own-login-light", dark: false)

    let preset: [(ClaudeProfiles.Profile, ClaudeProfiles.LoginStatus)] = [
        (ClaudeProfiles.Profile(path: "/Users/example/.claude", email: "work@example.com"), .live),
        (ClaudeProfiles.Profile(path: "/Users/example/.claude-personal", email: "me@example.com"), .live),
        (ClaudeProfiles.Profile(path: "/Users/example/.claude-team", email: "team@example.com"), .none),
        (ClaudeProfiles.Profile(path: "/Users/example/.claude-ci", email: nil), .stale),
    ]
    let added: Set<String> = ["/Users/example/.claude"]
    render(AddClaudeAccountSheet(preset: preset, addedPaths: added), size: CGSize(width: 540, height: 0), name: "add-claude-account")
    render(AddClaudeAccountSheet(preset: preset, addedPaths: added), size: CGSize(width: 540, height: 0), name: "add-claude-account-light", dark: false)
    render(RemoteCredentialsSheet(mode: .repaste(accountId: own.id, accountName: own.name)),
           size: CGSize(width: 440, height: 0), name: "sign-in-again")
    // The small windows and a sheet, light and dark.
    for dark in [true, false] {
        let mode = dark ? "dark" : "light"
        render(WelcomeView(onOpenSettings: {}, onDone: {}), size: CGSize(width: 460, height: 0), name: "welcome-\(mode)", dark: dark)
        render(AboutView(), size: CGSize(width: 380, height: 0), name: "about-\(mode)", dark: dark)
        render(RenameAccountSheet(account: Account(name: "Work", kind: .remote)), size: CGSize(width: 340, height: 0), name: "rename-\(mode)", dark: dark)
    }
}

/// The same sheets used in Settings, with a new login, a match, a blocked folder and a setting change.
@MainActor func renderAccountFiles() throws {
    let home = "/Users/example"
    let accounts = [
        Account(name: "Design team", kind: .local(configDirPath: home + "/.claude"), placement: .more),
        Account(name: "Research", kind: .remote),
        Account(name: "Personal", kind: .remote),
        Account(name: "Builds", kind: .local(configDirPath: home + "/.codex-work"), provider: .codex),
        Account(name: "Archive", kind: .local(configDirPath: "/Volumes/Example/.claude"))
    ]
    var settings = AgentsMonitorKit.Settings()
    settings.pollSeconds = 180
    let export = try AccountFile.export(accounts: accounts, settings: settings, home: home,
                                        folderFacts: [".claude": .folder, ".codex-work": .folder])
    let file = try AccountFile.read(export.data)
    let present = [
        Account(name: "Design team", kind: accounts[0].kind),
        accounts[2]
    ]
    func plan(_ choices: AccountImportChoices) -> AccountImportPlan {
        AccountImportPlan(file: file, accounts: present, settings: AgentsMonitorKit.Settings(), home: home,
                          folderFacts: [".claude": .folder, ".codex-work": .blocked], choices: choices)
    }

    let size = CGSize(width: AccountFileSheetLayout.width, height: 0)
    for dark in [false, true] {
        let mode = dark ? "dark" : "light"
        render(ExportAccountFileSheet(export: export), size: size, name: "export-accounts-\(mode)", dark: dark)
        render(ImportAccountFileSheet(plan: plan(.init(takeSettings: true)), rebuild: plan,
                                      apply: { _ in throw AccountFileError.stale },
                                      undo: { throw AccountFileError.noUndo }),
               size: size, name: "import-accounts-\(mode)", dark: dark)
    }
}
