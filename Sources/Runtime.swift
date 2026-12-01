import AppKit
import Darwin

// Keep the legacy directory and lock shared with ScreenBar, including pending recovery.
struct RuntimePaths {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ScreenBar", isDirectory: true)
    }
    static var baseline: URL { directory.appendingPathComponent("baseline.json") }
    static var lock: URL { directory.appendingPathComponent("session.lock") }
    static var settings: URL { directory.appendingPathComponent("settings.json") }
}

final class SessionLock {
    private let fd: Int32
    init() throws {
        try FileManager.default.createDirectory(at: RuntimePaths.directory, withIntermediateDirectories: true)
        fd = open(RuntimePaths.lock.path, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw RimError.message("Unable to open the state file.") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw RimError.message("Rim is already running. Use its menu bar icon to manage it.")
        }
    }
    deinit { flock(fd, LOCK_UN); close(fd) }
}

// A separate, idle process restores the write-ahead journal if the app is killed.
// It neither polls nor changes any setting while the parent is alive.
func startWatchdog() throws -> Process {
    let pipe = Pipe()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    process.arguments = ["--watchdog", String(getpid())]
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    try process.run()
    try? pipe.fileHandleForWriting.close()
    var descriptor = pollfd(fd: pipe.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
    let ready = poll(&descriptor, 1, 5000) > 0
    let data = ready ? (try pipe.fileHandleForReading.read(upToCount: 6)) : nil
    try? pipe.fileHandleForReading.close()
    guard data == Data("READY\n".utf8) else {
        process.terminate()
        throw RimError.message("Unable to start the recovery process. No settings have been changed.")
    }
    return process
}

func runWatchdog(parent: pid_t) throws -> Never {
    let source = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: .main)
    source.setEventHandler {
        do {
            let lock = try SessionLock()
            let system = try SkyLight()
            try MenuBarController(system: system, store: FileBaselineStore(url: RuntimePaths.baseline)).restore()
            withExtendedLifetime(lock) {}
            exit(0)
        } catch { exit(1) } // Keep the journal for the next launch / --restore.
    }
    source.resume()
    FileHandle.standardOutput.write(Data("READY\n".utf8))
    withExtendedLifetime(source) { dispatchMain() }
}

func diagnostic(_ system: SkyLight) throws {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
    print("Rim \(version) · \(ProcessInfo.processInfo.operatingSystemVersionString)")
    print("Native autohide: \(try system.autohide())")
    let preferences = try system.preferences()
    print("Stored preferences: hide=\(String(describing: preferences.hide)), fullscreenVisible=\(String(describing: preferences.visibleInFullscreen))")
    for display in try system.displays() {
        let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.id }
        let topInset = screen.map { $0.frame.maxY - $0.visibleFrame.maxY } ?? -1
        print("\(display.name) · id=\(display.id) · builtIn=\(display.builtIn) · forceVisible=\(try system.visibilityOverride(display)) · topInset=\(topInset) · uuid=\(display.uuid)")
    }
    print("Recovery journal: \(FileManager.default.fileExists(atPath: RuntimePaths.baseline.path))")
}

func freshDiagnostic() throws {
    // AppKit caches visibleFrame inside a running process. Measure in a fresh
    // process so a stale cache cannot look like a work-area regression.
    let process = Process()
    process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    process.arguments = ["--diagnose"]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw RimError.message("Display diagnostics failed.") }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var system: SkyLight?
    private var controller: MenuBarController?
    private var sessionLock: SessionLock?
    private var watchdog: Process?
    private var statusItem: NSStatusItem?
    private var menu = NSMenu()
    private var pending: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var signals: [DispatchSourceSignal] = []
    private var paused = false
    private var lastError: String?
    private var testTimer: Timer?
    private var settings = AppSettings.standard
    private var settingsLoaded = false
    private let settingsStore = FileAppSettingsStore(url: RuntimePaths.settings)
    private var settingsWindow: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            sessionLock = try SessionLock()
            system = try SkyLight()
            let controller = MenuBarController(system: system!, store: FileBaselineStore(url: RuntimePaths.baseline))
            self.controller = controller
            try controller.restore()
            settings = try settingsStore.read()
            settingsLoaded = true
            installMenu()
            try applyConfiguredSettings()
            updateIcon()
            if CommandLine.arguments.contains("--settings") { openSettings() }
            if let index = CommandLine.arguments.firstIndex(of: "--run-for"), CommandLine.arguments.count > index + 1,
               let seconds = Double(CommandLine.arguments[index + 1]), seconds > 0 {
                testTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in NSApp.terminate(nil) }
            }
        } catch {
            paused = true
            lastError = error.localizedDescription
            if statusItem == nil { installMenu() }
            updateIcon()
            showError(error)
        }
    }

    private func installMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem?.button?.toolTip = "Rim — Menu bar settings for each display"
        statusItem?.menu = menu
        menu.delegate = self
        updateIcon()
    }

    private func updateIcon() {
        let state: RimBrand.Status = lastError != nil ? .attention : (paused ? .paused : .active)
        statusItem?.button?.image = RimBrand.statusImage(state)
        let description = lastError != nil ? "Error" : (paused ? "Paused" : "Display settings active")
        statusItem?.button?.toolTip = "Rim — \(description)"
        statusItem?.button?.setAccessibilityLabel("Rim — \(description)")
        refreshSettingsWindow()
    }

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()
        let heading = NSMenuItem(title: "Rim", action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(heading)
        if let error = lastError {
            let item = NSMenuItem(title: "Error: \(error)", action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        let rows = ((try? system?.displays()) ?? []).map {
            (name: $0.name, state: paused ? "Paused" : settings.mode(for: $0).title)
        }
        let rowWidth = DisplayMenuRow.width(for: rows, font: menu.font)
        let stateWidth = rows.map { DisplayMenuRow.textWidth($0.state, font: menu.font) }.max() ?? 0
        for row in rows {
            menu.addItem(DisplayMenuRow.item(name: row.name, state: row.state, width: rowWidth,
                                            stateWidth: stateWidth, font: menu.font))
        }
        menu.addItem(.separator())
        addItem(paused ? "Resume" : "Pause & Restore", #selector(togglePause))
        addItem("Reapply Settings", #selector(reapply))
        menu.addItem(.separator())
        addItem("Settings…", #selector(openSettings), key: ",")
        menu.addItem(.separator())
        addItem("Quit & Restore", #selector(quit), key: "q")
    }

    private func addItem(_ title: String, _ action: Selector, key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    private func installObservers() {
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.scheduleApply() })
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.scheduleApply() })
        }
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }
    }

    private func scheduleApply() {
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            do {
                if self.paused { try self.controller?.restore() }
                else { try self.applyConfiguredSettings(); self.lastError = nil }
            } catch {
                let originalError = error.localizedDescription
                do { try self.controller?.restore(); self.lastError = originalError }
                catch { self.lastError = "\(originalError) / recovery: \(error.localizedDescription)" }
                self.paused = true
            }
            self.updateIcon()
        }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    @objc private func togglePause() {
        guard let controller else { return }
        pending?.cancel()
        do {
            if paused { try applyConfiguredSettings() } else { try controller.restore() }
            paused.toggle()
            lastError = nil
        } catch { lastError = error.localizedDescription; paused = true; showError(error) }
        updateIcon()
    }
    @objc private func reapply() { paused = false; scheduleApply() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func openSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController { [weak self] value in
                guard let self else { return }
                try self.saveSettings(value)
            }
        }
        refreshSettingsWindow()
        settingsWindow?.show()
    }

    private func refreshSettingsWindow() {
        guard let settingsWindow else { return }
        settingsWindow.update(settings: settings, displays: (try? system?.displays()) ?? [], paused: paused, error: lastError)
    }

    private func saveSettings(_ value: AppSettings) throws {
        guard sessionLock != nil, let controller else {
            throw RimError.message("Display control is unavailable. Quit Rim and open it again.")
        }
        // Save the requested policy before applying it. If application fails,
        // recovery restores the baseline and the saved policy stays paused.
        try settingsStore.write(value)
        settings = value
        settingsLoaded = true
        pending?.cancel()
        do {
            if !paused { try applyConfiguredSettings(); lastError = nil }
        } catch {
            paused = true
            let originalError = error.localizedDescription
            do { try controller.restore(); lastError = originalError }
            catch { lastError = "\(originalError) / recovery: \(error.localizedDescription)" }
            updateIcon()
            throw RimError.message(lastError ?? originalError)
        }
        updateIcon()
    }

    private func applyConfiguredSettings() throws {
        guard sessionLock != nil, let controller else {
            throw RimError.message("Display control is unavailable. Quit Rim and open it again.")
        }
        if !settingsLoaded {
            settings = try settingsStore.read()
            settingsLoaded = true
        }
        if watchdog?.isRunning != true { watchdog = try startWatchdog() }
        if observers.isEmpty { installObservers() }
        try controller.apply(settings: settings)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        pending?.cancel()
        do { try controller?.restore(); return .terminateNow }
        catch {
            let alert = NSAlert()
            alert.messageText = "Your original settings have not been fully restored"
            alert.informativeText = "\(error.localizedDescription)\nThe recovery process will try again after Rim quits."
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Go Back")
            return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
        }
    }

    private func showError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Rim"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "Close")
        alert.runModal()
    }
}
