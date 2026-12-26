import AppKit
import PadinaDesignSystem
import SwiftUI

/// Names the app on the pop-ups it draws itself (Meter, the group), as the package does on the others: its icon and name, top left.
struct PopupSourceTag: View {
    static let name = "Agents Monitor"

    var body: some View {
        HStack(spacing: 5) {
            Image(nsImage: PDApp.icon ?? NSApplication.shared.applicationIconImage).resizable().interpolation(.high)
                .frame(width: 15, height: 15)
            Text(Self.name).font(PDType.font(11, .semibold)).foregroundStyle(AppLook.theme.secondaryInk).fixedSize()
        }
        .accessibilityHidden(true)  // the pop-up's own label starts with the app name
    }
}
