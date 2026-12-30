import SwiftUI
import AgentsMonitorKit
import PadinaDesignSystem

// MARK: - API Keys tab (design § Settings)

/// One row of Settings › API Keys: a key of either provider. OpenRouter rows come from the configs (also before the first
/// poll), Anthropic rows from the current snapshot (keys that left it are not listed).
struct APIKeyRow: Identifiable, Hashable {
    let id: KeyRef
    let name: String
    /// Masked tail ("…c3f"): tells same-named keys apart.
    let tail: String
    let placement: Placement
    let counted: Bool
    var providerName: String { id.provider == .openRouter ? "OpenRouter" : "Anthropic" }

    /// Provider (OpenRouter first), then name.
    @MainActor static func all(_ given: AppStore? = nil) -> [APIKeyRow] {
        let store = given ?? .shared
        let or = store.openRouterKeys.map {
            APIKeyRow(id: KeyRef(.openRouter, $0.id), name: $0.displayName, tail: keyTail($0.lastLabel), placement: $0.placement, counted: $0.counted)
        }
        let an = (store.anthropicSpend.snapshot?.keys ?? []).map { key in
            let p = store.anthropicPrefs(key.id)
            return APIKeyRow(id: KeyRef(.anthropic, key.id), name: key.name, tail: keyTail(key.hint), placement: p.placement, counted: p.counted)
        }
        let byName: (APIKeyRow, APIKeyRow) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return or.sorted(by: byName) + an.sorted(by: byName)
    }

    /// The rows the provider tab and the filter field leave listed.
    static func listed(_ all: [APIKeyRow], scope: KeyProvider?, filter: String) -> [APIKeyRow] {
        let query = filter.trimmingCharacters(in: .whitespaces)
        return all.filter { row in
            (scope == nil || row.id.provider == scope)
                && (query.isEmpty || row.name.localizedCaseInsensitiveContains(query) || row.tail.localizedCaseInsensitiveContains(query))
        }
    }

    /// "sk-or-v1-abc...123" → "…123"; a label without "..." as is.
    static func keyTail(_ label: String?) -> String {
        guard let label, !label.isEmpty else { return "" }
        guard let tail = label.components(separatedBy: "...").last, tail != label else { return label }
        return "…" + tail
    }
}

extension AnthropicSpendState {
    /// The numbers shown: live, or kept from before a failed poll.
    var snapshot: AnthropicSpendSnapshot? {
        switch self {
        case .ok(let s): return s
        case .failed(_, let last): return last
        case .off, .loading: return nil
        }
    }
}

extension AppStore {
    /// One placement box for many keys: each key keeps its other boxes, so keys are grouped by their new placement (one save
    /// per group). The menu-bar box is OpenRouter's only.
    func setBox(_ path: WritableKeyPath<Placement, Bool>, _ on: Bool, for rows: [APIKeyRow]) {
        var groups: [Placement: [KeyRef]] = [:]
        for row in rows where path != \Placement.showsInMenuBar || row.id.provider == .openRouter {
            var p = row.placement
            p[keyPath: path] = on
            groups[p, default: []].append(row.id)
        }
        for (placement, refs) in groups { setPlacement(placement, for: refs) }
    }
}

/// Select all / none per checkbox column, for the listed rows only. Above the table: a SwiftUI `Table` header takes text only.
struct AllKeysBar: View {
    let rows: [APIKeyRow]
    var store = AppStore.shared

    struct Box: Identifiable {
        let id: String
        let count: Int
        let on: Int
        let set: (Bool) -> Void
        /// Two sources are enough for on / off / mixed. Only the first writes, so a click is one change, not one per key;
        /// mixed turns all on.
        var sources: [Binding<Bool>] {
            let all = on == count && on > 0
            return [Binding(get: { all }, set: { _ in set(!all) }), Binding(get: { on > 0 }, set: { _ in })]
        }
    }

    var boxes: [Box] {
        // A hidden key has no Collapsed box to tick (disabled in its row).
        let visible = rows.filter { $0.placement != .hidden }
        return [
            Box(id: "Show", count: rows.count, on: visible.count) { store.setBox(\.showsOnMore, $0, for: rows) },
            Box(id: "In Total", count: rows.count, on: rows.filter(\.counted).count) { store.setCounted($0, for: rows.map(\.id)) },
            Box(id: "Collapsed", count: visible.count, on: visible.filter(\.placement.showsInPopover).count) { store.setBox(\.showsInPopover, $0, for: visible) },
        ]
    }

    var body: some View {
        HStack(spacing: 14) {
            Text("All \(rows.count) listed:").foregroundStyle(.secondary).monospacedDigit()
            ForEach(boxes) { box in
                Toggle(sources: box.sources, isOn: \.self) { Text(box.id) }
                    .toggleStyle(.checkbox)
                    .disabled(box.count == 0)
                    .accessibilityLabel("\(box.id), all \(box.count) listed keys")
            }
        }
    }
}

/// The boxes a key starts with when it appears for the first time, the same as in the table's columns.
@MainActor
struct NewKeysRow: View {
    private let store = AppStore.shared

    var body: some View {
        PDLine("New keys start with") {
            HStack(spacing: 14) {
                box("Show", \.placement.showsOnMore)
                box("In Total", \.counted)
                box("Collapsed", \.placement.showsInPopover).disabled(store.settings.newKeys.placement == .hidden)
                box("Menu Bar", \.placement.showsInMenuBar).disabled(store.settings.newKeys.placement == .hidden)
            }
        }
        .toggleStyle(.checkbox)
        .help("For keys that appear later in OpenRouter or Anthropic. Keys already here stay as they are. Menu Bar is for OpenRouter keys.")
    }

    private func box(_ name: String, _ path: WritableKeyPath<NewKeyDefaults, Bool>) -> some View {
        Toggle(name, isOn: Binding(get: { store.settings.newKeys[keyPath: path] },
                                   set: { store.settings.newKeys[keyPath: path] = $0; store.save() }))
            .accessibilityLabel("New keys: \(name)")
    }
}

/// New keys that started hidden, with the way to show them; gone once the user has chosen.
@MainActor
struct NewKeysNotice: View {
    private let store = AppStore.shared

    var body: some View {
        let new = store.newHiddenKeys()
        if let words = newKeyWords(new) {
            HStack(spacing: 8) {
                Text(words + ": " + new.map(\.name).formatted(.list(type: .and)))
                    .foregroundStyle(AppLook.theme.secondaryInk).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                Button("Show") { store.showNewKeys() }
                    .pdButton(small: true, tip: "In the open list and in the Total")
                Button("Keep Hidden") { store.keepNewKeysHidden() }
                    .pdButton(small: true, tip: "Leave them as they are and don't mention them again")
            }
            .font(PDType.small)
        }
    }
}

/// Where each key shows and whether it counts, for both providers; then the custom totals. Not a grouped Form: the table
/// owns its scroll, so the pane height does not depend on the number of keys.
@MainActor
struct APIKeysTab: View {
    private let store = AppStore.shared
    @State private var scope: KeyProvider?
    @State private var filter = ""
    @State private var selection = Set<KeyRef>()
    @State private var sortOrder: [KeyPathComparator<APIKeyRow>] = []
    @State private var totalSelection: UUID?
    @State private var editing: SpendGroup?
    @State private var removed: (group: SpendGroup, index: Int)?

    var body: some View {
        let all = APIKeyRow.all(store)
        PDPane(scrolls: false) {
            PDGroup {
                PDPicker("Anthropic key spend", selection: Binding(get: { store.anthropicPeriod },
                                                                   set: { store.anthropicPeriod = $0; store.save() })) {
                    ForEach(AnthropicPeriod.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                NewKeysRow()
            }
            NewKeysNotice()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Picker("Provider", selection: $scope) {
                        Text("All").tag(KeyProvider?.none)
                        Text("OpenRouter").tag(KeyProvider?.some(.openRouter))
                        Text("Anthropic").tag(KeyProvider?.some(.anthropic))
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                    TextField("Filter keys", text: $filter, prompt: Text("Filter keys"))
                        .labelsHidden().pdField(width: 160)
                }
                AllKeysBar(rows: APIKeyRow.listed(all, scope: scope, filter: filter))
                keyTable(all)
                Text("\(keyCount(all.count)) · \(all.filter { $0.placement == .hidden }.count) hidden · \(all.filter { !$0.counted }.count) not in the Total")
                    .font(PDType.small)
                    .foregroundStyle(AppLook.theme.secondaryInk)
                    .monospacedDigit()
            }
            .frame(maxHeight: .infinity)
            PDGroup("Custom Totals", caption: "A custom total adds up the keys you pick, from both providers. Hidden keys show nowhere in the popover but still count where In Total is on. Alerts are not affected.") {
                totalsList
                totalsButtons
            }
        }
        .sheet(item: $editing) { TotalEditSheet(group: $0) }
    }

    // MARK: Keys

    private func keyTable(_ all: [APIKeyRow]) -> some View {
        var rows = APIKeyRow.listed(all, scope: scope, filter: filter)
        if !sortOrder.isEmpty { rows.sort(using: sortOrder) }
        return Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { row in
                HStack(spacing: 6) {
                    ProviderAccent(provider: row.id.provider == .openRouter ? .openrouter : .claude)
                        .frame(height: 14)
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                }
                .help("\(row.name) · \(row.providerName)")
            }
            .width(min: 110, ideal: 140)
            TableColumn("Key") { row in Text(row.tail).foregroundStyle(.secondary).lineLimit(1).monospacedDigit() }
                .width(min: 44, ideal: 56, max: 80)
            TableColumn("Show") { row in box(row, "Show", \.showsOnMore, rows: rows) }
                .width(40)
            TableColumn("In Total") { row in
                Toggle("Count \(row.name) in Total", isOn: Binding(
                    get: { row.counted },
                    set: { on in store.setCounted(on, for: targets(row, rows: rows).map(\.id)) }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
            }
            .width(52)
            TableColumn("Collapsed") { row in box(row, "Show when collapsed", \.showsInPopover, rows: rows).disabled(row.placement == .hidden) }
                .width(70)
            TableColumn("Menu Bar") { row in
                if row.id.provider == .openRouter {
                    box(row, "Show in menu bar", \.showsInMenuBar, rows: rows).disabled(row.placement == .hidden)
                }
            }
            .width(66)
        }
        .contextMenu(forSelectionType: KeyRef.self) { refs in
            // Only rows on screen: a selected key the filter hides never changes unseen.
            let picked = rows.filter { refs.contains($0.id) }
            if !picked.isEmpty {
                keyActions(picked)
                Divider()
            }
            if !rows.isEmpty { Menu("All \(rows.count) Listed Keys") { keyActions(rows) } }
        }
        .overlay {
            if all.isEmpty {
                Text("No keys yet. Connect OpenRouter or Anthropic API in their panes.").foregroundStyle(.secondary).padding()
            } else if rows.isEmpty {
                Text("No keys match.").foregroundStyle(.secondary)
            }
        }
    }

    /// A placement checkbox: changes this one box and keeps the others, per key.
    private func box(_ row: APIKeyRow, _ spoken: String, _ path: WritableKeyPath<Placement, Bool>, rows: [APIKeyRow]) -> some View {
        Toggle("\(spoken) \(row.name)", isOn: Binding(
            get: { row.placement[keyPath: path] },
            set: { on in store.setBox(path, on, for: targets(row, rows: rows)) }))
            .toggleStyle(.checkbox)
            .labelsHidden()
    }

    /// A click on a selected row applies to the whole selection; elsewhere to that row only.
    private func targets(_ row: APIKeyRow, rows: [APIKeyRow]) -> [APIKeyRow] {
        selection.contains(row.id) ? rows.filter { selection.contains($0.id) } : [row]
    }

    @ViewBuilder
    private func keyActions(_ rows: [APIKeyRow]) -> some View {
        let refs = rows.map(\.id)
        Button("Show") { store.setBox(\.showsOnMore, true, for: rows) }
        Button("Hide") { store.setBox(\.showsOnMore, false, for: rows) }
        Divider()
        Button("Count in Total") { store.setCounted(true, for: refs) }
        Button("Don't Count") { store.setCounted(false, for: refs) }
        Divider()
        Button("Show When Collapsed") { store.setBox(\.showsInPopover, true, for: rows) }
        Button("Don't Show When Collapsed") { store.setBox(\.showsInPopover, false, for: rows) }
        Divider()
        Menu("Add to Total") {
            ForEach(store.spendGroups) { group in
                Button(group.name) { store.setSpendGroupMembers(group.id, group.members + refs) }
            }
            if store.spendGroups.isEmpty { Button("No custom totals") {}.disabled(true) }
        }
    }

    // MARK: Custom totals

    @ViewBuilder
    private var totalsList: some View {
        let totals = store.spendGroupTotals
        if totals.isEmpty {
            PDNothing("No custom totals. Click + to add one.")
        } else {
            List(selection: $totalSelection) {
                ForEach(totals, id: \.group.id) { item in
                    HStack {
                        Text(item.group.name).lineLimit(1)
                        Text(keyCount(item.group.members.count) + (item.total.missing > 0 ? " · \(item.total.missing) missing" : ""))
                            .foregroundStyle(AppLook.theme.secondaryInk)
                            .monospacedDigit()
                        Spacer()
                        Toggle("Show collapsed", isOn: Binding(get: { item.group.showsWhenCollapsed },
                                                               set: { store.setShowsWhenCollapsed($0, forGroup: item.group.id) }))
                            .toggleStyle(.checkbox)
                            .accessibilityLabel("Show \(item.group.name) when collapsed")
                    }
                    .pdItem(selected: item.group.id == totalSelection, rowHeight: 30)
                    .tag(item.group.id)
                }
            }
            .pdItems(count: totals.count, rowHeight: 30, least: 1, most: 3)
            .contextMenu(forSelectionType: UUID.self) { ids in
                if let id = ids.first { Button("Edit…") { edit(id) } }
            } primaryAction: { ids in
                if let id = ids.first { edit(id) }  // double-click or Return
            }
        }
    }

    private var totalsButtons: some View {
        PDAddRemove(addTip: "Add Custom Total", removeTip: "Remove Custom Total", add: {
            removed = nil
            edit(store.addSpendGroup())
        }, remove: totalSelection == nil ? nil : { remove() }) {
            Button("Edit…") { if let id = totalSelection { edit(id) } }
                .pdButton(small: true, tip: "Its name and its keys")
                .disabled(totalSelection == nil)
            Spacer()
            if let removed {
                Text("Removed “\(removed.group.name)”").foregroundStyle(AppLook.theme.secondaryInk).lineLimit(1)
                Button("Undo") { undoRemove() }.pdButton(small: true, tip: "Put it back")
            }
        }
    }

    private func edit(_ id: UUID) {
        totalSelection = id
        editing = store.spendGroups.first { $0.id == id }
    }

    /// No confirmation; Undo puts it back with its id (UND-1).
    private func remove() {
        guard let id = totalSelection, let index = store.spendGroups.firstIndex(where: { $0.id == id }) else { return }
        removed = (store.spendGroups[index], index)
        store.removeSpendGroup(id)
        totalSelection = nil
    }

    private func undoRemove() {
        guard let removed else { return }
        store.spendGroups.insert(removed.group, at: min(removed.index, store.spendGroups.count))
        store.save()
        totalSelection = removed.group.id
        self.removed = nil
    }
}

// MARK: - Edit sheet

/// Name and members of one custom total. Changes apply on Done; Cancel keeps the total as it was.
@MainActor
struct TotalEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let store = AppStore.shared
    let group: SpendGroup
    @State private var name: String
    @State private var members: [KeyRef]
    @State private var search = ""
    /// Checked first, fixed when the sheet opens so rows don't jump while ticking.
    private let rows: [APIKeyRow]

    init(group: SpendGroup, rows: [APIKeyRow]? = nil) {
        self.group = group
        _name = State(initialValue: group.name)
        _members = State(initialValue: group.members)
        let all = rows ?? APIKeyRow.all()
        let checked = Set(group.members)
        self.rows = all.filter { checked.contains($0.id) } + all.filter { !checked.contains($0.id) }
    }

    var body: some View {
        let known = Set(rows.map(\.id))
        let missing = members.filter { !known.contains($0) }
        let query = search.trimmingCharacters(in: .whitespaces)
        let shown = query.isEmpty ? rows : rows.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.tail.localizedCaseInsensitiveContains(query)
                || $0.providerName.localizedCaseInsensitiveContains(query)
        }
        PDSetupSheet("Edit Custom Total", text: "\(keyCount(members.count)) in it") {
            TextField("Name", text: $name, prompt: Text(group.name))
                .labelsHidden().pdField()
            TextField("Search keys", text: $search, prompt: Text("Search keys"))
                .labelsHidden().pdField()
            PDGroup {
            List {
                ForEach(missing, id: \.self) { ref in
                    HStack {
                        // Only a provider with numbers can say a key is gone; otherwise it may just not be read yet.
                        Text(store.spendSources[ref.provider] == .off ? "Provider not connected"
                             : store.spendSources[ref.provider] == .notLoaded ? "Key not read yet" : "Key no longer available")
                            .foregroundStyle(AppLook.theme.secondaryInk)
                        Text(ref.provider == .openRouter ? "OpenRouter" : "Anthropic").foregroundStyle(AppLook.theme.secondaryInk)
                        Spacer()
                        Button("Remove") { members.removeAll { $0 == ref } }.pdButton(small: true, tip: "Take it out of this total")
                    }
                    .pdItem(selected: false, rowHeight: 28)
                }
                ForEach(shown) { row in
                    Toggle(isOn: Binding(get: { members.contains(row.id) },
                                         set: { on in if on { members.append(row.id) } else { members.removeAll { $0 == row.id } } })) {
                        HStack {
                            Text(row.name).lineLimit(1).truncationMode(.middle)
                            Text(row.tail).foregroundStyle(AppLook.theme.secondaryInk).monospacedDigit()
                            Spacer()
                            Text(row.providerName).foregroundStyle(AppLook.theme.secondaryInk)
                        }
                    }
                    .toggleStyle(.checkbox)
                    .accessibilityLabel("\(row.name), \(row.providerName)")
                    .pdItem(selected: false, rowHeight: 28)
                }
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .overlay {
                if rows.isEmpty { Text("No keys yet.").foregroundStyle(AppLook.theme.secondaryInk) }
                else if shown.isEmpty && missing.isEmpty { Text("No keys match.").foregroundStyle(AppLook.theme.secondaryInk) }
            }
            .frame(height: 262)
            }
        } buttons: {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction).pdButton(tip: "Close without changes (Esc)")
            Button("Done") { save() }
                .keyboardShortcut(.defaultAction).pdButton(.filled, tip: "Save the changes (↩)")
        }
        .frame(width: 440)
        .background(AppLook.theme.window)
        .windowLook()
    }

    /// Members keep refs that no longer resolve unless removed here (never pruned); a blank name keeps the old one.
    private func save() {
        if name != group.name { store.renameSpendGroup(group.id, to: name) }
        store.setSpendGroupMembers(group.id, members, editedFrom: group.members)
        dismiss()
    }
}
