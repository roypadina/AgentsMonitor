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
    render(AddClaudeAccountSheet(preset: preset, addedPaths: added), size: CGSize(width: 520, height: 0), name: "add-claude-account")
    render(AddClaudeAccountSheet(preset: preset, addedPaths: added), size: CGSize(width: 520, height: 0), name: "add-claude-account-light", dark: false)
    render(RemoteCredentialsSheet(mode: .repaste(accountId: own.id, accountName: own.name), credentialStore: CredentialStore()),
           size: CGSize(width: 440, height: 0), name: "sign-in-again")
}
