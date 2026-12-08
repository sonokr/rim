import AppKit
import ServiceManagement

protocol LoginItemManaging {
    var status: SMAppService.Status { get }
    func setEnabled(_ enabled: Bool) throws
    func openSystemSettings()
}

struct MainAppLoginItemManager: LoginItemManaging {
    var status: SMAppService.Status { SMAppService.mainApp.status }
    func setEnabled(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() }
        else { try SMAppService.mainApp.unregister() }
    }
    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

extension LoginItemManaging {
    var requestedOn: Bool { status == .enabled || status == .requiresApproval }

    // Runs only when the user chooses the menu item. Rim never turns this on by itself.
    func toggle() throws {
        try setEnabled(!requestedOn)
        // macOS can hold a new login item for approval. Take the user to where they give it.
        if status == .requiresApproval { openSystemSettings() }
    }
}

struct StatusMenuState {
    var version: String?
    var displays: [Display]
    var settings: AppSettings
    var paused: Bool
    var error: String?
    var resumeNote: String?
    var loginStatus: SMAppService.Status
}

struct StatusMenuActions {
    var toggleAutoHide: (Display) -> Void
    var togglePause: () -> Void
    var reapply: () -> Void
    var toggleLaunchAtLogin: () -> Void
    var approveLaunchAtLogin: () -> Void
    var quit: () -> Void
}

// A menu item that runs a closure. The menu retains the item, and the item is its own target.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    @objc private func run() { handler() }
}

// Everything Rim lets you change lives in this menu. A checked display auto-hides
// its menu bar; an unchecked one always shows it.
enum StatusMenu {
    static func populate(_ menu: NSMenu, state: StatusMenuState, actions: StatusMenuActions) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        func note(_ title: String) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        note(["Rim", state.version].compactMap { $0 }.joined(separator: " "))
        if let error = state.error { note("Error: \(error)") }
        if let resumeNote = state.resumeNote { note(resumeNote) }
        else if state.paused { note("Paused. Changes apply when you resume.") }

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Auto-hide Menu Bar"))
        if state.displays.isEmpty { note("No displays found") }
        for display in state.displays {
            let item = ActionMenuItem(display.name) { actions.toggleAutoHide(display) }
            item.state = state.settings.mode(for: display) == .autoHide ? .on : .off
            item.toolTip = display.builtIn ? "Built-in display" : "External display"
            menu.addItem(item)
        }

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(state.paused ? "Resume" : "Pause & Restore", handler: actions.togglePause))
        menu.addItem(ActionMenuItem("Reapply Settings", handler: actions.reapply))

        menu.addItem(.separator())
        let login = ActionMenuItem("Launch at Login", handler: actions.toggleLaunchAtLogin)
        login.state = state.loginStatus == .enabled || state.loginStatus == .requiresApproval ? .on : .off
        if state.loginStatus == .notFound {
            login.isEnabled = false
            login.toolTip = "Launch at Login is unavailable here. Move Rim to Applications and open it again."
        }
        menu.addItem(login)
        if state.loginStatus == .requiresApproval {
            let approve = ActionMenuItem("Approve in System Settings…", handler: actions.approveLaunchAtLogin)
            approve.indentationLevel = 1
            menu.addItem(approve)
        }

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Quit & Restore", key: "q", handler: actions.quit))
    }
}
