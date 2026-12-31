import AppKit
import PadinaDesignSystem
import SwiftUI
import XCTest
@testable import render
import AgentsMonitorKit

@MainActor
final class UpdateRenderTests: XCTestCase {
    func testOffscreenRenders() throws {
        guard let folder = ProcessInfo.processInfo.environment["RENDER_KIT"] else { return }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let originalName = PDApp.name
        let originalIcon = PDApp.icon
        PDApp.name = "Agents Monitor"
        defer { PDApp.name = originalName; PDApp.icon = originalIcon }
        for (look, appearance, scheme) in [("light", NSAppearance.Name.aqua, ColorScheme.light),
                                           ("dark", .darkAqua, .dark)] {
                let sample = AgentsMonitorKit.Alert(accountId: UUID(), accountName: "Sample", key: "session|",
                                              title: "Sample — Session", body: "88% used", level: .warning,
                                              gauge: AlertGauge(percent: 88, threshold: 80, resetsAt: nil))
                let alert = ToastContent(alert: sample, onSnooze: { _ in })
                try capture(alert, width: PopupStyle.meterSize.width + 48, height: alert.panelSize.height + 40,
                            appearance: appearance, scheme: scheme,
                            to: directory.appendingPathComponent("alert-\(look).png"))
            for count in [1, 7] {
                let card = makeUpdateCard(name: "Agents Monitor", icon: nil, version: "2.7.0", count: count, automaticInstall: false,
                                          showWhatsNew: {}, openReleaseNotes: {}, snooze: { _ in })
                let view = PDNoticeView(card, style: .island, onDismiss: {})
                try capture(view, width: PDNoticeStyle.island.windowSize.width, height: 156,
                            appearance: appearance, scheme: scheme,
                            to: directory.appendingPathComponent("update-popup-\(count)-\(look).png"))
            }

            let choices: [(String, UpdateChoice, Bool, String?)] = [
                ("right-away", .rightAway, false, nil), ("weekly", .weekly, true, nil),
                ("never", .never, false, nil),
                ("version-ready", .weekly, false, "2.7.0")
            ]
            for (label, choice, automatic, version) in choices {
                let view = UpdateSettingsRows(checks: .constant(true), choice: .constant(choice),
                                              automaticInstall: automatic, version: version, canCheck: true,
                                              showWhatsNew: {}, openReleaseNotes: {}, check: {}).padding(20)
                try capture(view, width: 520, height: nil, appearance: appearance, scheme: scheme,
                            to: directory.appendingPathComponent("settings-\(label)-\(look).png"))
            }
        }
    }

    private func capture(_ view: some View, width: CGFloat, height: CGFloat?, appearance: NSAppearance.Name,
                         scheme: ColorScheme, to url: URL) throws {
        let theme = AppLook.theme
        let host = NSHostingView(rootView: view.frame(width: width, height: height, alignment: .top)
            .environment(\.pdTheme, theme).environment(\.colorScheme, scheme).environment(\.controlActiveState, .key).background(theme.window))
        let window = NSWindow(contentRect: NSRect(x: -16_000, y: -16_000, width: width, height: height ?? 200),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.setContentSize(NSSize(width: width, height: height ?? ceil(host.fittingSize.height)))
        host.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: url)
        window.close()
    }
}
