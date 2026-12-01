import AppKit

setbuf(stdout, nil)
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let system = try SkyLight()
var previous = ""
let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
    let samples = NSScreen.screens.map { screen in
        "\(screen.localizedName):top=\(screen.frame.maxY - screen.visibleFrame.maxY)"
    }.joined(separator: ",")
    let value = "\(samples) hidden=\((try? system.autohide()) == true)"
    if value != previous { print(value); previous = value }
}
let observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in print("SCREEN PARAMETERS CHANGED") }
let distributed = DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceMenuBarHidingChangedNotification"), object: nil, queue: .main) { _ in print("HIDING NOTIFICATION") }
print("READY")
let deadline = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { _ in exit(0) }
app.run()
withExtendedLifetime((timer, observer, distributed, deadline)) {}
