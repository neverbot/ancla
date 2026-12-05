import AnclaGit
import AppKit
import Observation
import SwiftUI

/// A personal access token pasted for a host. The token is tried against the remote before it is kept, kept only
/// in the keychain, and dropped from memory when the sheet closes.
@Observable @MainActor
final class TokenModel {
    let host: String
    /// The user name the token is sent with when the host has a known one; the user types one otherwise.
    let knownUsername: String?
    var username: String
    var token = ""
    private(set) var isChecking = false
    /// The token was kept without the remote answering; the sheet stays to say so.
    private(set) var isSavedUntried = false
    /// Why the token was not kept, under the buttons.
    private(set) var message: String?
    @ObservationIgnored private let git: GitController
    @ObservationIgnored private let close: () -> Void
    @ObservationIgnored private var task: Task<Void, Never>?

    init(host: String, remote: RemoteURL?, git: GitController, close: @escaping () -> Void) {
        self.host = host
        self.git = git
        self.close = close
        knownUsername = StoredAccount.defaultUsername(host: host, urlUsername: nil)
        username = remote?.username ?? ""
    }

    var needsUsername: Bool { knownUsername == nil }

    private var trimmedToken: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var effectiveUsername: String {
        knownUsername ?? username.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var canSave: Bool {
        !isChecking && !isSavedUntried && !trimmedToken.isEmpty && !effectiveUsername.isEmpty
            && !trimmedToken.contains(where: \.isWhitespace)
    }

    /// Tries the token with a fetch; keeps it and syncs unless the remote refuses it.
    func save() {
        guard canSave else { return }
        let stored = StoredAccount(host: host, kind: .token, username: effectiveUsername, accessToken: trimmedToken)
        isChecking = true
        message = nil
        task = Task { [weak self, git, host] in
            let check = await git.check(stored.credential, host: host)
            guard let self, !Task.isCancelled else { return }
            switch check {
            case .refused:
                self.isChecking = false
                self.message = String(localized: "The remote did not accept this token.")
            case .cancelled:
                self.isChecking = false
            case .accepted, .unverified:
                do {
                    try await git.saveAccount(stored)
                    guard check == .unverified else { return self.close() }
                    self.isChecking = false
                    self.isSavedUntried = true
                    self.token = ""
                    self.message = String(localized: "Saved. It will be tried at the next sync.")
                } catch {
                    self.isChecking = false
                    self.message = (error as? CredentialError) == .keychainLocked
                        ? String(localized: "The keychain is locked. Unlock it and save again.")
                        : String(localized: "The token could not be kept in the keychain.")
                }
            }
        }
    }

    func cancel() {
        close()
    }

    /// Drops the token from memory.
    func forget() {
        task?.cancel()
        task = nil
        token = ""
    }
}

struct TokenSheetView: View {
    let model: TokenModel

    private static let labelWidth: CGFloat = 80

    var body: some View {
        SheetLayout(
            title: String(format: String(localized: "Use a Token for %@"), model.host),
            message: String(localized: "Paste a personal access token that can read and write this repository's contents.")
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if model.needsUsername {
                    field(String(localized: "User name")) {
                        TextField(String(localized: "User name"), text: username)
                            .labelsHidden()
                    }
                }
                field(String(localized: "Token")) {
                    SecureField(String(localized: "Token"), text: token)
                        .labelsHidden()
                        .onSubmit { model.save() }
                }
            }
            .disabled(model.isChecking || model.isSavedUntried)
        } buttons: {
            if model.isSavedUntried {
                Button(String(localized: "Done")) { model.cancel() }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(String(localized: "Cancel")) { model.cancel() }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "Save")) { model.save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.canSave)
            }
        } status: {
            if model.isChecking {
                SheetProgress(text: String(localized: "Trying the token…"))
            } else if let message = model.message {
                SheetNote(text: message)
            }
        }
    }

    private func field(_ label: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: label)
                .frame(width: Self.labelWidth, alignment: .trailing)
            control()
        }
    }

    private var username: Binding<String> {
        Binding(get: { model.username }, set: { model.username = $0 })
    }

    private var token: Binding<String> {
        Binding(get: { model.token }, set: { model.token = $0 })
    }
}
