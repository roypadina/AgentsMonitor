import SwiftUI
import AgentsMonitorKit

/// Settings › Appearance: how the menu-bar item and the popover look, per user. Defaults = Roy's tuned redesign;
/// Restore Defaults brings them back. Display only: alert thresholds stay in Alerts.
@MainActor
struct AppearanceTab: View {
    private let store = AppStore.shared

    var body: some View {
        Form {
            Section {
                LabeledContent("Preview") { MenuBarPreview() }
                Picker("Number for", selection: bind(\.numberFollows)) {
                    Text("Account with the most room").tag(NumberFollow.mostRoom)
                    Text("Worst account").tag(NumberFollow.worst)
                    Text("Local Claude account").tag(NumberFollow.local)
                    if !store.menuBarAccounts.isEmpty { Divider() }
                    ForEach(store.menuBarAccounts) { Text($0.name).tag($0.id.uuidString) }
                }
                picker("Number shows", \.numberSource, LimitSource.allCases, limitSourceName)
                picker("Show the number", \.numberVisible, NumberVisible.allCases) {
                    switch $0 { case .always: "Always"; case .fromWarn: "Only from the warning level"; case .never: "Never (marks only)" }
                }
                Toggle("Warning sign before the number", isOn: bind(\.numberGlyph))
                Toggle("Also show extra usage spent", isOn: Binding(
                    get: { store.settings.menuBarShowSpend },
                    set: { store.settings.menuBarShowSpend = $0; store.save() }))
            } header: {
                Text("Menu bar")
            } footer: {
                Text("macOS draws menu-bar text in one colour, so the number's state shows as a sign, not a colour. Choose where each account appears with Show in, in the Accounts tab.").formFooter()
            }

            Section("Menu bar marks") {
                picker("Marks for", \.markScope, MarkScope.allCases) {
                    switch $0 { case .all: "Every account"; case .claude: "Claude accounts only"; case .none: "None" }
                }
                picker("Style", \.markStyle, MarkStyle.allCases) {
                    switch $0 { case .dot: "Dot"; case .ring: "Ring that fills"; case .square: "Rounded square"; case .bar: "Bar that fills" }
                }
                stepper("Size", \.markSize, 5...14, unit: " pt")
                stepper("Space between marks", \.markGap, 1...8, unit: " pt")
                picker("Colour", \.markColor, MarkColor.allCases) {
                    switch $0 { case .gradient: "Smooth green to red"; case .steps: "Green, orange, red"; case .mono: "Grey, colour from warning" }
                }
                picker("Marks show", \.markSource, LimitSource.allCases, limitSourceName)
                picker("At the limit", \.markBlocked, BlockedMark.allCases) {
                    switch $0 { case .solid: "Solid red"; case .hollow: "Hollow red"; case .slash: "Red with a slash" }
                }
                picker("Mark the number's account", \.markFollowed, FollowedMark.allCases) {
                    switch $0 { case .none: "No"; case .underline: "Underline"; case .outline: "Ring"; case .larger: "Slightly larger" }
                }
                Toggle("Extra space between providers", isOn: bind(\.markProviderGap))
            }

            Section("Popover cards") {
                stepper("Popover width", \.popoverWidth, 340...560, step: 10, unit: " pt")
                stepper("Space between cards", \.cardGap, 0...14, unit: " pt")
                stepper("Card padding", \.cardPadding, 2...14, unit: " pt")
                stepper("Corner radius", \.cardRadius, 0...16, unit: " pt")
                stepper("Name column", \.nameWidth, 70...150, step: 2, unit: " pt")
                Toggle("Provider stripe", isOn: bind(\.providerStripe))
                Toggle("Provider logo", isOn: bind(\.providerLogo))
                picker("Order", \.order, CardOrder.allCases) {
                    switch $0 { case .listed: "As listed"; case .mostRoom: "Most room first"; case .blockedLast: "Blocked last" }
                }
                Toggle("Dim accounts at the limit", isOn: bind(\.dimBlocked))
            }

            Section("Bars") {
                stepper("Thickness", \.barThickness, 2...10, unit: " pt")
                picker("Style", \.barStyle, BarStyle.allCases) {
                    switch $0 { case .rounded: "Rounded"; case .square: "Square ends"; case .segmented: "10 segments"; case .outlined: "Outlined track" }
                }
                picker("Colour", \.barColor, BarColor.allCases) {
                    switch $0 { case .mono: "Grey, colour from warning"; case .traffic: "Green, orange, red"; case .gradient: "Smooth green to red" }
                }
                Toggle("5h, 7d and F labels", isOn: bind(\.barLabels))
                stepper("Percent size", \.percentSize, 10...15, unit: " pt")
            }

            Section("Reset times") {
                picker("Show", \.resetPlacement, ResetPlacement.allCases) {
                    switch $0 {
                    case .underBar: "Under each bar"; case .inline: "After the percent"; case .oneLine: "One line under the card"
                    case .onHover: "Under each bar, on hover"; case .hidden: "Only in the details"
                    }
                }
                picker("Format", \.resetFormat, ResetFormat.allCases) {
                    switch $0 {
                    case .smart: "5h as countdown, weeks as day and time"; case .relative: "Countdown"; case .clock: "Day and time"
                    case .both: "Countdown and time"
                    }
                }
                picker("Prefix", \.resetPrefix, ResetPrefix.allCases) {
                    switch $0 { case .none: "None"; case .resets: "\"resets\""; case .arrow: "↻" }
                }
                stepper("Text size", \.captionSize, 9...12, unit: " pt")
                picker("Colour", \.captionColor, CaptionColor.allCases) {
                    switch $0 { case .tertiary: "Faint, tinted near the limit"; case .muted: "Grey, tinted near the limit"; case .plain: "Grey, never tinted" }
                }
            }

            Section {
                stepper("Warning from", \.warnFrom, 50...95, step: 5, unit: "%")
                stepper("At the limit from", \.blockedAt, 90...100, unit: "%")
                Toggle("Warning signs in the popover", isOn: bind(\.popoverGlyph))
            } header: {
                Text("Warning level")
            } footer: {
                Text("Colours only. When alerts go out is set in Alerts.").formFooter()
            }

            Section("Card details") {
                picker("Chevron", \.chevron, ChevronMode.allCases) {
                    switch $0 { case .always: "Always"; case .onHover: "On hover"; case .none: "Hidden (the card still opens)" }
                }
                Toggle("One open card at a time", isOn: bind(\.expandOne))
                Toggle("Account email", isOn: bind(\.detailEmail))
                Toggle("Each limit with its bar", isOn: bind(\.detailLimits))
                Toggle("Full reset date", isOn: bind(\.detailResetDate))
                Toggle("\"Full in ~ at this pace\"", isOn: bind(\.detailPace))
                Toggle("History graphs", isOn: bind(\.detailSparklines))
                Toggle("Extra usage", isOn: bind(\.detailExtraUsage))
            }

            Section {
                Button("Restore Defaults") { store.settings.look = Look(); store.save() }
                    .disabled(store.settings.look == Look())
            }
        }
        .formStyle(.grouped)
    }

    private func limitSourceName(_ source: LimitSource) -> String {
        switch source {
        case .higher: "Session or week, higher"
        case .session: "Session"
        case .week: "Week"
        case .all: "Highest of all limits"
        }
    }

    private func bind<T>(_ keyPath: WritableKeyPath<Look, T>) -> Binding<T> {
        Binding(get: { store.settings.look[keyPath: keyPath] },
                set: { store.settings.look[keyPath: keyPath] = $0; store.save() })
    }

    private func picker<T: Hashable>(_ title: String, _ keyPath: WritableKeyPath<Look, T>, _ cases: [T],
                                     _ name: @escaping (T) -> String) -> some View {
        Picker(title, selection: bind(keyPath)) {
            ForEach(cases, id: \.self) { Text(name($0)).tag($0) }
        }
    }

    private func stepper(_ title: String, _ keyPath: WritableKeyPath<Look, Int>, _ range: ClosedRange<Int>,
                         step: Int = 1, unit: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                Text("\(store.settings.look[keyPath: keyPath])\(unit)").monospacedDigit()
                Stepper(title, value: bind(keyPath), in: range, step: step).labelsHidden()
            }
        }
    }
}

/// The menu-bar item as it looks now, on a menu-bar-coloured strip.
@MainActor
struct MenuBarPreview: View {
    var body: some View {
        let store = AppStore.shared
        let model = store.menuBarModel
        HStack(spacing: 4) {
            if let image = UsageMarks.image(model, look: store.settings.look) { Image(nsImage: image) }
            Text(model.text.isEmpty && model.marks.isEmpty ? "(nothing to show yet)" : model.text)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(UsageMarks.spoken(model, look: store.settings.look))
    }
}
