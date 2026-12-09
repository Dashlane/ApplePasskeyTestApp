import AuthenticationServices
import SwiftUI

@main
struct PasskeyTestAppApp: App {
    init() {
        Log.info("App launched. \(ProcessInfo.processInfo.operatingSystemVersionString). App Group \(appGroupIdentifier): \(Log.fileURL == nil ? "MISSING" : "OK"). Selected algorithm: \(SharedSettings.selectedAlgorithm.label), honorRP=\(SharedSettings.honorRPAlgorithms). Stored passkeys: \(CredentialStore.shared.all().count)")
        ASCredentialIdentityStore.shared.getState { state in
            Log.info("Provider enabled in Settings › AutoFill & Passwords: \(state.isEnabled)")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
