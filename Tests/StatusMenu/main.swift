import AppKit
import ServiceManagement

// Drives the real status menu with in-memory displays and login items. No real settings change.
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

func expect(_ condition: Bool, _ message: String) {
    if !condition { print("FAIL \(message)"); exit(1) }
}

_ = NSApplication.shared
let builtIn = Display(id: 1, uuid: "builtin", name: "Built-in Retina Display", builtIn: true)
let dell = Display(id: 2, uuid: "dell", name: "DELL S2721DS", builtIn: false)
let msi = Display(id: 3, uuid: "msi", name: "MSI MD2412P", builtIn: false)
var settings = AppSettings.standard
var log: [String] = []
let login = FakeLoginItems()
let menu = NSMenu()
var state = StatusMenuState(version: "1.2.3", displays: [dell, msi, builtIn], settings: settings,
                            paused: false, error: nil, resumeNote: nil, loginStatus: login.status)
let actions = StatusMenuActions(
    toggleAutoHide: { settings = settings.togglingAutoHide(on: $0) },
    togglePause: { log.append("pause") },
    reapply: { log.append("reapply") },
    toggleLaunchAtLogin: { do { try login.toggle() } catch { log.append("login error") } },
    approveLaunchAtLogin: { login.openSystemSettings() },
    quit: { log.append("quit") }
)

func build() {
    state.settings = settings
    state.loginStatus = login.status
    StatusMenu.populate(menu, state: state, actions: actions)
}
func titles() -> [String] { menu.items.map { $0.isSeparatorItem ? "---" : $0.title } }
func item(_ title: String) -> NSMenuItem {
    guard let item = menu.items.first(where: { $0.title == title }) else { print("FAIL missing \(title) in \(titles())"); exit(1) }
    return item
}
func click(_ title: String) {
    let target = item(title)
    expect(target.isEnabled, "\(title) must be enabled")
    menu.performActionForItem(at: menu.index(of: target))
    build()
}

build()
expect(titles() == ["Rim 1.2.3", "---", "Auto-hide Menu Bar", "DELL S2721DS", "MSI MD2412P", "Built-in Retina Display",
                    "---", "Pause & Restore", "Reapply Settings", "---", "Launch at Login", "---", "Quit & Restore"],
       "Unexpected layout: \(titles())")
expect(item("Auto-hide Menu Bar").isSectionHeader, "The display list needs a section header")
expect(!item("Rim 1.2.3").isEnabled, "The heading must not be clickable")
expect(item("DELL S2721DS").state == .on && item("MSI MD2412P").state == .on && item("Built-in Retina Display").state == .off,
       "External displays auto-hide and the built-in display always shows by default")

click("MSI MD2412P")
expect(item("MSI MD2412P").state == .off && settings.displayModes == ["msi": .alwaysVisible], "Unchecking must always show")
click("Built-in Retina Display")
expect(item("Built-in Retina Display").state == .on && settings.displayModes["builtin"] == .autoHide, "Checking must auto-hide")
click("MSI MD2412P")
click("Built-in Retina Display")
expect(settings == .standard, "Toggling back must leave no override")
expect(login.calls == 0, "Opening the menu must not register login items")

click("Pause & Restore")
click("Reapply Settings")
expect(item("Quit & Restore").keyEquivalent == "q", "Quit needs Command-Q")
click("Quit & Restore")
expect(log == ["pause", "reapply", "quit"], "Menu actions not connected: \(log)")

state.paused = true
build()
expect(titles().contains("Resume") && !titles().contains("Pause & Restore"), "Paused menu must offer Resume")
expect(titles().contains("Paused. Changes apply when you resume."), "Missing paused note")
click("DELL S2721DS")
expect(settings.displayModes["dell"] == .alwaysVisible && item("DELL S2721DS").state == .off, "Edits while paused must be saved")
click("DELL S2721DS")
state.error = "Test display error"
state.resumeNote = "Resuming automatically…"
build()
expect(titles().contains("Error: Test display error") && !item("Error: Test display error").isEnabled, "Missing error note")
expect(titles().contains("Resuming automatically…") && !titles().contains("Paused. Changes apply when you resume."),
       "Automatic resume replaces the paused note")
state.paused = false
state.error = nil
state.resumeNote = nil

click("Launch at Login")
expect(login.status == .enabled && item("Launch at Login").state == .on, "Launch at Login did not turn on")
click("Launch at Login")
expect(login.status == .notRegistered && item("Launch at Login").state == .off, "Launch at Login did not turn off")
login.needsApproval = true
click("Launch at Login")
expect(login.status == .requiresApproval && login.openCalls == 1 && item("Launch at Login").state == .on,
       "Approval must open System Settings and show as requested")
click("Approve in System Settings…")
expect(login.openCalls == 2, "Approval item not connected")
click("Launch at Login")
expect(login.status == .notRegistered && !titles().contains("Approve in System Settings…"), "Turning off must clear approval")
login.fail = true
click("Launch at Login")
expect(login.status == .notRegistered && item("Launch at Login").state == .off && log.last == "login error",
       "A failed registration must report the error and keep the actual state")
login.fail = false
login.status = .notFound
build()
expect(!item("Launch at Login").isEnabled && item("Launch at Login").toolTip?.contains("Applications") == true,
       "Unavailable Launch at Login must be disabled and explain why")

state.displays = []
build()
expect(titles().contains("No displays found"), "Missing empty state")
print("PASS status menu layout, per-display checkmarks, pause/error notes, and Launch at Login states")
