import AnclaEditor
import AnclaGit
import AppKit
import Observation
import SwiftUI

/// GitHub sign-in with a device code: the app asks GitHub for a code, the user types it on GitHub, and the app
/// waits until GitHub says the account approved it. The code the app polls with never leaves this model.
@Observable @MainActor
final class SignInModel {
    enum Phase: Equatable {
        /// Asking GitHub for a code.
        case requesting
        /// Waiting for the user to enter this code on GitHub.
        case waiting(userCode: String)
        case expired
        case denied
        /// Signing in stopped; the sentence says why.
        case failed(String)
    }

    let host: String
    private(set) var phase: Phase = .requesting
    @ObservationIgnored private let flow: GitHubDeviceFlow
    @ObservationIgnored private let git: GitController
    @ObservationIgnored private let close: () -> Void
    @ObservationIgnored private var code: DeviceCode?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(host: String, flow: GitHubDeviceFlow, git: GitController, close: @escaping () -> Void) {
        self.host = host
        self.flow = flow
        self.git = git
        self.close = close
    }

    /// Asks for a code and waits for the account's approval; on success the account is saved, the sheet closes and
    /// the folder syncs.
    func start() {
        task?.cancel()
        code = nil
        phase = .requesting
        let flow = self.flow
        task = Task { [weak self] in
            do {
                let code = try await flow.requestCode()
                guard let self, !Task.isCancelled else { return }
                self.code = code
                self.phase = .waiting(userCode: code.userCode)
                let account = try await flow.waitForToken(code)
                guard !Task.isCancelled else { return }
                // The login is shown in Settings; the identity signs commits when nothing else does.
                let profile = try? await flow.profile(account)
                guard !Task.isCancelled else { return }
                try await self.git.saveAccount(profile?.0 ?? account, suggesting: profile?.1)
                self.code = nil
                self.close()
            } catch is CancellationError {
                return
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.code = nil
                self.phase = Self.phase(for: error)
            }
        }
    }

    /// Stops waiting; GitHub forgets the code when it expires.
    func stop() {
        task?.cancel()
        task = nil
        code = nil
    }

    func cancel() {
        close()
    }

    /// Puts the code on the clipboard and opens GitHub's page for entering it.
    func copyCodeAndOpen() {
        guard let code else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(code.userCode, forType: .string)
        NSWorkspace.shared.open(code.verificationURL)
    }

    private static func phase(for error: any Error) -> Phase {
        switch error {
        case DeviceFlowError.expired: .expired
        case DeviceFlowError.denied: .denied
        case DeviceFlowError.network:
            .failed(String(localized: "GitHub could not be reached. Check the connection and try again."))
        case DeviceFlowError.disabled, DeviceFlowError.badClientID:
            .failed(String(localized: "GitHub does not accept signing in to ancla at the moment."))
        case CredentialError.keychainLocked:
            .failed(String(localized: "The keychain is locked, so the sign-in could not be kept. Unlock it and try again."))
        case is CredentialError:
            .failed(String(localized: "The sign-in could not be kept in the keychain. Try again."))
        default:
            .failed(String(localized: "Signing in did not finish. Try again."))
        }
    }
}

struct SignInSheetView: View {
    let model: SignInModel

    /// The code in the notes' monospaced face, large enough to copy by eye.
    private static var codeFont: Font {
        Font(FontRegistry.font(.mono, weight: .regular, italic: false, size: 24))
    }

    var body: some View {
        SheetLayout(
            title: String(localized: "Sign In to GitHub"),
            message: String(localized: "Enter this code on GitHub to let ancla save to your repositories.")
        ) {
            code
        } buttons: {
            buttons
        } status: {
            status
        }
    }

    @ViewBuilder private var code: some View {
        switch model.phase {
        case .waiting(let userCode):
            Text(verbatim: userCode)
                .font(Self.codeFont)
                .tracking(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .accessibilityLabel(Text(verbatim: String(localized: "Code")))
                .accessibilityValue(Text(verbatim: userCode))
        case .requesting:
            // Holds the code's place, so the sheet keeps its size when the code arrives.
            Text(verbatim: " ")
                .font(Self.codeFont)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .accessibilityHidden(true)
        case .expired, .denied, .failed:
            EmptyView()
        }
    }

    @ViewBuilder private var buttons: some View {
        Button(String(localized: "Cancel")) { model.cancel() }
            .keyboardShortcut(.cancelAction)
        switch model.phase {
        case .requesting, .waiting:
            Button(String(localized: "Copy Code and Open GitHub")) { model.copyCodeAndOpen() }
                .keyboardShortcut(.defaultAction)
                .disabled(model.phase == .requesting)
        case .expired, .denied, .failed:
            Button(String(localized: "Get a New Code")) { model.start() }
                .keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private var status: some View {
        switch model.phase {
        case .requesting:
            SheetProgress(text: String(localized: "Asking GitHub for a code…"))
        case .waiting:
            SheetProgress(text: String(localized: "Waiting for GitHub…"))
        case .expired:
            SheetNote(text: String(localized: "The code expired."))
        case .denied:
            SheetNote(text: String(localized: "Access was not granted."))
        case .failed(let sentence):
            SheetNote(text: sentence)
        }
    }
}
