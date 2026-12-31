import SwiftUI

@MainActor enum Updates {
    static func check() {}
    static let isPresenting = false

    #if DEMO
    static var settings: some View { EmptyView() }
    static var example: some View { EmptyView() }
    #else
    static var settings: some View { example }
    static var example: some View { UpdateSettingsRows.example }
    #endif
}

#if !DEMO
extension UpdateSettingsRows {
    static var example: some View {
        UpdateSettingsRows(choice: .constant(.quiet), quietPopUp: .constant(false), automaticInstall: false,
                           version: "2.0", canCheck: true, showWhatsNew: {}, check: {})
    }
}
#endif
