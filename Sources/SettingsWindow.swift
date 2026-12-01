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

/// Container whose origin is the top-left so short content sits at the top of the scroll view.
private final class FlippedContentView: NSView {
    override var isFlipped: Bool { true }
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let onChange: (AppSettings) throws -> Void
    private let loginItems: LoginItemManaging

    private var settings = AppSettings.standard
    private var displays: [Display] = []
    private var paused = false
    private var runtimeError: String?
    private var actionError: String?
    private var loginStatus: SMAppService.Status = .notRegistered
    private var loginError: String?

    private let scrollView = NSScrollView()
    private let documentView = FlippedContentView()
    private var popupActions: [ObjectIdentifier: (Int) -> Void] = [:]
    private var rebuildScheduled = false
    private var activationObserver: NSObjectProtocol?

    init(loginItems: LoginItemManaging = MainAppLoginItemManager(), onChange: @escaping (AppSettings) throws -> Void) {
        self.loginItems = loginItems
        self.onChange = onChange
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 500),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Rim Settings"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 460, height: 320)
        window.setFrameAutosaveName("RimSettingsWindow")
        window.center()
        super.init(window: window)
        window.delegate = self
        configureScrollView(in: window)
        refreshLoginStatus()
        rebuild()
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, self.window?.isVisible == true else { return }
            let oldStatus = self.loginStatus
            self.refreshLoginStatus()
            if oldStatus != self.loginStatus { self.scheduleRebuild() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    deinit {
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }
    }

    // MARK: Public API

    func update(settings: AppSettings, displays: [Display], paused: Bool, error: String?) {
        let changed = self.settings != settings || self.displays != displays || self.paused != paused || self.runtimeError != error
        let previousLoginStatus = loginStatus
        self.settings = settings
        self.displays = displays
        self.paused = paused
        self.runtimeError = error
        refreshLoginStatus()
        if changed || previousLoginStatus != loginStatus { scheduleRebuild() }
    }

    func show() {
        refreshLoginStatus()
        rebuild()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Window is reused; closing only hides it.
    }

    // MARK: Layout

    private func configureScrollView(in window: NSWindow) {
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.documentView = documentView
        scrollView.setAccessibilityLabel("Rim Settings")
        window.contentView = scrollView
        documentView.translatesAutoresizingMaskIntoConstraints = false
        let clip = scrollView.contentView
        NSLayoutConstraint.activate([
            documentView.topAnchor.constraint(equalTo: clip.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
        ])
    }

    private func scheduleRebuild() {
        guard !rebuildScheduled else { return }
        rebuildScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.rebuildScheduled = false
            self.rebuild()
        }
    }

    private func rebuild() {
        let scrollOrigin = scrollView.contentView.bounds.origin
        popupActions.removeAll()
        documentView.subviews.forEach { $0.removeFromSuperview() }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 16
        root.translatesAutoresizingMaskIntoConstraints = false
        root.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        documentView.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: documentView.topAnchor),
            root.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
        ])

        func add(_ view: NSView) {
            root.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true
        }

        if paused {
            add(noteLabel("Rim is paused. Changes are saved and will apply when you resume.", symbol: "pause.circle"))
        }
        if let message = actionError ?? runtimeError {
            add(noteLabel(message, symbol: "exclamationmark.triangle.fill", isError: true))
        }

        add(section(title: "Menu Bar", rows: menuBarRows(), footer: resetButtonRow()))
        add(section(title: "Connected Displays", rows: displayRows(), footer: nil))
        add(section(title: "General", rows: generalRows(), footer: nil))
        add(versionLabel())
        documentView.layoutSubtreeIfNeeded()
        scrollView.contentView.scroll(to: scrollOrigin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func section(title: String, rows: [NSView], footer: NSView?) -> NSView {
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        heading.setAccessibilityRole(.staticText)

        let inner = NSStackView()
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 10
        inner.translatesAutoresizingMaskIntoConstraints = false
        for row in rows {
            inner.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
        }

        let box = NSBox()
        box.boxType = .primary
        box.titlePosition = .noTitle
        box.contentViewMargins = NSSize(width: 12, height: 10)
        let content = NSView()
        box.contentView = content
        content.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: content.topAnchor),
            inner.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            inner.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            inner.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            box.heightAnchor.constraint(equalTo: inner.heightAnchor, constant: 20),
        ])
        box.setAccessibilityLabel(title)

        let outer = NSStackView(views: [heading, box])
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 6
        box.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true
        if let footer {
            outer.addArrangedSubview(footer)
            footer.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true
            outer.setCustomSpacing(10, after: box)
        }
        return outer
    }

    private func row(title: String, detail: String?, control: NSView) -> NSView {
        let titleField = NSTextField(labelWithString: title)
        titleField.lineBreakMode = .byTruncatingTail
        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let labels = NSStackView(views: [titleField])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        if let detail {
            let detailField = NSTextField(labelWithString: detail)
            detailField.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            detailField.textColor = .secondaryLabelColor
            labels.addArrangedSubview(detailField)
        }
        labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = NSStackView(views: [labels, spacer, control])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 12
        return stack
    }

    private func noteLabel(_ text: String, symbol: String, isError: Bool = false) -> NSView {
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = isError ? .systemRed : .secondaryLabelColor
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setAccessibilityElement(false)

        let label = NSTextField(wrappingLabelWithString: text)
        label.textColor = isError ? .systemRed : .secondaryLabelColor
        label.setAccessibilityLabel(isError ? "Error: \(text)" : text)

        let stack = NSStackView(views: [icon, label])
        stack.orientation = .horizontal
        stack.alignment = .firstBaseline
        stack.spacing = 6
        return stack
    }

    // MARK: Menu bar section

    private func menuBarRows() -> [NSView] {
        [
            row(title: "Built-in Display", detail: nil, control: modePopup(
                label: "Default menu bar for built-in displays",
                selected: settings.builtInMode, includesDefault: false
            ) { [weak self] index in
                guard let self else { return }
                var candidate = self.settings
                candidate.builtInMode = MenuBarMode.allCases[index]
                self.apply(candidate)
            }),
            row(title: "External Displays", detail: nil, control: modePopup(
                label: "Default menu bar for external displays",
                selected: settings.externalMode, includesDefault: false
            ) { [weak self] index in
                guard let self else { return }
                var candidate = self.settings
                candidate.externalMode = MenuBarMode.allCases[index]
                self.apply(candidate)
            }),
        ]
    }

    private func resetButtonRow() -> NSView {
        let button = NSButton(title: "Reset to Defaults", target: self, action: #selector(resetToStandard))
        button.bezelStyle = .rounded
        button.setAccessibilityLabel("Reset menu bar settings to defaults")
        button.isEnabled = settings != .standard
        let stack = NSStackView(views: [button])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        return stack
    }

    @objc private func resetToStandard(_ sender: Any?) {
        apply(.standard)
    }

    // MARK: Displays section

    private func displayRows() -> [NSView] {
        guard !displays.isEmpty else {
            let label = NSTextField(wrappingLabelWithString: "No connected displays.")
            label.textColor = .secondaryLabelColor
            return [label]
        }
        return displays.map { display in
            let override = settings.displayModes[display.uuid]
            let popup = modePopup(
                label: "Menu bar for \(display.name)",
                selected: override, includesDefault: true
            ) { [weak self] index in
                guard let self else { return }
                var candidate = self.settings
                if index == 0 {
                    candidate.displayModes.removeValue(forKey: display.uuid)
                } else {
                    candidate.displayModes[display.uuid] = MenuBarMode.allCases[index - 1]
                }
                self.apply(candidate)
            }
            return row(title: display.name, detail: display.builtIn ? "Built-in" : "External", control: popup)
        }
    }

    private func modePopup(
        label: String, selected: MenuBarMode?, includesDefault: Bool,
        action: @escaping (Int) -> Void
    ) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        if includesDefault { popup.addItem(withTitle: "Use Default") }
        MenuBarMode.allCases.forEach { popup.addItem(withTitle: $0.title) }
        if let selected, let index = MenuBarMode.allCases.firstIndex(of: selected) {
            popup.selectItem(at: index + (includesDefault ? 1 : 0))
        } else {
            popup.selectItem(at: 0)
        }
        popup.target = self
        popup.action = #selector(popupChanged(_:))
        popup.setAccessibilityLabel(label)
        popupActions[ObjectIdentifier(popup)] = action
        return popup
    }

    @objc private func popupChanged(_ sender: NSPopUpButton) {
        popupActions[ObjectIdentifier(sender)]?(sender.indexOfSelectedItem)
    }

    private func apply(_ candidate: AppSettings) {
        defer {
            // Never rebuild inside the control's own action callback.
            scheduleRebuild()
        }
        do {
            try onChange(candidate)
            settings = candidate
            actionError = nil
        } catch {
            actionError = "Unable to apply settings. \(error.localizedDescription)"
        }
    }

    // MARK: General section

    private var loginRequestedOn: Bool {
        loginStatus == .enabled || loginStatus == .requiresApproval
    }

    private func generalRows() -> [NSView] {
        let toggle = NSSwitch()
        toggle.state = loginRequestedOn ? .on : .off
        toggle.target = self
        toggle.action = #selector(loginToggled(_:))
        toggle.setAccessibilityLabel("Launch at Login")
        toggle.isEnabled = loginStatus != .notFound

        var rows: [NSView] = [row(title: "Launch at Login", detail: nil, control: toggle)]

        if loginStatus == .requiresApproval {
            let note = noteLabel("Allow Rim in System Settings.", symbol: "info.circle")
            let button = NSButton(
                title: "Open System Settings", target: self, action: #selector(openLoginItemsSettings(_:))
            )
            button.bezelStyle = .rounded
            button.setAccessibilityLabel("Open Login Items in System Settings")
            rows.append(row(title: "", detail: nil, control: button).replacingLabel(with: note))
        }
        if let loginError {
            rows.append(noteLabel(loginError, symbol: "exclamationmark.triangle.fill", isError: true))
        } else if loginStatus == .notFound {
            rows.append(noteLabel("Launch at login is unavailable here. Try moving Rim to Applications and opening it again.", symbol: "info.circle"))
        }
        return rows
    }

    private func refreshLoginStatus() {
        if loginStatus != loginItems.status { loginError = nil }
        loginStatus = loginItems.status
    }

    @objc private func loginToggled(_ sender: NSSwitch) {
        let wantsOn = sender.state == .on
        do {
            try loginItems.setEnabled(wantsOn)
            loginError = nil
        } catch {
            let action = wantsOn ? "enable" : "disable"
            loginError = "Unable to \(action) launch at login. \(error.localizedDescription)"
        }
        loginStatus = loginItems.status
        // Reflect actual state, deferred so the focused control isn't replaced mid-action.
        sender.state = loginRequestedOn ? .on : .off
        scheduleRebuild()
    }

    @objc private func openLoginItemsSettings(_ sender: Any?) {
        loginItems.openSystemSettings()
    }

    // MARK: Footer

    private func versionLabel() -> NSView {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String
        let build = info?["CFBundleVersion"] as? String
        var version = short ?? build ?? "Development"
        if let short, let build, build != short { version = "\(short) (\(build))" }
        let label = NSTextField(labelWithString: "Rim \(version)")
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .tertiaryLabelColor
        label.setAccessibilityLabel("Rim version \(version)")
        return label
    }
}

private extension NSView {
    /// Replaces the (empty) title side of a row built by `row(title:detail:control:)` with a custom view.
    func replacingLabel(with view: NSView) -> NSView {
        guard let stack = self as? NSStackView, let first = stack.arrangedSubviews.first else { return self }
        stack.removeArrangedSubview(first)
        first.removeFromSuperview()
        stack.insertArrangedSubview(view, at: 0)
        return stack
    }
}
