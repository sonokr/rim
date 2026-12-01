import AppKit
import ServiceManagement

// Exercise real AppKit controls while keeping display policy and login items in memory.
final class FakeLoginItems: LoginItemManaging {
    var status: SMAppService.Status = .notRegistered
    var calls = 0
    var openCalls = 0
    var fail = false
    var needsApproval = false
    func setEnabled(_ enabled: Bool) throws {
        calls += 1
        if fail { throw RimError.message("Test registration error") }
        status = enabled ? (needsApproval ? .requiresApproval : .enabled) : .notRegistered
    }
    func openSystemSettings() { openCalls += 1 }
}

var result: Int32 = 0
final class SettingsCheck: NSObject, NSApplicationDelegate {
    var controller: SettingsWindowController!
    let loginItems = FakeLoginItems()
    var settings = AppSettings.standard
    var paused = false
    var failSave = false
    let displays = [Display(id: 1, uuid: "builtin", name: "Built-in Display", builtIn: true),
                    Display(id: 2, uuid: "studio", name: "Studio Display", builtIn: false)]

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = SettingsWindowController(loginItems: loginItems) { [unowned self] value in
            if self.failSave { throw RimError.message("Test save error") }
            self.settings = value
            self.refresh()
        }
        refresh()
        controller.show()
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [self] _ in
            do { try check(); print("PASS native settings controls, errors, approval, scrolling, close/reopen and light/dark appearance") }
            catch { result = 1; print("FAIL \(error)") }
            if result == 0 && CommandLine.arguments.contains("--inspect") { return }
            controller.window?.close()
            exit(result)
        }
    }

    func refresh() { controller.update(settings: settings, displays: displays, paused: paused, error: nil) }
    func pump() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.07))
        controller.window!.contentView!.layoutSubtreeIfNeeded()
    }
    func views(_ root: NSView? = nil) -> [NSView] {
        let root = root ?? controller.window!.contentView!
        return [root] + root.subviews.flatMap { views($0) }
    }
    func find<T: NSView>(_ type: T.Type, _ label: String) throws -> T {
        guard let view = views().compactMap({ $0 as? T }).first(where: { $0.accessibilityLabel() == label }) else {
            throw RimError.message("Missing control: \(label)")
        }
        return view
    }
    func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw RimError.message(message) }
    }
    func textContains(_ text: String) -> Bool {
        views().compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains(text) }
    }
    func select(_ label: String, _ index: Int) throws {
        let popup = try find(NSPopUpButton.self, label)
        popup.selectItem(at: index)
        NSApp.sendAction(popup.action!, to: popup.target, from: popup)
        pump()
    }
    func appearance(_ appearance: NSAppearance.Name) {
        NSApp.appearance = NSAppearance(named: appearance)
        controller.window!.appearance = NSApp.appearance
        pump()
    }
    func check() throws {
        pump()
        try expect(loginItems.calls == 0, "Opening settings must not register login items")
        let popups = views().compactMap { $0 as? NSPopUpButton }
        try expect(popups.count == 4, "Expected default and per-display controls")
        for popup in popups { try expect(popup.frame.width > 80 && popup.frame.height > 10, "Collapsed popup: \(popup.frame)") }
        appearance(.aqua)
        try select("Default menu bar for built-in displays", 1)
        try expect(settings.builtInMode == .autoHide, "Built-in setting not emitted")
        try select("Menu bar for Studio Display", 1)
        try expect(settings.displayModes["studio"] == .alwaysVisible, "Display override not emitted")
        try select("Menu bar for Studio Display", 0)
        try expect(settings.displayModes["studio"] == nil, "Default must remove display override")
        failSave = true
        try select("Default menu bar for external displays", 0)
        try expect(settings.externalMode == .autoHide && textContains("Test save error"), "Failed save must retain settings and show the error")
        let reverted = try find(NSPopUpButton.self, "Default menu bar for external displays")
        try expect(reverted.indexOfSelectedItem == 1, "Failed save left a misleading selected value")
        failSave = false
        paused = true; refresh(); pump()
        try select("Default menu bar for external displays", 0)
        try expect(settings.externalMode == .alwaysVisible && textContains("when you resume"), "Paused edits or note missing")
        let reset = try find(NSButton.self, "Reset menu bar settings to defaults")
        NSApp.sendAction(reset.action!, to: reset.target, from: reset); pump()
        try expect(settings == .standard, "Reset did not restore the defaults")
        try expect(loginItems.calls == 0, "Reset must not change login items")
        loginItems.needsApproval = true
        var toggle = try find(NSSwitch.self, "Launch at Login")
        toggle.state = .on
        NSApp.sendAction(toggle.action!, to: toggle.target, from: toggle); pump()
        try expect(loginItems.calls == 1 && textContains("Allow Rim in System Settings"), "Missing approval state")
        let approval = try find(NSButton.self, "Open Login Items in System Settings")
        NSApp.sendAction(approval.action!, to: approval.target, from: approval)
        try expect(loginItems.openCalls == 1, "Login items settings button not connected")
        toggle = try find(NSSwitch.self, "Launch at Login"); toggle.state = .off
        NSApp.sendAction(toggle.action!, to: toggle.target, from: toggle); pump()
        try expect(loginItems.status == .notRegistered, "Login item disable not connected")
        loginItems.fail = true
        toggle = try find(NSSwitch.self, "Launch at Login"); toggle.state = .on
        NSApp.sendAction(toggle.action!, to: toggle.target, from: toggle); pump()
        toggle = try find(NSSwitch.self, "Launch at Login")
        try expect(toggle.state == .off && textContains("Test registration error"), "Login failure must reflect actual state")
        loginItems.fail = false
        controller.update(settings: settings, displays: [], paused: false, error: "Test display error"); pump()
        try expect(textContains("No connected displays.") && textContains("Test display error"), "Empty/error states missing")
        let many = (1...18).map { Display(id: UInt32($0), uuid: "screen-\($0)", name: "External display with a long name \($0)", builtIn: false) }
        controller.window!.setContentSize(NSSize(width: 460, height: 320))
        controller.update(settings: settings, displays: many, paused: false, error: nil); pump()
        let scroll = controller.window!.contentView as! NSScrollView
        try expect(scroll.documentView!.frame.height > scroll.contentView.bounds.height,
                   "Many displays must scroll: document \(scroll.documentView!.frame), viewport \(scroll.contentView.bounds)")
        try expect(views().compactMap { $0 as? NSPopUpButton }.count == 20, "Missing display rows")
        controller.window!.performClose(nil)
        try expect(controller.window!.isVisible == false, "Close must hide the settings window")
        controller.window!.setContentSize(NSSize(width: 580, height: 500))
        paused = false
        loginItems.status = .notFound; refresh(); pump()
        try expect(!(try find(NSSwitch.self, "Launch at Login")).isEnabled, "Unavailable login switch must be disabled")
        loginItems.status = .notRegistered; refresh(); controller.show(); pump()
        try expect(controller.window!.isVisible, "Settings window must reopen")
        appearance(.darkAqua)
        if CommandLine.arguments.contains("--inspect") { appearance(.aqua) }
    }
}

let app = NSApplication.shared
setbuf(stdout, nil)
app.setActivationPolicy(.accessory)
let delegate = SettingsCheck()
app.delegate = delegate
withExtendedLifetime(delegate) { app.run() }
exit(result)
