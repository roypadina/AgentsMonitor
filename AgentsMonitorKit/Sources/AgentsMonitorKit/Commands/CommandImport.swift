import Foundation

extension CommandEngine {
    @MainActor
    func importSettings(_ args: CommandArguments, input: String?, state: CommandState, home: String,
                        host: CommandHost) throws -> CommandAnswer {
        guard let input else { throw CommandFailure.invalid("Couldn't read the account file.") }
        let file = try AccountFile.read(Data(input.utf8))
        let plan = try host.planImport(file, choices: AccountImportChoices(takeSettings: !args.has("accounts-only")))
        var preview = CommandEdit(state: state)
        // Use the existing plan's safe file entries and structured edits, not its window text.
        for addition in plan.additions {
            let entry = addition.entry
            let key = "accounts.add"
            preview.record(key, .null, .object(["name": .string(addition.name), "provider": .string(entry.provider.commandName),
                                               "folder": entry.folder.map { .string("~/" + $0) } ?? .null,
                                               "showIn": .string(entry.placement.commandName), "desktopAlerts": .bool(entry.desktopAlerts)]))
            if !entry.desktopAlerts { preview.record(key + ".desktopAlerts", .bool(true), .bool(false), protection: .off) }
            if entry.ownLogin == true { preview.notes.append("Use Sign In Again in the app for \(addition.name).") }
        }
        for edit in plan.accountChanges {
            let key = "accounts.\(edit.id.uuidString)"
            if let name = edit.name, let old = state.accounts.first(where: { $0.id == edit.id }) {
                preview.record(key + ".name", .string(old.privateName), .string(name.new))
            }
            if let placement = edit.placement {
                preview.record(key + ".showIn", .string(placement.old.commandName), .string(placement.new.commandName))
            }
            if let desktop = edit.desktopAlerts {
                preview.record(key + ".desktopAlerts", .bool(desktop.old), .bool(desktop.new), protection: .off)
            }
        }
        var next = plan.originalSettings
        for field in AccountFileSetting.fields {
            if let change = plan.settingChanges.first(where: { $0.key == field.key }) { field.set(&next, change.new) }
        }
        for entry in CommandSettings.entries {
            guard let read = entry.read else { continue }
            preview.record(entry.key, read(plan.originalSettings), read(next), protection: entry.protection)
        }
        preview.notes += plan.leftOut
        if !plan.stays.isEmpty { preview.notes.append("\(plan.stays.count) matching accounts stay as they are.") }
        if plan.hasChanges { preview.notes.append("Undo Import is available in Settings › Accounts after applying.") }

        var answer = preview.answer(args)
        guard !args.has("dry-run") else { return answer }
        do {
            guard state.matches(host.state()) else { throw CommandFailure.changed }
            try preview.checkProtection(dryRun: false)
            if plan.hasChanges { try host.applyImport(plan, makeID: makeID) }
            if !plan.additions.isEmpty { _ = host.requestRefresh() }
        } catch {
            let failure = (error as? CommandFailure) ?? (error as? AccountFileError).map(Self.importFailure)
                ?? .failed("The account file could not be applied.")
            let refusal = failure.answer(json: args.json)
            answer.err = refusal.err
            answer.exit = refusal.exit
        }
        return answer
    }
}
