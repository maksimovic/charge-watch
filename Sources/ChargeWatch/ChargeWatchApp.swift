import AppKit
import ServiceManagement

@main
enum ChargeWatchMain {
    @MainActor
    static func main() {
        guard Bundle.main.bundleIdentifier != nil else {
            print("Charge Watch must run as an app bundle: ./build.sh --install")
            exit(1)
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let notificationsKey = "notificationsEnabled"
    private static let acInterval: TimeInterval = 10
    private static let batteryInterval: TimeInterval = 60
    private static let problemResetDelay: TimeInterval = 60

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let notifier = Notifier()
    private let updates = UpdateChecker()
    private var rules = ChargeRules()
    private var events: PowerEvents?
    private var timer: Timer?
    private var timerInterval: TimeInterval = 0
    private var snapshot = PowerSnapshot()
    private var verdict = Verdict(level: .neutral, title: "Starting…")
    private var notifiedProblem: ProblemKind?
    private var problemClearedAt: Date?
    private var menuIsOpen = false
    private var loginError: String?

    private var notificationsEnabled: Bool {
        UserDefaults.standard.bool(forKey: Self.notificationsKey)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [Self.notificationsKey: true])
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        events = PowerEvents { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        if notificationsEnabled {
            notifier.requestPermission { [weak self] in
                MainActor.assumeIsolated { self?.rebuildMenuIfOpen() }
            }
        }
        refresh()
    }

    private func refresh() {
        snapshot = PowerReader.read()
        verdict = rules.evaluate(snapshot)
        handleProblemNotification()
        updateIcon()
        scheduleTimer()
        rebuildMenuIfOpen()
        updates.checkIfDue { [weak self] in
            MainActor.assumeIsolated { self?.rebuildMenuIfOpen() }
        }
    }

    private func scheduleTimer() {
        let interval = snapshot.onAC ? Self.acInterval : Self.batteryInterval
        guard timer == nil || interval != timerInterval else { return }
        timer?.invalidate()
        timerInterval = interval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = interval / 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func handleProblemNotification() {
        guard let problem = verdict.problem else {
            guard notifiedProblem != nil else { return }
            let clearedAt = problemClearedAt ?? snapshot.time
            problemClearedAt = clearedAt
            if snapshot.time.timeIntervalSince(clearedAt) >= Self.problemResetDelay {
                notifiedProblem = nil
                problemClearedAt = nil
            }
            return
        }
        problemClearedAt = nil
        guard problem != notifiedProblem else { return }
        notifiedProblem = problem
        if notificationsEnabled, let body = verdict.notificationBody {
            notifier.post(title: verdict.title, body: body)
        }
    }

    private func updateIcon() {
        statusItem.button?.image = icon(for: verdict.level)
        statusItem.button?.toolTip = "Charge Watch: \(verdict.title)"
    }

    private func icon(for level: Verdict.Level) -> NSImage? {
        let symbols: [String]
        let color: NSColor
        switch level {
        case .neutral:
            symbols = ["bolt.fill"]
            color = .systemGray
        case .ok:
            symbols = ["bolt.fill"]
            color = .systemGreen
        case .warning:
            symbols = ["bolt.fill"]
            color = .systemOrange
        case .problem:
            symbols = ["bolt.trianglebadge.exclamationmark.fill", "exclamationmark.triangle.fill"]
            color = .systemRed
        }
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let image = symbols
            .lazy
            .compactMap { NSImage(systemSymbolName: $0, accessibilityDescription: "Charge Watch") }
            .first?
            .withSymbolConfiguration(config)
        image?.isTemplate = false
        return image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        rebuildMenu()
        let shownPermission = notifier.permission
        notifier.refreshPermission { [weak self] in
            MainActor.assumeIsolated {
                // Rebuilding while the menu opens makes macOS size it one row too tall.
                guard let self, self.notifier.permission != shownPermission else { return }
                self.rebuildMenuIfOpen()
            }
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuIsOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        menuIsOpen = false
    }

    private func rebuildMenuIfOpen() {
        if menuIsOpen {
            rebuildMenu()
        }
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        let headline = infoItem(verdict.title)
        headline.attributedTitle = NSAttributedString(
            string: verdict.title,
            attributes: [.font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)]
        )
        menu.addItem(headline)
        if let detail = verdict.detail {
            menu.addItem(infoItem(detail))
        }

        menu.addItem(.separator())
        statusLines().forEach { menu.addItem(infoItem($0)) }

        menu.addItem(.separator())
        addLoginItems()
        addNotificationItems()

        menu.addItem(.separator())
        if let release = updates.available {
            let update = NSMenuItem(title: "Update available: \(release.version)…", action: #selector(openRelease), keyEquivalent: "")
            update.target = self
            menu.addItem(update)
        }
        let quit = NSMenuItem(title: "Quit Charge Watch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
    }

    private func statusLines() -> [String] {
        var lines: [String] = []
        if snapshot.onAC {
            lines.append("Charger: \(snapshot.adapterName ?? "unknown")")
            var power: [String] = []
            if let watts = snapshot.adapterWatts {
                var text = "\(watts) W"
                if let mv = snapshot.adapterVoltageMV, let ma = snapshot.adapterCurrentMA, mv > 0, ma > 0 {
                    text += " (\(decimal(mv)) V × \(decimal(ma)) A)"
                }
                power.append(text)
            }
            if let label = snapshot.adapterKind.label {
                power.append(label)
            }
            if !power.isEmpty {
                lines.append("Charger power: \(power.joined(separator: ", "))")
            }
            if let powerIn = snapshot.powerInWatts {
                var text = "Coming in: \(Int(powerIn.rounded())) W"
                if let load = snapshot.systemLoadWatts {
                    text += ", laptop uses \(Int(load.rounded())) W"
                }
                lines.append(text)
            }
        } else {
            lines.append("Charger: not connected")
        }
        if let percent = snapshot.percent {
            var text = "Battery: \(percent)%"
            if let watts = snapshot.batteryWatts, abs(watts) >= 0.5 {
                text += ", \(signedWatts(watts))"
            }
            if snapshot.onAC, let minutes = snapshot.minutesToFull {
                text += ", full in \(duration(minutes))"
            }
            lines.append(text)
        }
        let changes = rules.connectionChanges.count
        if changes > 0 {
            lines.append("Connection changes in the last \(Int(ChargeRules.changeWindow)) s: \(changes)")
        }
        return lines
    }

    private func addLoginItems() {
        let status = SMAppService.mainApp.status
        let item = NSMenuItem(title: "Start at Login", action: #selector(toggleLoginItem), keyEquivalent: "")
        item.target = self
        item.state = status == .enabled ? .on : .off
        menu.addItem(item)
        if status == .requiresApproval {
            let approve = NSMenuItem(title: "Allow it in System Settings › Login Items…", action: #selector(openLoginItemSettings), keyEquivalent: "")
            approve.target = self
            menu.addItem(approve)
        }
        if let loginError {
            menu.addItem(infoItem("Start at login failed: \(loginError)"))
        }
    }

    private func addNotificationItems() {
        let item = NSMenuItem(title: "Notifications", action: #selector(toggleNotifications), keyEquivalent: "")
        item.target = self
        item.state = notificationsEnabled ? .on : .off
        menu.addItem(item)
        if notificationsEnabled, let error = notifier.requestError {
            menu.addItem(infoItem("Notifications unavailable: \(error)"))
        } else if notificationsEnabled, notifier.permission == .denied {
            let blocked = NSMenuItem(title: "Notifications are blocked in System Settings…", action: #selector(openNotificationSettings), keyEquivalent: "")
            blocked.target = self
            menu.addItem(blocked)
        }
    }

    private func infoItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = true
        return item
    }

    private func setLoginItem(enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
    }

    @objc private func toggleLoginItem() {
        setLoginItem(enabled: SMAppService.mainApp.status != .enabled)
        if SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    @objc private func openLoginItemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    @objc private func toggleNotifications() {
        let enabled = !notificationsEnabled
        UserDefaults.standard.set(enabled, forKey: Self.notificationsKey)
        if enabled {
            notifier.requestPermission { [weak self] in
                MainActor.assumeIsolated { self?.rebuildMenuIfOpen() }
            }
        }
    }

    @objc private func openRelease() {
        if let release = updates.available {
            NSWorkspace.shared.open(release.htmlURL)
        }
    }

    @objc private func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func decimal(_ milli: Int) -> String {
        milli % 1000 == 0 ? "\(milli / 1000)" : String(format: "%.1f", Double(milli) / 1000)
    }

    private func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}
