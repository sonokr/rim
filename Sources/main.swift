import AppKit

let arguments = CommandLine.arguments
setbuf(stdout, nil)
do {
    if let index = arguments.firstIndex(of: "--watchdog"), arguments.count > index + 1, let pid = Int32(arguments[index + 1]) {
        try runWatchdog(parent: pid)
    } else if arguments.contains("--diagnose") {
        _ = NSApplication.shared
        try diagnostic(SkyLight())
    } else if arguments.contains("--restore") {
        _ = NSApplication.shared
        let lock = try SessionLock()
        try MenuBarController(system: SkyLight(), store: FileBaselineStore(url: RuntimePaths.baseline)).restore()
        withExtendedLifetime(lock) {}
        print("Restored the connected displays to their original settings.")
    } else if arguments.contains("--probe") {
        // Temporary round-trip to validate the private API and work-area change.
        // The same watchdog and write-ahead journal protect this hardware test.
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let lock = try SessionLock()
        let system = try SkyLight()
        let store = FileBaselineStore(url: RuntimePaths.baseline)
        let controller = MenuBarController(system: system, store: store)
        try controller.restore()
        let watchdog = try startWatchdog()
        do {
            print("BEFORE")
            try freshDiagnostic()
            var baseline = try store.read() ?? Baseline(autohide: system.autohide())
            baseline.preferences = try system.preferences()
            let displays = try system.displays()
            for display in displays { baseline.overrides[display.uuid] = try system.visibilityOverride(display) }
            baseline.restoreGlobal = true
            try store.write(baseline)
            for display in displays { try system.setVisibilityOverride(false, on: display) }
            try system.setPreferences(MenuBarPreferences(hide: false, visibleInFullscreen: true))
            try system.setAutohide(false)
            try system.publishChanges()
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            print("NATIVE ALWAYS VISIBLE (temporary)")
            try freshDiagnostic()
            try system.setPreferences(.managed)
            try system.setAutohide(true)
            for display in displays { try system.setVisibilityOverride(true, on: display) }
            try system.publishChanges()
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            print("FORCE VISIBLE (temporary)")
            try freshDiagnostic()
            for display in displays { try system.setVisibilityOverride(false, on: display) }
            try system.publishChanges()
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            print("AUTOHIDE (temporary)")
            try freshDiagnostic()
            try controller.restore()
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            print("RESTORED")
            try freshDiagnostic()
        } catch { try? controller.restore(); throw error }
        withExtendedLifetime((lock, watchdog)) {}
    } else {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
} catch {
    FileHandle.standardError.write(Data("Rim: \(error.localizedDescription)\n".utf8))
    exit(1)
}
