import XCTest
@testable import AgentsMonitorKit

/// A store in a new made-up home. `AppStore()` would be the real app's: its settings, history and Keychain.
@MainActor
func madeUpStore() -> AppStore {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("am-store-" + UUID().uuidString)
    try! FileManager.default.createDirectory(at: root.appendingPathComponent("home"), withIntermediateDirectories: true)
    XCTestCase.madeUpHomes.append(root)
    return AppStore(place: try! CommandPlace.resolve(environment: ["AGENTSMONITOR_HOME": root.path], requireMadeUp: true))
}

@MainActor
private final class HomeSweeper: NSObject, XCTestObservation {
    static let shared = HomeSweeper()
    nonisolated func testBundleDidFinish(_ testBundle: Bundle) {
        MainActor.assumeIsolated { for home in XCTestCase.madeUpHomes { try? FileManager.default.removeItem(at: home) } }
    }
}

extension XCTestCase {
    @MainActor fileprivate static var madeUpHomes: [URL] = [] {
        didSet { if oldValue.isEmpty { XCTestObservationCenter.shared.addTestObserver(HomeSweeper.shared) } }
    }
}
