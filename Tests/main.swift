import Foundation

final class FakeSystem: MenuBarSystem {
    var screens = [Display(id: 1, uuid: "internal", name: "Built-in", builtIn: true), Display(id: 2, uuid: "external", name: "External", builtIn: false)]
    var hidden = false
    var overrides = ["internal": false, "external": true]
    var mutations: [String] = []
    var failNextOverride = false
    var unplugOnOverride: String?
    var failRestoreGlobal = false
    var resetOverridesWhenSettingGlobal = false
    var failNextPublish = false
    var onPublish: (() throws -> Void)?
    var beforeMutation: (() throws -> Void)?
    var prefs = MenuBarPreferences(hide: false, visibleInFullscreen: true)
    func preferences() throws -> MenuBarPreferences { prefs }
    func setPreferences(_ preferences: MenuBarPreferences) throws {
        try beforeMutation?(); mutations.append("preferences"); prefs = preferences
    }
    func publishChanges() throws {
        try beforeMutation?()
        if failNextPublish { failNextPublish = false; throw RimError.message("publish failed") }
        try onPublish?()
        mutations.append("publish")
    }
    func displays() throws -> [Display] { screens }
    func autohide() throws -> Bool { hidden }
    func setAutohide(_ enabled: Bool) throws {
        try beforeMutation?()
        if !enabled && failRestoreGlobal { throw RimError.message("global failed") }
        mutations.append("global \(enabled)"); hidden = enabled
        if resetOverridesWhenSettingGlobal {
            for key in overrides.keys { overrides[key] = false }
        }
    }
    func visibilityOverride(_ display: Display) throws -> Bool { overrides[display.uuid, default: false] }
    func setVisibilityOverride(_ enabled: Bool, on display: Display) throws {
        try beforeMutation?()
        if failNextOverride { failNextOverride = false; throw RimError.message("override failed") }
        if unplugOnOverride == display.uuid {
            // The display disappears while Rim is changing it.
            unplugOnOverride = nil
            screens.removeAll { $0.uuid == display.uuid }
            throw RimError.message("display disconnected")
        }
        mutations.append("\(display.uuid) \(enabled)"); overrides[display.uuid] = enabled
    }
}

final class MemoryStore: BaselineStore {
    var baseline: Baseline?
    var failWrite = false
    func read() throws -> Baseline? { baseline }
    func write(_ baseline: Baseline) throws {
        if failWrite { throw RimError.message("disk full") }
        self.baseline = baseline
    }
    func remove() throws { baseline = nil }
}

var count = 0
func test(_ name: String, _ body: () throws -> Void) {
    do { try body(); count += 1; print("PASS \(name)") }
    catch { print("FAIL \(name): \(error)"); exit(1) }
}
func expect(_ value: @autoclosure () -> Bool, _ message: String = "Expectation failed") throws {
    if !value() { throw RimError.message(message) }
}
func expectFailure(_ body: () throws -> Void) throws {
    do { try body() } catch { return }
    throw RimError.message("Expected failure")
}

test("writes baseline before mutation, applies per-display policy, restores exact original") {
    let system = FakeSystem(); let store = MemoryStore()
    system.beforeMutation = { try expect(store.baseline != nil, "No write-ahead baseline") }
    let controller = MenuBarController(system: system, store: store)
    try controller.apply()
    try expect(system.hidden && system.overrides["internal"] == true && system.overrides["external"] == false)
    try expect(system.prefs == .managed)
    try controller.apply() // Reapplying must not overwrite the original baseline.
    try controller.restore()
    try expect(!system.hidden && system.overrides == ["internal": false, "external": true])
    try expect(system.prefs == MenuBarPreferences(hide: false, visibleInFullscreen: true))
    try expect(store.baseline == nil)
}
test("storage failure never mutates system") {
    let system = FakeSystem(); let store = MemoryStore(); store.failWrite = true
    let controller = MenuBarController(system: system, store: store)
    try expectFailure { try controller.apply() }
    try expect(system.mutations.isEmpty)
}
test("partial apply failure rolls back") {
    let system = FakeSystem(); let store = MemoryStore(); system.failNextOverride = true
    let controller = MenuBarController(system: system, store: store)
    try expectFailure { try controller.apply() }
    try expect(!system.hidden && system.overrides == ["internal": false, "external": true])
    try expect(store.baseline == nil)
}
test("unplug and reconnect uses UUID even when numeric ID changes") {
    let system = FakeSystem(); let store = MemoryStore()
    let controller = MenuBarController(system: system, store: store)
    try controller.apply()
    system.screens.removeLast()
    try controller.restore()
    try expect(store.baseline?.overrides == ["external": true])
    system.screens.append(Display(id: 89, uuid: "external", name: "External", builtIn: false))
    try controller.restore()
    try expect(system.overrides["external"] == true && store.baseline == nil)
}
test("failed restore keeps journal for retry") {
    let system = FakeSystem(); let store = MemoryStore()
    let controller = MenuBarController(system: system, store: store)
    try controller.apply(); system.failRestoreGlobal = true
    try expectFailure { try controller.restore() }
    try expect(store.baseline?.restoreGlobal == true)
    system.failRestoreGlobal = false
    try controller.restore()
    try expect(!system.hidden && store.baseline == nil)
}
test("new display is journaled before policy applies") {
    let system = FakeSystem(); let store = MemoryStore()
    let controller = MenuBarController(system: system, store: store)
    try controller.apply()
    let display = Display(id: 3, uuid: "new", name: "New", builtIn: false)
    system.screens.append(display); system.overrides["new"] = true
    system.beforeMutation = { try expect(store.baseline?.overrides["new"] == true) }
    try controller.apply()
    system.beforeMutation = nil
    try controller.restore()
    try expect(system.overrides["new"] == true)
}
test("no active displays does not alter anything") {
    let system = FakeSystem(); system.screens = []; let store = MemoryStore()
    try expectFailure { try MenuBarController(system: system, store: store).apply() }
    try expect(system.mutations.isEmpty && store.baseline == nil)
}
test("publishes after final display state, and skips unchanged reapply") {
    let system = FakeSystem(); let store = MemoryStore()
    let controller = MenuBarController(system: system, store: store)
    var published: [String] = []
    system.onPublish = {
        published.append("\(system.hidden):\(system.overrides["internal"]!):\(system.overrides["external"]!)")
        try expect(store.baseline != nil)
    }
    try controller.apply()
    try expect(published == ["true:true:false"])
    try controller.apply()
    try expect(published.count == 1, "Unchanged reapply must not trigger a notification loop")
    try controller.restore()
    try expect(published == ["true:true:false", "false:false:true"])
}
test("failed work-area publication keeps the recovery journal") {
    let system = FakeSystem(); let store = MemoryStore()
    let controller = MenuBarController(system: system, store: store)
    try controller.apply()
    system.failNextPublish = true
    try expectFailure { try controller.restore() }
    try expect(store.baseline?.restoreGlobal == true)
    try controller.restore()
    try expect(store.baseline == nil && !system.hidden)
}
test("restores display overrides after a native global reset") {
    let system = FakeSystem(); let store = MemoryStore()
    system.resetOverridesWhenSettingGlobal = true
    let controller = MenuBarController(system: system, store: store)
    try controller.apply()
    try expect(system.overrides["internal"] == true && system.overrides["external"] == false)
    try controller.restore()
    try expect(system.overrides == ["internal": false, "external": true])
}
test("corrupt or unsupported journal is rejected without deletion") {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = FileBaselineStore(url: directory.appendingPathComponent("state.json"))
    try store.write(Baseline(autohide: true))
    let loaded = try store.read()
    try expect(loaded == Baseline(autohide: true))
    try Data("{broken".utf8).write(to: store.url)
    try expectFailure { _ = try store.read() }
    try expect(FileManager.default.fileExists(atPath: store.url.path))
    var future = Baseline(autohide: false); future.version = 999
    try store.write(future)
    try expectFailure { _ = try store.read() }
}
test("custom defaults change both screen types and retain the original recovery baseline") {
    let system = FakeSystem(); let store = MemoryStore()
    let controller = MenuBarController(system: system, store: store)
    try controller.apply()
    let original = store.baseline
    var settings = AppSettings.standard
    settings.builtInMode = .autoHide
    settings.externalMode = .alwaysVisible
    try controller.apply(settings: settings)
    try expect(system.overrides == ["internal": false, "external": true])
    try expect(store.baseline == original, "Changing settings must not replace the original baseline")
    let publicationCount = system.mutations.filter { $0 == "publish" }.count
    try controller.apply(settings: settings)
    try expect(system.mutations.filter { $0 == "publish" }.count == publicationCount)
    try controller.restore()
    try expect(!system.hidden && system.overrides == ["internal": false, "external": true] && store.baseline == nil)
}
test("saved display policies follow UUID after reconnect and fall back to their display type") {
    let system = FakeSystem(); let store = MemoryStore()
    let controller = MenuBarController(system: system, store: store)
    var settings = AppSettings.standard
    settings.displayModes["external"] = .alwaysVisible
    try controller.apply(settings: settings)
    system.screens[1] = Display(id: 91, uuid: "external", name: "Reconnected", builtIn: false)
    system.overrides["external"] = false
    try controller.apply(settings: settings)
    try expect(system.overrides["external"] == true)
    settings.displayModes.removeValue(forKey: "external")
    try controller.apply(settings: settings)
    try expect(system.overrides["external"] == false && system.overrides["internal"] == true)
    try controller.restore()
}
test("failed custom policy application restores the original state") {
    let system = FakeSystem(); let store = MemoryStore()
    let controller = MenuBarController(system: system, store: store)
    try controller.apply()
    var settings = AppSettings.standard; settings.builtInMode = .autoHide
    system.failNextOverride = true
    try expectFailure { try controller.apply(settings: settings) }
    try expect(!controller.active && !system.hidden && system.overrides == ["internal": false, "external": true])
    try expect(store.baseline == nil)
}
test("settings persist independently of recovery and invalid settings are retained") {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let settingsStore = FileAppSettingsStore(url: directory.appendingPathComponent("settings.json"))
    let missing = try settingsStore.read()
    try expect(missing == .standard)
    var settings = AppSettings.standard
    settings.builtInMode = .autoHide
    settings.displayModes["disconnected"] = .alwaysVisible
    try settingsStore.write(settings)
    let saved = try settingsStore.read()
    try expect(saved == settings)
    let journal = FileBaselineStore(url: directory.appendingPathComponent("baseline.json"))
    try journal.write(Baseline(autohide: false))
    try journal.remove()
    let afterRecovery = try settingsStore.read()
    try expect(afterRecovery == settings, "Recovery must not clear saved settings")
    let invalid = Data("{broken".utf8)
    try invalid.write(to: settingsStore.url)
    try expectFailure { _ = try settingsStore.read() }
    let retained = try Data(contentsOf: settingsStore.url)
    try expect(retained == invalid)
    try settingsStore.write(.standard)
    let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasPrefix("settings-unreadable-") }
    try expect(backups.count == 1)
    let backup = try Data(contentsOf: backups[0])
    try expect(backup == invalid, "Explicitly replacing invalid settings must retain their original bytes")
}
func connected(_ system: FakeSystem) -> Set<String> { Set(system.screens.map(\.uuid)) }
test("an apply interrupted by unplugging resumes automatically and still restores the original") {
    let system = FakeSystem(); let store = MemoryStore()
    let controller = MenuBarController(system: system, store: store)
    var resume = AutoResume()
    system.unplugOnOverride = "external"
    try expectFailure { try controller.apply() }
    try expect(!system.hidden && system.overrides == ["internal": false, "external": true], "A failed apply must restore")
    try expect(resume.failed(displays: connected(system)) == AutoResume.delays[0])
    try expect(!resume.renew(displays: connected(system), wake: false), "Recovery's own notifications must not renew retries")
    try controller.apply() // The scheduled retry.
    resume.reset()
    try expect(system.hidden && system.overrides["internal"] == true)
    system.screens.append(Display(id: 7, uuid: "external", name: "External", builtIn: false))
    try controller.apply()
    try expect(system.overrides["external"] == false)
    try controller.restore()
    try expect(!system.hidden && system.overrides == ["internal": false, "external": true] && store.baseline == nil)
}
test("persistent failures stop retrying until displays change or the Mac wakes") {
    var resume = AutoResume()
    var delays: [TimeInterval] = []
    for _ in 0..<100 {
        guard let delay = resume.failed(displays: ["internal", "external"]) else { break }
        delays.append(delay)
    }
    try expect(delays == AutoResume.delays && resume.active && resume.exhausted)
    try expect(!resume.renew(displays: ["external", "internal"], wake: false), "The same displays must not renew retries")
    try expect(resume.renew(displays: ["internal"], wake: false) && !resume.exhausted)
    try expect(resume.failed(displays: ["internal"]) == AutoResume.delays[0])
    while resume.failed(displays: ["internal"]) != nil {}
    try expect(resume.renew(displays: ["internal"], wake: true))
}
test("a manual pause or a successful apply never resumes automatically") {
    var resume = AutoResume()
    try expect(!resume.renew(displays: ["new"], wake: true), "Nothing resumes before a failure")
    _ = resume.failed(displays: ["internal"])
    resume.reset() // Pause & Restore, Resume, Quit, or a successful retry.
    try expect(!resume.active && !resume.renew(displays: ["internal", "new"], wake: true))
}
test("toggling a display flips auto-hide and stores only differences from its type default") {
    let builtIn = Display(id: 1, uuid: "internal", name: "Built-in", builtIn: true)
    let external = Display(id: 2, uuid: "external", name: "External", builtIn: false)
    var settings = AppSettings.standard.togglingAutoHide(on: external)
    try expect(settings.mode(for: external) == .alwaysVisible && settings.displayModes == ["external": .alwaysVisible])
    settings = settings.togglingAutoHide(on: builtIn)
    try expect(settings.mode(for: builtIn) == .autoHide && settings.displayModes["internal"] == .autoHide)
    settings = settings.togglingAutoHide(on: external).togglingAutoHide(on: builtIn)
    try expect(settings == .standard, "Toggling back must leave no override")
    var explicit = AppSettings.standard
    explicit.displayModes["external"] = .autoHide
    try expect(explicit.togglingAutoHide(on: external).displayModes["external"] == .alwaysVisible)
}
print("\(count) tests passed. No real system settings were changed.")
