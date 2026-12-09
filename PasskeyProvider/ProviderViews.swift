import SwiftUI

struct RegistrationView: View {
    let rpID: String
    let userName: String
    let rpAlgorithms: [Int]
    let onCreate: (_ algorithm: PasskeyAlgorithm, _ userVerified: Bool) -> Void
    let onCancel: () -> Void

    /// Starts from the app's selection (or the RP fallback); changing it here only affects this passkey.
    @State private var algorithm: PasskeyAlgorithm
    /// Starts from the app's "Set UV flag" switch; changing it here only affects this passkey's creation.
    @State private var userVerified = SharedSettings.setUserVerifiedFlag

    init(rpID: String,
         userName: String,
         algorithm: PasskeyAlgorithm,
         rpAlgorithms: [Int],
         onCreate: @escaping (_ algorithm: PasskeyAlgorithm, _ userVerified: Bool) -> Void,
         onCancel: @escaping () -> Void) {
        self.rpID = rpID
        self.userName = userName
        self.rpAlgorithms = rpAlgorithms
        self.onCreate = onCreate
        self.onCancel = onCancel
        _algorithm = State(initialValue: algorithm)
    }

    private var rpListsAlgorithm: Bool { rpAlgorithms.contains(algorithm.rawValue) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Website", value: rpID)
                    LabeledContent("User", value: userName)
                    LabeledContent("Algorithm", value: algorithm.label)
                } header: {
                    Text("Passkey")
                } footer: {
                    if !rpAlgorithms.isEmpty && !rpListsAlgorithm {
                        Text("\(algorithm.name) is not in the website's list. It is being forced.")
                            .foregroundStyle(.orange)
                    }
                }
                Section {
                    Toggle("Set UV flag", isOn: $userVerified)
                } footer: {
                    Text(userVerified
                         ? "The new passkey's response claims the user was verified (UV = 1)."
                         : "The new passkey's response doesn't claim user verification (UV = 0).")
                }
                Section {
                    Button("Create \(algorithm.name) Passkey") { onCreate(algorithm, userVerified) }
                        .frame(maxWidth: .infinity)
                        .bold()
                }
                Section {
                    if rpAlgorithms.isEmpty {
                        Text("Not provided").foregroundStyle(.secondary)
                    }
                    ForEach(Array(rpAlgorithms.enumerated()), id: \.offset) { index, id in
                        if let candidate = PasskeyAlgorithm(rawValue: id), candidate.isAvailable {
                            algorithmRow(candidate, rank: index + 1)
                        } else {
                            HStack {
                                rankLabel(index + 1)
                                Text(PasskeyAlgorithm.label(forCOSE: id))
                                Spacer()
                                Text("Not supported").font(.caption).foregroundStyle(.secondary)
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Requested by the website")
                } footer: {
                    if !rpAlgorithms.isEmpty {
                        Text("In the website's order of preference.")
                    }
                }
                ForEach(AlgorithmFamily.allCases) { family in
                    let others = PasskeyAlgorithm.allCases.filter {
                        $0.family == family && $0.isAvailable && !rpAlgorithms.contains($0.rawValue)
                    }
                    if !others.isEmpty {
                        Section(family.rawValue) {
                            ForEach(others) { candidate in
                                algorithmRow(candidate)
                            }
                        }
                    }
                }
            }
            .navigationTitle("New Passkey")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { onCreate(algorithm, userVerified) }
                }
            }
        }
    }

    private func algorithmRow(_ candidate: PasskeyAlgorithm, rank: Int? = nil) -> some View {
        Button {
            algorithm = candidate
        } label: {
            HStack {
                if let rank { rankLabel(rank) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.label).foregroundStyle(.primary)
                    Text(candidate.detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if candidate == algorithm {
                    Image(systemName: "checkmark").foregroundStyle(.tint).bold()
                }
            }
            .contentShape(Rectangle())
        }
    }

    private func rankLabel(_ rank: Int) -> some View {
        Text("\(rank)")
            .font(.caption.bold().monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(minWidth: 18)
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
