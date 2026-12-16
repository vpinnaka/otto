import Foundation
import SweepCore
import ServiceManagement

/// The "Launch at login" switch. Off until the user turns it on.
///
/// Uses `SMAppService`, the system's own login-item mechanism: no helper tool, no
/// launch agent file, and the user can also remove it in System Settings.
@MainActor
final class LoginItemModel: ObservableObject {

    /// `false` in sandbox mode and when running the bare executable outside an app bundle.
    let isAvailable: Bool
    @Published private(set) var isEnabled = false
    @Published private(set) var note: String?

    init(isAvailable: Bool) {
        self.isAvailable = isAvailable && Bundle.main.bundleURL.pathExtension == "app"
        refresh()
    }

    func refresh() {
        guard isAvailable else { return }
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    func setEnabled(_ enabled: Bool) {
        guard isAvailable else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            note = nil
        } catch {
            note = "Couldn't change the login item: \(error.localizedDescription)"
        }
        refresh()
        if enabled, SMAppService.mainApp.status == .requiresApproval {
            note = "Allow \(Brand.name) under System Settings › General › Login Items."
        }
    }
}
