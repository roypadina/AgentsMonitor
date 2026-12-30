import SwiftUI
import AgentsMonitorKit
import PadinaDesignSystem

// The popover's account cards (redesign 1.23, "classic cards"): per account a card with a provider stripe, the name
// column and three small labelled bars (5h, 7d, F) with the reset time under each; a click expands the card in place.
// Every size, colour and part is a Settings › Appearance choice (Look); the defaults are Roy's tuned values.

/// A bar's filled colour (Look.barColor): monochrome until warn, green/amber/coral, or green-to-red.
@MainActor
func barFill(_ heat: Heat, percent: Int) -> Color {
    switch AppStore.shared.settings.look.barColor {
    case .gradient:
        return Color(hue: 0.33 * (1 - min(max(Double(percent) / 100, 0), 1)), saturation: 0.75, brightness: 0.8)
    case .traffic:
        return heat == .calm ? AppLook.theme.tone(.ready).circle : heat.bar
    case .mono:
        return heat.bar
    }
}

/// A thin bar in the Look's style: rounded, square, 10 segments, or an outlined (hairline) track.
@MainActor
struct UsageBar: View {
    let percent: Int
    let heat: Heat
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let look = AppStore.shared.settings.look
        let fill = barFill(heat, percent: percent)
        let fraction = CGFloat(min(max(percent, 0), 100)) / 100
        Group {
            switch look.barStyle {
            case .segmented:
                HStack(spacing: 1.5) {
                    ForEach(0..<10, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 1)
                            .fill(i < Int((Double(percent) / 10).rounded()) ? fill : AppLook.theme.ink.opacity(0.12))
                    }
                }
            case .square:
                track(Rectangle(), fill: fill, fraction: fraction, outlined: false)
            case .rounded:
                track(Capsule(), fill: fill, fraction: fraction, outlined: false)
            case .outlined:
                track(Capsule(), fill: fill, fraction: fraction, outlined: true)
            }
        }
        .frame(height: CGFloat(look.barThickness))
        .accessibilityHidden(true)
    }

    private func track<S: InsettableShape>(_ shape: S, fill: Color, fraction: CGFloat, outlined: Bool) -> some View {
        shape.fill(outlined ? Color.clear : AppLook.theme.ink.opacity(0.12))
            .overlay {
                if outlined || contrast == .increased {
                    shape.strokeBorder(AppLook.theme.ink.opacity(contrast == .increased ? 0.5 : 0.28), lineWidth: 0.75)
                }
            }
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    // A used limit never looks empty: at least a dot of fill.
                    shape.fill(fill).frame(width: fraction == 0 ? 0 : max(geo.size.height, geo.size.width * fraction))
                }
            }
            .clipShape(shape)
    }
}

/// The three bar slots: session, week (or month, on a plan that has only that), and the fullest per-model week. Other limits (Codex code review) show expanded.
extension UsageSnapshot {
    var cardSlots: [LimitInfo?] {
        [limits.first { ["session", "five_hour"].contains($0.kind) },
         limits.first { ["weekly_all", "seven_day"].contains($0.kind) } ?? limits.first { $0.kind == "monthly" },
         limits.filter { $0.kind == "weekly_scoped" }.max { $0.percent < $1.percent }]
    }
}

// MARK: - Card list

/// The cards in the Look's order and spacing. `expanded` lives in the popover and is cleared when it hides.
@MainActor
struct AccountList: View {
    let accounts: [Account]
    @Binding var expanded: Set<UUID>
    @Binding var span: GraphSpan
    @Binding var extraMonth: Bool
    var onRepaste: (Account) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let store = AppStore.shared

    var body: some View {
        let look = store.settings.look
        let nameWidth = CGFloat(look.nameColumn(widest: accounts.map { AccountCard.identityWidth($0, look: look) }.max() ?? 0))
        VStack(spacing: CGFloat(look.cardGap)) {
            ForEach(ordered(look)) { account in
                AccountCard(account: account, state: store.states[account.id] ?? .idle, expanded: expanded.contains(account.id),
                            nameWidth: nameWidth, span: $span, extraMonth: $extraMonth,
                            onToggle: { toggle(account.id, one: look.expandOne) }, onRepaste: { onRepaste(account) })
            }
        }
    }

    private func toggle(_ id: UUID, one: Bool) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) {
            if one { expanded = expanded.contains(id) ? [] : [id] } else { expanded.formSymmetricDifference([id]) }
        }
    }

    /// As listed, most room first, or blocked last (stable); accounts with no numbers keep their place at the end.
    private func ordered(_ look: Look) -> [Account] {
        func peak(_ account: Account) -> Int? {
            switch store.states[account.id] {
            case .ok(let s), .stale(let s, _): s.limits.map(\.percent).max()
            default: nil
            }
        }
        let indexed = Array(accounts.enumerated())
        switch look.order {
        case .listed:
            return accounts
        case .mostRoom:
            return indexed.sorted { a, b in
                let (pa, pb) = (peak(a.element) ?? 1000, peak(b.element) ?? 1000)
                return pa != pb ? pa < pb : a.offset < b.offset
            }.map(\.element)
        case .blockedLast:
            let blocked = { (a: Account) in (peak(a) ?? 0) >= look.blockedAt }
            return accounts.filter { !blocked($0) } + accounts.filter(blocked)
        }
    }
}

// MARK: - Account card

/// One account: the header row (the card's button) and, expanded, its details below it. The detail is a sibling of
/// the header button, not inside it: nested controls (History span, Day/Month, Paste credentials) do not fire there.
@MainActor
struct AccountCard: View {
    let account: Account
    let state: AccountState
    let expanded: Bool
    /// The same for every card of a list, so that the bars line up.
    let nameWidth: CGFloat
    @Binding var span: GraphSpan
    @Binding var extraMonth: Bool
    var onToggle: () -> Void
    var onRepaste: () -> Void
    @State private var hovering = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The room the name takes with its icons, uncut.
    static func identityWidth(_ account: Account, look: Look) -> Double {
        let system = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let font = system.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 13) } ?? system  // PDType.rowTitle
        return (account.name as NSString).size(withAttributes: [.font: font]).width + 1
            + (look.providerLogo ? 17 : 0) + (account.isLocal ? 22 : 0)
    }

    var body: some View {
        let look = AppStore.shared.settings.look
        let shape = RoundedRectangle(cornerRadius: CGFloat(look.cardRadius), style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) { header(look) }
                .buttonStyle(.plain)
                .accessibilityLabel(spokenLabel)
                .accessibilityValue(expanded ? "expanded" : "collapsed")
                .accessibilityHint(expanded ? "Hides the details" : "Shows the details")
                .overlay(alignment: .trailing) {
                    if isExpired {
                        Button("Sign in again…", action: onRepaste)
                            .pdButton(.tinted, small: true, tip: "Sign in to this account in your browser")
                            .padding(.trailing, popoverInset + 16)
                    }
                }
            if case .stale(let snapshot, _) = state {
                Label("Last known numbers · \(shortCountdown(to: Date(), now: snapshot.fetchedAt)) old", systemImage: "clock")
                    .font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
                    .padding(.horizontal, popoverInset).padding(.top, 4)
            }
            if look.resetPlacement == .oneLine, let line = oneLine(look) {
                Text(line.text)
                    .font(.system(size: CGFloat(look.captionSize)).monospacedDigit())
                    .foregroundStyle(captionStyle(line.heat, look: look))
                    .lineLimit(1)
                    .padding(.leading, popoverInset + nameWidth + 8)
                    .padding(.trailing, popoverInset)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
            }
            if expanded {
                CardDetail(account: account, state: state, span: $span, extraMonth: $extraMonth)
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .padding(.vertical, CGFloat(look.cardPadding))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppLook.theme.surface, in: shape)
        .overlay { shape.strokeBorder(contrast == .increased ? AppLook.theme.ink : AppLook.theme.stroke) }
        .overlay(alignment: .leading) {
            if look.providerStripe {
                Capsule().fill(account.provider.tint).frame(width: 3)
                    .padding(.vertical, CGFloat(look.cardPadding)).padding(.leading, 5)
                    .accessibilityHidden(true)
            }
        }
        .opacity(look.dimBlocked && isBlocked(look) ? 0.55 : 1)
        .onHover { hovering = $0 }
    }

    private func header(_ look: Look) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if look.providerLogo { ProviderGlyph(provider: account.provider, size: 12) }
                    Text(account.name).font(PDType.rowTitle).lineLimit(1).truncationMode(.middle)  // the end often tells two names apart
                    if account.isLocal {
                        Image(systemName: "laptopcomputer").font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
                            .accessibilityLabel("Local account")
                    }
                }
                .frame(minHeight: 16)
                if let coverage {
                    Text(coverage).font(PDType.font(CGFloat(look.captionSize), .medium)).foregroundStyle(captionStyle(.calm, look: look, contrast: contrast))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(width: nameWidth, alignment: .leading)
            if let note = statusNote {
                HStack(spacing: 5) {
                    if let symbol = note.symbol { Image(systemName: symbol).foregroundStyle(note.color) }
                    Text(note.tooltip ?? note.text).foregroundStyle(AppLook.theme.secondaryInk).lineLimit(2)
                }
                .font(PDType.small)
                .frame(maxWidth: .infinity, alignment: .leading)
                if isExpired { Color.clear.frame(width: 110, height: 1) }  // room for the Paste link on top
            } else if let snapshot {
                let slots = snapshot.cardSlots
                ForEach(0..<3, id: \.self) { slot in
                    LimitChip(limit: slots[slot], slot: slot, tag: slots[slot]?.shortTag ?? ["5h", "7d", "F"][slot],
                              hovering: hovering, dash: account.provider == .claude)
                        .frame(maxWidth: .infinity)
                }
            }
            if look.chevron != .none {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppLook.theme.secondaryInk)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .opacity(look.chevron == .always || hovering || expanded ? 1 : 0)
                    .frame(width: 10, height: 16)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, popoverInset)
        .contentShape(Rectangle())
    }

    private var snapshot: UsageSnapshot? {
        switch state {
        case .ok(let s), .stale(let s, _): s
        default: nil
        }
    }

    /// What the numbers cover, under the name: one shared pool shows once and says who shares it.
    private var coverage: String? {
        switch account.provider {
        case .codex: snapshot?.openAICoverage
        case .gemini: snapshot == nil ? nil : "Antigravity"
        case .claude, .openrouter: nil
        }
    }

    private var isExpired: Bool { Self.offersSignInAgain(account: account, state: state) }

    /// The "Sign in again…" link: an own login that ran out, or a Claude Code login that ran out or has no login
    /// (a setup-token profile; a sign-in turns it into an own login). An own login that is gone or locked comes back only this way.
    nonisolated static func offersSignInAgain(account: Account, state: AccountState) -> Bool {
        if case .needsCredentialsRepaste = state { return true }
        guard account.provider == .claude else { return false }
        switch state {
        case .notLoggedIn: return true
        case .needsReauth: return account.isLocal
        case .keychainDenied: return !account.isLocal
        default: return false
        }
    }

    private func isBlocked(_ look: Look) -> Bool { (snapshot?.blockingPercent ?? 0) >= look.blockedAt }

    /// The status of an account with no numbers (login expired, error, not signed in…) in place of the bars.
    private var statusNote: CompactNote? { snapshot == nil ? compactNote(account: account, state: state) : nil }

    /// Look.resetPlacement = one line: the fullest limit and its reset, under the card.
    private func oneLine(_ look: Look) -> (text: String, heat: Heat)? {
        guard let worst = snapshot?.cardSlots.compactMap({ $0 }).max(by: { $0.percent < $1.percent }) else { return nil }
        let reset = worst.resetsAt.map { " · resets in \(dayCountdown(to: $0)) (\(clockTime($0)))" } ?? " · not started"
        return ("\(worst.label) \(worst.percent)%" + reset, Heat(worst))
    }

    /// "Work, Claude, local, Session 0%, not started, Week 100%, limit reached, resets Wed 21:00" (state never colour alone).
    private var spokenLabel: String {
        var parts = [account.name, account.provider.displayName]
        if account.isLocal { parts.append("local") }
        if let coverage { parts.append("covers " + coverage) }
        if let note = statusNote {
            parts.append(note.tooltip ?? note.text)
        } else if let snapshot {
            for (slot, limit) in snapshot.cardSlots.enumerated() {
                guard let limit else { continue }
                parts.append([limit.label.replacingOccurrences(of: " · ", with: " ") + " \(limit.percent)%", Heat(limit).spoken,
                              limit.resetsAt == nil ? "not started" : "resets " + resetCaption(limit, slot: slot, look: Look())]
                    .compactMap { $0 }.joined(separator: ", "))
            }
        }
        return parts.joined(separator: ", ")
    }
}

/// Caption colour (Look.captionColor): tertiary or secondary, tinted at warn and block unless "never tinted".
/// Tertiary is as faint as it can be at 4.5:1 on a card; Increase Contrast lifts it to secondary.
@MainActor
func captionStyle(_ heat: Heat, look: Look, contrast: ColorSchemeContrast = .standard) -> AnyShapeStyle {
    if heat != .calm && look.captionColor != .plain { return AnyShapeStyle(heat.ink) }
    return look.captionColor == .tertiary && contrast != .increased ? AnyShapeStyle(AppLook.theme.secondaryInk.opacity(0.87)) : AnyShapeStyle(AppLook.theme.secondaryInk)
}

// MARK: - Limit chip

/// "5h ▬▬▭ 16%" with "1h 39m" under the bar (or inline, on hover, or not at all). nil limit = this account has no
/// such limit: "—" on a Claude account, nothing on the others, whose plans come with different windows.
@MainActor
struct LimitChip: View {
    let limit: LimitInfo?
    let slot: Int
    let tag: String
    var hovering = false
    var dash = true
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let look = AppStore.shared.settings.look
        let labelWidth: CGFloat = look.barLabels ? 14 : 0
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if look.barLabels, limit != nil || dash {
                    Text(tag).font(.system(size: 11)).foregroundStyle(AppLook.theme.secondaryInk).fixedSize().frame(minWidth: labelWidth, alignment: .leading)
                }
                if let limit {
                    let heat = Heat(limit)
                    UsageBar(percent: limit.percent, heat: heat).frame(minWidth: 14)
                    HStack(spacing: 2) {
                        if let symbol = heat.symbol { Image(systemName: symbol).font(.system(size: CGFloat(look.percentSize) - 2, weight: .bold)) }
                        Text("\(limit.percent)%")
                            .font(PDType.font(CGFloat(look.percentSize), heat == .calm ? .semibold : .bold).monospacedDigit())
                    }
                    .foregroundStyle(heat.ink)
                    .lineLimit(1)
                    .fixedSize()
                    if look.resetPlacement == .inline {
                        caption(limit, heat: heat, look: look).fixedSize()
                    }
                } else {
                    Spacer(minLength: 0)
                    Text(dash ? "—" : " ").font(.system(size: CGFloat(look.percentSize))).foregroundStyle(AppLook.theme.secondaryInk)
                }
            }
            .frame(minHeight: 16)
            if let limit, look.resetPlacement == .underBar || look.resetPlacement == .onHover {
                caption(limit, heat: Heat(limit), look: look)
                    .padding(.leading, look.barLabels ? labelWidth + 5 : 0)
                    .opacity(look.resetPlacement == .onHover && !hovering ? 0 : 1)
            }
        }
        .accessibilityHidden(true)  // the card's label says it all
    }

    private func caption(_ limit: LimitInfo, heat: Heat, look: Look) -> some View {
        Text(resetCaption(limit, slot: slot, look: look))
            .font(PDType.font(CGFloat(look.captionSize), heat == .blocked ? .semibold : .medium).monospacedDigit())
            .foregroundStyle(captionStyle(heat, look: look, contrast: contrast))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

// MARK: - Expanded detail

/// Below the header when the card is expanded: email, every limit with its bar, reset date and pace, the History
/// sparklines, extra usage with its spend graph, and any claude.ai limit resets left. A status with no numbers shows
/// only the status (and Paste credentials). Each part is a Settings › Appearance choice.
@MainActor
struct CardDetail: View {
    let account: Account
    let state: AccountState
    @Binding var span: GraphSpan
    @Binding var extraMonth: Bool
    private let store = AppStore.shared

    var body: some View {
        let look = store.settings.look
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(AppLook.theme.stroke).frame(height: 1).padding(.horizontal, popoverInset).padding(.top, 8).padding(.bottom, 4)
            if look.detailEmail, let email = store.accountEmails[account.id], email != account.name {
                Text(email).font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, popoverInset).padding(.bottom, 4)
            }
            switch state {
            case .ok(let snapshot):
                numbers(snapshot, look: look)
            case .stale(let snapshot, let error):
                // Why the numbers are old, in words (the header only says how old).
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
                    .padding(.horizontal, popoverInset).padding(.bottom, 4)
                numbers(snapshot, look: look)
            default:
                status
            }
        }
    }

    @ViewBuilder
    private func numbers(_ snapshot: UsageSnapshot, look: Look) -> some View {
        if look.detailLimits {
            ForEach(Array(snapshot.limits.enumerated()), id: \.element.id) { index, limit in
                LimitBlock(limit: limit, index: index,
                           full: look.detailPace ? projectedFull(store.points(for: account.id, label: limit.label), limit: limit) : nil,
                           showDate: look.detailResetDate)
            }
        }
        if look.detailSparklines {
            if look.detailLimits { PopoverDivider() }
            history(snapshot)
        }
        if account.provider == .codex, let credits = snapshot.creditsLeft {
            PopoverDivider()
            HStack {
                Text("Credits left").font(PDType.font(11, .bold)).foregroundStyle(AppLook.theme.secondaryInk)
                Spacer()
                Text(credits).font(PDType.small.monospacedDigit()).foregroundStyle(AppLook.theme.secondaryInk)
            }
            .padding(.horizontal, popoverInset)
            .frame(minHeight: popoverRowHeight)
            .accessibilityElement(children: .combine)
        }
        if look.detailExtraUsage && account.provider == .claude {
            PopoverDivider()
            ExtraUsageSection(spend: snapshot.spend, samples: store.history[account.id] ?? [], month: $extraMonth)
        }
        if !snapshot.resets.isEmpty {
            PopoverDivider()
            LimitResetsBlock(resets: snapshot.resets, provider: account.provider)
        }
        let notes = snapshot.notes + (account.provider == .codex ? snapshot.openAINotes() : account.provider == .gemini ? UsageSnapshot.geminiNotes : [])
        if !notes.isEmpty {
            PopoverDivider()
            VStack(alignment: .leading, spacing: 4) {
                ForEach(notes, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
            }
            .font(PDType.small)
            .foregroundStyle(AppLook.theme.secondaryInk)
            .padding(.horizontal, popoverInset)
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func history(_ snapshot: UsageSnapshot) -> some View {
        let since = Date().addingTimeInterval(-span.seconds)
        let samples = store.history[account.id] ?? []
        HStack {
            Text("History").font(PDType.font(11, .bold)).foregroundStyle(AppLook.theme.secondaryInk)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Picker("History span", selection: $span) {
                ForEach(GraphSpan.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, popoverInset)
        .frame(minHeight: popoverRowHeight)
        let tagWidth: CGFloat = snapshot.limits.contains { $0.shortTag.count > 3 } ? 32 : 18
        ForEach(Array(snapshot.limits.enumerated()), id: \.element.id) { index, limit in
            let heat = Heat(limit)
            LimitGraphRow(label: limit.shortTag, labelWidth: tagWidth, value: "\(limit.percent)%",
                          color: heat == .calm ? .secondary : heat.ink,
                          points: samples.compactMap { s in s.p[limit.label].map { (s.date, Double($0)) } },
                          since: since, index: index)
                .accessibilityLabel("\(limit.label), \(span.spoken), now \(limit.percent)%")
                .padding(.horizontal, popoverInset)
        }
    }

    @ViewBuilder
    private var status: some View {
        if let note = compactNote(account: account, state: state) {
            VStack(alignment: .leading, spacing: 8) {
                // Only the symbol is tinted: orange/red text is under 4.5:1 on the light popover (CLR-5).
                Label {
                    Text(note.tooltip ?? note.text).foregroundStyle(AppLook.theme.ink)
                } icon: {
                    Image(systemName: note.symbol ?? "info.circle").foregroundStyle(note.color)
                }
                .font(PDType.font(13))  // Paste credentials… is on the header row already
            }
            .padding(.horizontal, popoverInset)
            .padding(.vertical, 6)
        }
    }
}

/// Limit resets still left on the account ("1 left · use by Mar 9, 2027" over the provider's label). Using one stays in
/// Claude Code or ChatGPT (no button, no redeem call): the hint shows only while one is usable now.
struct LimitResetsBlock: View {
    let resets: [LimitReset]
    var provider: Provider = .claude

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Limit resets").font(PDType.font(11, .bold)).foregroundStyle(AppLook.theme.secondaryInk)
                .accessibilityAddTraits(.isHeader)
            ForEach(resets, id: \.id) { reset in
                VStack(alignment: .leading, spacing: 1) {
                    Text(line(reset)).font(PDType.small.monospacedDigit())
                    Text(reset.label).font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk).lineLimit(2)
                }
                .accessibilityElement(children: .combine)
            }
            // Roy, 2026-12-14: a hint only (same text as ASH), and only while a reset can be used now and has not expired.
            if resets.contains(where: { $0.usableNow && ($0.expiresAt.map { $0 > Date() } ?? true) }) {
                Text(provider == .claude ? "Run /limit-reset in Claude Code on this profile" : "Use one in ChatGPT: Settings › Usage").font(PDType.small).foregroundStyle(AppLook.theme.secondaryInk)
            }
        }
        .padding(.horizontal, popoverInset)
        .padding(.vertical, 4)
    }

    private func line(_ reset: LimitReset) -> String {
        var parts = ["\(reset.left) left"]
        if let at = reset.expiresAt { parts.append("use by " + at.formatted(date: .abbreviated, time: .omitted)) }
        if !reset.usableNow { parts.append(provider == .claude ? "paused" : "not usable now") }
        return parts.joined(separator: " · ")
    }
}
