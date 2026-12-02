import Foundation
import ServiceManagement
import HotGoalCore

enum FanHelperRegistrationState {
    case notRegistered
    case enabled
    case requiresApproval
    case notFound
}

@MainActor
final class FanHelperServiceManager {
    private static let helperBuildKey = "helperBuild"
    private let service = SMAppService.daemon(plistName: fanHelperPlistName)
    private var cache = HelperStatusCache<FanHelperRegistrationState>()
    private let currentBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String

    /// Cached, because the refresh loop reads this several times per tick and every live
    /// `SMAppService.status` call costs a code-signature check in system daemons.
    var state: FanHelperRegistrationState {
        cache.status(now: ProcessInfo.processInfo.systemUptime) {
            switch service.status {
            case .notRegistered: .notRegistered
            case .enabled: .enabled
            case .requiresApproval: .requiresApproval
            case .notFound: .notFound
            @unknown default: .notFound
            }
        }
    }

    /// Makes the next `state` read ask SMAppService. Only for moments the user is actively
    /// looking at or changing the status, never from the refresh loop.
    func invalidateState() {
        cache.invalidate()
    }

    func register() throws {
        defer {
            // Callers read `state` right after this, on success and failure alike.
            cache.invalidate()
            // Recorded even when registration waits for approval: launchd starts the helper
            // from this bundle once the user approves it, so it never needs a restart.
            UserDefaults.standard.set(currentBuild, forKey: Self.helperBuildKey)
        }
        try service.register()
    }

    /// launchd keeps the helper running across app updates, still executing the binary of the
    /// bundle it started from. Once an update deletes that bundle, the app can no longer resolve
    /// the helper's code signature (errSecCSNoSuchCode) and rejects every reply, so fan control
    /// stops until the Mac restarts. True on the first launch of a new build with an enabled helper.
    var helperPredatesCurrentBuild: Bool {
        state == .enabled && UserDefaults.standard.string(forKey: Self.helperBuildKey) != currentBuild
    }

    /// Stops the running helper and starts one from this bundle. BackgroundTaskManagement keeps
    /// the user's approval across the unregister, so no prompt appears.
    func restartHelper() async throws {
        // A fresh instance, not `service`: the async unregister runs off the MainActor, and Swift 6.1
        // rejects sending it the non-Sendable SMAppService this actor-isolated object stores.
        try await SMAppService.daemon(plistName: fanHelperPlistName).unregister()
        // BackgroundTaskManagement can reject an immediate re-registration after a successful unregister.
        try await Task.sleep(for: .seconds(2))
        try register()
    }

    /// The single funnel to System Settings, so no caller can open the pane without the
    /// guidance chip that tells the user what to do once they get there.
    func openApprovalSettings() {
        SMAppService.openSystemSettingsLoginItems()
        // Reads live while the chip is up and refreshes the cache, so the refresh loop sees
        // the approval on its next tick. Strong capture: `--show-approval-chip` drops its
        // manager right after this call.
        HelperApprovalOverlay.shared.show {
            self.invalidateState()
            return self.state == .enabled
        }
    }
}
