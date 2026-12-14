// The renderer has no status item: AccessoryWindows.show closes the popover through this (StatusMenu.swift in the app).
@MainActor enum StatusMenu { static func closePopover() {} }
