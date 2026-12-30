import AppKit
import SwiftUI
import UniformTypeIdentifiers
import AgentsMonitorKit
import PadinaDesignSystem

/// The actions beside the account list, including Undo after a relaunch.
@MainActor
struct AccountFileActions: View {
    let store: AppStore
    @State private var sheet: Sheet?
    @State private var pendingFile: URL?
    @State private var problem: String?

    private enum Sheet: Identifiable {
        case export(AccountFile.Export), preview(AccountFile), undo
        var id: String {
            switch self {
            case .export: "export"
            case .preview: "preview"
            case .undo: "undo"
            }
        }
    }

    var body: some View {
        HStack(spacing: PDSpace.gap) {
            Button("Export…", action: previewExport)
                .pdButton(small: true, tip: "Review what goes in the account file")
            Button("Import from File…", action: openFile)
                .pdButton(small: true, tip: "Choose an Agents Monitor account file")
            if store.canUndoAccountImport {
                Button("Undo Import…") { sheet = .undo }
                    .pdButton(small: true, tip: "Review and undo the last account import")
            }
            if pendingFile != nil { ProgressView().controlSize(.small).accessibilityLabel("Reading account file") }
        }
        .disabled(pendingFile != nil)
        .task(id: pendingFile) {
            if let pendingFile { await readAndPresent(pendingFile) }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .export(let export):
                ExportAccountFileSheet(export: export)
            case .preview(let file):
                ImportAccountFileSheet(plan: store.planAccountImport(file),
                                       rebuild: { store.planAccountImport(file, choices: $0) },
                                       apply: { try await store.applyAccountImport($0) },
                                       undo: { try await store.undoAccountImport() })
            case .undo:
                AccountImportOutcomeSheet(undo: { try await store.undoAccountImport() })
            }
        }
        .accountFileProblem($problem)
    }

    private func previewExport() {
        do {
            sheet = .export(try AccountFile.export(accounts: store.accounts, settings: store.settings, home: store.place.userHome.path))
        } catch { problem = error.localizedDescription }
    }

    private func openFile() {
        let panel = NSOpenPanel()
        panel.title = "Import Accounts"
        panel.prompt = "Choose"
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        pendingFile = url
    }

    private func readAndPresent(_ url: URL) async {
        defer { if !Task.isCancelled { pendingFile = nil } }
        do {
            let file = try await Self.readFile(url)
            if !Task.isCancelled { sheet = .preview(file) }
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    nonisolated static func readFile(_ url: URL, using read: @escaping @Sendable (URL) throws -> AccountFile = {
        try AccountFile.read(from: $0)
    }) async throws -> AccountFile {
        try await Task.detached(priority: .userInitiated) { try read(url) }.value
    }

    nonisolated static let undoQuestion = "Added accounts are removed from the list unless Agents Monitor keeps their sign-in or their account kind changed. Folders and the sign-ins for Claude Code, Codex, and Google stay on this computer. Settings go back where they still match the import."
}

@MainActor
struct ExportAccountFileSheet: View {
    let export: AccountFile.Export
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?

    var body: some View {
        PDSheet("Export Accounts", icon: "square.and.arrow.up") {
            CappedScroll(maxHeight: AccountFileSheetLayout.contentLimit) {
                VStack(alignment: .leading, spacing: 12) {
                    AccountFileList("In the file", export.included.isEmpty ? ["No account names in this file."] : export.included,
                                    caption: export.included.isEmpty ? "" : export.nameNotice)
                    AccountFileList("Not in the file", export.notInFile)
                    AccountFileList("Left out", export.leftOut)
                }
            }
        } buttons: {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction).pdButton(tip: "Close without exporting (Esc)")
            Button("Save…", action: save)
                .keyboardShortcut(.defaultAction).pdButton(.filled, tip: "Choose where to save the account file (↩)")
        }
        .frame(width: AccountFileSheetLayout.width)
        .windowLook()
        .accountFileProblem($problem)
    }

    private func save() {
        let panel = NSSavePanel()
        panel.title = "Save Account File"
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = AccountFile.filename
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try export.write(to: url)
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}

@MainActor
struct ImportAccountFileSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var plan: AccountImportPlan
    @State private var result: AccountImportResult?
    @State private var problem: String?
    @State private var working = false

    let rebuild: (AccountImportChoices) -> AccountImportPlan
    let apply: (AccountImportPlan) async throws -> AccountImportResult
    let undo: () async throws -> AccountImportUndoResult

    init(plan: AccountImportPlan, rebuild: @escaping (AccountImportChoices) -> AccountImportPlan,
         apply: @escaping (AccountImportPlan) async throws -> AccountImportResult,
         undo: @escaping () async throws -> AccountImportUndoResult) {
        _plan = State(initialValue: plan)
        self.rebuild = rebuild
        self.apply = apply
        self.undo = undo
    }

    var body: some View {
        if let result {
            AccountImportOutcomeSheet(imported: result, undo: undo)
        } else {
            PDSheet("Import Accounts", icon: "square.and.arrow.down") {
                PDToggle("Take over the settings too", isOn: Binding(get: { plan.choices.takeSettings }, set: {
                    plan = rebuild(.init(takeSettings: $0))
                    problem = nil
                }))
                .pdTip("Use settings from the file for matching accounts and for the app")
                .disabled(working)
                CappedScroll(maxHeight: AccountFileSheetLayout.contentLimit) {
                    AccountImportLists(plan: plan)
                }
            } buttons: {
                if working { ProgressView().controlSize(.small).accessibilityLabel("Importing accounts") }
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction).pdButton(tip: "Close without importing (Esc)")
                    .disabled(working)
                Button("Import", action: start)
                    .keyboardShortcut(.defaultAction).pdButton(.filled, tip: "Apply the changes shown here (↩)")
                    .disabled(working || !plan.hasChanges)
            }
            .frame(width: AccountFileSheetLayout.width)
            .windowLook()
            .interactiveDismissDisabled(working)
            .accountFileProblem($problem)
        }
    }

    private func start() {
        guard !working, plan.hasChanges else { return }
        working = true
        problem = nil
        let preview = plan
        Task {
            defer { working = false }
            do { result = try await apply(preview) }
            catch {
                if error as? AccountFileError == .stale { plan = rebuild(preview.choices) }
                problem = error.localizedDescription
            }
        }
    }
}

struct AccountImportLists: View {
    let plan: AccountImportPlan

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AccountFileList("Adds", plan.adds)
            AccountFileList("Changes", plan.changes)
            AccountFileList("Left out", plan.leftOut)
            AccountFileList("Stays", plan.stays)
            if !plan.hasChanges, plan.leftOut.isEmpty, plan.stays.isEmpty {
                PDCaption("There are no changes to import.")
            }
        }
    }
}

/// The confirmation reached from Accounts and the result reached from the import preview share the undo result.
@MainActor
private struct AccountImportOutcomeSheet: View {
    var imported: AccountImportResult?
    let undo: () async throws -> AccountImportUndoResult

    @Environment(\.dismiss) private var dismiss
    @State private var undone: AccountImportUndoResult?
    @State private var problem: String?
    @State private var working = false

    private var asking: Bool { imported == nil && undone == nil }
    private var title: String { undone != nil ? "Import Undone" : asking ? "Undo Import?" : "Accounts Imported" }
    private var canUndo: Bool { undone == nil && (imported?.canUndo ?? true) }

    var body: some View {
        PDSheet(title, icon: asking ? "arrow.uturn.backward" : "checkmark", role: asking ? .turn : .news) {
            CappedScroll(maxHeight: AccountFileSheetLayout.contentLimit) {
                VStack(alignment: .leading, spacing: 12) {
                    if let undone {
                        AccountFileList("Undo changes", undone.sentences.isEmpty ? ["There were no changes left to undo."] : undone.sentences)
                    } else if let imported {
                        AccountFileList("Added", imported.added)
                        AccountFileList("Sign-in status", imported.sentences)
                        if imported.added.isEmpty { PDCaption("The settings shown in the preview were imported.") }
                    } else {
                        Text(verbatim: AccountFileActions.undoQuestion)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        } buttons: {
            if working { ProgressView().controlSize(.small).accessibilityLabel("Undoing import") }
            if asking {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction).pdButton(tip: "Close without undoing (Esc)")
                    .disabled(working)
                Button("Undo Import", action: startUndo)
                    .keyboardShortcut(.defaultAction).pdButton(.filled, tip: "Reverse the last account import (↩)")
                    .disabled(working)
            } else if canUndo {
                Button("Undo Import", action: startUndo)
                    .pdButton(tip: "Reverse the last account import")
                    .disabled(working)
            }
            if !asking {
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction).pdButton(.filled, tip: "Close the result (↩)")
                    .disabled(working)
            }
        }
        .onExitCommand { if !working { dismiss() } }
        .frame(width: AccountFileSheetLayout.width)
        .windowLook()
        .interactiveDismissDisabled(working)
        .accountFileProblem($problem)
    }

    private func startUndo() {
        guard !working else { return }
        working = true
        problem = nil
        Task {
            defer { working = false }
            do { undone = try await undo() }
            catch { problem = error.localizedDescription }
        }
    }
}

struct AccountFileList: View {
    let title: String
    let lines: [String]
    let caption: String

    init(_ title: String, _ lines: [String], caption: String = "") {
        self.title = title
        self.lines = lines
        self.caption = caption
    }

    var body: some View {
        if !lines.isEmpty {
            PDGroup(title, caption: caption) {
                ForEach(lines.indices, id: \.self) { index in
                    Text(verbatim: lines[index])
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                }
            }
        }
    }
}

@MainActor
enum AccountFileSheetLayout {
    static let width: CGFloat = 470
    static var contentLimit: CGFloat {
        let height = (NSApp?.keyWindow?.screen ?? NSScreen.main)?.visibleFrame.height ?? 700
        // Leave room for the header, checkbox, buttons and the sheet's window chrome.
        return min(440, max(80, height - 200))
    }
}

private extension View {
    func accountFileProblem(_ problem: Binding<String?>) -> some View {
        alert("Account File", isPresented: Binding(get: { problem.wrappedValue != nil },
                                                   set: { if !$0 { problem.wrappedValue = nil } })) {
            Button("OK") { problem.wrappedValue = nil }
                .keyboardShortcut(.defaultAction)
        } message: {
            Text(verbatim: problem.wrappedValue ?? "")
        }
    }
}
