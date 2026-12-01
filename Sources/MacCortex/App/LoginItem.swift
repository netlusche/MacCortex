import Foundation
import Observation
import ServiceManagement

/// „Beim Anmelden starten“ über `SMAppService` (macOS 13+).
@MainActor
@Observable
final class LoginItem {
    private(set) var status: SMAppService.Status = SMAppService.mainApp.status
    private(set) var lastError: String?

    var isEnabled: Bool { status == .enabled }
    var needsApproval: Bool { status == .requiresApproval }

    /// Die App liegt im Build-Ordner des Projekts – nach einem Neubau ändert sich ihre Signatur.
    var isRunningFromBuildFolder: Bool {
        Bundle.main.bundlePath.contains("/build/")
    }

    func refresh() {
        status = SMAppService.mainApp.status
    }

    func setEnabled(_ enabled: Bool) {
        lastError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            lastError = error.localizedDescription
        }
        refresh()
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
