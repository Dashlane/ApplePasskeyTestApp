import AuthenticationServices
import SwiftUI
import UIKit

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var selected = SharedSettings.selectedAlgorithm
    @State private var honorRP = SharedSettings.honorRPAlgorithms
    @State private var setUV = SharedSettings.setUserVerifiedFlag
    @State private var syncWithICloud = SharedSettings.syncWithICloud
    @State private var acceptConditional = SharedSettings.acceptConditionalCreate
    @State private var conditionalUP = SharedSettings.conditionalCreateUserPresent
    @State private var aaguidText = SharedSettings.aaguid.uuidString.lowercased()
    @StateObject private var passkeys = PasskeyListModel()
    private var credentials: [StoredCredential] { passkeys.credentials }
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                setupSection

                Section {
                    Toggle("Fall back to the RP's algorithms", isOn: $honorRP)
                } footer: {
                    Text(honorRP
                         ? "If the website doesn't list \(selected.name), the first algorithm it lists that this app supports is used instead."
                         : "Every new passkey uses \(selected.name), whatever the website asks for.")
                }

                Section {
                    Toggle("Set UV flag", isOn: $setUV)
                } footer: {
                    Text(setUV
                         ? "New passkeys and sign-ins claim the user was verified (UV = 1)."
                         : "New passkeys and sign-ins don't claim user verification (UV = 0). Websites that require it should reject them.")
                }

                aaguidSection

                Section {
                    Toggle("Accept conditional create", isOn: $acceptConditional)
                    if acceptConditional {
                        Toggle("Set UP flag", isOn: $conditionalUP)
                    }
                } header: {
                    Text("Conditional create")
                } footer: {
                    Text(acceptConditional
                         ? "Websites' automatic passkey upgrades (mediation \"conditional\") create a passkey with no prompt, without checking for a saved password. \(conditionalUP ? "It claims user presence (UP = 1)." : "It doesn't claim user presence (UP = 0), as WebAuthn allows for conditional create.") Needs iOS 18 or macOS 15."
                         : "Websites' automatic passkey upgrades (mediation \"conditional\") are declined, as a password manager does when its conditions aren't met.")
                }

                Section {
                    Toggle("Sync with iCloud Keychain", isOn: $syncWithICloud)
                } footer: {
                    Text(syncWithICloud
                         ? "New passkeys sync to your other iPhones, iPads and Macs signed in to the same Apple Account with iCloud Keychain on. Existing passkeys keep their setting."
                         : "New passkeys stay on this device. Existing passkeys keep their setting.")
                }

                ForEach(AlgorithmFamily.allCases) { family in
                    Section(family.rawValue) {
                        ForEach(PasskeyAlgorithm.allCases.filter { $0.family == family }) { alg in
                            algorithmRow(alg)
                        }
                    }
                }

                Section {
                    if credentials.isEmpty {
                        Text("None yet").foregroundStyle(.secondary)
                    }
                    ForEach(credentials) { credential in
                        Button {
                            openWebsite(of: credential)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(credential.rpID).font(.headline)
                                    Text(credential.userName).font(.subheadline)
                                    Text("\(credential.algorithm.label) · \(credential.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if credential.isConditional {
                                        Label("Created by conditional create", systemImage: "wand.and.stars")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    if let deletion = credential.deletedByWebsite {
                                        Label("Deleted by the website \(deletion.date.formatted(date: .abbreviated, time: .shortened)) (\(deletion.signal))",
                                              systemImage: "xmark.circle")
                                            .font(.caption)
                                            .foregroundStyle(.red)
                                    }
                                }
                                .foregroundStyle(.primary)
                                .opacity(credential.isDeletedByWebsite ? 0.6 : 1)
                                Spacer()
                                Image(systemName: credential.isSynced ? "icloud" : "iphone")
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel(credential.isSynced ? "Synced with iCloud Keychain" : "This device only")
                                Image(systemName: "safari").foregroundStyle(.tint)
                            }
                            .contentShape(Rectangle())
                        }
                        .swipeActions(edge: .leading) {
                            if credential.isDeletedByWebsite {
                                Button("Restore") { restore(credential) }.tint(.green)
                            }
                        }
                        .contextMenu {
                            if credential.isDeletedByWebsite {
                                Button("Restore", systemImage: "arrow.uturn.backward") { restore(credential) }
                            }
                        }
                    }
                    .onDelete(perform: delete)
                } header: {
                    Text("Saved passkeys")
                } footer: {
                    if credentials.contains(where: \.isDeletedByWebsite) {
                        Text("Passkeys a website deleted with the WebAuthn Signals API are kept here but no longer offered when signing in from the system sheet. Swipe right on one to restore it.")
                    }
                }
            }
            .navigationTitle("Passkey Algorithm")
            .refreshable { reload() }
        }
        .onAppear(perform: reload)
        // iCloud Keychain sends no notification when passkeys arrive from or change on other devices,
        // so check for changes every two seconds while the app is on screen. "Inactive" counts: on the Mac, the
        // window stays visible while Safari is in front. Mac apps aren't suspended, so the Mac always checks.
        .task(id: scenePhase) {
            #if !targetEnvironment(macCatalyst)
            guard scenePhase != .background else {
                Log.info("Live update: polling paused (scene phase \(scenePhase))")
                return
            }
            #endif
            Log.info("Live update: polling every 2 s (scene phase \(scenePhase))")
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                passkeys.reloadIfChanged()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                reload()
                // Passkeys may have arrived from other devices through iCloud Keychain.
                CredentialStore.shared.refreshIdentityStore()
            }
        }
        .onChange(of: selected) { _, value in
            SharedSettings.selectedAlgorithm = value
            Log.info("User selected \(value.label)")
        }
        .onChange(of: honorRP) { _, value in
            SharedSettings.honorRPAlgorithms = value
            Log.info("User set honorRP=\(value)")
        }
        .onChange(of: syncWithICloud) { _, value in
            SharedSettings.syncWithICloud = value
            Log.info("User set syncWithICloud=\(value)")
        }
        .onChange(of: acceptConditional) { _, value in
            SharedSettings.acceptConditionalCreate = value
            Log.info("User set acceptConditionalCreate=\(value)")
        }
        .onChange(of: conditionalUP) { _, value in
            SharedSettings.conditionalCreateUserPresent = value
            Log.info("User set conditionalCreateUserPresent=\(value)")
        }
        .onChange(of: setUV) { _, value in
            SharedSettings.setUserVerifiedFlag = value
            Log.info("User set UV flag=\(value)")
        }
        .onChange(of: aaguidText) { _, value in
            guard let uuid = SharedSettings.parseAAGUID(value), uuid != SharedSettings.aaguid else { return }
            SharedSettings.aaguid = uuid
            Log.info("User set AAGUID=\(uuid.uuidString.lowercased())")
        }
    }

    private var aaguidSection: some View {
        let parsed = SharedSettings.parseAAGUID(aaguidText)
        return Section {
            TextField("AAGUID", text: $aaguidText)
                .font(.body.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit {
                    if let parsed { aaguidText = parsed.uuidString.lowercased() }
                }
            HStack {
                Button("Default") { setAAGUID(SharedSettings.defaultAAGUID) }
                Spacer()
                Button("All zeros") { setAAGUID(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))) }
                Spacer()
                Button("Random") { setAAGUID(UUID()) }
            }
            .buttonStyle(.borderless)
        } header: {
            Text("AAGUID")
        } footer: {
            if parsed == nil {
                Text("Not a valid AAGUID. Enter 32 hex digits, with or without dashes. New passkeys keep using \(SharedSettings.aaguid.uuidString.lowercased()).")
                    .foregroundStyle(.red)
            } else if parsed == SharedSettings.defaultAAGUID {
                Text("New passkeys use Passkey Test's own AAGUID.")
            } else {
                Text("New passkeys claim to come from the authenticator with this AAGUID.")
            }
        }
    }

    /// Opens https://<RP ID> in the default browser, to sign in with the passkey from there.
    private func openWebsite(of credential: StoredCredential) {
        var components = URLComponents()
        components.scheme = "https"
        components.host = credential.rpID
        guard let url = components.url else {
            Log.error("Can't build a URL from RP ID \(credential.rpID)")
            return
        }
        Log.info("Opening \(url.absoluteString) for passkey \(credential.credentialID.hex)")
        openURL(url)
    }

    private func setAAGUID(_ uuid: UUID) {
        aaguidText = uuid.uuidString.lowercased()
    }

    @ViewBuilder
    private var setupSection: some View {
        Section {
            #if targetEnvironment(macCatalyst)
            Text("Turn on this app in System Settings › General › AutoFill & Passwords (macOS 15+) or System Settings › Passwords › Password Options (macOS 14), pick an algorithm below, then create a passkey on a website in Safari and choose Passkey Test.")
                .font(.footnote)
            #else
            Text("Turn on this app in Settings › General › AutoFill & Passwords, pick an algorithm below, then create a passkey on a website and choose Passkey Test.")
                .font(.footnote)
            if #available(iOS 18.0, *) {
                Button("Open AutoFill Settings") {
                    Task { try? await ASSettingsHelper.openCredentialProviderAppSettings() }
                }
            }
            #endif
            NavigationLink("Logs") { LogView() }
        }
    }

    private func algorithmRow(_ alg: PasskeyAlgorithm) -> some View {
        Button {
            selected = alg
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(alg.label).foregroundStyle(alg.isAvailable ? .primary : .secondary)
                    Text(alg.unavailableReason ?? alg.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if alg == selected {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
        }
        .disabled(!alg.isAvailable)
    }

    private func reload() {
        passkeys.reload()
    }

    private func restore(_ credential: StoredCredential) {
        CredentialStore.shared.restore(id: credential.credentialID)
        reload()
    }

    private func delete(at offsets: IndexSet) {
        let ids = Set(offsets.map { credentials[$0].credentialID })
        try? CredentialStore.shared.delete(ids: ids)
        reload()
    }
}

/// The saved passkeys, kept up to date while the app runs:
/// - right away when the extension (or the app) changes a passkey, through a Darwin notification;
/// - within two seconds when iCloud Keychain syncs a change, by polling a cheap fingerprint (see ContentView).
final class PasskeyListModel: ObservableObject {
    @Published private(set) var credentials: [StoredCredential] = []
    private var fingerprint: Set<Keychain.Item> = []

    init() {
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), observer, { _, observer, _, _, _ in
            guard let observer else { return }
            let model = Unmanaged<PasskeyListModel>.fromOpaque(observer).takeUnretainedValue()
            DispatchQueue.main.async {
                Log.info("Live update: change notification received")
                model.reload()
            }
        }, CredentialStore.didChangeNotification as CFString, nil, .deliverImmediately)
        Log.info("Live update: listening for \(CredentialStore.didChangeNotification)")
    }

    deinit {
        CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque())
    }

    func reload() {
        fingerprint = CredentialStore.shared.fingerprint()
        let latest = CredentialStore.shared.all().sorted { $0.createdAt > $1.createdAt }
        guard latest != credentials else { return }
        Log.info("Live update: list now shows \(latest.count) passkey(s), was \(credentials.count)")
        withAnimation { credentials = latest }
    }

    /// Reloads only if a passkey was added, changed or deleted since the last reload.
    func reloadIfChanged() {
        let current = CredentialStore.shared.fingerprint()
        guard current != fingerprint else { return }
        Log.info("Live update: polling saw a Keychain change (\(fingerprint.count) → \(current.count) item(s))")
        reload()
    }
}

/// Shows the shared log written by both the app and the extension.
struct LogView: View {
    @State private var text = ""
    @State private var copied = false

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "No logs yet. Try creating a passkey on a website, then come back." : text)
                .font(.system(.caption2, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle("Logs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = text
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
                ShareLink(item: text)
                Button(role: .destructive) {
                    Log.clear()
                    reload()
                } label: {
                    Image(systemName: "trash")
                }
            }
        }
        .refreshable { reload() }
        .onAppear(perform: reload)
    }

    private func reload() {
        text = Log.read()
        copied = false
    }
}
