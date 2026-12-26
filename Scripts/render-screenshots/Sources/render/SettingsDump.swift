import AppKit
import SwiftUI
import AgentsMonitorKit

/// `render settingsdump <file>`: uses every switch, checkbox, pop-up, stepper and field of every Settings page once, in windows that are never shown, and
/// writes what each one changed in the stored values. The same file from two versions = every setting still saves the same. Invented data; the stored
/// values are this renderer's own (its own defaults domain), no Keychain, no network.
@MainActor func dumpSettings(to file: String) {
    RenderHooks.still = true  // no Keychain, no login item
    NSApp.setActivationPolicy(.prohibited)
    let defaults = UserDefaults.standard, store = AppStore.shared
    for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("AgentsMonitor.") || key == "usageDataEnabled" { defaults.removeObject(forKey: key) }
    store.isRefreshing = true  // a new poll interval must not start a poll
    UsageData.endpoint = { "http://127.0.0.1:8787" }
    func id(_ n: Int) -> UUID { UUID(uuidString: "00000000-0000-0000-0000-00000000000\(n)")! }
    store.accounts = [Account(id: id(1), name: "work@example.com", kind: .local(configDirPath: "/Users/example/.claude"), provider: .claude),
                      Account(id: id(2), name: "side@example.com", kind: .remote, provider: .claude)]
    let usages = ["website", "research", "my-laptop"].map {
        OpenRouterKeyUsage(id: "hash-\($0)", name: $0, label: "sk-or-v1-abc...abc", limit: nil, limitRemaining: nil, limitReset: nil, usage: 3, usageDaily: 1, usageWeekly: 2, usageMonthly: 3, error: nil)
    }
    store.settings.openRouter.managementKeyConfigured = true
    store.openRouterKeys = usages.enumerated().map { OpenRouterKeyConfig(id: $1.id, source: $0 == 2 ? .pasted : .managed, placement: .more, lastName: $1.name, lastLabel: $1.label) }
    store.openRouterState = .ok(OpenRouterSnapshot(keys: usages, balance: OpenRouterBalance(totalCredits: 100, totalUsage: 57)))
    var rule = SpendRule(scope: .allKeys, window: .utcWeek, threshold: 20)
    rule.id = id(3)
    store.spendRules = [rule]
    store.spendGroups = [SpendGroup(id: id(4), name: "Night jobs", members: [])]
    store.save()

    /// Everything stored, as path → value.
    func stored() -> [String: String] {
        var out: [String: String] = [:]
        func flat(_ value: Any, _ path: String) {
            if let d = value as? [String: Any] { for (k, v) in d { flat(v, path + "." + k) } }
            else if let a = value as? [Any] { for (i, v) in a.enumerated() { flat(v, path + "[\(i)]") } }
            else { out[path] = "\(value)" }
        }
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix("AgentsMonitor.") || key == "usageDataEnabled" {
            if let data = value as? Data, let json = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) { flat(json, key) } else { flat(value, key) }
        }
        return out
    }
    var lines = ["start"] + stored().map { "  \($0) = \($1)" }.sorted()
    func wait() { RunLoop.main.run(until: Date().addingTimeInterval(0.06)) }

    let pages: [(String, AnyView)] = [
        ("Accounts", AnyView(AccountsTab())), ("OpenRouter", AnyView(OpenRouterTab())), ("Anthropic API", AnyView(AnthropicTab())), ("API Keys", AnyView(APIKeysTab())),
        ("Alerts", AnyView(AlertsTab())),
        ("Alert Style", AnyView(AlertStyleForm(settings: Binding(get: { store.settings }, set: { store.settings = $0; store.save() }), preview: { _, _, _ in }))),  // no real toast
        ("Appearance", AnyView(AppearanceTab())), ("General", AnyView(GeneralTab())), ("About", AnyView(AboutTab())),
    ]
    for (name, page) in pages {
        lines.append("== \(name)")
        let size = CGSize(width: 660, height: name == "API Keys" ? 900 : 2600)
        let host = NSHostingView(rootView: page.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        func controls() -> [NSControl] {
            func all(_ view: NSView) -> [NSControl] { view.subviews.flatMap { all($0) + [$0 as? NSControl].compactMap { $0 } } }
            let useful = all(host).filter { ($0 is NSSwitch || $0 is NSPopUpButton || $0 is NSStepper || ($0 as? NSTextField)?.isEditable == true || [.checkBox, .radioButton].contains(($0 as? NSButton)?.cell?.accessibilityRole())) && !$0.isHiddenOrHasHiddenAncestor }
            return useful.sorted { a, b in
                let p = a.convert(a.bounds, to: nil), q = b.convert(b.bounds, to: nil)
                return abs(p.midY - q.midY) > 6 ? p.midY > q.midY : p.minX < q.minX
            }
        }
        func changed(_ what: String, _ use: () -> Void) {
            let before = stored()
            use(); wait()
            let after = stored()
            let keys = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }.sorted()
            lines.append("  \(what): " + (keys.isEmpty ? "nothing" : keys.map { "\($0) \(before[$0] ?? "-") > \(after[$0] ?? "-")" }.joined(separator: ", ")))
        }
        for index in controls().indices {
            let now = controls()
            guard index < now.count else { break }
            let control = now[index]
            switch control {
            case _ where !control.isEnabled: lines.append("  disabled")
            case let menu as NSPopUpButton where menu.pullsDown && !NSStringFromClass(type(of: menu)).contains("PickerCurrentValueLabel"):
                lines.append("  a menu of actions")  // never used here: its items open sheets and file dialogs
            case let menu as NSPopUpButton:
                // SwiftUI fills the menu when it is about to open; it is not opened here.
                let fill = NSSelectorFromString("popUpButtonCell:willShowMenu:")
                if let delegate = menu.menu?.delegate as? NSObject, delegate.responds(to: fill) { _ = delegate.perform(fill, with: menu.cell, with: menu.menu) }
                let first = menu.indexOfSelectedItem
                lines.append("  menu of \(menu.itemArray.filter { !$0.isSeparatorItem }.map(\.title))")
                for item in menu.itemArray.indices where item != first && !menu.itemArray[item].isSeparatorItem {
                    changed("menu \(menu.itemTitle(at: item))") { menu.menu?.performActionForItem(at: item) }
                }
                if first >= 0 { menu.menu?.performActionForItem(at: first); wait() }
            case is NSSwitch:
                changed("switch") { control.performClick(nil) }
                changed("switch back") { control.performClick(nil) }
            case let button as NSButton:
                func click() {  // told to the view that holds it: the pointer stays where it is
                    var holder: NSView = button
                    while let up = holder.superview, !NSStringFromClass(type(of: holder)).contains("HostingView") { holder = up }
                    let at = button.convert(CGPoint(x: 8, y: button.bounds.midY), to: nil)
                    func event(_ type: NSEvent.EventType) -> NSEvent { NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
                    NSApp.postEvent(event(.leftMouseUp), atStart: true)  // ends a tracking loop, should a view start one
                    holder.mouseDown(with: event(.leftMouseDown)); wait()
                    holder.mouseUp(with: event(.leftMouseUp))
                }
                changed("box") { click() }
                changed("box back") { click() }
            case let stepper as NSStepper:
                changed("up") { stepper.doubleValue += stepper.increment; stepper.sendAction(stepper.action, to: stepper.target) }
                changed("down") { stepper.doubleValue -= stepper.increment; stepper.sendAction(stepper.action, to: stepper.target) }
            case let field as NSTextField where !(field is NSSecureTextField):
                let old = field.stringValue
                func type(_ text: String) {
                    window.makeFirstResponder(field)
                    (field.currentEditor() as? NSTextView)?.selectAll(nil)
                    (field.currentEditor() as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
                }
                changed("field \(old)") { type("typed") }
                changed("field back") { type(old) }
                window.makeFirstResponder(nil)
            default: lines.append("  secret field")
            }
        }
        window.contentView = nil
    }
    let end = stored()
    lines += ["end"] + end.map { "  \($0) = \($1)" }.sorted()
    // What was stored loads again: a fresh decode is the same value.
    let loaded = defaults.data(forKey: "AgentsMonitor.settings").flatMap { try? JSONDecoder().decode(AgentsMonitorKit.Settings.self, from: $0) }
    lines.append("loads: \(loaded == store.settings)")
    try! (lines.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8)
    print("\(lines.count) lines in \(file)")
}
