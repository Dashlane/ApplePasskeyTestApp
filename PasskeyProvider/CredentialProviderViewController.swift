import AuthenticationServices
import SwiftUI

/// Entry point iOS uses when the user picks "Passkey Test" to create or use a passkey.
final class CredentialProviderViewController: ASCredentialProviderViewController {

    override func viewDidLoad() {
        super.viewDidLoad()
        Log.info("Extension view loaded. \(ProcessInfo.processInfo.operatingSystemVersionString). App Group container: \(Log.fileURL == nil ? "MISSING" : "OK")")
    }

    // MARK: - Registration

    override func prepareInterface(forPasskeyRegistration registrationRequest: any ASCredentialRequest) {
        Log.info("prepareInterface(forPasskeyRegistration:) called with \(type(of: registrationRequest))")
        guard let request = registrationRequest as? ASPasskeyCredentialRequest else {
            Log.error("Registration request is not an ASPasskeyCredentialRequest")
            cancel(.failed)
            return
        }
        Log.info("Registration request: \(describe(request))")
        guard let identity = request.credentialIdentity as? ASPasskeyCredentialIdentity else {
            Log.error("credentialIdentity is \(type(of: request.credentialIdentity)), not ASPasskeyCredentialIdentity")
            cancel(.failed)
            return
        }
        let rpAlgorithms = request.supportedAlgorithms.map { Int($0.rawValue) }
        let algorithm = SharedSettings.algorithmForRegistration(rpAlgorithms: rpAlgorithms)
        Log.info("Selected \(SharedSettings.selectedAlgorithm.label), honorRP=\(SharedSettings.honorRPAlgorithms), using \(algorithm.label). RP listed it: \(rpAlgorithms.contains(algorithm.rawValue)). UV flag: \(SharedSettings.setUserVerifiedFlag)")

        show(RegistrationView(
            rpID: identity.relyingPartyIdentifier,
            userName: identity.userName,
            algorithm: algorithm,
            rpAlgorithms: rpAlgorithms,
            onCreate: { [weak self] chosen, userVerified in
                Log.info("User tapped Create with \(chosen.label)\(chosen == algorithm ? "" : " (changed from \(algorithm.label))"), UV flag \(userVerified ? "set" : "not set"). RP listed it: \(rpAlgorithms.contains(chosen.rawValue))")
                self?.register(request: request, identity: identity, algorithm: chosen, userVerified: userVerified)
            },
            onCancel: { [weak self] in
                Log.info("User tapped Cancel on registration screen")
                self?.cancel(.userCanceled)
            }
        ))
    }

    /// Conditional create (WebAuthn mediation "conditional", automatic passkey upgrades), iOS 18 / macOS 15+.
    /// No UI is allowed. Apple leaves the conditions to the provider: a password manager would check for a matching
    /// saved password filled recently. Passkey Test has no passwords, so the app's "Accept conditional create"
    /// switch decides alone.
    @available(iOS 18.0, macCatalyst 18.0, *)
    override func performWithoutUserInteractionIfPossible(passkeyRegistration registrationRequest: ASPasskeyCredentialRequest) {
        Log.info("performWithoutUserInteractionIfPossible(passkeyRegistration:) called: conditional create. \(describe(registrationRequest))")
        guard SharedSettings.acceptConditionalCreate else {
            Log.info("Conditional create declined: \"Accept conditional create\" is off in the app")
            cancel(.failed)
            return
        }
        guard let identity = registrationRequest.credentialIdentity as? ASPasskeyCredentialIdentity else {
            Log.error("credentialIdentity is \(type(of: registrationRequest.credentialIdentity)), not ASPasskeyCredentialIdentity")
            cancel(.failed)
            return
        }
        // Like a real password manager: don't upgrade an account that already has one of our passkeys.
        if let existing = CredentialStore.shared.credentials(forRP: identity.relyingPartyIdentifier)
            .first(where: { $0.userHandle == identity.userHandle && !$0.isDeletedByWebsite }) {
            Log.info("Conditional create declined: this user already has passkey \(existing.credentialID.hex) in Passkey Test")
            cancel(.failed)
            return
        }
        let rpAlgorithms = registrationRequest.supportedAlgorithms.map { Int($0.rawValue) }
        let algorithm = SharedSettings.algorithmForRegistration(rpAlgorithms: rpAlgorithms)
        let userPresent = SharedSettings.conditionalCreateUserPresent
        Log.info("Conditional create accepted with \(algorithm.label). RP listed it: \(rpAlgorithms.contains(algorithm.rawValue)). UP flag: \(userPresent), UV flag: \(SharedSettings.setUserVerifiedFlag)")
        register(request: registrationRequest, identity: identity, algorithm: algorithm,
                 userVerified: SharedSettings.setUserVerifiedFlag, userPresent: userPresent, conditional: true)
    }

    private func register(request: ASPasskeyCredentialRequest,
                          identity: ASPasskeyCredentialIdentity,
                          algorithm: PasskeyAlgorithm,
                          userVerified: Bool,
                          userPresent: Bool = true,
                          conditional: Bool = false) {
        do {
            let key = try CryptoEngine.generate(algorithm)
            Log.info("Generated \(algorithm.label) key. Private \(key.privateKey.count) bytes, COSE public key \(key.cosePublicKey.count) bytes: \(key.cosePublicKey.hex)")
            let credentialID = WebAuthn.randomCredentialID()
            let rpID = identity.relyingPartyIdentifier
            let authenticatorData = WebAuthn.authenticatorData(
                rpID: rpID,
                flags: WebAuthn.flags(userVerified: userVerified, userPresent: userPresent),
                attested: (credentialID: credentialID, cosePublicKey: key.cosePublicKey)
            )
            let attestationObject = WebAuthn.noneAttestationObject(authenticatorData: authenticatorData)
            Log.info("credentialID=\(credentialID.hex), AAGUID=\(SharedSettings.aaguid.uuidString.lowercased())")
            Log.info("authenticatorData (\(authenticatorData.count) bytes)=\(authenticatorData.hex)")
            Log.info("attestationObject (\(attestationObject.count) bytes)=\(attestationObject.hex)")

            let credential = ASPasskeyRegistrationCredential(
                relyingParty: rpID,
                clientDataHash: request.clientDataHash,
                credentialID: credentialID,
                attestationObject: attestationObject
            )

            // Wait until iOS's passkey list knows about the new passkey before completing, as other providers do.
            try CredentialStore.shared.add(try StoredCredential(
                credentialID: credentialID,
                rpID: rpID,
                userName: identity.userName,
                userHandle: identity.userHandle,
                algorithm: algorithm,
                privateKey: key.privateKey,
                cosePublicKey: key.cosePublicKey,
                createdAt: Date(),
                synced: SharedSettings.syncWithICloud,
                conditional: conditional
            )) { [weak self] in
                DispatchQueue.main.async {
                    guard let self else { return }
                    Log.info("Calling completeRegistrationRequest for rp=\(rpID)")
                    self.extensionContext.completeRegistrationRequest(using: credential) { result in
                        Log.info("completeRegistrationRequest callback: \(result)")
                    }
                }
            }
        } catch {
            Log.error("Registration failed: \(error)")
            // Conditional create can't show UI.
            if conditional { cancel(.failed) } else { showError(error) }
        }
    }

    // MARK: - Assertion

    /// User picked our app from the passkey sheet without a specific credential: show matching passkeys.
    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier],
                                        requestParameters: ASPasskeyCredentialRequestParameters) {
        let rpID = requestParameters.relyingPartyIdentifier
        let allowed = Set(requestParameters.allowedCredentials)
        Log.info("prepareCredentialList(passkey) rp=\(rpID) services=\(serviceIdentifiers.map(\.identifier)) clientDataHash=\(requestParameters.clientDataHash.hex) uv=\(requestParameters.userVerificationPreference.rawValue) allowCredentials=\(requestParameters.allowedCredentials.map(\.hex))")
        let credentials = CredentialStore.shared.credentials(forRP: rpID)
            .filter { allowed.isEmpty || allowed.contains($0.credentialID) }
        Log.info("Showing \(credentials.count) matching passkey(s): \(credentials.map { "\($0.userName) \($0.algorithm.label) \($0.credentialID.hex)" })")

        showPicker(rpID: rpID, credentials: credentials, preselected: nil, clientDataHash: requestParameters.clientDataHash)
    }

    /// Shows our passkey list so the user sees each passkey's algorithm and picks the one to sign in with.
    private func showPicker(rpID: String, credentials: [StoredCredential], preselected: Data?, clientDataHash: Data) {
        show(CredentialPickerView(
            rpID: rpID,
            credentials: credentials,
            preselectedID: preselected,
            onSelect: { [weak self] credential, userVerified in
                Log.info("User picked \(credential.userName) \(credential.algorithm.label) \(credential.credentialID.hex), UV flag \(userVerified ? "set" : "not set")")
                self?.completeAssertion(with: credential, clientDataHash: clientDataHash, userVerified: userVerified, interactive: true)
            },
            onCancel: { [weak self] in
                Log.info("User tapped Cancel on passkey list")
                self?.cancel(.userCanceled)
            }
        ))
    }

    /// Password-only variant. If iOS calls this, it isn't routing passkey requests to us.
    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        Log.error("prepareCredentialList(for:) (password variant) called with \(serviceIdentifiers.map(\.identifier)). This app only provides passkeys.")
        cancel(.failed)
    }

    /// User picked one of our passkeys directly in the system UI (QuickType bar / passkey sheet).
    /// We always ask for our own UI instead, so the user sees the passkey's algorithm before signing in:
    /// `.userInteractionRequired` makes the system call `prepareInterfaceToProvideCredential(for:)`.
    override func provideCredentialWithoutUserInteraction(for credentialRequest: any ASCredentialRequest) {
        Log.info("provideCredentialWithoutUserInteraction called with \(type(of: credentialRequest)). Asking for UI to show the passkey list.")
        cancel(.userInteractionRequired)
    }

    override func prepareInterfaceToProvideCredential(for credentialRequest: any ASCredentialRequest) {
        Log.info("prepareInterfaceToProvideCredential called with \(type(of: credentialRequest))")
        guard let found = lookup(credentialRequest) else {
            showError(CryptoEngineError.security("This passkey is no longer stored in Passkey Test."))
            return
        }
        let rpID = found.credential.rpID
        let credentials = CredentialStore.shared.credentials(forRP: rpID)
        Log.info("System sheet chose \(found.credential.credentialID.hex). Showing \(credentials.count) passkey(s) for \(rpID)")
        showPicker(rpID: rpID, credentials: credentials, preselected: found.credential.credentialID, clientDataHash: found.clientDataHash)
    }

    override func prepareInterfaceForExtensionConfiguration() {
        Log.info("prepareInterfaceForExtensionConfiguration called")
        extensionContext.completeExtensionConfigurationRequest()
    }

    private func lookup(_ credentialRequest: any ASCredentialRequest) -> (credential: StoredCredential, clientDataHash: Data)? {
        guard let request = credentialRequest as? ASPasskeyCredentialRequest else {
            Log.error("Assertion request is not an ASPasskeyCredentialRequest")
            return nil
        }
        Log.info("Assertion request: \(describe(request))")
        guard let identity = request.credentialIdentity as? ASPasskeyCredentialIdentity else {
            Log.error("credentialIdentity is not an ASPasskeyCredentialIdentity")
            return nil
        }
        guard let credential = CredentialStore.shared.credential(id: identity.credentialID) else {
            Log.error("No stored passkey with credentialID \(identity.credentialID.hex). Stored: \(CredentialStore.shared.all().map { $0.credentialID.hex })")
            return nil
        }
        return (credential, request.clientDataHash)
    }

    private func completeAssertion(with credential: StoredCredential, clientDataHash: Data, userVerified: Bool, interactive: Bool) {
        do {
            let authenticatorData = WebAuthn.authenticatorData(rpID: credential.rpID, flags: WebAuthn.flags(userVerified: userVerified))
            let signature = try CryptoEngine.sign(credential.algorithm,
                                                  privateKey: try credential.decryptPrivateKey(),
                                                  message: authenticatorData + clientDataHash)
            Log.info("Signed with \(credential.algorithm.label). UV flag: \(userVerified). authenticatorData=\(authenticatorData.hex) signature (\(signature.count) bytes)=\(signature.hex)")
            let assertion = ASPasskeyAssertionCredential(
                userHandle: credential.userHandle,
                relyingParty: credential.rpID,
                signature: signature,
                clientDataHash: clientDataHash,
                authenticatorData: authenticatorData,
                credentialID: credential.credentialID
            )
            Log.info("Calling completeAssertionRequest for rp=\(credential.rpID)")
            extensionContext.completeAssertionRequest(using: assertion) { result in
                Log.info("completeAssertionRequest callback: \(result)")
            }
        } catch {
            Log.error("Assertion failed: \(error)")
            if interactive { showError(error) } else { cancel(.userInteractionRequired) }
        }
    }

    // MARK: - WebAuthn Signals API
    //
    // The system calls these when a website calls PublicKeyCredential.signal*() (iOS / macOS 26+), because the
    // extension's Info.plist sets SupportsCredentialUpdate. They run in the background with no UI: Apple asks
    // providers not to show anything or report errors. Passkeys are marked as deleted, never removed.

    #if compiler(>=6.2)   // The iOS 26 SDK (Xcode 26) declares these.
    override func reportUnknownPublicKeyCredential(forRelyingParty relyingParty: String, credentialID: Data) {
        CredentialStore.shared.handleUnknownCredential(rpID: relyingParty, credentialID: credentialID)
    }

    override func reportAllAcceptedPublicKeyCredentials(forRelyingParty relyingParty: String, userHandle: Data, acceptedCredentialIDs: [Data]) {
        CredentialStore.shared.handleAllAcceptedCredentials(rpID: relyingParty, userHandle: userHandle, acceptedCredentialIDs: acceptedCredentialIDs)
    }

    override func reportPublicKeyCredentialUpdate(forRelyingParty relyingParty: String, userHandle: Data, newName: String) {
        CredentialStore.shared.handleUserNameUpdate(rpID: relyingParty, userHandle: userHandle, newName: newName)
    }
    #endif

    // MARK: - Helpers

    private func describe(_ request: ASPasskeyCredentialRequest) -> String {
        let identity = request.credentialIdentity as? ASPasskeyCredentialIdentity
        return [
            "rp=\(identity?.relyingPartyIdentifier ?? "?")",
            "user=\(identity?.userName ?? "?")",
            "userHandle=\(identity?.userHandle.hex ?? "?")",
            "credentialID=\(identity?.credentialID.hex ?? "?")",
            "clientDataHash=\(request.clientDataHash.hex)",
            "uv=\(request.userVerificationPreference.rawValue)",
            "supportedAlgorithms=\(request.supportedAlgorithms.map { PasskeyAlgorithm.label(forCOSE: Int($0.rawValue)) })",
        ].joined(separator: " ")
    }

    private func cancel(_ code: ASExtensionError.Code, function: String = #function) {
        Log.error("Cancelling request with ASExtensionError.\(code) (\(code.rawValue)) from \(function)")
        extensionContext.cancelRequest(withError: NSError(domain: ASExtensionErrorDomain, code: code.rawValue))
    }

    private func showError(_ error: Error) {
        show(ErrorView(message: error.localizedDescription, onClose: { [weak self] in self?.cancel(.failed) }))
    }

    private func show<Content: View>(_ content: Content) {
        for child in children {
            child.willMove(toParent: nil)
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
        let host = UIHostingController(rootView: content)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}
