import AppKit
import PadinaDesignSystem
import SwiftUI
import XCTest
@testable import render

@MainActor
final class NoticeHistoryRenderTests: XCTestCase {
    func testOffscreenHistoryPictures() async throws {
        guard let root = ProcessInfo.processInfo.environment["RENDER_DIR"] else { return }
        let folder = URL(fileURLWithPath: root, isDirectory: true)
        let name = "history-picture-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let populated = NoticeHistoryPicture.sample(defaults: defaults)
        let empty = MonitorNotices(folder: nil, defaults: defaults)
        let filledFeed = NoticeFeed(history: populated.history)
        let emptyFeed = NoticeFeed(history: empty.history)
        for _ in 0..<100 where filledFeed.loading || emptyFeed.loading { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(filledFeed.loading)
        XCTAssertFalse(emptyFeed.loading)
        XCTAssertEqual(filledFeed.loaded.entries.count, 4)
        filledFeed.openID = filledFeed.loaded.entries.first { $0.steps.contains { $0.what == .phoneSent } }?.id
        XCTAssertNotNil(filledFeed.openID)

        for (name, scheme, appearance) in [("light", ColorScheme.light, NSAppearance.Name.aqua),
                                           ("dark", .dark, .darkAqua)] {
            for (label, feed) in [("window", filledFeed), ("empty", emptyFeed)] {
                let view = NoticeHistoryPicture.page(feed).environment(\.colorScheme, scheme)
                let window = NoticeHistoryWindow(view)
                window.appearance = NSAppearance(named: appearance)
                let file = folder.appendingPathComponent("notification-history-\(label)-\(name).png")
                try await capture(window, to: file)
            }
            let settings = PDPane {
                HistorySettingsGroup(notices: empty, exampleQuestion: .init(days: 2, count: 4))
            }
            let days = folder.appendingPathComponent("notification-history-days-\(name).png")
            try await capture(settings, size: CGSize(width: SettingsWindow.paneWidth, height: 200), scheme: scheme,
                              appearance: appearance, to: days)

            for (label, pages) in [("tour", GuideApp.tour), ("news", GuideApp.news)] {
                let page = try XCTUnwrap(pages.first { $0.id == "notification-history" })
                let model = GuideModel(pages: [page], labels: nil, isNews: label == "news")
                let file = folder.appendingPathComponent("notification-history-\(label)-\(name).png")
                try await capture(GuideView(model: model, close: {}), size: CGSize(width: 560, height: 520), scheme: scheme,
                                  appearance: appearance, to: file)
            }
        }
    }

    private func capture(_ view: some View, size: CGSize, scheme: ColorScheme,
                         appearance: NSAppearance.Name, to url: URL) async throws {
        let window = ActiveWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = NSHostingView(rootView: view.environment(\.pdTheme, AppLook.theme)
            .environment(\.colorScheme, scheme).environment(\.controlActiveState, .key)
            .background(AppLook.theme.window))
        try await capture(window, to: url)
    }

    private func capture(_ window: NSWindow, to url: URL) async throws {
        defer { window.close() }
        let view = try XCTUnwrap(window.contentView)
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        view.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2),
                                                    pixelsHigh: Int(view.bounds.height * 2), bitsPerSample: 8,
                                                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        image.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: image)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: url)
    }
}
