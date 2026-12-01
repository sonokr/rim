import AppKit
import Darwin

final class SkyLight: MenuBarSystem {
    typealias MainConnection = @convention(c) () -> Int32
    typealias GetAutohide = @convention(c) (Int32, UnsafeMutablePointer<Int32>) -> Int32
    typealias SetAutohide = @convention(c) (Int32, Bool) -> Int32
    typealias GetOverride = @convention(c) (Int32, UInt32) -> Bool
    typealias SetOverride = @convention(c) (Int32, UInt32, Bool) -> Int32
    private let handle: UnsafeMutableRawPointer
    private let connection: Int32
    private let getAutohide: GetAutohide
    private let setGlobal: SetAutohide
    private let getOverride: GetOverride
    private let setOverride: SetOverride

    init() throws {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW) else {
            throw RimError.message("Menu bar control is not available on this version of macOS.")
        }
        func symbol<T>(_ name: String, _ type: T.Type) throws -> T {
            guard let pointer = dlsym(handle, name) else {
                throw RimError.message("A required macOS function is unavailable: \(name)")
            }
            return unsafeBitCast(pointer, to: type)
        }
        do {
            let main = try symbol("SLSMainConnectionID", MainConnection.self)
            getAutohide = try symbol("SLSGetMenuBarAutohideEnabled", GetAutohide.self)
            setGlobal = try symbol("CGSSetMenuBarAutohideEnabled", SetAutohide.self)
            getOverride = try symbol("SLSGetMenuBarVisibilityOverrideOnDisplay", GetOverride.self)
            setOverride = try symbol("SLSSetMenuBarVisibilityOverrideOnDisplay", SetOverride.self)
            connection = main()
            self.handle = handle
        } catch { dlclose(handle); throw error }
        guard connection != 0 else { throw RimError.message("Unable to access displays. Run Rim in a logged-in Mac session.") }
    }

    deinit { dlclose(handle) }

    func displays() throws -> [Display] {
        var count: UInt32 = 0
        try check(CGGetActiveDisplayList(0, nil, &count).rawValue, "list displays")
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        try check(CGGetActiveDisplayList(count, &ids, &count).rawValue, "list displays")
        return try ids.prefix(Int(count)).map { id in
            guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else {
                throw RimError.message("Unable to identify display: \(id)")
            }
            let key = CFUUIDCreateString(nil, uuid)! as String
            let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
            return Display(id: id, uuid: key, name: screen?.localizedName ?? "Display \(id)", builtIn: CGDisplayIsBuiltin(id) != 0)
        }
    }

    func autohide() throws -> Bool {
        // Allocate 4 bytes: older implementations use int*, newer ones write Bool.
        var value: Int32 = 0
        try check(getAutohide(connection, &value), "read menu bar auto-hide")
        return value != 0
    }
    func setAutohide(_ enabled: Bool) throws {
        try check(setGlobal(connection, enabled), "change menu bar auto-hide")
        guard try waitUntil({ try autohide() == enabled }) else { throw RimError.message("The menu bar auto-hide change did not take effect.") }
    }
    func visibilityOverride(_ display: Display) throws -> Bool { getOverride(connection, display.id) }
    func setVisibilityOverride(_ enabled: Bool, on display: Display) throws {
        try check(setOverride(connection, display.id, enabled), "change menu bar visibility on \(display.name)")
        guard try waitUntil({ getOverride(connection, display.id) == enabled }) else { throw RimError.message("The menu bar visibility change on \(display.name) did not take effect.") }
    }
    // These calls return before WindowServer publishes the new state.
    private func waitUntil(_ condition: () throws -> Bool) throws -> Bool {
        for _ in 0..<100 {
            if try condition() { return true }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return try condition()
    }
    func preferences() throws -> MenuBarPreferences {
        func read(_ key: String) -> Bool? {
            (CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? NSNumber)?.boolValue
        }
        return MenuBarPreferences(hide: read("_HIHideMenuBar"), visibleInFullscreen: read("AppleMenuBarVisibleInFullscreen"))
    }
    func setPreferences(_ preferences: MenuBarPreferences) throws {
        func write(_ key: String, _ value: Bool?) {
            let object: CFPropertyList? = value.map { $0 ? kCFBooleanTrue! : kCFBooleanFalse! }
            CFPreferencesSetValue(key as CFString, object, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        write("_HIHideMenuBar", preferences.hide)
        write("AppleMenuBarVisibleInFullscreen", preferences.visibleInFullscreen)
        guard CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw RimError.message("Unable to save menu bar preferences.")
        }
    }
    func publishChanges() throws {
        // A per-display override updates WindowServer but does not invalidate
        // NSScreen.visibleFrame in existing apps. Re-publish native work-area
        // metrics via a real preference transition AFTER the overrides settle.
        // Notification-only and runtime-only pulses leave existing apps stale.
        let targetPreferences = try preferences()
        let targetAutohide = try autohide()
        let targetOverrides = try displays().map { ($0, try visibilityOverride($0)) }
        func restoreTargets() throws {
            try setPreferences(targetPreferences)
            try setAutohide(targetAutohide)
            // Changing the native autohide setting clears display overrides.
            // Put every override back before publishing the final geometry.
            for (display, enabled) in targetOverrides {
                try setVisibilityOverride(enabled, on: display)
            }
            postNotifications()
        }
        var transient = targetPreferences
        transient.hide = !targetAutohide
        do {
            try setPreferences(transient)
            try setAutohide(!targetAutohide)
            postNotifications()
            Thread.sleep(forTimeInterval: 0.3)
            try restoreTargets()
        } catch {
            let originalError = error
            // The controller's journal stays intact until publication succeeds.
            // Also make a best effort to undo this transient change immediately.
            do {
                try restoreTargets()
            } catch {
                throw RimError.message("Unable to update or restore the work area: \(originalError.localizedDescription) / \(error.localizedDescription)")
            }
            throw originalError
        }
    }
    private func postNotifications() {
        let center = DistributedNotificationCenter.default()
        for name in ["AppleInterfaceMenuBarHidingChangedNotification", "AppleInterfaceFullScreenMenuBarVisibilityChangedNotification"] {
            center.postNotificationName(Notification.Name(name), object: nil, userInfo: nil, deliverImmediately: true)
        }
    }
    private func check(_ code: Int32, _ operation: String) throws {
        guard code == 0 else { throw RimError.message("Failed to \(operation) (\(code)).") }
    }
}
