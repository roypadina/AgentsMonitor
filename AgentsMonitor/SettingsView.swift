import SwiftUI
import AppKit
import ServiceManagement
import UserNotifications
import AgentsMonitorKit
import PadinaDesignSystem

// MARK: - About tab

enum AboutInfo {
    static let kofi = URL(string: "https://ko-fi.com/roypadina")!
    static let github = URL(string: "https://github.com/roypadina/AgentsMonitor")!
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    private static var window: NSWindow?

    /// Custom window (the standard panel's fixed-height credits box clipped the text).
    /// Shown through AccessoryWindows: an accessory (LSUIElement) app needs the Dock/menu-bar switch.
    @MainActor static func showWindow() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: AboutView()))
            w.title = "About Agents Monitor"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        if let window { AccessoryWindows.shared.show(window) }
    }
}

struct AboutView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)

            VStack(spacing: 2) {
                Text("Agents Monitor").font(PDType.sentence)
                Text("Version \(AboutInfo.version) (\(AboutInfo.build))")
                    .font(.callout)
                    .foregroundStyle(AppLook.theme.secondaryInk)
                Button("Check for Updates…") { Updates.check() }.pdButton(tip: "Look for a newer version").padding(.top, 4)
            }

            VStack(spacing: 8) {
                Text("Made by Roy Padina").font(PDType.title)
                Text("I'm a software engineer from Israel who builds small, focused Mac tools to fix the little annoyances in my own day — then shares them free and open source.")
                Text("If this app saves you time, a coffee on Ko-fi keeps the next one coming. ☕")
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button { SupportPrompt.shared.openKofi() } label: {
                    Text("Support on Ko-fi ☕").frame(minWidth: 140)
                }
                .pdButton(.filled, tip: "Open ko-fi.com in the browser")

                Link(destination: AboutInfo.github) {
                    Text("GitHub").frame(minWidth: 70)
                }
                .pdButton(tip: "Open the source code in the browser")
            }

            Link("Report an issue", destination: AboutInfo.github.appendingPathComponent("issues"))
                .font(.callout).foregroundStyle(AppLook.theme.accent)
            Button("Agents Monitor Guide") { GuideWindow.showTour() }
                .buttonStyle(.plain)
                .font(.callout).foregroundStyle(AppLook.theme.accent)
                .help("A short tour of the menu bar, the popover, alerts and accounts")

            Divider()

            VStack(spacing: 8) {
                Text("Have an idea, or want to help build it?").font(PDType.title)
                Text("Feature requests and pull requests are welcome. Ko-fi supporters go to the front of the queue.")
                    .font(.callout)
                    .foregroundStyle(AppLook.theme.secondaryInk)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Link(destination: URL(string: "https://github.com/roypadina/AgentsMonitor/issues/new?template=feature_request.yml")!) {
                        Text("Request a feature").frame(minWidth: 120)
                    }
                    .pdButton(tip: "Open the form on GitHub")

                    Link(destination: URL(string: "https://github.com/roypadina/AgentsMonitor/blob/main/CONTRIBUTING.md")!) {
                        Text("Contribute").frame(minWidth: 90)
                    }
                    .pdButton(tip: "How to help, on GitHub")
                }
            }

            Text("© Roy Padina · MIT")
                .font(PDType.small)
                .foregroundStyle(AppLook.theme.secondaryInk)
        }
        .padding(24)
        .frame(width: 380)
        .background(AppLook.theme.window)
        .windowLook()
    }
}

/// Settings page stays compact and defers to the About window.
struct AboutTab: View {
    var body: some View {
        PDPane {
            PDGroup {
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 64, height: 64).accessibilityHidden(true)
                    Text("Agents Monitor").font(PDType.sentence)
                    Text("Version \(AboutInfo.version)").font(PDType.meta).foregroundStyle(AppLook.theme.secondaryInk)
                    Button("Check for Updates…") { Updates.check() }.pdButton(tip: "Look for a newer version")
                    HStack {
                        Button("About Agents Monitor…") { AboutInfo.showWindow() }.pdButton(tip: "Who made it, and where to report an issue")
                        Button("Welcome Guide…") { WelcomeWindow.show() }.pdButton(tip: "The window from the first launch")
                        Button("Support on Ko-fi ☕") { SupportPrompt.shared.openKofi() }.pdButton(.filled, tip: "Open ko-fi.com in the browser")
                    }
                    .padding(.top, 4)
                }
                .padding(.vertical, 24).frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Accounts tab

@MainActor
struct AccountsTab: View {
    private let store = AppStore.shared
    @State private var showAddClaude = false
    @State private var showAddRemote = false
    @State private var showAddGemini = false
    @State private var repasteAccount: Account?
    @State private var renameAccount: Account?
    @State private var selection: UUID?

    private var selected: Account? { store.accounts.first { $0.id == selection } }

    var body: some View {
        PDPane {
            PDGroup {
                if store.accounts.isEmpty {
                    PDNothing("No accounts yet. Click + to add one.", symbol: "person.2")
                } else {
                    List(selection: $selection) {
                        ForEach(store.accounts) { accountRow($0) }
                            .onMove { store.moveAccounts(fromOffsets: $0, toOffset: $1); store.save() }
                    }
                    .pdItems(count: store.accounts.count, rowHeight: 40)
                    .contextMenu(forSelectionType: UUID.self) { ids in
                        if let id = ids.first, let account = store.accounts.first(where: { $0.id == id }) {
                            accountMenu(account)
                        }
                    } primaryAction: { ids in  // double-click or Return renames
                        renameAccount = ids.first.flatMap { id in store.accounts.first { $0.id == id } }
                    }
                }
                PDAddRemove(addTip: "Add Account", removeTip: "Remove Account", remove: selected.map { account in { remove(account) } }) {
                    Button("Claude Account…") { showAddClaude = true }
                    Button("OpenAI Account…") { addCodexAccount() }
                    Button("Gemini Account…") { showAddGemini = true }
                        .disabled(store.accounts.contains { $0.provider == .gemini })  // Google's tool has one sign-in
                    Button("Claude Account from Another Mac…") { showAddRemote = true }
                }
                PDBlock {
                    HStack {
                        Spacer(minLength: 0)
                        AccountFileActions(store: store)
                    }
                }
            }
            if let account = selected {
                accountOptions(account)
            } else if !store.accounts.isEmpty {
                PDCaption("Select an account to change its options.").padding(.horizontal, 4)
            }
        }
        .onAppear { if selection == nil { selection = store.accounts.first?.id } }
        .sheet(isPresented: $showAddClaude) { AddClaudeAccountSheet() }
        .sheet(isPresented: $showAddGemini) { AddGeminiAccountSheet() }
        .sheet(isPresented: $showAddRemote) {
            RemoteCredentialsSheet(mode: .add)
        }
        .sheet(item: $repasteAccount) { account in
            RemoteCredentialsSheet(mode: .repaste(accountId: account.id, accountName: account.name))
        }
        .sheet(item: $renameAccount) { RenameAccountSheet(account: $0) }
    }

    private func accountRow(_ account: Account) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(account.name).font(PDType.font(13, account.id == selection ? .bold : .medium)).lineLimit(1)
                if let email = store.accountEmails[account.id], email != account.name {
                    Text(email).font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            Text(Self.loginLabel(account))
                .font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
            ProviderBadge(provider: account.provider)
        }
        .pdItem(selected: account.id == selection, rowHeight: 40)
        .tag(account.id)
    }

    /// Right-click menu: also the keyboard and VoiceOver path for reordering.
    @ViewBuilder
    private func accountMenu(_ account: Account) -> some View {
        let i = store.accounts.firstIndex(where: { $0.id == account.id }) ?? 0
        Button("Rename…") { renameAccount = account }
        if ClaudeSignInFlow.offersSignInAgainInMenu(account) { Button("Sign In Again…") { repasteAccount = account } }
        if case .remote = account.kind { Button("Use Claude Code's Login Instead…") { useClaudeCodeLogin(account) } }
        Divider()
        Button("Move Up") { store.moveAccounts(fromOffsets: [i], toOffset: i - 1); store.save() }
            .disabled(i == 0)
        Button("Move Down") { store.moveAccounts(fromOffsets: [i], toOffset: i + 2); store.save() }
            .disabled(i >= store.accounts.count - 1)
        Divider()
        Button("Remove", role: .destructive) { remove(account) }
    }

    @ViewBuilder
    private func accountOptions(_ account: Account) -> some View {
        PDGroup(caption: account.ntfyEnabled && store.settings.ntfyDefaultTopic.isEmpty && (account.ntfyTopicOverride ?? "").isEmpty
                ? "ntfy alerts need a topic: set one here, or a default topic in Alerts." : "") {
            PDLine("Name") {
                HStack(spacing: 8) {
                    Text(account.name).foregroundStyle(AppLook.theme.secondaryInk).lineLimit(1).truncationMode(.middle).frame(maxWidth: 300, alignment: .trailing)
                    Button("Rename…") { renameAccount = account }.pdButton(small: true, tip: "Give this account another name")
                }
            }
            PDPicker("Show in", selection: placementBinding(for: account)) {
                ForEach(Placement.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            PDToggle("Mac alerts", isOn: binding(for: account, \.desktopAlerts))
                .help("Desktop notification and toast for this account")
            PDToggle("ntfy alerts", isOn: binding(for: account, \.ntfyEnabled))
            PDField("ntfy topic", text: bindingOptional(for: account, \.ntfyTopicOverride), prompt: "Default topic")
            PDLine("Login") {
                switch account.kind {
                case .local where account.provider == .gemini:
                    Text("Google's Antigravity tool").foregroundStyle(AppLook.theme.secondaryInk)
                        .help("Agents Monitor runs only agy usage --json, at most every 10 minutes (every 2 after a failed try). The tool keeps its own sign-in")
                case .local(let path):
                    Text((path as NSString).abbreviatingWithTildeInPath).foregroundStyle(AppLook.theme.secondaryInk).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: 380, alignment: .trailing)
                        .help("Read from the login \(account.provider == .codex ? "Codex" : "Claude Code") keeps in this folder")
                case .remote:
                    HStack(spacing: 8) {
                        Text("Agents Monitor's own").foregroundStyle(AppLook.theme.secondaryInk)
                        Menu("Change") {
                            Button("Sign In Again…") { repasteAccount = account }
                            Button("Use Claude Code's Login Instead…") { useClaudeCodeLogin(account) }
                        }
                        .menuStyle(.button).pdButton(small: true, tip: "Sign in again, or use Claude Code's login").fixedSize()
                    }
                }
            }
        }
        VStack(alignment: .leading, spacing: 4) {
            PDCaption("Claude Code login: read from the profile folder, where Claude Code keeps it fresh. Own login: Agents Monitor signed in itself and keeps it fresh (setup-token or API-key profiles, other Macs).")
            PDCaption("Drag accounts, or right-click → Move Up / Move Down, to reorder; the menu bar and panel follow this order. Double-click an account to rename it.")
        }
        .padding(.horizontal, 4)
    }

    nonisolated static func loginLabel(_ account: Account) -> String {
        guard case .local = account.kind else { return "Own login" }
        if account.provider == .gemini { return "Antigravity tool" }
        return account.provider == .codex ? "Codex login" : "Claude Code login"
    }

    /// What switching an own login to a folder's Claude Code login does, by that folder's login status.
    enum ConvertPlan: Equatable {
        case refuse
        case confirm(staleWarning: Bool)
    }

    nonisolated static func convertPlan(status: ClaudeProfiles.LoginStatus, accountEmail: String? = nil, folderEmail: String? = nil) -> ConvertPlan {
        status == .none ? .refuse : .confirm(staleWarning: status == .stale)
    }

    /// May the switch go ahead after one usage read through the folder's login? Only a good read says it works.
    nonisolated static func convertAfterProbe(_ state: AccountState) -> Bool {
        if case .ok = state { return true }
        return false
    }

    /// The account moved to the folder (same id and settings). Its own Keychain item stays until the account is removed.
    nonisolated static func converted(_ account: Account, toFolder path: String) -> Account {
        var moved = account
        moved.kind = .local(configDirPath: path)
        return moved
    }

    /// Own login → the login Claude Code keeps in a folder. Same account id, so history, alert memory
    /// and settings stay. The switch happens only if one usage read through that folder's login works;
    /// the account's own Keychain item is kept until the account is removed.
    private func useClaudeCodeLogin(_ account: Account) {
        guard let url = pickConfigDir() else { return }
        let path = url.path
        Task {
            let status = await Task.detached { ClaudeProfiles.loginStatus(configDir: path) }.value
            let tilde = (path as NSString).abbreviatingWithTildeInPath
            let alert = NSAlert()
            let email = KeychainService.claudeEmail(configDir: path)
            guard case .confirm(let staleWarning) = Self.convertPlan(status: status, accountEmail: account.loginEmail, folderEmail: email) else {
                alert.messageText = "No Claude Code Login in \(tilde)"
                alert.informativeText = "That profile runs on a setup-token or API key, or isn't signed in. Keep Agents Monitor's own login for “\(account.name)”."
                alert.runModal()
                return
            }
            alert.messageText = "Use Claude Code's Login for “\(account.name)”?"
            alert.informativeText = "Agents Monitor will read the login Claude Code keeps in \(tilde)\(email.map { " (\($0))" } ?? ""), and check it once. If the check fails, “\(account.name)” keeps its own login. History and settings stay."
                + (staleWarning ? "\n\nClaude Code hasn't refreshed that login lately, so the check may fail." : "")
            alert.addButton(withTitle: "Use Claude Code's Login")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn,
                  let current = store.accounts.first(where: { $0.id == account.id }) else { return }
            let state = await store.probe(Self.converted(current, toFolder: path))
            guard Self.convertAfterProbe(state) else {
                let failed = NSAlert()
                failed.messageText = "Claude Code's Login in \(tilde) Didn't Work"
                if case .rateLimited = state {
                    failed.informativeText = "Usage is throttled right now, so the check couldn't finish. Try again in a few minutes. “\(account.name)” keeps its own login."
                } else {
                    let note = compactNote(account: current, state: state)?.text ?? "couldn't check usage right now"
                    failed.informativeText = "\(note). “\(account.name)” keeps its own login."
                }
                failed.runModal()
                return
            }
            // The probe took time: the account may have been removed or moved meanwhile.
            guard let idx = store.accounts.firstIndex(where: { $0.id == account.id }) else { return }
            var list = store.accounts
            list[idx] = Self.converted(list[idx], toFolder: path)
            store.setAccounts(list, changed: [account.id])
            await store.refresh(force: true)
        }
    }

    private func binding(for account: Account, _ keyPath: WritableKeyPath<Account, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.accounts.first(where: { $0.id == account.id })?[keyPath: keyPath] ?? false },
            set: { newValue in
                guard let idx = store.accounts.firstIndex(where: { $0.id == account.id }) else { return }
                store.accounts[idx][keyPath: keyPath] = newValue
                store.save()
            }
        )
    }

    private func placementBinding(for account: Account) -> Binding<Placement> {
        Binding(
            get: { store.accounts.first(where: { $0.id == account.id })?.placement ?? .menuBar },
            set: { store.setPlacement($0, forAccount: account.id) }
        )
    }

    private func bindingOptional(for account: Account, _ keyPath: WritableKeyPath<Account, String?>) -> Binding<String> {
        Binding(
            get: { store.accounts.first(where: { $0.id == account.id })?[keyPath: keyPath] ?? "" },
            set: { newValue in
                guard let idx = store.accounts.firstIndex(where: { $0.id == account.id }) else { return }
                store.accounts[idx][keyPath: keyPath] = newValue.isEmpty ? nil : newValue
                store.save()
            }
        )
    }

    /// The app's own Keychain items to delete when an account is removed: the login it stored for a Claude account
    /// (own login, or one converted to a Claude Code login, which keeps that item). Never Claude Code's or Codex's.
    nonisolated static func keychainItemsToDelete(onRemove account: Account) -> [String] {
        account.provider == .claude ? [KeychainService.ownedServiceName(accountId: account.id)] : []
    }

    /// `danger`: the app's own login goes too and can't be brought back, so Return doesn't answer it.
    nonisolated static func removeQuestion(_ account: Account) -> (title: String, text: String, danger: Bool) {
        ("Remove “\(account.name)”?",
         account.isLocal ? "It leaves the menu bar and the popover. Its sign-in on this Mac stays, so you can add it again."
             : "Agents Monitor also deletes the login it keeps for this account. To add it again, you sign in again.",
         !account.isLocal)
    }

    private func remove(_ account: Account) {
        let question = Self.removeQuestion(account)
        let alert = NSAlert()
        alert.messageText = question.title
        alert.informativeText = question.text
        let button = alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        if question.danger {
            button.hasDestructiveAction = true
            button.keyEquivalent = ""
        }
        guard ClaudeSignInFlow.runInFront(alert) == .alertFirstButtonReturn else { return }
        if selection == account.id { selection = nil }
        store.setAccounts(store.accounts.filter { $0.id != account.id })
        let services = Self.keychainItemsToDelete(onRemove: account)
        guard !services.isEmpty else { return }
        Task {
            if await credentialStore.remove(accountId: account.id) { return }
            let failed = NSAlert()
            failed.messageText = "“\(account.name)” Is Removed, Its Login Is Not"
            failed.informativeText = "The saved login can't be deleted from the Keychain right now. To delete it yourself, look for \(services[0]) in Keychain Access."
            _ = ClaudeSignInFlow.runInFront(failed)
        }
    }

    private func add(_ account: Account) {
        store.setAccounts(store.accounts + [account], changed: [account.id])
        Task { await store.refresh(force: true) }
    }

    private func addCodexAccount() {
        guard let url = pickConfigDir() else { return }
        let path = url.path
        guard let email = codexAccountName(configDir: path) else {
            let alert = NSAlert()
            alert.messageText = "No Codex login found there"
            alert.informativeText = "That folder has no readable auth.json with a ChatGPT token — pick the directory Codex uses as CODEX_HOME, and run `codex login` in it first. An api-key-only login has no usage to report."
            alert.runModal()
            return
        }
        add(Account(name: email, kind: .local(configDirPath: path), provider: .codex))
    }

    /// nil when the directory has no usable Codex login.
    private func codexAccountName(configDir: String) -> String? {
        guard let account = AppStore.codexAccount(configDir: configDir) else { return nil }
        return account.name
    }

}

/// Config dirs are dot-directories (`~/.claude`, `~/.claude-personal`, `~/.codex`): without
/// `showsHiddenFiles` the panel hides them and there is nothing to select.
@MainActor
private func pickConfigDir() -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
    panel.prompt = "Choose"
    panel.showsHiddenFiles = true
    panel.canCreateDirectories = false
    guard panel.runModal() == .OK else { return nil }
    return panel.url
}

// MARK: - Rename Account sheet

/// A sheet, not an inline field in the list row: the row field opened without keyboard focus,
/// so typing went to the list (1.12.0 bug). The sheet focuses its field on open.
@MainActor
struct RenameAccountSheet: View {
    let account: Account
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @FocusState private var focused: Bool

    init(account: Account) {
        self.account = account
        _name = State(initialValue: account.name)
    }

    private var canSave: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        PDSheet("Rename Account", text: AppStore.shared.accountEmails[account.id].map { "Signed in as \($0)" } ?? "", icon: "pencil") {
            TextField("Name", text: $name)
                .labelsHidden().pdField()
                .focused($focused)
                .onSubmit(save)
        } buttons: {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction).pdButton(tip: "Close without changes (Esc)")
            Button("Rename", action: save)
                .keyboardShortcut(.defaultAction).pdButton(.filled, tip: "Use this name (↩)")
                .disabled(!canSave)
        }
        .frame(width: 340)
        .windowLook()
        .task { focused = true }  // the sheet is not key during the first onAppear
    }

    private func save() {
        guard canSave else { return }
        AppStore.shared.renameAccount(account.id, to: name, editedFrom: account.name)
        dismiss()
    }
}

// MARK: - Add Gemini Account sheet

/// Google's limits come from Google's own command-line tool, which the user installs and signs in to. One check here,
/// then the account is added; a check that fails says what to do and adds nothing.
@MainActor
struct AddGeminiAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var checking = false
    @State private var problem: String?

    init(problem: String? = nil) { _problem = State(initialValue: problem) }

    var body: some View {
        PDSetupSheet("Add Gemini Account", text: "Agents Monitor asks Google's Antigravity tool for your limits. It runs only agy usage --json, at most every 10 minutes (every 2 after a failed try), and never sees your Google sign-in. Chats in the Gemini app have their own limit, shown only in that app.") {
            VStack(alignment: .leading, spacing: 6) {
                PDSetupStep(1, "Install the tool") { command("brew install --cask antigravity-cli") }
                PDSetupStep(2, "Sign in once, in Terminal", last: true) {
                    command("agy login")
                    if let problem { PDProblem(problem) }
                }
            }
        } leading: {
            if checking { ProgressView().controlSize(.small).accessibilityLabel("Checking") }
        } buttons: {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction).pdButton(tip: "Close without adding (Esc)")
            Button("Check and Add") { check() }
                .keyboardShortcut(.defaultAction).pdButton(.filled, tip: "Ask the tool once, then add the account (↩)")
                .disabled(checking)
        }
        .frame(width: 440)
        .windowLook()
    }

    private func command(_ command: String) -> some View {
        HStack {
            Text(command).font(PDType.code).fontDesign(.monospaced).textSelection(.enabled)
            Spacer()
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            }
            .pdButton(small: true, tip: "Copy this line for Terminal")
            .accessibilityLabel("Copy \(command)")
        }
    }

    private func check() {
        checking = true
        problem = nil
        let store = AppStore.shared
        let account = AppStore.geminiAccount()
        Task {
            let state = await store.probe(account)
            checking = false
            guard case .ok = state else {
                problem = compactNote(account: account, state: state)?.text ?? "Not available right now. Try again in a moment"
                return
            }
            if !store.accounts.contains(where: { $0.provider == .gemini }) {
                store.accounts.append(account)
                store.states[account.id] = state
                store.save()
                Task { await store.refresh() }
            }
            dismiss()
        }
    }
}

// MARK: - Alerts tab

@MainActor
struct AlertsTab: View {
    private let store = AppStore.shared
    @State private var authStatus: UNAuthorizationStatus = .notDetermined
    @State private var ntfyToken = ""
    @State private var ntfyFallbackURL = ""
    @State private var loadedToken = ""
    @State private var loadedFallbackURL = ""

    var body: some View {
        PDPane {
            PDGroup(caption: store.settings.alertsEnabled
                    ? "Pick Mac and ntfy alerts per account in the Accounts tab."
                    : "Alerts are off: nothing goes out on any channel, for any account. Turn Alerts on to use the Warning and Critical switches.") {
                PDToggle("Alerts", isOn: bindingBool(\.alertsEnabled))
                PDToggle("Warning alerts", isOn: bindingBool(\.warningAlerts)).disabled(!store.settings.alertsEnabled)
                PDToggle("Critical alerts", isOn: bindingBool(\.criticalAlerts)).disabled(!store.settings.alertsEnabled)
            }
            PDGroup("Thresholds", columns: 2) {
                PDStepper("Warning", "\(store.settings.thresholds.warning)%", value: warningBinding, in: 1...99)
                PDStepper("Critical", "\(store.settings.thresholds.critical)%", value: criticalBinding, in: 1...100)
            }
            PDGroup("Extra usage", caption: "Alerts the moment paid usage starts being consumed, then stays quiet until spending pauses for 30 minutes.") {
                PDToggle("Notify when extra usage starts", isOn: extraUsageBinding)  // its own switch: settable while Alerts is off
            }
            PDGroup("ntfy", caption: "Token and fallback URL are stored in the macOS Keychain. The token is sent only to the server above. The fallback URL (for example a public ntfy.sh topic) is used when the server does not answer or returns an error.") {
                PDField("Server", text: bindingString(\.ntfyServer))
                PDField("Default topic", text: bindingString(\.ntfyDefaultTopic), prompt: "empty = ntfy off")
                PDField("Access token (optional)", text: $ntfyToken, prompt: "optional", secret: true)
                    .onSubmit(saveNtfySecrets)
                PDField("Fallback topic URL (optional)", text: $ntfyFallbackURL, prompt: "https://ntfy.sh/…", secret: true)
                    .onSubmit(saveNtfySecrets)
            }
            PDGroup("Notifications") {
                PDLine("Authorization") {
                    HStack(spacing: 8) {
                        PDPill(authStatusText, symbol: authStatus == .denied ? "exclamationmark.triangle.fill" : authStatus == .authorized ? "checkmark" : "questionmark",
                               role: authStatus == .denied ? .fix : authStatus == .authorized ? .ready : .quiet)
                        Button("Send Test Alert") { sendTestAlert() }.pdButton(small: true, tip: "One test alert on every channel that is on")
                    }
                }
            }
        }
        .onAppear {
            if RenderHooks.still { authStatus = .authorized; return }  // a picture: no Keychain, no notification centre
            refreshAuthStatus()
            loadedToken = Ntfy.secret(.token) ?? ""
            loadedFallbackURL = Ntfy.secret(.fallbackURL) ?? ""
            (ntfyToken, ntfyFallbackURL) = (loadedToken, loadedFallbackURL)
        }
        .onDisappear(perform: saveNtfySecrets)
        // The Settings window is released on close and closing fires no onDisappear: save then too (SET-4).
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if SettingsWindow.shared.owns(note.object as? NSWindow) { saveNtfySecrets() }
        }
    }

    /// What to save of a secret field: nil = nothing.
    nonisolated static func changed(_ field: String, loaded: String) -> String? { field == loaded ? nil : field }

    private func saveNtfySecrets() {
        guard !RenderHooks.still else { return }
        // An empty field may also be one that couldn't be read: only what the user changed is saved or deleted.
        if let token = Self.changed(ntfyToken, loaded: loadedToken) { Ntfy.setSecret(.token, token); loadedToken = token }
        if let url = Self.changed(ntfyFallbackURL, loaded: loadedFallbackURL) { Ntfy.setSecret(.fallbackURL, url); loadedFallbackURL = url }
    }

    private var extraUsageBinding: Binding<Bool> {
        Binding(
            get: { store.settings.extraUsageAlerts },
            set: { store.settings.extraUsageAlerts = $0; store.save() }
        )
    }

    private var warningBinding: Binding<Int> {
        Binding(
            get: { store.settings.thresholds.warning },
            set: { newValue in
                store.settings.thresholds.warning = min(newValue, store.settings.thresholds.critical - 1)
                store.save()
            }
        )
    }

    private var criticalBinding: Binding<Int> {
        Binding(
            get: { store.settings.thresholds.critical },
            set: { newValue in
                store.settings.thresholds.critical = max(newValue, store.settings.thresholds.warning + 1)
                store.save()
            }
        )
    }

    private func bindingBool(_ keyPath: WritableKeyPath<AgentsMonitorKit.Settings, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { store.settings[keyPath: keyPath] = $0; store.save() }
        )
    }

    // Qualified: AgentsMonitorKit also exports a `Settings` type; SwiftUI has its own Settings scene.
    private func bindingString(_ keyPath: WritableKeyPath<AgentsMonitorKit.Settings, String>) -> Binding<String> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { store.settings[keyPath: keyPath] = $0; store.save() }
        )
    }

    private var authStatusText: String {
        switch authStatus {
        case .authorized: return "Authorized"
        case .denied: return "Denied — enable in System Settings > Notifications"
        case .notDetermined: return "Not determined"
        case .provisional: return "Provisional"
        case .ephemeral: return "Ephemeral"
        @unknown default: return "Unknown"
        }
    }

    private func refreshAuthStatus() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            Task { @MainActor in authStatus = settings.authorizationStatus }
        }
    }

    private func sendTestAlert() {
        saveNtfySecrets()
        let alert = AgentsMonitorKit.Alert(
            accountId: UUID(), accountName: "Test", key: "test",
            title: "Agents Monitor test alert",
            body: "This is a test — desktop, ntfy, and toast sinks are wired correctly.",
            level: .warning
        )
        var testAccount = Account(name: "Test", kind: .remote)
        testAccount.desktopAlerts = true
        testAccount.ntfyEnabled = !store.settings.ntfyDefaultTopic.isEmpty
        Notifier.deliver([alert], account: testAccount, counted: false)  // a test is not usage
    }
}

// MARK: - Alert Style tab

/// The whole Alert Style form, without the store: the Guide picture shows it with default settings.
struct AlertStyleForm: View {
    @Binding var settings: AgentsMonitorKit.Settings
    var preview: (AlertCase, PopupStyle, Bool) -> Void  // case, style, with sound

    var body: some View {
        PDPane {
            PDGroup(caption: settings.toastEnabled
                    ? "Meter shows the % used on a bar, the limit and when it resets. Hairline is a plain card and Island the same card in colour. Capsule is a short card that opens when you point at it; its pin keeps it open. Point at a toast to keep it; click it to close it. OpenRouter alerts and extra usage with no cap have no bar: they show as a Capsule or Hairline. Two or more alerts at once arrive as one group: click a row to open it. Critical rows start open."
                    : "Toasts are off. Turn on Toast notifications in Settings › General to use these styles.") {
                ForEach(AlertCase.allCases, id: \.self) { alertCase in
                    PDLine(Self.label(alertCase)) {
                        HStack(spacing: 8) {
                            Picker(Self.label(alertCase), selection: binding(alertCase)) {
                                ForEach(PopupStyle.allCases, id: \.self) { Text($0.name).tag($0) }
                            }
                            .labelsHidden()
                            .fixedSize()
                            Button("Preview") { preview(alertCase, settings.alertStyle(for: alertCase), true) }
                                .pdButton(small: true, tip: "Show one now, with its sound")
                        }
                    }
                }
                PDPicker("Alerts in a group", selection: $settings.groupAlwaysExpanded) {
                    Text("Click to expand").tag(false)
                    Text("Always expanded").tag(true)
                }
            }
            .disabled(!settings.toastEnabled)
            HStack {
                Spacer()
                Button("Restore Defaults") { settings.alertStyles = [:]; settings.groupAlwaysExpanded = false }
                    .pdButton(tip: "Back to the styles the app came with")
                    .disabled(AlertCase.allCases.allSatisfy { settings.alertStyle(for: $0) == $0.defaultStyle }
                              && !settings.groupAlwaysExpanded)
            }
        }
    }

    /// Choosing a style shows it right away, silently.
    private func binding(_ alertCase: AlertCase) -> Binding<PopupStyle> {
        Binding(get: { settings.alertStyle(for: alertCase) },
                set: { settings.setAlertStyle($0, for: alertCase); preview(alertCase, $0, false) })
    }

    static func label(_ alertCase: AlertCase) -> String {
        switch alertCase {
        case .warning: "Warning alerts"
        case .critical: "Critical alerts"
        }
    }
}

struct AlertStyleTab: View {
    private let store = AppStore.shared

    var body: some View {
        AlertStyleForm(
            settings: Binding(get: { store.settings }, set: { store.settings = $0; store.save(); ToastPanel.refresh() }),
            preview: { ToastPanel.showPreview($0, style: $1, sound: $2 && store.settings.soundEnabled) }
        )
    }
}

// MARK: - General tab

@MainActor
struct GeneralTab: View {
    private let store = AppStore.shared
    @State private var usageData = UsageData.enabled

    private static let pollOptions: [(String, Int)] = [
        ("30s", 30), ("1m", 60), ("3m", 180), ("5m", 300), ("10m", 600),
    ]

    var body: some View {
        PDPane {
            PDGroup {
                PDPicker("Poll interval", selection: pollBinding) {
                    ForEach(Self.pollOptions, id: \.1) { label, seconds in
                        Text(label).tag(seconds)
                    }
                }
                LaunchAtLoginToggle()
                PDBlock {
                    Button("Agents Monitor Guide") { GuideWindow.showTour() }
                        .pdButton(small: true, tip: "A short tour of the menu bar, the popover, alerts and accounts")
                }
            }

            PDGroup("Accounts", caption: "Shown next to every account name here. In the popover, the provider's mark sits before each account's name unless the style is Hidden. Limit bars and the menu-bar marks stay severity-colored — rename an account from the Accounts tab.") {
                PDPicker("Provider badge", selection: badgeBinding) {
                    ForEach(ProviderBadgeStyle.allCases, id: \.self) { style in
                        Text(style.label).tag(style)
                    }
                }
                PDToggle("Color-code by provider", isOn: bindingBool(\.providerColors))
                    .disabled(store.settings.providerBadge == .hidden)
                PDBlock {
                    HStack(spacing: 8) {
                        ForEach(Provider.allCases, id: \.self) { provider in
                            ProviderBadge(provider: provider,
                                          style: store.settings.providerBadge == .hidden ? .iconAndName : store.settings.providerBadge,
                                          colored: store.settings.providerColors)
                        }
                    }
                }
            }

            PDGroup("Menu bar") {
                PDBlock {
                    Button("Menu Bar and Popover Appearance…") { SettingsWindow.shared.show(tab: "Appearance") }.pdButton(small: true, tip: "Settings › Appearance")
                }
            }
            PDGroup {
                PDToggle("Toast notifications", isOn: bindingBool(\.toastEnabled))
                PDToggle("Sound", isOn: bindingBool(\.soundEnabled))
            }
            PDGroup("Command line", caption: "Allows commands to turn alerts on or off, change alert limits, spend rules and ntfy delivery, turn on usage data or automatic installs of updates, and remove accounts, rules and totals.") {
                PDToggle("Let commands change protected settings", isOn: bindingBool(\.commandsMayChangeProtected))
                PDBlock {
                    HStack {
                        Text(commandLinkFound ? "agents-monitor is found" : "agents-monitor is not found")
                        Spacer()
                        if let command = commandLinkInstruction {
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(command, forType: .string)
                            }
                            .pdButton(small: true, tip: "Copy the command that links agents-monitor")
                        }
                    }
                }
            }
            if !UsageData.endpoint().isEmpty {  // builds without a relay send nothing, so no switch either
                PDGroup("Usage Data", caption: "Once a day: app version, macOS version, how the app was installed, its update settings, which features are on and counts such as alerts sent, launches and Settings opened, with a random ID that isn't tied to you or your Mac. Never account names, emails, topics, keys or how much you use. Turning this off deletes the ID.") {
                    PDToggle("Share anonymous usage data", isOn: $usageData)
                        .onChange(of: usageData) { _, on in UsageData.enabled = on }
                }
            }
        }
        .onAppear { usageData = UsageData.enabled }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main)) { _ in
            if usageData != UsageData.enabled { usageData = UsageData.enabled }  // changed by a command
        }
    }

    private static let commandBinFolders = ["/opt/homebrew/bin", "/usr/local/bin"]

    private var commandHelper: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/agents-monitor") }

    private var commandLinkFound: Bool {
        let files = FileManager.default
        let helper = commandHelper.resolvingSymlinksInPath().path
        return Self.commandBinFolders.contains { folder in
            let link = URL(fileURLWithPath: folder).appendingPathComponent("agents-monitor")
            return (try? files.destinationOfSymbolicLink(atPath: link.path)) != nil
                && link.resolvingSymlinksInPath().path == helper && files.isExecutableFile(atPath: link.path)
        }
    }

    private var commandLinkInstruction: String? {
        guard let folder = Self.commandBinFolders.first(where: {
            var directory: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0, isDirectory: &directory) && directory.boolValue
        }) else { return nil }
        let path = commandHelper.path.reduce(into: "") { quoted, character in
            if ["\\", "\"", "$", "`"].contains(character) { quoted.append("\\") }
            quoted.append(character)
        }
        return "ln -s \"\(path)\" \(folder)/agents-monitor"
    }

    private var badgeBinding: Binding<ProviderBadgeStyle> {
        Binding(
            get: { store.settings.providerBadge },
            set: { store.settings.providerBadge = $0; store.save() }
        )
    }

    private var pollBinding: Binding<Int> {
        Binding(
            get: { store.settings.pollSeconds },
            set: { newValue in
                store.settings.pollSeconds = min(max(newValue, 30), 600)
                store.save()
                store.startPolling() // restart the sleep loop so the new interval takes effect now
            }
        )
    }

    private func bindingBool(_ keyPath: WritableKeyPath<AgentsMonitorKit.Settings, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { store.settings[keyPath: keyPath] = $0; store.save() }
        )
    }
}

// MARK: - Claude sign-in (Add Claude Account + sign in again)

/// The app's one store: the poll's own knows of a renewal under way.
@MainActor private var credentialStore: CredentialStore { AppStore.shared.credentialStore }

/// `work` on the main actor by way of the run loop. While a quit from a menu or a button waits, AppKit sits inside a main-queue block:
/// nothing else on that queue runs, so a main-actor task never gets its turn.
nonisolated func onMainRunLoop(_ work: @escaping @MainActor () -> Void) {
    RunLoop.main.perform(inModes: [.common, .modalPanel]) { MainActor.assumeIsolated(work) }
    CFRunLoopWakeUp(CFRunLoopGetMain())
}

/// A login on its way into the Keychain, and what puts its account in the list after that. Quitting waits for both:
/// a login without an account is a leftover nobody sees.
@MainActor private final class LoginSave {
    private(set) static var running: [LoginSave] = []
    let saved: Task<Void, Error>
    private var list: (@MainActor () -> Void)?

    private init(_ store: @escaping @Sendable () async throws -> Void, _ list: @escaping @MainActor () -> Void) {
        saved = Task.detached { try await store() }
        self.list = list
    }

    static func run(_ store: @escaping @Sendable () async throws -> Void, thenList list: @escaping @MainActor () -> Void) async throws {
        let save = LoginSave(store, list)
        running.append(save)
        defer { running.removeAll { $0 === save } }
        try await save.saved.value
        save.finish()
    }

    /// Once, whoever comes first: the save itself or a quit.
    func finish() {
        list?()
        list = nil
    }
}

/// One in-app sign-in: `claude auth login` in a throwaway folder (`ClaudeSignIn`), then the login is
/// stored as the account's own. Runs on even when the sheet that started it closes (the popover hides
/// as soon as the browser comes forward), so the account still gets its login.
@MainActor @Observable
final class ClaudeSignInFlow {
    private(set) var running = false
    private(set) var url: URL?
    var error: String?
    /// How many `SignInStatus` views show this flow now (the visible status rows: 0 while a sheet is idle with no error).
    var viewers = 0
    private var runner: ClaudeSignIn?
    private var browserStep: Task<ClaudeSignIn.Result, Error>?
    /// The app is quitting: nothing more is asked, saved or said.
    private var stopped = false
    private static var active: [ClaudeSignInFlow] = []
    private let env: Environment

    /// Everything the flow touches outside itself. The default is the app (shared store, its Keychain, an alert);
    /// tests pass an in-memory one.
    struct Environment {
        var findClaude: () -> String? = { ClaudeSignIn.findClaude() }
        var workRoot = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Caches/\(Bundle.main.bundleIdentifier ?? "com.roy.agentsmonitor")/sign-in", isDirectory: true)
        var readItem: (String) throws -> Data = KeychainService.readPayload(service:)
        var deleteItem: (String) -> Bool = KeychainService.deleteOwnedPayload(service:)
        /// Never needs the main actor, which stands still while a quit waits for this.
        var storeLogin: @Sendable (Data, UUID) async throws -> Void = {
            let logins = MainActor.assumeIsolated { AppStore.shared.credentialStore }  // an environment is made on the main actor
            return { try await logins.storeRemoteCredentials($0, accountId: $1) }
        }()
        var accounts: @MainActor () -> [Account] = { AppStore.shared.accounts }
        /// Saves the new list and forgets the account's old numbers.
        var setAccounts: @MainActor ([Account], UUID) -> Void = { AppStore.shared.setAccounts($0, changed: [$1]) }
        var refresh: @MainActor () async -> Void = { await AppStore.shared.refresh(force: true) }
        /// Whether Agents Monitor is the app in front. A sign-in ends with the browser in front, so its sheet
        /// (or the hidden popover's) can't be assumed visible.
        var isFrontmost: @MainActor () -> Bool = { NSApp.isActive }
        /// Tells the user why a sign-in nobody is watching failed.
        var report: @MainActor (String) -> Void = { message in
            let alert = NSAlert()
            alert.messageText = "Sign-in didn't finish"
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            _ = ClaudeSignInFlow.runInFront(alert)
        }
        /// "Signed In as <email>": use this login for <account name>?
        var confirm: @MainActor (String?, String) -> Bool = { email, name in
            let alert = NSAlert()
            alert.messageText = "Signed In as \(email ?? "an unknown account")"
            alert.informativeText = "Use this login for “\(name)”? If that's the wrong account, cancel, sign out of claude.ai in your browser, and try again."
            alert.addButton(withTitle: "Use This Login")
            alert.addButton(withTitle: "Cancel")
            return ClaudeSignInFlow.runInFront(alert) == .alertFirstButtonReturn
        }
        /// "Signed In as <email>": a new account, or the login of one of these existing accounts?
        var choose: @MainActor (String?, [Account]) -> Choice = { email, candidates in
            ClaudeSignInFlow.chooseAccount(email: email, candidates: candidates)
        }
    }

    /// The user's answer to the "which account" question.
    enum Choice: Equatable {
        case cancel
        case newAccount
        case existing(UUID)
    }

    /// The alert behind `Environment.choose`: a pop-up with "A new account" (selected) and each candidate by name.
    @MainActor static func chooseAccount(email: String?, candidates: [Account], adding: Bool = false) -> Choice {
        let alert = NSAlert()
        alert.messageText = adding ? "Add \(email ?? "this folder")" : "Signed In as \(email ?? "an unknown account")"
        alert.informativeText = "Is this a new account, or the login of an account Agents Monitor already has? "
            + (adding ? "Picking an existing account records this email on it and adds nothing." : "Picking an existing account replaces its login.")
        let popup = chooserPopup(candidates: candidates)
        alert.accessoryView = popup
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        guard runInFront(alert) == .alertFirstButtonReturn else { return .cancel }
        return choice(forTag: popup.selectedTag(), candidates: candidates)
    }

    /// The pop-up: "A new account" (selected) then each candidate, tagged by position. Items are added to the menu, not by title: `addItem(withTitle:)` drops repeated titles and shifts every later pick.
    @MainActor static func chooserPopup(candidates: [Account]) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        for (i, title) in (["A new account"] + candidates.map(\.name)).enumerated() {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.tag = i
            popup.menu?.addItem(item)
        }
        popup.selectItem(withTag: 0)
        return popup
    }

    /// The tag of the picked item as the answer.
    nonisolated static func choice(forTag i: Int, candidates: [Account]) -> Choice {
        i > 0 && i <= candidates.count ? .existing(candidates[i - 1].id) : .newAccount
    }

    /// The answer turned into the plan that is stored. nil = Cancel: store nothing.
    nonisolated static func resolve(_ plan: Plan, choice: Choice, resultEmail: String?) -> Plan? {
        guard case .askWhich(let account, _) = plan else { return plan }
        switch choice {
        case .cancel: return nil
        case .newAccount: return .append(account)
        case .existing(let id): return .replace(id, loginEmail: resultEmail)
        }
    }

    /// The user just finished a sign-in in the browser: bring the alert in front of it (same reason as `SettingsWindow`).
    @MainActor static func runInFront(_ alert: NSAlert) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal()
    }

    /// The failure is shown in the sheet only while one is open and in front; otherwise it needs an alert.
    nonisolated static func shouldReport(viewers: Int, frontmost: Bool) -> Bool { viewers <= 0 || !frontmost }

    init(environment: Environment = Environment()) { env = environment }

    /// `accountId` nil = add a new account; otherwise replace that account's own login.
    func start(expectedEmail: String?, accountId: UUID?, fallbackName: String = "Claude Account",
               onDone: @escaping @MainActor () -> Void = {}) {
        guard !running else { return }
        error = nil
        url = nil
        guard let claude = env.findClaude() else {
            error = "Claude Code isn't installed where Agents Monitor can find it (~/.local/bin/claude). Install Claude Code, then try again."
            return
        }
        let runner = ClaudeSignIn(claudePath: claude, workRoot: env.workRoot, readItem: env.readItem, deleteItem: env.deleteItem)
        self.runner = runner
        running = true
        Self.active.append(self)
        let browserStep = Task.detached {
            try await runner.run(expectedEmail: expectedEmail) { url in
                Task { @MainActor in self.url = url }
            }
        }
        self.browserStep = browserStep
        Task {
            defer { running = false; self.runner = nil; self.browserStep = nil; Self.active.removeAll { $0 === self } }
            do {
                let result = try await browserStep.value
                guard !stopped else { return }
                var plan = Self.plan(accountId: accountId, expectedEmail: expectedEmail, resultEmail: result.email,
                                     fallbackName: fallbackName, accounts: env.accounts())
                // Answered before the removal guards below, so they test the account that was picked.
                if case .askWhich(_, let candidates) = plan {
                    let choice = env.choose(result.email, env.accounts().filter { candidates.contains($0.id) })
                    guard let resolved = Self.resolve(plan, choice: choice, resultEmail: result.email) else { return }
                    plan = resolved
                }
                // No email to check against (an older own login): the user confirms who signed in.
                if case .confirmThenReplace(_, let email, let name) = plan {
                    guard env.confirm(email, name) else { return }
                }
                let id = plan.accountId
                // A replaced account may have been removed while the browser step ran: store nothing for it.
                var replacing = true
                if case .append = plan { replacing = false }
                let exists = { [env] in !replacing || env.accounts().contains { $0.id == id } }
                guard exists(), !stopped else { return }
                let finished = plan, store = env.storeLogin
                try await LoginSave.run({ try await store(result.payload, id) }, thenList: { [env] in
                    guard exists() else {   // removed while the login was being stored
                        _ = env.deleteItem(KeychainService.ownedServiceName(accountId: id))
                        return
                    }
                    env.setAccounts(Self.apply(finished, to: env.accounts()), id)
                })
                guard exists(), !stopped else { return }
                onDone()
                await env.refresh()
            } catch {
                if !stopped, let message = Self.message(error, expected: expectedEmail) {
                    self.error = message
                    if Self.shouldReport(viewers: viewers, frontmost: env.isFrontmost()) { env.report(message) }
                }
            }
        }
    }

    func cancel() { runner?.cancel() }

    /// What a quit waits for, at most `limit`: every browser step stopped and its throwaway folder gone (at most `browserLimit`), a login being saved
    /// has its account in the list, and `finishLogins`. Nothing in here needs the main actor's queue.
    static func finishForQuit(limit: TimeInterval = CredentialStore.finishLimit, browserLimit: TimeInterval = 10,
                              _ finishLogins: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        for flow in active {
            flow.stopped = true
            flow.cancel()
        }
        let steps = active.compactMap(\.browserStep), saves = LoginSave.running
        let work = Task.detached {
            async let logins: Void = finishLogins()
            async let browser: Void = waitAtMost(browserLimit, for: Task.detached { for step in steps { _ = await step.result } })
            for save in saves {
                guard case .success = await save.saved.result else { continue }
                await withCheckedContinuation { done in onMainRunLoop { save.finish(); done.resume() } }
            }
            _ = await (logins, browser)
        }
        return Task.detached { await waitAtMost(limit, for: work) }
    }

    /// What a sign-in cut short by a crash or a forced quit left behind.
    func sweepLeftovers() {
        let runner = ClaudeSignIn(claudePath: "", workRoot: env.workRoot, readItem: env.readItem, deleteItem: env.deleteItem)
        Task.detached(priority: .utility) { runner.sweepLeftovers() }
    }

    /// The sheet's own Cancel: stops a running sign-in too, so it can't finish (or raise an alert) after the sheet is gone. Closing the popover alone still lets it finish.
    func cancelAndClose(_ close: () -> Void) {
        if running { cancel() }
        close()
    }

    /// What a finished sign-in does to the account list.
    enum Plan: Equatable {
        case append(Account)
        case replace(UUID, loginEmail: String?)
        case confirmThenReplace(UUID, loginEmail: String?, accountName: String)
        /// Ask whether the login is the new account or one of the candidates'; resolved in `start` before anything is stored.
        case askWhich(Account, candidates: [UUID])

        var accountId: UUID {
            switch self {
            case .append(let account), .askWhich(let account, _): account.id
            case .replace(let id, _), .confirmThenReplace(let id, _, _): id
            }
        }
    }

    /// `accountId` nil = a new own login; else that account's login is replaced, after a question when no
    /// email was expected (the browser may have signed in as anyone).
    nonisolated static func plan(accountId: UUID?, expectedEmail: String?, resultEmail: String?, fallbackName: String,
                                 accounts: [Account]) -> Plan {
        guard let accountId else {
            var account = Account(name: resultEmail ?? fallbackName, kind: .remote)
            account.loginEmail = resultEmail
            // An own login that already has this email gets the new login instead of a duplicate account.
            // When the user did not name the account (nothing expected), they decide: it may be a second organization.
            guard let resultEmail else { return .append(account) }
            let match = accounts.first { (a: Account) -> Bool in
                guard a.provider == .claude, a.kind == .remote, let email = Self.expectedEmail(for: a) else { return false }
                return email.caseInsensitiveCompare(resultEmail) == .orderedSame
            }
            if let match, expectedEmail != nil { return .replace(match.id, loginEmail: resultEmail) }
            // Own logins whose email nobody knows may be this very login: ask instead of adding a twin.
            let candidates = ((match.map { [$0] } ?? []) + Self.unclaimedOwnLogins(accounts)).map(\.id)
            return candidates.isEmpty ? .append(account) : .askWhich(account, candidates: candidates)
        }
        if expectedEmail == nil, let name = accounts.first(where: { $0.id == accountId })?.name {
            return .confirmThenReplace(accountId, loginEmail: resultEmail, accountName: name)
        }
        return .replace(accountId, loginEmail: resultEmail)
    }

    nonisolated static func apply(_ plan: Plan, to accounts: [Account]) -> [Account] {
        var list = accounts
        switch plan {
        case .append(let account), .askWhich(let account, _):   // askWhich is resolved before apply; append is the safe fallback
            list.append(account)
        case .replace(let id, let email), .confirmThenReplace(let id, let email, _):
            if let idx = list.firstIndex(where: { $0.id == id }) {
                list[idx].loginEmail = email ?? list[idx].loginEmail
                list[idx].kind = .remote   // a Claude Code login that signs in becomes an own login: only those read the stored login
            }
        }
        return list
    }

    /// Own Claude logins whose email is not known (no `loginEmail`, name not an email): any of them may be a given login.
    nonisolated static func unclaimedOwnLogins(_ accounts: [Account]) -> [Account] {
        accounts.filter { $0.provider == .claude && $0.kind == .remote && expectedEmail(for: $0) == nil }
    }

    /// The right-click "Sign In Again…": every Claude account, own login or Claude Code login (Codex has no browser sign-in here).
    nonisolated static func offersSignInAgainInMenu(_ account: Account) -> Bool { account.provider == .claude }

    /// Who "Sign In Again…" expects: the email the app knows for the account (an own login's, or a Claude Code login's folder email), else as `expectedEmail(for:)`.
    nonisolated static func signInAgainExpectedEmail(for account: Account, accountEmails: [UUID: String]) -> String? {
        var probe = account
        probe.loginEmail = accountEmails[account.id] ?? account.loginEmail
        return expectedEmail(for: probe)
    }

    /// Sign in again checks the remembered email, else a name that is an email, else nobody.
    nonisolated static func expectedEmail(for account: Account) -> String? {
        account.loginEmail ?? (account.name.contains("@") ? account.name : nil)
    }

    /// Never the system's text: it can name a folder, and with it the user.
    nonisolated static let notSaved = "Couldn't save the login in the Keychain. Try again."

    nonisolated static func message(_ error: Error, expected: String?) -> String? {
        switch error as? ClaudeSignIn.Failure {
        case .cancelled: return nil
        case .claudeNotFound: return "Couldn't start Claude Code for the sign-in."
        case .timedOut: return "The sign-in took longer than 10 minutes, so it was stopped. Try again."
        case .exited, .noLogin: return "The sign-in didn't finish, so nothing was saved. Try again."
        case .wrongAccount(let got):
            return "You signed in as \(got), not \(expected ?? "the expected account"). Nothing was saved. Sign out of claude.ai in your browser first (or switch accounts there), then try again."
        case .unknownAccount: return "Couldn't tell which account you signed in as, so nothing was saved. Try again."
        case nil: return notSaved
        }
    }
}

/// "Finish in your browser" line with the page link and Cancel, or the last error.
private struct SignInStatus: View {
    let flow: ClaudeSignInFlow

    var body: some View {
        Group {
            if flow.running {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Finish signing in in your browser…")
                    if let url = flow.url { Link("Open the page again", destination: url) }
                    Spacer()
                    Button("Cancel") { flow.cancel() }.pdButton(small: true, tip: "Stop this sign-in")
                }
                .font(PDType.font(12))
            } else if let error = flow.error {
                PDProblem(error)
            }
        }
        .onAppear { flow.viewers += 1 }
        .onDisappear { flow.viewers -= 1 }
    }
}

/// Settings › Accounts › + › Claude Account…: every Claude Code profile folder on this Mac, one click each.
/// A folder whose login Claude Code keeps fresh is added as is; any other needs one browser sign-in.
@MainActor
struct AddClaudeAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var profiles: [ClaudeProfiles.Profile] = []
    @State private var status: [String: ClaudeProfiles.LoginStatus] = [:]
    @State private var flow = ClaudeSignInFlow()
    private let store = AppStore.shared
    private let preset: Bool
    private let addedPaths: Set<String>

    /// `preset` = fixed folders and states instead of scanning this Mac, `addedPaths` = rows drawn as Added
    /// (Guide pictures and screenshot renders).
    init(preset: [(ClaudeProfiles.Profile, ClaudeProfiles.LoginStatus)]? = nil, addedPaths: Set<String> = []) {
        self.preset = preset != nil
        self.addedPaths = addedPaths
        _profiles = State(initialValue: preset?.map(\.0) ?? [])
        _status = State(initialValue: Dictionary(preset?.map { ($0.0.path, $0.1) } ?? [], uniquingKeysWith: { a, _ in a }))
    }

    var body: some View {
        PDSetupSheet("Add Claude Account", text: "Claude Code profile folders on this Mac. Add reads the login Claude Code keeps in that folder. A profile that runs on a setup-token or API key needs Sign In instead: one sign-in in your browser, then Agents Monitor keeps that login fresh itself.") {
            PDGroup {
                if profiles.isEmpty {
                    PDNothing("No Claude Code profile folders found", symbol: "folder")
                } else if profiles.count > 5 {
                    ScrollView { VStack(spacing: 0) { ForEach(profiles) { row($0) } } }.frame(height: 230)
                } else {
                    ForEach(profiles) { row($0) }
                }
            }
            SignInStatus(flow: flow)
        } buttons: {
            Group {
                Button("Other Folder…") { chooseFolder() }.pdButton(tip: "A profile folder kept somewhere else")
                Button("Sign In to Another Account…") { flow.start(expectedEmail: nil, accountId: nil) }.pdButton(tip: "Sign in to any Claude account in your browser")
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).pdButton(.filled, tip: "Close (↩)")
            }
            .disabled(flow.running)
        }
        .frame(width: 540)
        .windowLook()
        .onExitCommand { if !flow.running { dismiss() } }
        .task { if !preset { await load(ClaudeProfiles.discover()) } }
    }

    private func row(_ profile: ClaudeProfiles.Profile) -> some View {
        let tilde = (profile.path as NSString).abbreviatingWithTildeInPath
        return PDLine(profile.email ?? tilde, caption: profile.email != nil ? tilde : "", strong: true) {
            HStack(spacing: 6) {
            ForEach(Self.rowActions(status: status[profile.path], added: isAdded(profile)), id: \.self) { action in
                switch action {
                case .added:
                    PDPill("Added", symbol: "checkmark", role: .quiet)
                case .spinner:
                    ProgressView().controlSize(.small)
                case .add where status[profile.path] == .stale:
                    // An idle /login profile and a setup-token profile look the same here: offer both.
                    Button("Add") { addLocal(profile) }
                        .help("Claude Code hasn't refreshed the login in \(tilde) lately. Add reads it anyway: right if you still use /login there, it refreshes when Claude Code next runs")
                case .add:
                    Button("Add") { addLocal(profile) }
                        .help("Claude Code keeps this login fresh: Agents Monitor reads it from \(tilde)")
                case .signIn:
                    signInButton(profile, tilde)
                }
            }
            }
            .buttonStyle(PDButtonStyle(small: true))
        }
    }

    private func signInButton(_ profile: ClaudeProfiles.Profile, _ tilde: String) -> some View {
        Button("Sign In…") {
            flow.start(expectedEmail: profile.email, accountId: nil,
                       fallbackName: profile.email ?? (profile.path as NSString).lastPathComponent)
        }
        .disabled(flow.running)
        .help("For a profile that runs on a setup-token or API key: sign in once in your browser, and Agents Monitor keeps that login fresh itself")
    }

    enum RowAction: Hashable { case added, spinner, add, signIn }

    /// What a folder row shows, left to right: Added, a spinner while its login is read, Add and/or Sign In…
    nonisolated static func rowActions(status: ClaudeProfiles.LoginStatus?, added: Bool) -> [RowAction] {
        if added { return [.added] }
        switch status {
        case nil: return [.spinner]
        case .live?: return [.add]
        case .stale?: return [.add, .signIn]  // an idle /login profile and a setup-token profile look the same
        case ClaudeProfiles.LoginStatus.none?: return [.signIn]
        }
    }

    private func isAdded(_ profile: ClaudeProfiles.Profile) -> Bool {
        addedPaths.contains(profile.path)
            || !preset && Self.isAdded(profile: profile, accounts: store.accounts, accountEmails: store.accountEmails)
    }

    /// Already monitored: same folder, or a Claude account under the same login email.
    nonisolated static func isAdded(profile: ClaudeProfiles.Profile, accounts: [Account], accountEmails: [UUID: String]) -> Bool {
        accounts.contains { account in
            guard account.provider == .claude else { return false }
            if case .local(let path) = account.kind, path == profile.path { return true }
            guard let email = profile.email else { return false }
            return [account.name, account.loginEmail, accountEmails[account.id]]
                .contains { $0?.caseInsensitiveCompare(email) == .orderedSame }
        }
    }

    private func load(_ found: [ClaudeProfiles.Profile]) async {
        for profile in found where !profiles.contains(profile) { profiles.append(profile) }
        for profile in found where !isAdded(profile) {
            let path = profile.path
            status[path] = await Task.detached { ClaudeProfiles.loginStatus(configDir: path) }.value
        }
    }

    nonisolated static func newLocalAccount(for profile: ClaudeProfiles.Profile) -> Account {
        Account(name: profile.email ?? (profile.path as NSString).lastPathComponent, kind: .local(configDirPath: profile.path))
    }

    /// What a row's Add does.
    enum AddPlan {
        case add(Account)
        case askWhich(Account, candidates: [UUID])
    }

    /// A plain add, unless own logins with an unknown email exist and the folder has an email to name in the question.
    nonisolated static func addPlan(profile: ClaudeProfiles.Profile, accounts: [Account]) -> AddPlan {
        let account = newLocalAccount(for: profile)
        let unclaimed = ClaudeSignInFlow.unclaimedOwnLogins(accounts)
        return profile.email == nil || unclaimed.isEmpty ? .add(account) : .askWhich(account, candidates: unclaimed.map(\.id))
    }

    /// The list after the answer; nil = Cancel. An existing own login keeps its login and only learns the folder's email.
    nonisolated static func applyAdd(_ plan: AddPlan, choice: ClaudeSignInFlow.Choice, accounts: [Account], email: String?) -> [Account]? {
        var list = accounts
        switch (plan, choice) {
        case (_, .cancel): return nil
        case (.add(let a), _), (.askWhich(let a, _), .newAccount): list.append(a)
        case (.askWhich, .existing(let id)): if let i = list.firstIndex(where: { $0.id == id }) { list[i].loginEmail = email }
        }
        return list
    }

    private func addLocal(_ profile: ClaudeProfiles.Profile) {
        let plan = Self.addPlan(profile: profile, accounts: store.accounts)
        var choice = ClaudeSignInFlow.Choice.newAccount
        if case .askWhich(_, let ids) = plan {
            choice = ClaudeSignInFlow.chooseAccount(email: profile.email, candidates: store.accounts.filter { ids.contains($0.id) }, adding: true)
        }
        guard let list = Self.applyAdd(plan, choice: choice, accounts: store.accounts, email: profile.email) else { return }
        store.setAccounts(list, changed: list.count > store.accounts.count ? list.suffix(1).map(\.id) : [])
        Task { await store.refresh(force: true) }
    }

    /// A profile folder outside `~/.claude*` (any CLAUDE_CONFIG_DIR): it joins the list above.
    private func chooseFolder() {
        guard let url = pickConfigDir() else { return }
        let path = url.path
        Task { await load([ClaudeProfiles.Profile(path: path, email: KeychainService.claudeEmail(configDir: path))]) }
    }
}

// MARK: - Pasted login (an account on another Mac) + sign in again

@MainActor
struct RemoteCredentialsSheet: View {
    enum Mode {
        case add
        case repaste(accountId: UUID, accountName: String)
    }

    @Environment(\.dismiss) private var dismiss
    let mode: Mode
    @State private var pasted = ""
    @State private var saving = false
    @State private var closed = false
    /// From here on it can't be cancelled.
    @State private var storing = false
    @State private var errorMessage: String?
    @State private var flow = ClaudeSignInFlow()

    var body: some View {
        PDSetupSheet(title, text: intro) {
            if case .repaste(let id, let name) = mode {
                HStack {
                    Button("Sign In…") {
                        let known = AppStore.shared.accounts.first { $0.id == id } ?? Account(id: id, name: name, kind: .remote)
                        flow.start(expectedEmail: ClaudeSignInFlow.signInAgainExpectedEmail(for: known, accountEmails: AppStore.shared.accountEmails),
                                   accountId: id) { dismiss() }
                    }
                    .pdButton(pasteOffered ? .tinted : .filled, tip: "Sign in to this account in your browser")
                    .disabled(flow.running)
                    Spacer()
                }
                SignInStatus(flow: flow)
                if pasteOffered { Divider() }
            }
            if pasteOffered {
                Text(hint)
                    .font(PDType.small)
                    .foregroundStyle(AppLook.theme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                TextEditor(text: $pasted)
                    .font(PDType.code).fontDesign(.monospaced)
                    .pdField(height: 140)
                    .accessibilityLabel("Credentials JSON")
                if let errorMessage { PDProblem(errorMessage) }
            }
        } buttons: {
            Button("Cancel") { closed = true; flow.cancelAndClose { dismiss() } }
                .keyboardShortcut(.cancelAction)  // Esc stops a running sign-in too
                .pdButton(tip: "Close; a sign-in that is running stops (Esc)")
                .disabled(storing)
            if pasteOffered {
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction).pdButton(.filled, tip: "Keep this login in the Keychain (↩)")
                    .disabled(pasted.isEmpty || saving)
            }
        }
        .frame(width: 440)
        .windowLook()
    }

    private var intro: String {
        guard case .repaste(let id, _) = mode else { return "" }
        return Self.repasteIntro(local: AppStore.shared.accounts.contains { a in a.id == id && a.kind != .remote })
    }

    nonisolated static func repasteIntro(local: Bool) -> String {
        local
            ? "Sign in in your browser. Agents Monitor then keeps its own login for this account and stops reading this profile's folder:"
            : "Use your browser to sign in. Agents Monitor keeps its own login for this account."
    }

    /// The list after a pasted login is saved: "other Mac" appends an own login; "sign in again" turns that account into an own login (its stored login is the one read).
    nonisolated static func savedList(mode: Mode, accountId: UUID, accounts: [Account]) -> [Account] {
        var list = accounts
        switch mode {
        case .add: list.append(Account(id: accountId, name: "Claude Account (other Mac)", kind: .remote))
        case .repaste: if let i = list.firstIndex(where: { $0.id == accountId }) { list[i].kind = .remote }
        }
        return list
    }

    var title: String {
        switch mode {
        case .add: return "Add Claude Account from Another Mac"
        case .repaste(_, let name): return "Sign in — \(name)"
        }
    }

    private var hint: String {
        (isAdd ? "Paste the credentials JSON from the source machine:\n" : "Or paste the credentials JSON from another machine:\n")
        + "macOS: security find-generic-password -s \"Claude Code-credentials\" -w\n"
        + "Linux: cat ~/.claude/.credentials.json"
    }

    /// The paste box. Not for a Claude Code login: pasting this Mac's own folder login would make two refreshers share one login (that sheet offers Sign In only).
    private var pasteOffered: Bool {
        guard case .repaste(let id, _) = mode else { return true }
        return !AppStore.shared.accounts.contains { $0.id == id && $0.kind != .remote }
    }

    private var isAdd: Bool {
        if case .add = mode { return true }
        return false
    }

    nonisolated static let nonRenewableLogin = "This login can't renew itself. Nothing was saved."

    /// Why a pasted login can't be saved, or nil. `accountId`: the account whose login it would replace.
    nonisolated static func problem(_ data: Data, replacing accountId: UUID?, accounts: [Account], folders: [String], store: CredentialStore) async -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              (oauth["accessToken"] as? String)?.isEmpty == false else {
            return "That doesn't look like Claude Code credentials JSON (missing claudeAiOauth.accessToken)."
        }
        // It would work for some hours and could not renew itself, in place of a login that can.
        if accountId != nil, !CredentialStore.canRenew(data) {
            return nonRenewableLogin
        }
        // Renewing a copy of it would sign Claude Code out there.
        if let folder = await store.folder(with: data, among: folders) {
            return "That is the login Claude Code uses in \((folder as NSString).abbreviatingWithTildeInPath) on this Mac. Two programs can't share one login: add that folder instead."
        }
        // One login renews itself once: a second account with it would sign out the first.
        let own = accounts.filter { $0.provider == .claude && !$0.isLocal }
        if let holder = await store.holder(of: data, among: own.map(\.id)), holder != accountId {
            return "That login is already saved for “\(own.first { $0.id == holder }?.name ?? "")”."
        }
        return nil
    }

    private func save() {
        let data = Data(pasted.utf8)
        var replaced: UUID?
        if case .repaste(let id, _) = mode { replaced = id }
        let accountId = replaced ?? UUID()
        errorMessage = nil
        saving = true
        Task {
            defer { saving = false }
            let app = AppStore.shared
            let gone = { @MainActor in replaced != nil && !app.accounts.contains { $0.id == accountId } }
            let folders = Set(ClaudeProfiles.discover().map(\.path)
                + app.accounts.compactMap { a in if a.provider == .claude, case .local(let path) = a.kind { path } else { nil } })
            if let problem = await Self.problem(data, replacing: replaced, accounts: app.accounts, folders: folders.sorted(), store: credentialStore) {
                errorMessage = problem
                return
            }
            guard !closed, !gone() else { return }
            storing = true
            defer { storing = false }
            do {
                let store = credentialStore
                try await LoginSave.run({ try await store.storeRemoteCredentials(data, accountId: accountId, replacing: replaced != nil) }, thenList: {
                    guard !gone() else {   // removed while the login was being stored
                        KeychainService.deleteOwnedPayload(service: KeychainService.ownedServiceName(accountId: accountId))
                        return
                    }
                    app.setAccounts(Self.savedList(mode: mode, accountId: accountId, accounts: app.accounts), changed: [accountId])
                })
            } catch {
                errorMessage = ClaudeSignInFlow.notSaved
                return
            }
            if gone() { return }
            pasted = ""
            dismiss()
            await app.refresh(force: true)
        }
    }
}

// MARK: - LoginItem (adapted from LanGuard-app's LanGuardFeature/LoginItem.swift, MIT-house style)

/// What registration action a launch needs, given current state.
enum LoginRegisterDecision: Equatable {
    case none             // already registered for this path — nothing to do
    case register         // was on, registration lost — register again
    case reRegisterMoved  // bundle moved (or registration lost) — re-register
}

/// Wraps the "open at login" login-item registration. Self-heals: re-registers
/// automatically when the app bundle moves or the registration is lost. Never turns
/// it on by itself — LaunchAtLoginToggle (Welcome, Settings > General) is the opt-in.
enum LoginItem {

    private static let pathKey = "registeredBundlePath"

    static var status: SMAppService.Status { SMAppService.mainApp.status }

    /// Pure decision (unit-tested in LanGuard's original). A `nil` stored path while already
    /// enabled means "first time we're recording it" -> no re-register. A `nil` stored path
    /// while not registered means the user never turned it on, or turned it off -> leave it off.
    static func decide(status: SMAppService.Status, storedPath: String?, currentPath: String) -> LoginRegisterDecision {
        switch status {
        case .notRegistered:
            return storedPath != nil ? .register : .none
        case .notFound:
            return storedPath != nil ? .reRegisterMoved : .none
        case .enabled, .requiresApproval:
            return (storedPath == currentPath || storedPath == nil) ? .none : .reRegisterMoved
        @unknown default:
            return .none
        }
    }

    /// Ensure an item the user turned on is registered for the CURRENT bundle path. Called on
    /// every launch — re-registers if the app moved or the registration was lost; does nothing
    /// for an item that is off.
    @discardableResult
    static func ensureRegistered() -> LoginRegisterDecision {
        let current = Bundle.main.bundlePath
        let defaults = UserDefaults.standard
        let stored = defaults.string(forKey: pathKey)
        let decision = decide(status: status, storedPath: stored, currentPath: current)

        switch decision {
        case .none:
            if status == .enabled, stored != current {
                defaults.set(current, forKey: pathKey)
            }
            return .none

        case .register, .reRegisterMoved:
            if decision == .reRegisterMoved {
                try? SMAppService.mainApp.unregister()
            }
            do {
                try SMAppService.mainApp.register()
                defaults.set(current, forKey: pathKey)
            } catch {
                NSLog("AgentsMonitor: login item register failed: \(error)")
            }
            return decision
        }
    }

    /// From the Open at Login toggle.
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        guard !RenderHooks.still else { return false }
        let defaults = UserDefaults.standard
        do {
            if enabled {
                try SMAppService.mainApp.register()
                defaults.set(Bundle.main.bundlePath, forKey: pathKey)
            } else {
                try SMAppService.mainApp.unregister()
                defaults.removeObject(forKey: pathKey)
            }
            return true
        } catch {
            NSLog("AgentsMonitor: login item \(enabled ? "register" : "unregister") failed: \(error)")
            return false
        }
    }
}
