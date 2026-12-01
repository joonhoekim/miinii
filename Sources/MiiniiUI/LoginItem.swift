import AppKit
import ServiceManagement

/// Whether macOS opens the app at login. Asked each time, as it can be changed in System Settings too.
@MainActor
protocol LoginItem {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
    func openSettings()
}

@MainActor
struct MainLoginItem: LoginItem {
    var status: SMAppService.Status { SMAppService.mainApp.status }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
    func openSettings() { SMAppService.openSystemSettingsLoginItems() }

    /// Nil where it does not run from an app bundle, which is what can be registered.
    static func current() -> (any LoginItem)? {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" ? MainLoginItem() : nil
    }
}

extension App {
    static let askedKey = "askedOpenAtLogin"

    /// Once, and not where it is decided already.
    var shouldAskAboutLogin: Bool {
        // Read first, at every launch: that is when macOS notices that the app was moved, and where from
        // it is opened at login.
        guard let status = login?.status, !defaults.bool(forKey: Self.askedKey) else { return false }
        return status != .enabled && status != .requiresApproval
    }

    func askAboutLogin() {
        guard shouldAskAboutLogin else { return }
        let yes = ask("Open miinii at login?",
                      "You can change this later: click miinii in the menu bar and choose Open at Login.",
                      button: "Open at Login", cancel: "Not Now")
        // Only once answered: where the app ends before that, it asks again.
        defaults.set(true, forKey: Self.askedKey)
        if yes { setLogin(true) }
    }

    func addLogin(to menu: NSMenu) {
        guard let login else { return }
        let status = login.status
        let title = status == .requiresApproval ? "Open at Login (Allow in System Settings…)" : "Open at Login"
        let item = add(to: menu, title, #selector(toggleLogin))
        item.state = status == .enabled ? .on : status == .requiresApproval ? .mixed : .off
    }

    @objc func toggleLogin() {
        guard let login else { return }
        defaults.set(true, forKey: Self.askedKey)
        // Switched off in System Settings: only there it can be switched on again.
        if login.status == .requiresApproval { return login.openSettings() }
        setLogin(login.status != .enabled)
    }

    private func setLogin(_ on: Bool) {
        guard let login else { return }
        do {
            if on { try login.register() } else { try login.unregister() }
        } catch {
            // Registering what was switched off in System Settings fails too, and is not a failure to report.
            if login.status != .requiresApproval { return warn("Open at Login could not be changed", error.localizedDescription) }
        }
        if on, login.status == .requiresApproval { login.openSettings() }
    }
}
