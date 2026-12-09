import SwiftUI

struct RegistrationView: View {
    let rpID: String
    let userName: String
    let algorithm: PasskeyAlgorithm
    let rpAlgorithms: [Int]
    let onCreate: (_ userVerified: Bool) -> Void
    let onCancel: () -> Void

    /// Starts from the app's "Set UV flag" switch; changing it here only affects this passkey's creation.
    @State private var userVerified = SharedSettings.setUserVerifiedFlag

    private var rpListsAlgorithm: Bool { rpAlgorithms.contains(algorithm.rawValue) }

    var body: some View {
        NavigationStack {
            List {
                Section("Passkey") {
                    LabeledContent("Website", value: rpID)
                    LabeledContent("User", value: userName)
                    LabeledContent("Algorithm", value: algorithm.label)
                }
                Section {
                    Toggle("Set UV flag", isOn: $userVerified)
                } footer: {
                    Text(userVerified
                         ? "The new passkey's response claims the user was verified (UV = 1)."
                         : "The new passkey's response doesn't claim user verification (UV = 0).")
                }
                Section {
                    if rpAlgorithms.isEmpty {
                        Text("Not provided by iOS").foregroundStyle(.secondary)
                    }
                    ForEach(rpAlgorithms, id: \.self) { id in
                        Text(PasskeyAlgorithm.label(forCOSE: id))
                    }
                } header: {
                    Text("Website asked for")
                } footer: {
                    if !rpAlgorithms.isEmpty && !rpListsAlgorithm {
                        Text("\(algorithm.name) is not in the website's list. It is being forced.")
                            .foregroundStyle(.orange)
                    }
                }
                Section {
                    Button("Create \(algorithm.name) Passkey") { onCreate(userVerified) }
                        .frame(maxWidth: .infinity)
                        .bold()
                }
            }
            .navigationTitle("New Passkey")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
        }
    }
}

struct CredentialPickerView: View {
    let rpID: String
    let credentials: [StoredCredential]
    let onSelect: (StoredCredential) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if credentials.isEmpty {
                    Text("No passkeys for \(rpID) in Passkey Test.").foregroundStyle(.secondary)
                }
                ForEach(credentials) { credential in
                    Button {
                        onSelect(credential)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(credential.userName).font(.headline)
                            Text(credential.algorithm.label).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(rpID)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
        }
    }
}

struct ErrorView: View {
    let message: String
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
            Text(message).multilineTextAlignment(.center)
            Button("Close", action: onClose).buttonStyle(.borderedProminent)
        }
        .padding()
    }
}
