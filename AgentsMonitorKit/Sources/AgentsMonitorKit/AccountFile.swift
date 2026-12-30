import CoreFoundation
import Darwin
import Foundation

public enum AccountFileError: String, LocalizedError, Sendable {
    case unreadable, tooLarge, notOurs, otherApp, newerFormat, format, damaged
    case name, folder, account, setting, duplicateName, duplicateFolder, duplicateGemini, tooManyAccounts
    case stale, busy, write, save, backup, noUndo

    public var errorDescription: String? {
        switch self {
        case .unreadable: "Couldn't read the file. Choose it again."
        case .tooLarge: "The file is over 1 MB. Export a smaller list."
        case .notOurs: "This isn't an Agents Monitor account file. Choose one exported by Agents Monitor."
        case .otherApp: "This is an AgentsSessionHopper profile file. Open it in AgentsSessionHopper."
        case .newerFormat: "This file was made by a newer version of Agents Monitor. Update this app first."
        case .format: "This file uses an unsupported format. Export it again."
        case .damaged: "The file was changed or damaged after the export. Export it again."
        case .name: "An account name can't be shared. Export the list again."
        case .folder: "An account folder can't be shared. Export the list again."
        case .account: "The file has an unsupported account type. Export it again."
        case .setting: "A setting is outside the supported choices or range. Check the settings and export again."
        case .duplicateName: "Two accounts have the same name. Give them different names and export again."
        case .duplicateFolder: "Two accounts use the same folder. Check the account list and export again."
        case .duplicateGemini: "Only one Gemini account can be imported. Check the account list and export again."
        case .tooManyAccounts: "The file has more than 100 accounts. Export a smaller list."
        case .stale: "The settings or folders have changed since the preview. Look again."
        case .busy: "An account import or undo is in progress. Try again when it finishes."
        case .write: "Couldn't write the account file. Choose where to save it again."
        case .save: "Couldn't prepare the account list and settings for saving."
        case .backup: "Couldn't use the import backup. Check access to the app's data folder."
        case .noUndo: "There is no account import to undo."
        }
    }
}

/// An account list that has passed both the file check and the value checks.
public struct AccountFile: Sendable {
    public static let filename = "Agents Monitor accounts.json"
    public static let maxBytes = 1_048_576
    public static let maxAccounts = 100
    private static let app = "AgentsMonitor"

    public struct Export: Sendable {
        public let text: String
        public let included: [String]
        public let leftOut: [String]
        public let notInFile = [
            "Sign-ins and email addresses.",
            "ntfy settings.",
            "API keys, OpenRouter, Anthropic spend, totals and spend rules.",
            "History."
        ]
        public let nameNotice = "The names and folders shown here are in the file as written."
        public var data: Data { Data(text.utf8) }

        public func write(to url: URL) throws {
            do { try data.write(to: url, options: .atomic) }
            catch { throw AccountFileError.write }
        }
    }

    /// Only the folder and the files the app reads there are probed. No folder contents or logins are read.
    public enum FolderFact: String, Codable, Sendable { case missing, folder, blocked }

    struct Entry: Sendable {
        var name: String?
        let provider: Provider
        var folder: String?
        var ownLogin: Bool? = nil
        let placement: Placement
        let desktopAlerts: Bool

        var json: [String: Any] {
            var fields: [String: Any] = ["provider": provider.rawValue, "placement": placement.rawValue, "desktopAlerts": desktopAlerts]
            fields["name"] = name
            fields["folder"] = folder
            fields["ownLogin"] = ownLogin
            return fields
        }
    }

    let accounts: [Entry]
    let settings: [String: String]

    public static func export(accounts: [Account], settings: Settings, home: String = NSHomeDirectory(),
                              folderFacts: [String: FolderFact]? = nil) throws -> Export {
        var entries: [Entry] = [], included: [String] = [], leftOut: [String] = []
        var names = Set<Data>(), folders = Set<String>()
        var hasGemini = false
        for account in accounts {
            let name = safeName(account.name) ? account.name : nil
            let label = name ?? account.provider.displayName
            var entry = Entry(name: name, provider: account.provider, placement: account.placement, desktopAlerts: account.desktopAlerts)
            switch (account.provider, account.kind) {
            case (.claude, .remote):
                entry.ownLogin = true
            case (.claude, .local(let path)), (.codex, .local(let path)):
                guard let folder = portableFolder(path, for: account.provider, home: home),
                      (folderFacts?[folder] ?? (folderFacts == nil ? folderFact(folder, home: home) : .blocked)) != .blocked else {
                    leftOut.append("“\(label)” uses a folder that can't be shared. Use a profile folder directly in your home folder.")
                    continue
                }
                guard folders.insert(asciiFold(folder)).inserted else {
                    leftOut.append("“\(label)” uses a folder already in the file. Keep one account for that folder and export again.")
                    continue
                }
                entry.folder = folder
            case (.gemini, _):
                guard !hasGemini else {
                    leftOut.append("Only one Gemini account can be shared. Keep one Gemini account and export again.")
                    continue
                }
                hasGemini = true
            case (.codex, .remote):
                leftOut.append("“\(label)” has no Codex folder. Add it from its profile folder and export again.")
                continue
            case (.openrouter, _):
                continue
            }
            if let name {
                if !names.insert(nameKey(name)).inserted {
                    entry.name = nil
                    leftOut.append("A repeated \(account.provider.displayName) name was left out. It gets a new name when imported.")
                }
            } else {
                leftOut.append("A \(account.provider.displayName) name was left out because it can't be shared. It gets a new name when imported.")
            }
            entries.append(entry)
            let displayName = entry.name ?? "\(account.provider.displayName) (gets a new name)"
            included.append(entry.folder.map { "\(displayName) (\($0))" } ?? displayName)
        }
        guard entries.count <= maxAccounts else { throw AccountFileError.tooManyAccounts }
        var fields: [String: Any] = ["alertStyles": [String: Any]()]
        for field in AccountFileSetting.fields {
            guard let value = field.get(settings) else { continue }
            if !field.allows(value) {
                guard field.omitsInvalid else { throw AccountFileError.setting }
                continue
            }
            field.insert(value, into: &fields)
        }
        guard settings.thresholds.warning < settings.thresholds.critical else { throw AccountFileError.setting }
        let text = try canonical(accounts: entries.map(\.json), settings: fields)
        guard text.utf8.count <= maxBytes else { throw AccountFileError.tooLarge }
        return Export(text: text, included: included, leftOut: leftOut)
    }

    public static func read(from url: URL) throws -> Self {
        guard url.isFileURL else { throw AccountFileError.unreadable }
        let fd = open(url.path, O_RDONLY | O_NONBLOCK)
        guard fd >= 0 else { throw AccountFileError.unreadable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw AccountFileError.unreadable }
        guard info.st_size <= maxBytes else { throw AccountFileError.tooLarge }
        var bytes = Data()
        do {
            while bytes.count <= maxBytes, let chunk = try handle.read(upToCount: maxBytes + 1 - bytes.count), !chunk.isEmpty {
                bytes.append(chunk)
            }
        } catch { throw AccountFileError.unreadable }
        return try read(bytes)
    }

    public static func read(_ bytes: Data) throws -> Self {
        guard bytes.count <= maxBytes else { throw AccountFileError.tooLarge }
        guard let text = String(data: bytes, encoding: .utf8) else { throw AccountFileError.unreadable }
        let input = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard let root = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any] else {
            // A truncated export can still identify itself by its first line.
            if input.hasPrefix("{\n  \"app\": \"AgentsSessionHopper\",") { throw AccountFileError.otherApp }
            if input.hasPrefix("{\n  \"app\": \"AgentsMonitor\",") { throw AccountFileError.damaged }
            throw AccountFileError.notOurs
        }
        if root["app"] as? String == "AgentsSessionHopper" { throw AccountFileError.otherApp }
        guard root["app"] as? String == app else { throw AccountFileError.notOurs }
        guard let format = number(root["format"]) else { throw AccountFileError.format }
        if format.compare(1) == .orderedDescending { throw AccountFileError.newerFormat }
        guard format.compare(1) == .orderedSame else { throw AccountFileError.format }

        guard !bytes.starts(with: [0xef, 0xbb, 0xbf]),
              let items = root["accounts"] as? [[String: Any]],
              let settings = root["settings"] as? [String: Any],
              try canonical(accounts: items, settings: settings).utf8.elementsEqual(input.utf8) else {
            throw AccountFileError.damaged
        }

        var entries: [Entry] = [], names = Set<Data>(), folders = Set<String>()
        var hasGemini = false
        for item in items {
            let name = item["name"] as? String
            guard item["name"] == nil || name.map(safeName) == true else { throw AccountFileError.name }
            guard let rawProvider = item["provider"] as? String, let provider = Provider(rawValue: rawProvider),
                  let rawPlacement = item["placement"] as? String, let placement = Placement(rawValue: rawPlacement),
                  let alerts = boolean(item["desktopAlerts"]) else { throw AccountFileError.account }
            let folder = item["folder"] as? String
            if item["folder"] != nil {
                guard let folder, validFolder(folder, for: provider) else { throw AccountFileError.folder }
            }
            let ownLogin = boolean(item["ownLogin"])
            switch provider {
            case .claude:
                guard (folder != nil && item["ownLogin"] == nil) || (folder == nil && ownLogin == true) else {
                    throw AccountFileError.account
                }
            case .codex:
                guard folder != nil, item["ownLogin"] == nil else { throw AccountFileError.account }
            case .gemini:
                guard folder == nil, item["ownLogin"] == nil else { throw AccountFileError.account }
            case .openrouter:
                throw AccountFileError.account
            }
            entries.append(Entry(name: name, provider: provider, folder: folder, ownLogin: ownLogin,
                                 placement: placement, desktopAlerts: alerts))
        }

        guard settings["thresholds"] is [String: Any], settings["look"] is [String: Any],
              let styles = settings["alertStyles"] as? [String: Any],
              styles.keys.allSatisfy({ AlertCase(rawValue: $0) != nil }) else { throw AccountFileError.setting }
        var values: [String: String] = [:]
        for field in AccountFileSetting.fields {
            let raw = field.extract(from: settings)
            if raw == nil, field.omitsInvalid { continue }
            guard let value = field.parse(raw), field.allows(value) else { throw AccountFileError.setting }
            values[field.key] = value
        }
        guard let warning = values["thresholds.warning"].flatMap(Int.init),
              let critical = values["thresholds.critical"].flatMap(Int.init), warning < critical else { throw AccountFileError.setting }
        for entry in entries {
            if let name = entry.name, !names.insert(nameKey(name)).inserted { throw AccountFileError.duplicateName }
            if let folder = entry.folder, !folders.insert(asciiFold(folder)).inserted { throw AccountFileError.duplicateFolder }
            if entry.provider == .gemini {
                guard !hasGemini else { throw AccountFileError.duplicateGemini }
                hasGemini = true
            }
        }
        guard entries.count <= maxAccounts else { throw AccountFileError.tooManyAccounts }
        return Self(accounts: entries, settings: values)
    }

    static func asciiFold(_ value: String) -> String {
        String(decoding: value.utf8.map { (65...90).contains($0) ? $0 + 32 : $0 }, as: UTF8.self)
    }

    static func nameKey(_ value: String) -> Data { Data(asciiFold(value).utf8) }

    static func safeName(_ name: String) -> Bool {
        let scalars = name.unicodeScalars
        return (1...64).contains(scalars.count)
            && !scalars.contains { scalar in
                if scalar.properties.generalCategory == .control { return true }
                switch scalar.value {
                case 0x40, 0x2f, 0x5c, 0x061c, 0x200e, 0x200f, 0x2028...0x202e, 0x2066...0x2069: return true
                default: return false
                }
            }
            && !hasSecretPrefix(scalars)
            && !scalars.split(whereSeparator: { CharacterSet.whitespacesAndNewlines.contains($0) })
                .contains { $0.count >= 32 }
    }

    private static func hasSecretPrefix(_ scalars: String.UnicodeScalarView) -> Bool {
        var followsASCIIWord = false
        for i in scalars.indices {
            let value = scalars[i].value
            if !followsASCIIWord, value == 83 || value == 115 {
                let k = scalars.index(after: i)
                if k != scalars.endIndex, scalars[k] == "k" || scalars[k] == "K" {
                    let hyphen = scalars.index(after: k)
                    if hyphen != scalars.endIndex, scalars[hyphen] == "-" { return true }
                }
            }
            followsASCIIWord = (48...57).contains(value) || (65...90).contains(value) || (97...122).contains(value)
        }
        return false
    }

    static func validFolder(_ folder: String, for provider: Provider) -> Bool {
        guard let prefix = provider.configDirPrefix else { return false }
        let folded = asciiFold(folder)
        guard folded != ".claude-mcp-store", folded.unicodeScalars.starts(with: prefix.unicodeScalars) else { return false }
        let rest = folded.unicodeScalars.dropFirst(prefix.utf8.count)
        if rest.allSatisfy({ (48...57).contains($0.value) }) { return rest.count < 32 }
        guard rest.first == "-" else { return false }
        let suffix = rest.dropFirst()
        guard (1...64).contains(suffix.count), suffix.allSatisfy({
            (97...122).contains($0.value) || (48...57).contains($0.value) || [45, 46, 95].contains($0.value)
        }) else { return false }
        let text = String(suffix)
        return !zip(suffix, suffix.dropFirst()).contains { $0 == "." && $1 == "." }
            && suffix.last != "." && !hasSecretPrefix(text.unicodeScalars)
            && !suffix.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == "." }).contains { $0.count >= 32 }
    }

    static func homePrefix(_ home: String) -> String { home.hasSuffix("/") ? home : home + "/" }

    static func portableFolder(_ path: String, for provider: Provider, home: String) -> String? {
        let prefix = homePrefix(home)
        guard path.utf8.starts(with: prefix.utf8) else { return nil }
        var suffix = path.utf8.dropFirst(prefix.utf8.count)
        while suffix.last == 47 { suffix = suffix.dropLast() }
        let folder = String(decoding: suffix, as: UTF8.self)
        return validFolder(folder, for: provider) ? folder : nil
    }

    public static func folderFact(_ folder: String, home: String) -> FolderFact {
        guard validFolder(folder, for: .claude) || validFolder(folder, for: .codex) else { return .blocked }
        let path = homePrefix(home) + folder
        func type(_ path: String) -> mode_t? {
            var info = stat()
            if lstat(path, &info) == 0 { return info.st_mode & S_IFMT }
            return errno == ENOENT ? 0 : nil
        }
        let kind = type(path)
        guard kind == 0 || kind == S_IFDIR else { return .blocked }
        let isClaude = validFolder(folder, for: .claude)
        let files = isClaude ? [path + "/.claude.json"] : [path + "/auth.json"]
        let fallback = asciiFold(folder) == ".claude" ? [homePrefix(home) + ".claude.json"] : []
        guard (files + fallback).allSatisfy({ let item = type($0); return item == 0 || item == S_IFREG }) else { return .blocked }
        return kind == 0 ? .missing : .folder
    }

    /// Inspect only the names in the home directory, then check the chosen folders without following links.
    /// The stored spelling matters because Claude Code uses the path to find its login.
    static func inspectFolders(_ folders: [String], home: String) -> (facts: [String: FolderFact], spellings: [String: String]) {
        guard !folders.isEmpty else { return ([:], [:]) }
        let entries = try? FileManager.default.contentsOfDirectory(atPath: home)
        let byName = Dictionary(grouping: entries ?? [], by: asciiFold)
        var facts: [String: FolderFact] = [:], spellings: [String: String] = [:]
        for folder in folders {
            let matches = byName[asciiFold(folder)] ?? []
            if matches.count > 1, !matches.contains(folder) {
                facts[folder] = .blocked
                continue
            }
            let spelling = matches.contains(folder) ? folder : matches.first ?? folder
            let fact = folderFact(spelling, home: home)
            // If we couldn't verify an existing folder's directory entry, don't guess the spelling.
            facts[folder] = fact == .folder && matches.isEmpty ? .blocked : fact
            if facts[folder] == .folder, spelling != folder { spellings[folder] = spelling }
        }
        return (facts, spellings)
    }

    // MARK: - Canonical text

    fileprivate static func number(_ value: Any?) -> NSNumber? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number
    }

    fileprivate static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private static func quote(_ string: String) -> String {
        var text = "\""
        for unit in string.utf16 {
            switch unit {
            case 34: text += "\\\""
            case 92: text += "\\\\"
            case 32...126: text.unicodeScalars.append(UnicodeScalar(unit)!)
            default: text += String(format: "\\u%04x", Int(unit))
            }
        }
        return text + "\""
    }

    private static func scalar(_ value: Any) throws -> String {
        if let string = value as? String { return quote(string) }
        if let flag = boolean(value) { return flag ? "true" : "false" }
        if let number = number(value), abs(number.doubleValue) < 1e20 {
            var decimal = number.decimalValue, rounded = Decimal()
            NSDecimalRound(&rounded, &decimal, 2, .plain)
            return NSDecimalString(&rounded, Locale(identifier: "en_US_POSIX"))
        }
        // A null or an object in a scalar field is not a decoded account file.
        throw AccountFileError.damaged
    }

    private static func object(_ fields: [(String, String)], at depth: Int) -> String {
        let indent = String(repeating: "  ", count: depth)
        let lines = fields.map { indent + "  " + quote($0.0) + ": " + $0.1 }
        return lines.isEmpty ? "{}" : "{\n" + lines.joined(separator: ",\n") + "\n" + indent + "}"
    }

    private static func canonical(accounts: [[String: Any]], settings: [String: Any]) throws -> String {
        let accountKeys = ["name", "provider", "folder", "ownLogin", "placement", "desktopAlerts"]
        let items = try accounts.map { account in
            try object(accountKeys.compactMap { key in try account[key].map { (key, try scalar($0)) } }, at: 2)
        }
        let array = items.isEmpty ? "[]" : "[\n    " + items.joined(separator: ",\n    ") + "\n  ]"
        let settingsKeys = ["pollSeconds", "thresholds", "menuBarShowSpend", "look", "toastEnabled", "soundEnabled",
                            "extraUsageAlerts", "alertsEnabled", "warningAlerts", "criticalAlerts", "providerBadge",
                            "providerColors", "newKeys", "alertStyles", "groupAlwaysExpanded"]
        let fields = try settingsKeys.compactMap { key -> (String, String)? in
            guard let value = settings[key] else { return nil }
            guard ["thresholds", "look", "newKeys", "alertStyles"].contains(key) else { return (key, try scalar(value)) }
            guard let nested = value as? [String: Any] else { throw AccountFileError.damaged }
            let order = key == "alertStyles" ? nested.keys.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
                : AccountFileSetting.fields.filter { $0.group == key }.map(\.name)
            return (key, try object(order.compactMap { name in try nested[name].map { (name, try scalar($0)) } }, at: 2))
        }
        let tail = ",\n  \"accounts\": \(array),\n  \"settings\": \(object(fields, at: 1))\n}\n"
        let head = "{\n  \"app\": \"\(app)\",\n  \"format\": 1,\n  \"check\": "
        let hash = (head + "\"\"" + tail).utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        return head + quote(String(format: "%016llx", hash)) + tail
    }
}

/// The explicit settings allowlist is also the list of leaves preview and undo may touch.
struct AccountFileSetting {
    let key: String
    let kind: Kind
    let get: (Settings) -> String?
    let set: (inout Settings, String?) -> Void
    let allows: (String) -> Bool
    let omitsInvalid: Bool

    enum Kind { case integer, boolean, string }
    var group: String? { key.firstIndex(of: ".").map { String(key[..<$0]) } }
    var name: String { key.lastIndex(of: ".").map { String(key[key.index(after: $0)...]) } ?? key }

    private static func integer(_ key: String, _ path: WritableKeyPath<Settings, Int>, _ range: ClosedRange<Int>) -> Self {
        Self(key: key, kind: .integer, get: { String($0[keyPath: path]) },
             set: { if let value = $1.flatMap(Int.init) { $0[keyPath: path] = value } },
             allows: { Int($0).map(range.contains) == true }, omitsInvalid: false)
    }

    private static func bool(_ key: String, _ path: WritableKeyPath<Settings, Bool>) -> Self {
        Self(key: key, kind: .boolean, get: { String($0[keyPath: path]) },
             set: { if let value = $1.flatMap(Bool.init) { $0[keyPath: path] = value } },
             allows: { Bool($0) != nil }, omitsInvalid: false)
    }

    private static func choice<T: RawRepresentable>(_ key: String, _ path: WritableKeyPath<Settings, T>) -> Self where T.RawValue == String {
        Self(key: key, kind: .string, get: { $0[keyPath: path].rawValue },
             set: { if let value = $1.flatMap(T.init(rawValue:)) { $0[keyPath: path] = value } },
             allows: { T(rawValue: $0) != nil }, omitsInvalid: false)
    }

    func parse(_ value: Any?) -> String? {
        switch kind {
        case .integer:
            guard let n = AccountFile.number(value), let i = Int(n.stringValue) else { return nil }
            return String(i)
        case .boolean: return AccountFile.boolean(value).map(String.init)
        case .string: return value as? String
        }
    }

    func extract(from fields: [String: Any]) -> Any? {
        if let group { return (fields[group] as? [String: Any])?[name] }
        return fields[name]
    }

    func insert(_ text: String, into fields: inout [String: Any]) {
        let value: Any
        switch kind {
        case .integer: value = Int(text)!
        case .boolean: value = text == "true"
        case .string: value = text
        }
        if let group {
            var nested = fields[group] as? [String: Any] ?? [:]
            nested[name] = value
            fields[group] = nested
        } else {
            fields[name] = value
        }
    }

    static let fields: [Self] = [
        // The choices in General settings. Another value is not written: the picker of the other app could not show it.
        Self(key: "pollSeconds", kind: .integer, get: { String($0.pollSeconds) },
             set: { if let value = $1.flatMap(Int.init) { $0.pollSeconds = value } },
             allows: { Int($0).map([30, 60, 180, 300, 600].contains) == true }, omitsInvalid: true),
        .integer("thresholds.warning", \.thresholds.warning, 1...99),
        .integer("thresholds.critical", \.thresholds.critical, 1...100),
        .bool("menuBarShowSpend", \.menuBarShowSpend),
        .integer("look.popoverWidth", \.look.popoverWidth, 420...560),
        .integer("look.cardGap", \.look.cardGap, 0...14),
        .integer("look.cardPadding", \.look.cardPadding, 2...14),
        .integer("look.cardRadius", \.look.cardRadius, 0...16),
        .integer("look.nameWidth", \.look.nameWidth, 70...150),
        .bool("look.providerStripe", \.look.providerStripe),
        .bool("look.providerLogo", \.look.providerLogo),
        .choice("look.order", \.look.order),
        .bool("look.dimBlocked", \.look.dimBlocked),
        .integer("look.barThickness", \.look.barThickness, 2...10),
        .choice("look.barStyle", \.look.barStyle),
        .choice("look.barColor", \.look.barColor),
        .bool("look.barLabels", \.look.barLabels),
        .integer("look.percentSize", \.look.percentSize, 10...15),
        .choice("look.resetPlacement", \.look.resetPlacement),
        .choice("look.resetFormat", \.look.resetFormat),
        .choice("look.resetPrefix", \.look.resetPrefix),
        .integer("look.captionSize", \.look.captionSize, 9...12),
        .choice("look.captionColor", \.look.captionColor),
        .integer("look.warnFrom", \.look.warnFrom, 50...95),
        .integer("look.blockedAt", \.look.blockedAt, 90...100),
        .bool("look.popoverGlyph", \.look.popoverGlyph),
        .choice("look.chevron", \.look.chevron),
        .bool("look.expandOne", \.look.expandOne),
        .bool("look.detailEmail", \.look.detailEmail),
        .bool("look.detailLimits", \.look.detailLimits),
        .bool("look.detailResetDate", \.look.detailResetDate),
        .bool("look.detailPace", \.look.detailPace),
        .bool("look.detailSparklines", \.look.detailSparklines),
        .bool("look.detailExtraUsage", \.look.detailExtraUsage),
        .choice("look.markScope", \.look.markScope),
        .choice("look.markStyle", \.look.markStyle),
        .integer("look.markSize", \.look.markSize, 5...14),
        .integer("look.markGap", \.look.markGap, 1...8),
        .choice("look.markColor", \.look.markColor),
        .choice("look.markSource", \.look.markSource),
        .choice("look.markBlocked", \.look.markBlocked),
        .choice("look.markFollowed", \.look.markFollowed),
        .bool("look.markProviderGap", \.look.markProviderGap),
        Self(key: "look.numberFollows", kind: .string, get: { $0.look.numberFollows },
             set: { if let value = $1 { $0.look.numberFollows = value } },
             allows: { [NumberFollow.mostRoom, NumberFollow.worst, NumberFollow.local].contains($0) }, omitsInvalid: true),
        .choice("look.numberSource", \.look.numberSource),
        .choice("look.numberVisible", \.look.numberVisible),
        .bool("look.numberGlyph", \.look.numberGlyph),
        .bool("toastEnabled", \.toastEnabled),
        .bool("soundEnabled", \.soundEnabled),
        .bool("extraUsageAlerts", \.extraUsageAlerts),
        .bool("alertsEnabled", \.alertsEnabled),
        .bool("warningAlerts", \.warningAlerts),
        .bool("criticalAlerts", \.criticalAlerts),
        .choice("providerBadge", \.providerBadge),
        .bool("providerColors", \.providerColors),
        // Not in the files of an earlier version.
        Self(key: "newKeys.placement", kind: .string, get: { $0.newKeys.placement.rawValue },
             set: { if let value = $1.flatMap(Placement.init(rawValue:)) { $0.newKeys.placement = value } },
             allows: { Placement(rawValue: $0) != nil }, omitsInvalid: true),
        Self(key: "newKeys.counted", kind: .boolean, get: { String($0.newKeys.counted) },
             set: { if let value = $1.flatMap(Bool.init) { $0.newKeys.counted = value } },
             allows: { Bool($0) != nil }, omitsInvalid: true)
    ] + AlertCase.allCases.map { alert in
        let name = alert.rawValue
        return Self(key: "alertStyles." + name, kind: .string, get: { $0.alertStyles[name] },
                    set: { $0.alertStyles[name] = $1 }, allows: { AlertCase.portableStyleNames.contains($0) }, omitsInvalid: true)
    } + [.bool("groupAlwaysExpanded", \.groupAlwaysExpanded)]
}
