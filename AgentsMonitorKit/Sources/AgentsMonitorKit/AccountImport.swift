import Darwin
import Foundation

public struct AccountImportChoices: Equatable, Sendable {
    public var takeSettings: Bool
    public init(takeSettings: Bool = false) { self.takeSettings = takeSettings }
}

/// A preview can be rebuilt when its choices change. It assigns no IDs and makes no changes.
public struct AccountImportPlan: Sendable {
    public let choices: AccountImportChoices
    public private(set) var adds: [String] = []
    public private(set) var changes: [String] = []
    public private(set) var leftOut: [String] = []
    public private(set) var stays: [String] = []
    public var hasChanges: Bool { !adds.isEmpty || !changes.isEmpty }

    let originalAccounts: [Account]
    let originalSettings: Settings
    let home: String
    let folderFacts: [String: AccountFile.FolderFact]
    let folderSpellings: [String: String]
    var additions: [Addition] = []
    var accountChanges: [AccountImportBackup.Edit] = []
    var settingChanges: [AccountImportBackup.SettingEdit] = []

    struct Addition: Sendable {
        let entry: AccountFile.Entry
        let name: String

        func makeAccount(home: String, id: UUID = UUID()) -> Account {
            var account: Account
            if entry.provider == .gemini {
                account = AppStore.geminiAccount(home: home, id: id)
            } else {
                let kind: AccountKind = entry.folder.map { .local(configDirPath: AccountFile.homePrefix(home) + $0) } ?? .remote
                account = Account(id: id, name: name, kind: kind, provider: entry.provider)
            }
            account.name = name
            account.placement = entry.placement
            account.desktopAlerts = entry.desktopAlerts
            return account
        }
    }

    public init(file: AccountFile, accounts: [Account], settings: Settings, home: String,
                folderFacts: [String: AccountFile.FolderFact], folderSpellings: [String: String] = [:],
                choices: AccountImportChoices = .init()) {
        self.choices = choices
        self.originalAccounts = accounts
        self.originalSettings = settings
        self.home = home
        self.folderFacts = folderFacts
        self.folderSpellings = folderSpellings
        let namesHere = Dictionary(grouping: accounts, by: { AccountFile.nameKey($0.name) })
        var usedNames = Set(namesHere.keys).union(file.accounts.compactMap { $0.name.map(AccountFile.nameKey) })
        for var entry in file.accounts {
            let label = entry.name ?? entry.folder ?? entry.provider.displayName
            if let folder = entry.folder, folderFacts[folder] == nil || folderFacts[folder] == .blocked {
                leftOut.append("“\(label)” uses a folder that can't be opened safely. Check the folder and import again.")
                continue
            }

            let matches = accounts.filter { account in
                guard account.provider == entry.provider else { return false }
                if entry.provider == .gemini { return true }
                if let folder = entry.folder, case .local(let path) = account.kind {
                    return AccountFile.portableFolder(path, for: account.provider, home: home)
                        .map(AccountFile.asciiFold) == AccountFile.asciiFold(folder)
                }
                if entry.ownLogin == true, account.kind == .remote, let name = entry.name {
                    let key = AccountFile.nameKey(name)
                    return namesHere[key]?.count == 1 && AccountFile.nameKey(account.name) == key
                }
                return false
            }
            if matches.count > 1 {
                leftOut.append("“\(label)” matches more than one account here. Keep one matching account and import again.")
                continue
            }
            if let account = matches.first {
                let edit = AccountImportBackup.Edit(account, entry: entry)
                if choices.takeSettings, !edit.isEmpty {
                    accountChanges.append(edit)
                    changes.append(contentsOf: edit.sentences(account.name))
                } else {
                    stays.append("“\(account.name)” stays as it is.")
                }
                continue
            }

            let name: String
            if let sharedName = entry.name {
                name = sharedName
            } else if entry.provider == .gemini, usedNames.insert(AccountFile.nameKey("Gemini")).inserted {
                name = "Gemini"
            } else {
                var number = 1
                while !usedNames.insert(AccountFile.nameKey("\(entry.provider.displayName) \(number)")).inserted { number += 1 }
                name = "\(entry.provider.displayName) \(number)"
            }
            let existingFolder = entry.folder.map { folderFacts[$0] == .folder } == true
            if existingFolder, let folder = entry.folder, let spelling = folderSpellings[folder],
               AccountFile.asciiFold(spelling) == AccountFile.asciiFold(folder) {
                entry.folder = spelling
            }
            additions.append(Addition(entry: entry, name: name))
            if entry.ownLogin == true {
                adds.append("Add “\(name)”. Use Sign In Again… to sign in.")
            } else if entry.provider == .gemini {
                adds.append("Add “\(name)”. The app runs Google's tool to check its usage.")
            } else if let folder = entry.folder, existingFolder {
                adds.append("Add “\(name)” from \(folder). Check that it has the right sign-in.")
            } else if let folder = entry.folder {
                adds.append("Add “\(name)” for \(folder). Set up the profile there to sign in.")
            }
        }

        if choices.takeSettings {
            for field in AccountFileSetting.fields {
                guard let value = file.settings[field.key], field.get(settings) != value else { continue }
                let edit = AccountImportBackup.SettingEdit(key: field.key, old: field.get(settings), new: value)
                settingChanges.append(edit)
                changes.append(edit.sentence(field: field))
            }
        }
    }
    func materialize(id: () -> UUID = { UUID() }) -> (accounts: [Account], settings: Settings, added: [Account]) {
        let added = additions.map { $0.makeAccount(home: home, id: id()) }
        var list = originalAccounts
        for edit in accountChanges {
            if let index = list.firstIndex(where: { $0.id == edit.id }) { edit.apply(to: &list[index]) }
        }
        var settings = originalSettings
        for field in AccountFileSetting.fields {
            if let edit = settingChanges.first(where: { $0.key == field.key }) { field.set(&settings, edit.new) }
        }
        return (list + added, settings, added)
    }
}

public struct AccountImportResult: Sendable {
    public let added: [String]
    public let needsSignIn: [String]
    public let sentences: [String]
    public let canUndo: Bool
}

public struct AccountImportUndoResult: Sendable {
    public let removed: [String]
    public let kept: [String]
    public let sentences: [String]
}

struct AccountImportBackup: Codable, Sendable {
    struct Change<Value: Codable & Sendable>: Codable, Sendable {
        let old: Value
        let new: Value
    }

    struct Added: Codable, Sendable {
        let id: UUID
        let kind: AccountKind
        let provider: Provider

        init(_ account: Account) { (id, kind, provider) = (account.id, account.kind, account.provider) }

        func sameLogin(as account: Account) -> Bool {
            id == account.id && kind == account.kind && provider == account.provider && account.loginEmail == nil
        }
    }

    struct Edit: Codable, Sendable {
        let id: UUID
        let name: Change<String>?
        let placement: Change<Placement>?
        let desktopAlerts: Change<Bool>?

        init(_ account: Account, entry: AccountFile.Entry) {
            id = account.id
            if let text = entry.name, !text.utf8.elementsEqual(account.name.utf8) {
                name = Change(old: account.name, new: text)
            } else { name = nil }
            placement = entry.placement == account.placement ? nil : Change(old: account.placement, new: entry.placement)
            desktopAlerts = entry.desktopAlerts == account.desktopAlerts ? nil : Change(old: account.desktopAlerts, new: entry.desktopAlerts)
        }

        var isEmpty: Bool { name == nil && placement == nil && desktopAlerts == nil }

        func sentences(_ label: String) -> [String] {
            var lines: [String] = []
            if let name { lines.append("Rename “\(name.old)” to “\(name.new)”.") }
            if let placement { lines.append("“\(label)” placement changes from \(placement.old.label) to \(placement.new.label).") }
            if let desktopAlerts {
                lines.append("“\(label)” desktop alerts change from \(desktopAlerts.old ? "On" : "Off") to \(desktopAlerts.new ? "On" : "Off").")
            }
            return lines
        }

        func apply(to account: inout Account) {
            if let name { account.name = name.new }
            if let placement { account.placement = placement.new }
            if let desktopAlerts { account.desktopAlerts = desktopAlerts.new }
        }

        func undo(in account: inout Account) {
            if let name, account.name.utf8.elementsEqual(name.new.utf8) { account.name = name.old }
            if let placement, account.placement == placement.new { account.placement = placement.old }
            if let desktopAlerts, account.desktopAlerts == desktopAlerts.new { account.desktopAlerts = desktopAlerts.old }
        }
    }

    struct SettingEdit: Codable, Sendable {
        let key: String
        let old: String?
        let new: String

        func label(field: AccountFileSetting) -> String {
            switch key {
            case "pollSeconds": return "Seconds between checks"
            case "thresholds.warning": return "Warning threshold"
            case "thresholds.critical": return "Critical threshold"
            case "menuBarShowSpend": return "Show extra usage spent"
            case "look.numberFollows": return "Account the number follows"
            case "newKeys.placement": return "Where new API keys show"
            case "newKeys.counted": return "New API keys in the Total"
            case "alertStyles.warning": return "Warning pop-up style"
            case "alertStyles.critical": return "Critical pop-up style"
            default:
                var words = ""
                for char in field.name {
                    if char.isUppercase { words += " " }
                    words += char.lowercased()
                }
                return words.prefix(1).uppercased() + words.dropFirst()
            }
        }

        func sentence(field: AccountFileSetting) -> String {
            func shown(_ value: String?) -> String {
                if key == "look.numberFollows" {
                    switch value {
                    case NumberFollow.mostRoom: return "Most room"
                    case NumberFollow.worst: return "Worst account"
                    case NumberFollow.local: return "Local Claude account"
                    default: return "A chosen account"
                    }
                }
                if key == "newKeys.placement" {
                    switch value.flatMap(Placement.init(rawValue:)) {
                    case .hidden: return "Nowhere"
                    case .popover: return "The open and the collapsed list"
                    case .menuBar: return "Everywhere"
                    default: return "The open list"
                    }
                }
                if field.group == "alertStyles", value.map(AlertCase.portableStyleNames.contains) != true { return "Default" }
                switch value {
                case "true": return "On"
                case "false": return "Off"
                default: return value ?? "Default"
                }
            }
            return "\(label(field: field)) changes from \(shown(old)) to \(shown(new))."
        }
    }

    let version: Int
    let added: [Added]
    let accounts: [Edit]
    let settings: [SettingEdit]

    /// Something of the import is still here to take back.
    func isLeft(in accounts: [Account], _ settings: Settings) -> Bool {
        accounts.contains { account in
            if added.contains(where: { $0.sameLogin(as: account) }) { return true }
            var before = account
            self.accounts.first { $0.id == account.id }?.undo(in: &before)
            return before != account
        } || AccountFileSetting.fields.contains { field in
            self.settings.contains { $0.key == field.key && $0.new == field.get(settings) }
        }
    }

    static func read(from url: URL) throws -> Self {
        do {
            let bytes = try Data(contentsOf: url)
            let backup = try JSONDecoder().decode(Self.self, from: bytes)
            guard backup.version == 1 else { throw AccountFileError.backup }
            return backup
        } catch { throw AccountFileError.backup }
    }

    static func write(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        let folder = url.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var info = stat()
            guard lstat(folder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                  info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else { throw AccountFileError.backup }
            // The temporary file has private permissions from the moment it's created.
            let temp = folder.appendingPathComponent(UUID().uuidString)
            let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            guard fd >= 0 else { throw AccountFileError.backup }
            defer { try? fm.removeItem(at: temp) }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try file.write(contentsOf: data)
            try file.synchronize()
            try file.close()
            guard rename(temp.path, url.path) == 0 else { throw AccountFileError.backup }
        } catch { throw AccountFileError.backup }
    }
}

extension AppStore {
    public func planAccountImport(_ file: AccountFile, choices: AccountImportChoices = .init(),
                                  home: String = NSHomeDirectory()) -> AccountImportPlan {
        let folders = AccountFile.inspectFolders(file.accounts.compactMap(\.folder), home: home)
        return AccountImportPlan(file: file, accounts: accounts, settings: settings, home: home,
                                 folderFacts: folders.facts, folderSpellings: folders.spellings, choices: choices)
    }

    /// The backup is on disk, so a new store after a relaunch can offer Undo Import too.
    public var canUndoAccountImport: Bool {
        _ = accountImportBackupRevision
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: accountImportBackupURL.path, isDirectory: &directory), !directory.boolValue else { return false }
        // An unreadable backup is offered: the undo says what is wrong with it.
        return (try? AccountImportBackup.read(from: accountImportBackupURL))?.isLeft(in: accounts, settings) ?? true
    }

    public func applyAccountImport(_ plan: AccountImportPlan) async throws -> AccountImportResult {
        try await applyAccountImport(plan, geminiWait: .seconds(20))
    }

    func applyAccountImport(_ plan: AccountImportPlan, geminiWait: Duration) async throws -> AccountImportResult {
        guard !accountImportInProgress else { throw AccountFileError.busy }
        let folders = AccountFile.inspectFolders(Array(plan.folderFacts.keys), home: plan.home)
        // Swift Strings compare canonically equivalent spellings as equal; the saved bytes have to match.
        guard try Self.encodeAccountImportState(accounts, settings) == Self.encodeAccountImportState(plan.originalAccounts, plan.originalSettings),
              folders.facts == plan.folderFacts, folders.spellings == plan.folderSpellings else {
            throw AccountFileError.stale
        }
        guard plan.hasChanges else {
            return AccountImportResult(added: [], needsSignIn: [], sentences: [], canUndo: canUndoAccountImport)
        }
        accountImportInProgress = true
        defer { accountImportInProgress = false }
        let (list, next, added) = plan.materialize()
        let stored = try Self.encodeAccountImportState(list, next)
        let backup = AccountImportBackup(version: 1, added: added.map(AccountImportBackup.Added.init),
                                         accounts: plan.accountChanges, settings: plan.settingChanges)
        guard let data = try? JSONEncoder().encode(backup) else { throw AccountFileError.backup }
        try AccountImportBackup.write(data, to: accountImportBackupURL)
        let pollChanged = next.pollSeconds != settings.pollSeconds
        saveAccountImport(list, next, encoded: stored, added: added.map(\.id))
        accountImportBackupRevision += 1
        let geminiDeadline = ContinuousClock.now + geminiWait
        await refreshAfterAccountImport(pollChanged: pollChanged)

        var uncheckedGemini: Account?
        if let gemini = added.first(where: { $0.provider == .gemini }),
           await waitForImportedGemini(gemini, until: geminiDeadline) == false {
            uncheckedGemini = gemini
        }
        let signedOut = added.filter { account in
            guard account.id != uncheckedGemini?.id, accounts.contains(where: { $0.id == account.id }) else { return false }
            switch states[account.id] {
            case .notLoggedIn, .needsCredentialsRepaste, .needsReauth: return true
            case .idle, nil: return account.kind == .remote
            default: return false
            }
        }
        var notes = signedOut.map { account in
            switch (account.provider, account.kind) {
            case (.claude, .remote): return "“\(account.name)” needs a sign-in. Choose Sign In Again…"
            case (.claude, _): return "“\(account.name)” needs a sign-in. Sign in to Claude Code in its profile."
            case (.codex, _): return "“\(account.name)” needs a sign-in. Run codex login in its profile."
            case (.gemini, _): return "“\(account.name)” needs a sign-in. Run agy login."
            case (.openrouter, _): return "“\(account.name)” needs a sign-in."
            }
        }
        if let uncheckedGemini { notes.append("“\(uncheckedGemini.name)” was not checked.") }
        return AccountImportResult(added: added.map(\.name), needsSignIn: signedOut.map(\.name), sentences: notes, canUndo: canUndoAccountImport)
    }

    public func undoAccountImport() async throws -> AccountImportUndoResult {
        guard !accountImportInProgress else { throw AccountFileError.busy }
        guard canUndoAccountImport else { throw AccountFileError.noUndo }
        let backup = try AccountImportBackup.read(from: accountImportBackupURL)
        accountImportInProgress = true
        defer { accountImportInProgress = false }
        let candidates = backup.added.filter { added in accounts.contains(where: added.sameLogin(as:)) }
        let reserved = await credentialStore.reserveUnsignedForAccountUndo(candidates.map(\.id))
        let undo: (result: AccountImportUndoResult, removed: Set<UUID>, pollChanged: Bool)
        do {
            undo = try reverseAccountImport(backup, unsigned: reserved)
        } catch {
            await credentialStore.finishAccountUndo(reserved: reserved, removed: [])
            throw error
        }
        await credentialStore.finishAccountUndo(reserved: reserved, removed: undo.removed)
        await refreshAfterAccountImport(pollChanged: undo.pollChanged)
        return undo.result
    }

    private func reverseAccountImport(_ backup: AccountImportBackup, unsigned: Set<UUID>) throws
        -> (AccountImportUndoResult, Set<UUID>, Bool) {
        var list: [Account] = [], removed: [String] = [], kept: [String] = [], notes: [String] = []
        var removedIDs = Set<UUID>()
        for var account in accounts {
            if let added = backup.added.first(where: { $0.id == account.id }) {
                if added.sameLogin(as: account), unsigned.contains(account.id) {
                    removed.append(account.name)
                    removedIDs.insert(account.id)
                    notes.append("Removed “\(account.name)” from the list.")
                    continue
                }
                kept.append(account.name)
                notes.append("Kept “\(account.name)”. Its sign-in changed, exists, or couldn't be checked.")
            }

            if let edit = backup.accounts.first(where: { $0.id == account.id }) {
                let before = account
                edit.undo(in: &account)
                if before != account { notes.append("Restored imported settings for “\(account.name)”.") }
            }
            list.append(account)
        }
        var next = settings
        for field in AccountFileSetting.fields {
            if let edit = backup.settings.first(where: { $0.key == field.key }), field.get(next) == edit.new {
                field.set(&next, edit.old)
                if field.group != "thresholds" { notes.append("Restored \(edit.label(field: field).lowercased()).") }
            }
        }
        if next.thresholds.warning >= next.thresholds.critical {
            next.thresholds = settings.thresholds
            notes.append("Kept the alert thresholds so the warning stays below critical.")
        } else if next.thresholds != settings.thresholds {
            notes.append("Restored alert thresholds.")
        }

        let stored = try Self.encodeAccountImportState(list, next)
        do { try FileManager.default.removeItem(at: accountImportBackupURL) }
        catch { throw AccountFileError.backup }
        let pollChanged = next.pollSeconds != settings.pollSeconds
        saveAccountImport(list, next, encoded: stored, added: [])
        accountImportBackupRevision += 1
        return (AccountImportUndoResult(removed: removed, kept: kept, sentences: notes), removedIDs, pollChanged)
    }
}
