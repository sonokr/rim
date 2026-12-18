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

// Re-launch this exact binary. argv[0] is chosen by whoever starts the process and
// may be a bare name resolved against the current directory, which could start a
// different executable. The loader-provided path always names the running image.
func ownExecutable() throws -> URL {
    guard let url = Bundle.main.executableURL else {
        throw RimError.message("Unable to locate the Rim executable.")
    }
    return url.resolvingSymlinksInPath()
}

// A separate, idle process restores the write-ahead journal if the app is killed.
// It neither polls nor changes any setting while the parent is alive.
func startWatchdog() throws -> Process {
    let pipe = Pipe()
    let process = Process()
    process.executableURL = try ownExecutable()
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
    process.executableURL = try ownExecutable()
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
    private var autoResume = AutoResume()
    private var retry: DispatchWorkItem?
    private var testTimer: Timer?
    private var settings = AppSettings.standard
    private var settingsLoaded = false
    private let settingsStore = FileAppSettingsStore(url: RuntimePaths.settings)
    private let loginItems: LoginItemManaging = MainAppLoginItemManager()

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
    }

    func menuWillOpen(_ menu: NSMenu) {
        let resumeNote = autoResume.active
            ? (autoResume.exhausted ? "Resumes when displays change or your Mac wakes" : "Resuming automatically…")
            : nil
        let state = StatusMenuState(
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            displays: (try? system?.displays()) ?? [],
            settings: settings, paused: paused, error: lastError, resumeNote: resumeNote,
            loginStatus: loginItems.status
        )
        StatusMenu.populate(menu, state: state, actions: StatusMenuActions(
            toggleAutoHide: { [weak self] in self?.toggleAutoHide(on: $0) },
            togglePause: { [weak self] in self?.togglePause() },
            reapply: { [weak self] in self?.reapply() },
            toggleLaunchAtLogin: { [weak self] in self?.toggleLaunchAtLogin() },
            approveLaunchAtLogin: { [weak self] in self?.loginItems.openSystemSettings() },
            quit: { NSApp.terminate(nil) }
        ))
    }

    private func installObservers() {
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.environmentChanged(wake: false) })
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.environmentChanged(wake: true) })
        }
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // While a retry is pending, leave it to the backoff. Once the budget is
                // spent, Rim stays paused and these events only retry a failed restore.
                guard let self else { return }
                if !self.autoResume.active || self.autoResume.exhausted { self.scheduleApply() }
            })
        }
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }
    }

    // Display, wake, and session events. After a failure, only wake or a real
    // change in connected displays starts another round of retries. Recovery
    // itself posts screen-parameter notifications, which must not retry again.
    private func environmentChanged(wake: Bool) {
        guard autoResume.active else { scheduleApply(); return }
        if autoResume.renew(displays: connectedDisplayIDs(), wake: wake) { scheduleRetry(after: 1) }
        else if autoResume.exhausted { scheduleApply() } // Paused: only retries a failed restore.
    }

    private func connectedDisplayIDs() -> Set<String> {
        Set(((try? system?.displays()) ?? []).map(\.uuid))
    }

    private func scheduleApply() {
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let wasPaused = self.paused
            do {
                if self.paused { try self.controller?.restore() }
                else { try self.applyConfiguredSettings(); self.lastError = nil }
            } catch {
                self.restoreAfterFailure(error)
                // An automatic apply that fails, typically while a display is being
                // connected or disconnected, resumes by itself. A manual pause does not.
                if !wasPaused { self.retryLater() }
            }
            self.updateIcon()
        }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    private func restoreAfterFailure(_ error: Error) {
        let originalError = error.localizedDescription
        do { try controller?.restore(); lastError = originalError }
        catch { lastError = "\(originalError) / recovery: \(error.localizedDescription)" }
        paused = true
    }

    private func retryLater() {
        NSLog("Rim: unable to apply display settings: %@", lastError ?? "unknown error")
        if let delay = autoResume.failed(displays: connectedDisplayIDs()) {
            NSLog("Rim: retrying in %.0f s", delay)
            scheduleRetry(after: delay)
        } else {
            NSLog("Rim: retries exhausted; waiting for a display change or wake")
        }
    }

    // Kept apart from `pending`, which every notification reschedules.
    private func scheduleRetry(after delay: TimeInterval) {
        pending?.cancel()
        retry?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.autoResume.active else { return }
            self.retry = nil
            do {
                try self.applyConfiguredSettings()
                self.autoResume.reset()
                self.paused = false
                self.lastError = nil
                NSLog("Rim: display settings resumed automatically")
            } catch {
                self.restoreAfterFailure(error)
                self.retryLater()
            }
            self.updateIcon()
        }
        retry = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func cancelAutoResume() {
        retry?.cancel()
        retry = nil
        autoResume.reset()
    }

    private func togglePause() {
        guard let controller else { return }
        pending?.cancel()
        cancelAutoResume()
        do {
            if paused { try applyConfiguredSettings() } else { try controller.restore() }
            paused.toggle()
            lastError = nil
        } catch { lastError = error.localizedDescription; paused = true; showError(error) }
        updateIcon()
    }
    private func reapply() { cancelAutoResume(); paused = false; scheduleApply() }

    private func toggleAutoHide(on display: Display) {
        do { try saveSettings(settings.togglingAutoHide(on: display)) }
        catch { showError(error) }
    }

    private func toggleLaunchAtLogin() {
        do { try loginItems.toggle() }
        catch { showError(RimError.message("Unable to change Launch at Login. \(error.localizedDescription)")) }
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

    // Opening Rim again while it runs tries to show its menu, where all of its settings live.
    // Defer it so menu tracking does not start inside the reopen event.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        DispatchQueue.main.async { [weak self] in self?.statusItem?.button?.performClick(nil) }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        pending?.cancel()
        cancelAutoResume()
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
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Rim"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "Close")
        alert.runModal()
    }
}
