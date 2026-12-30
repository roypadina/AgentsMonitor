import SwiftUI
import AgentsMonitorKit
import PadinaDesignSystem

// MARK: - OpenRouter tab (design §4.3)

/// Management key, keys (rename, order, remove), spend alert rules, delivery. Changes apply at once (SET-4).
@MainActor
struct OpenRouterTab: View {
    private let store = AppStore.shared
    @State private var managementKey = ""
    @State private var connecting = false
    @State private var connectError: String?
    @State private var confirmDisconnect = false
    @State private var removingKey: OpenRouterKeyConfig?
    @State private var renameId: String?
    @State private var renameText = ""
    @State private var sheet: Sheet?

    private enum Sheet: Identifiable {
        case addKey
        case rule(SpendRule, isNew: Bool)
        var id: String {
            switch self {
            case .addKey: return "add-key"
            case .rule(let rule, _): return rule.id.uuidString
            }
        }
    }

    var body: some View {
        PDPane {
            managementSection
            keysSection
            rulesSection
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .addKey: AddOpenRouterKeySheet()
            case .rule(let rule, let isNew): SpendRuleSheet(rule: rule, isNew: isNew)
            }
        }
        // Rare and irreversible: the app cannot give a deleted secret back (UND-1).
        .confirmationDialog("Remove the management key?", isPresented: $confirmDisconnect) {
            Button("Remove") { store.disconnectManagementKey() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It is deleted from the Keychain, and the keys it listed leave the app. Pasted keys stay.")
        }
        .confirmationDialog("Remove \(removingKey?.displayName ?? "key")?",
                            isPresented: Binding(get: { removingKey != nil }, set: { if !$0 { removingKey = nil } }),
                            presenting: removingKey) { key in
            Button("Remove") { store.removeKey(id: key.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The key is deleted from the Keychain. To monitor it again, paste it again.")
        }
    }

    // MARK: Management key

    private var managementSection: some View {
        PDGroup("Management Key", caption: "Lists every key in your workspace and the credit balance. Create one on openrouter.ai under Keys → Management keys. Kept in the Keychain; sent only to openrouter.ai.") {
            PDField("Management key", text: $managementKey, prompt: "sk-or-v1-…", problem: connectError ?? "", secret: true, width: 220) {
                if connecting { SwiftUI.ProgressView().controlSize(.small) }
                Button("Connect", action: connect)
                    .pdButton(small: true, tip: "Check the key and keep it (↩)")
                    .disabled(connecting || managementKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .onSubmit(connect)
            .disabled(connecting)
            PDLine("Status", problem: managementProblem ?? "") {
                HStack(spacing: 8) {
                    if managementProblem == nil { Text(status).foregroundStyle(AppLook.theme.secondaryInk).monospacedDigit() }
                    if store.settings.openRouter.managementKeyConfigured {
                        Button("Remove…") { confirmDisconnect = true }.pdButton(small: true, tip: "Forget the management key")
                    }
                }
            }
        }
    }

    private var status: String {
        guard store.settings.openRouter.managementKeyConfigured else { return "Not connected" }
        let count = store.openRouterKeys.filter { $0.source == .managed }.count
        var parts = ["Connected", count == 1 ? "1 key" : "\(count) keys"]
        if let balance = store.openRouterSnapshot?.balance { parts.append("balance \(OpenRouter.formatUSD(balance.usd))") }
        if case .idle = store.openRouterState { parts.append("checking…") }
        return parts.joined(separator: " · ")
    }

    /// The management key's own failure from the last poll (expired, not a management key, offline).
    private var managementProblem: String? {
        guard store.settings.openRouter.managementKeyConfigured else { return nil }
        switch store.openRouterState {
        case .failed(let message): return message
        case .ok(let snapshot), .stale(let snapshot, _): return snapshot.managementError
        case .idle: return nil
        }
    }

    private func connect() {
        let key = managementKey
        guard !connecting, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        connecting = true
        connectError = nil
        Task {
            do {
                try await store.connectManagementKey(key)
                managementKey = ""
            } catch {
                connectError = error.localizedDescription
            }
            connecting = false
        }
    }

    // MARK: Keys

    private var keysSection: some View {
        PDGroup("Keys", caption: "Drag or right-click a key to reorder; this is the popover order. Where a key shows: Settings › API Keys. Balance in Popover or More Page shows in the OpenRouter section header; Menu Bar and Popover adds the menu bar. The balance needs a management key.") {
            if store.openRouterKeys.isEmpty {
                PDNothing("No keys yet. Connect a management key above, or add a key.")
            } else {
                List {
                    ForEach(store.openRouterKeys) { keyRow($0) }
                        .onMove { store.moveKeys(fromOffsets: $0, toOffset: $1) }
                }
                .pdItems(count: store.openRouterKeys.count, rowHeight: 30, least: 1, most: 8)
            }
            PDBlock { Button("Add Key…") { sheet = .addKey }.pdButton(small: true, tip: "Paste one key to monitor it") }
            PDPicker("Balance", selection: balancePlacement) {
                ForEach(Placement.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .disabled(!store.settings.openRouter.managementKeyConfigured)
        }
    }

    private func keyRow(_ config: OpenRouterKeyConfig) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(AppLook.theme.secondaryInk)
                .accessibilityHidden(true)
            if renameId == config.id {
                TextField("Name", text: $renameText, prompt: Text(config.lastName ?? config.lastLabel ?? "Name"))
                    .labelsHidden().pdField()
                    .onSubmit { commitRename(config) }
                Button("Save") { commitRename(config) }.pdButton(small: true, tip: "Use this name (↩)")
            } else {
                Button(config.displayName) {
                    renameId = config.id
                    renameText = config.nickname ?? ""
                }
                .buttonStyle(.plain)
                .lineLimit(1)
                .help("Rename \(config.displayName)")
                if let label = OpenRouterKeyRow.maskedLabel(config.lastLabel, displayName: config.displayName) {
                    Text(label).font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk).lineLimit(1).help(label)
                }
                Text(config.source == .managed ? "Managed" : "Pasted")
                    .font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
            }
            Spacer(minLength: 4)
            if config.source == .pasted {
                Button("Remove \(config.displayName)", systemImage: "trash") { removingKey = config }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .help("Remove key")
            }
        }
        .pdItem(selected: false, rowHeight: 30)
        .contextMenu { moveMenu(config) }
    }

    /// Keyboard and VoiceOver path for reordering, and the fallback when drag is not available.
    @ViewBuilder
    private func moveMenu(_ config: OpenRouterKeyConfig) -> some View {
        if let i = store.openRouterKeys.firstIndex(where: { $0.id == config.id }) {
            let last = store.openRouterKeys.count - 1
            Button("Move to Top") { store.moveKeys(fromOffsets: IndexSet(integer: i), toOffset: 0) }.disabled(i == 0)
            Button("Move Up") { store.moveKeys(fromOffsets: IndexSet(integer: i), toOffset: i - 1) }.disabled(i == 0)
            Button("Move Down") { store.moveKeys(fromOffsets: IndexSet(integer: i), toOffset: i + 2) }.disabled(i == last)
        }
    }

    /// Empty clears the nickname (back to OpenRouter's name or the masked label).
    private func commitRename(_ config: OpenRouterKeyConfig) {
        store.setNickname(renameText, forKey: config.id)
        renameId = nil
    }

    private var balancePlacement: Binding<Placement> {
        Binding(get: { store.settings.openRouter.balancePlacement },
                set: { store.settings.openRouter.balancePlacement = $0; store.save() })
    }

    // MARK: Spend alerts

    private var rulesSection: some View {
        PDGroup("Spend Alerts", caption: "Desktop also covers the toast; toast and sound follow Settings → General; ntfy uses the server in Settings → Alerts.") {
            if store.spendRules.isEmpty { PDNothing("No rules yet.") }
            ForEach(store.spendRules) { rule in
                PDBlock {
                    HStack(spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { store.spendRules.first { $0.id == rule.id }?.enabled ?? false },
                            set: { enabled in
                                guard let index = store.spendRules.firstIndex(where: { $0.id == rule.id }) else { return }
                                store.spendRules[index].enabled = enabled
                                store.save()
                            })) {
                            Text(rule.summary(names: keyName) + (rule.level == .critical ? " · critical" : ""))
                                .monospacedDigit()
                        }
                        .toggleStyle(.checkbox)
                        Spacer()
                        Button("Edit Rule", systemImage: "pencil") { sheet = .rule(rule, isNew: false) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .help("Edit rule")
                        Button("Delete Rule", systemImage: "trash") {
                            store.spendRules.removeAll { $0.id == rule.id }
                            store.save()
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .help("Delete rule")
                    }
                }
            }
            PDBlock { Button("Add Rule…") { sheet = .rule(SpendRule(), isNew: true) }.pdButton(small: true, tip: "Alert on spend, a cap or the balance") }
            PDLine("Delivery") {
                HStack(spacing: 12) {
                    Toggle("Desktop", isOn: deliveryBool(\.desktopAlerts)).toggleStyle(.checkbox)
                    Toggle("ntfy", isOn: deliveryBool(\.ntfyEnabled)).toggleStyle(.checkbox)
                    TextField("ntfy topic override", text: topicOverride, prompt: Text("topic override"))
                        .labelsHidden()
                        .pdField(width: 140)
                        .disabled(!store.settings.openRouter.ntfyEnabled)
                }
            }
        }
    }

    private func keyName(_ id: String) -> String {
        store.openRouterKeys.first { $0.id == id }?.displayName ?? "Removed key"
    }

    private func deliveryBool(_ keyPath: WritableKeyPath<OpenRouterSettings, Bool>) -> Binding<Bool> {
        Binding(get: { store.settings.openRouter[keyPath: keyPath] },
                set: { store.settings.openRouter[keyPath: keyPath] = $0; store.save() })
    }

    private var topicOverride: Binding<String> {
        Binding(get: { store.settings.openRouter.ntfyTopicOverride ?? "" },
                set: { store.settings.openRouter.ntfyTopicOverride = $0.isEmpty ? nil : $0; store.save() })
    }
}

/// Red symbol, plain words (FLW-17/23, CLR-5: only the symbol is tinted).
@MainActor
struct AddOpenRouterKeySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var secret = ""
    @State private var nickname = ""
    @State private var adding = false
    @State private var error: String?

    private var canAdd: Bool { !adding && !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        PDSetupSheet("Add OpenRouter Key", text: "The key is checked once against openrouter.ai, then stored in the macOS Keychain.") {
            PDGroup {
                PDField("API key", text: $secret, prompt: "sk-or-v1-…", problem: error ?? "", secret: true, width: 210)
                PDField("Nickname", text: $nickname, prompt: "optional", width: 210)
            }
            .disabled(adding)
        } leading: {
            if adding { SwiftUI.ProgressView().controlSize(.small).accessibilityLabel("Checking") }
        } buttons: {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction).pdButton(tip: "Close without changes (Esc)")
            Button("Add", action: add)
                .keyboardShortcut(.defaultAction).pdButton(.filled, tip: "Check the key and add it (↩)")
                .disabled(!canAdd)
        }
        .frame(width: 400)
        .windowLook()
    }

    private func add() {
        guard canAdd else { return }
        adding = true
        error = nil
        Task {
            do {
                try await AppStore.shared.addPastedKey(secret, nickname: nickname)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            adding = false
        }
    }
}

// MARK: - Spend Alert sheet (design §4.4)

@MainActor
struct SpendRuleSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let store = AppStore.shared
    let isNew: Bool
    @State private var rule: SpendRule
    @State private var amount: String

    init(rule: SpendRule, isNew: Bool) {
        self.isNew = isNew
        _rule = State(initialValue: rule)
        _amount = State(initialValue: String(format: "%g", rule.threshold))
    }

    /// Accepts "5.5" and "5,5"; a normal number above 0 (one without an end can't be saved, and the whole list with it).
    nonisolated static func amount(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")).flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
    }
    private var threshold: Double? { Self.amount(amount) }
    private var hasManagementKey: Bool { store.settings.openRouter.managementKeyConfigured }
    private var amountValid: Bool { threshold != nil }
    private var canSave: Bool {
        amountValid && (rule.kind != .balance || hasManagementKey)
            && (isNew || store.spendRules.contains { $0.id == rule.id })
    }

    var body: some View {
        PDSetupSheet(isNew ? "Add Spend Alert" : "Edit Spend Alert") {
            PDGroup {
                PDLine("Alert when") {
                    Picker("Alert when", selection: $rule.kind) {
                        Text("Spend").tag(SpendRule.Kind.spend)
                        Text("Cap left").tag(SpendRule.Kind.capRemaining)
                        Text("Balance").tag(SpendRule.Kind.balance).disabled(!hasManagementKey)
                    }
                    .labelsHidden()
                    .pickerStyle(.radioGroup)
                    .horizontalRadioGroupLayout()
                }

                if rule.kind != .balance {
                    PDPicker("Keys", selection: $rule.scope) {
                        if rule.kind == .spend { Text("All keys combined").tag(SpendRule.Scope.allKeys) }
                        Text("Each key").tag(SpendRule.Scope.eachKey)
                        Divider()
                        ForEach(store.openRouterKeys) { Text($0.displayName).tag(SpendRule.Scope.key($0.id)) }
                        if case .key(let id) = rule.scope, !store.openRouterKeys.contains(where: { $0.id == id }) {
                            Text("Removed key").tag(rule.scope)
                        }
                    }
                }
                if rule.kind == .spend {
                    PDPicker("Window", selection: $rule.window) {
                        ForEach(SpendWindow.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }

                PDLine(rule.kind == .spend ? "Over" : "Below", problem: amountValid ? "" : "Enter an amount above 0.") {
                    HStack(spacing: 4) {
                        if rule.kind != .capRemaining { Text("$") }
                        TextField("Amount", text: $amount)
                            .labelsHidden()
                            .pdField(width: 80)
                            .monospacedDigit()
                        if rule.kind == .capRemaining {
                            Picker("Unit", selection: $rule.unit) {
                                Text("dollars").tag(SpendRule.Unit.usd)
                                Text("percent").tag(SpendRule.Unit.percent)
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .fixedSize()
                        }
                    }
                }

                PDPicker("Level", radio: true, selection: $rule.level) {
                    Text("Warning").tag(AlertLevel.warning)
                    Text("Critical").tag(AlertLevel.critical)
                }
            }
            Group {
                if !hasManagementKey { Text("Balance alerts need a management key (Settings → OpenRouter).") }
                if rule.kind == .spend {
                    Text("Today, this week and this month follow OpenRouter's UTC calendar, as on its dashboard. Last hour and last 24 hours are measured by Agents Monitor from its polls.")
                }
            }
            .font(PDType.small)
            .foregroundStyle(AppLook.theme.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction).pdButton(tip: "Close without changes (Esc)")
            Button(isNew ? "Add" : "Save", action: save)
                .keyboardShortcut(.defaultAction).pdButton(.filled, tip: isNew ? "Add this alert (↩)" : "Save the changes (↩)")
                .disabled(!canSave)
        }
        .frame(width: 440)
        .windowLook()
        // Cap left has no "all keys combined": a sum of caps means nothing.
        .onChange(of: rule.kind) { _, kind in
            if kind == .capRemaining, rule.scope == .allKeys { rule.scope = .eachKey }
        }
    }

    private func save() {
        guard canSave, let threshold else { return }
        rule.threshold = threshold
        if isNew {
            store.spendRules.append(rule)
        } else {
            guard let index = store.spendRules.firstIndex(where: { $0.id == rule.id }) else { return }
            rule.enabled = store.spendRules[index].enabled  // not in this sheet: the list or a command may have changed it
            store.spendRules[index] = rule
        }
        store.save()
        dismiss()
    }
}
