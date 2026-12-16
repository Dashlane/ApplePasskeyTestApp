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

    private var hasUnsupportedRPAlgorithm: Bool {
        rpAlgorithms.contains { PasskeyAlgorithm(rawValue: $0)?.isAvailable != true }
    }

    /// Algorithms of this family that the app can create but the website didn't list.
    private func unrequestedAlgorithms(in family: AlgorithmFamily) -> [PasskeyAlgorithm] {
        PasskeyAlgorithm.allCases.filter {
            $0.family == family && $0.isAvailable && !rpAlgorithms.contains($0.rawValue)
        }
    }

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
                            unsupportedRow(id, rank: index + 1)
                        }
                    }
                } header: {
                    Text("Requested by the website")
                } footer: {
                    if !rpAlgorithms.isEmpty {
                        Text(hasUnsupportedRPAlgorithm
                             ? "In the website's order of preference. Algorithms Passkey Test doesn't support are listed but can't be selected."
                             : "In the website's order of preference.")
                    }
                }
                let families = AlgorithmFamily.allCases.filter { !unrequestedAlgorithms(in: $0).isEmpty }
                ForEach(families) { family in
                    Section {
                        ForEach(unrequestedAlgorithms(in: family)) { candidate in
                            algorithmRow(candidate)
                        }
                    } header: {
                        Text(rpAlgorithms.isEmpty ? family.rawValue : "Not requested: \(family.rawValue)")
                    } footer: {
                        if family == families.last && !rpAlgorithms.isEmpty {
                            Text("Supported by Passkey Test but not in the website's list. Choose one to test an algorithm the website accepts without advertising it.")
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

    /// A website-requested algorithm the app can't create: shown so the list matches the request, but not selectable.
    private func unsupportedRow(_ id: Int, rank: Int) -> some View {
        HStack {
            rankLabel(rank)
            VStack(alignment: .leading, spacing: 2) {
                Text(PasskeyAlgorithm.label(forCOSE: id))
                Text(PasskeyAlgorithm(rawValue: id)?.unavailableReason
                     ?? "Requested by the website, but Passkey Test doesn't support it.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Spacer()
            Image(systemName: "nosign")
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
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
    let onSelect: (_ credential: StoredCredential, _ userVerified: Bool) -> Void
    let onCancel: () -> Void
    /// The passkey chosen in the system sheet, if any. It's listed first and marked.
    let preselectedID: Data?
    /// Newest first, with the system sheet's choice on top and passkeys the website deleted at the bottom.
    private let credentials: [StoredCredential]

    /// Starts from the app's "Set UV flag" switch; changing it here only affects this sign-in.
    @State private var userVerified = SharedSettings.setUserVerifiedFlag

    init(rpID: String,
         credentials: [StoredCredential],
         preselectedID: Data? = nil,
         onSelect: @escaping (_ credential: StoredCredential, _ userVerified: Bool) -> Void,
         onCancel: @escaping () -> Void) {
        self.rpID = rpID
        self.preselectedID = preselectedID
        self.onSelect = onSelect
        self.onCancel = onCancel
        self.credentials = credentials.sorted {
            let first = $0.credentialID == preselectedID, second = $1.credentialID == preselectedID
            if first != second { return first }
            if $0.isDeletedByWebsite != $1.isDeletedByWebsite { return !$0.isDeletedByWebsite }
            return $0.createdAt > $1.createdAt
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if credentials.isEmpty {
                        Text("No passkeys for \(rpID) in Passkey Test.").foregroundStyle(.secondary)
                    }
                    ForEach(credentials) { credential in
                        Button {
                            onSelect(credential, userVerified)
                        } label: {
                            row(credential)
                        }
                    }
                } header: {
                    Text("Choose a passkey")
                } footer: {
                    if credentials.contains(where: \.isDeletedByWebsite) {
                        Text("Tap a passkey to sign in with it. Passkeys marked as deleted by the website can still be used, to test how it handles them.")
                    } else if !credentials.isEmpty {
                        Text("Tap a passkey to sign in with it.")
                    }
                }
                Section {
                    Toggle("Set UV flag", isOn: $userVerified)
                } footer: {
                    Text(userVerified
                         ? "The sign-in response claims the user was verified (UV = 1)."
                         : "The sign-in response doesn't claim user verification (UV = 0).")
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

    private func row(_ credential: StoredCredential) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(credential.userName).font(.headline).foregroundStyle(.primary)
                Text(credential.algorithm.label)
                    .font(.subheadline.bold())
                    .foregroundStyle(.tint)
                Text(credential.algorithm.detail).font(.caption).foregroundStyle(.secondary)
                Text("Created \(credential.createdAt.formatted(date: .abbreviated, time: .shortened)) · ID \(credential.credentialID.hex.prefix(12))…")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let deletion = credential.deletedByWebsite {
                    Text("Deleted by the website \(deletion.date.formatted(date: .abbreviated, time: .shortened)) (\(deletion.signal))")
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                if credential.credentialID == preselectedID {
                    Text("Chosen")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.tint.opacity(0.15), in: Capsule())
                        .foregroundStyle(.tint)
                }
                if credential.isDeletedByWebsite {
                    Text("Deleted")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.red.opacity(0.15), in: Capsule())
                        .foregroundStyle(.red)
                }
            }
        }
        .contentShape(Rectangle())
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
