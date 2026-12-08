import Foundation

struct Display: Equatable {
    let id: UInt32
    let uuid: String
    let name: String
    let builtIn: Bool
}

enum MenuBarMode: String, Codable, CaseIterable {
    case alwaysVisible, autoHide
    var title: String { self == .alwaysVisible ? "Always Show" : "Auto-hide" }
}

struct AppSettings: Codable, Equatable {
    var builtInMode: MenuBarMode = .alwaysVisible
    var externalMode: MenuBarMode = .autoHide
    var displayModes: [String: MenuBarMode] = [:]
    static let standard = AppSettings()

    func mode(for display: Display) -> MenuBarMode {
        displayModes[display.uuid] ?? (display.builtIn ? builtInMode : externalMode)
    }

    // Flips one display between Auto-hide and Always Show. A choice that matches
    // the display type's default is stored as no override.
    func togglingAutoHide(on display: Display) -> AppSettings {
        var result = self
        let mode: MenuBarMode = self.mode(for: display) == .autoHide ? .alwaysVisible : .autoHide
        let typeDefault = display.builtIn ? builtInMode : externalMode
        result.displayModes[display.uuid] = mode == typeDefault ? nil : mode
        return result
    }
}

struct FileAppSettingsStore {
    let url: URL
    func read() throws -> AppSettings {
        guard FileManager.default.fileExists(atPath: url.path) else { return .standard }
        return try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: url))
    }
    func write(_ settings: AppSettings) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: url.path) {
            let previous = try Data(contentsOf: url)
            if (try? JSONDecoder().decode(AppSettings.self, from: previous)) == nil {
                let backup = url.deletingLastPathComponent().appendingPathComponent("settings-unreadable-\(UUID().uuidString).json")
                try previous.write(to: backup, options: .withoutOverwriting)
            }
        }
        try JSONEncoder().encode(settings).write(to: url, options: .atomic)
    }
}

protocol MenuBarSystem {
    func displays() throws -> [Display]
    func autohide() throws -> Bool
    func setAutohide(_ enabled: Bool) throws
    func visibilityOverride(_ display: Display) throws -> Bool
    func setVisibilityOverride(_ enabled: Bool, on display: Display) throws
    func preferences() throws -> MenuBarPreferences
    func setPreferences(_ preferences: MenuBarPreferences) throws
    func publishChanges() throws
}

struct MenuBarPreferences: Codable, Equatable {
    var hide: Bool?
    var visibleInFullscreen: Bool?
    static let managed = MenuBarPreferences(hide: true, visibleInFullscreen: false)
}

struct Baseline: Codable, Equatable {
    var version = 1
    var autohide: Bool
    var restoreGlobal = true
    var overrides: [String: Bool] = [:]
    var preferences: MenuBarPreferences?
}

protocol BaselineStore {
    func read() throws -> Baseline?
    func write(_ baseline: Baseline) throws
    func remove() throws
}

struct FileBaselineStore: BaselineStore {
    let url: URL
    func read() throws -> Baseline? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let baseline = try JSONDecoder().decode(Baseline.self, from: Data(contentsOf: url))
        guard baseline.version == 1 else { throw RimError.message("Unsupported recovery data. No settings will be changed.") }
        return baseline
    }
    func write(_ baseline: Baseline) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(baseline).write(to: url, options: .atomic)
    }
    func remove() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}

// Decides when Rim retries after an automatic apply fails, for example while a
// display is being connected or disconnected. Retries are bounded. Only wake or
// a change in the set of connected displays renews the budget, so the work-area
// notifications that recovery itself posts cannot start a retry loop.
// A manual pause is never resumed: the app calls reset() when the user takes over.
struct AutoResume {
    static let delays: [TimeInterval] = [1, 2, 4, 8, 16]
    private(set) var active = false
    private(set) var exhausted = false
    private var attempts = 0
    private var displays: Set<String> = []

    // Records a failed automatic apply. Returns the delay before the next retry,
    // or nil when the budget is spent until displays change or the Mac wakes.
    mutating func failed(displays: Set<String>) -> TimeInterval? {
        active = true
        self.displays = displays
        guard attempts < Self.delays.count else { exhausted = true; return nil }
        defer { attempts += 1 }
        return Self.delays[attempts]
    }

    // Returns true when a display or wake event should start a new round of retries.
    mutating func renew(displays: Set<String>, wake: Bool) -> Bool {
        guard active, wake || displays != self.displays else { return false }
        attempts = 0
        exhausted = false
        self.displays = displays
        return true
    }

    // Settings applied, or the user paused, resumed, or quit.
    mutating func reset() { self = AutoResume() }
}

enum RimError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

// Persist the complete baseline BEFORE any mutation. Match displays by UUID,
// never by the transient CGDirectDisplayID, including after unplug/reconnect.
final class MenuBarController {
    let system: MenuBarSystem
    let store: BaselineStore
    private(set) var active = false

    init(system: MenuBarSystem, store: BaselineStore) { self.system = system; self.store = store }

    func apply(settings: AppSettings = .standard) throws {
        let displays = try system.displays()
        guard !displays.isEmpty else { throw RimError.message("No active displays were found.") }
        var baseline = try store.read() ?? Baseline(autohide: system.autohide())
        if !baseline.restoreGlobal {
            baseline.autohide = try system.autohide()
            baseline.preferences = try system.preferences()
        }
        if baseline.preferences == nil { baseline.preferences = try system.preferences() }
        baseline.restoreGlobal = true
        for display in displays where baseline.overrides[display.uuid] == nil {
            baseline.overrides[display.uuid] = try system.visibilityOverride(display)
        }
        try store.write(baseline)
        do {
            var changed = !active
            if try system.preferences() != .managed { try system.setPreferences(.managed); changed = true }
            // The override forces visibility. External screens follow native autohide.
            if try !system.autohide() { try system.setAutohide(true); changed = true }
            for display in displays {
                let visible = settings.mode(for: display) == .alwaysVisible
                if try system.visibilityOverride(display) != visible {
                    try system.setVisibilityOverride(visible, on: display)
                    changed = true
                }
            }
            if changed { try system.publishChanges() }
            active = true
        } catch {
            active = false
            // A failed apply must not leave a partially changed configuration.
            do { try restore() } catch let recovery {
                throw RimError.message("Unable to apply settings or complete recovery: \(recovery.localizedDescription)")
            }
            throw error
        }
    }

    func restore() throws {
        active = false
        guard var baseline = try store.read() else { return }
        let displays = try system.displays()
        let hasConnectedRecord = displays.contains { baseline.overrides[$0.uuid] != nil }
        guard baseline.restoreGlobal || hasConnectedRecord else { return }
        if !baseline.restoreGlobal {
            // A previously disconnected display returned after global recovery.
            // Journal today's global state before the publication pulse.
            baseline.autohide = try system.autohide()
            baseline.preferences = try system.preferences()
            baseline.restoreGlobal = true
        }
        for display in displays where baseline.overrides[display.uuid] == nil {
            baseline.overrides[display.uuid] = try system.visibilityOverride(display)
        }
        try store.write(baseline)
        // Native autohide changes can clear the per-display overrides, so restore
        // global settings first, then display overrides, then published geometry.
        // Keep the entire journal until all three steps succeed.
        if let preferences = baseline.preferences { try system.setPreferences(preferences) }
        try system.setAutohide(baseline.autohide)
        for display in displays {
            guard let original = baseline.overrides[display.uuid] else { continue }
            try system.setVisibilityOverride(original, on: display)
        }
        try system.publishChanges()
        baseline.restoreGlobal = false
        for display in displays { baseline.overrides.removeValue(forKey: display.uuid) }
        // Disconnected screens remain in the journal for their next connection.
        if !baseline.restoreGlobal && baseline.overrides.isEmpty { try store.remove() }
        else { try store.write(baseline) }
    }
}
