import AnclaGit
import Foundation
import Observation
import SwiftUI

/// The name and email address commits are signed with, asked once when a save needs them and nothing provides
/// them. The fields start from the app's settings, then the signed-in GitHub account, then the Mac's user name.
/// They are kept in the app's settings; the repository's configuration is never written.
@Observable @MainActor
final class IdentityModel {
    var name: String
    var email: String
    /// Whether the folder's history is shared with a remote, which changes who sees the name and email.
    let hasRemote: Bool
    @ObservationIgnored private weak var workspace: Workspace?
    @ObservationIgnored private let close: () -> Void

    init(workspace: Workspace, git: GitController, close: @escaping () -> Void) {
        self.workspace = workspace
        self.close = close
        hasRemote = git.remote != nil
        let preferences = workspace.preferences
        let suggested = git.gitHubIdentity
        name = preferences.commitName ?? suggested?.name ?? NSFullUserName()
        email = preferences.commitEmail ?? suggested?.email ?? ""
    }

    var canSave: Bool { GitIdentity(name: name, email: email).isValid }

    /// Keeps the identity, then writes the notes and saves again.
    func save() {
        guard canSave, let workspace else { return }
        workspace.storeIdentity(GitIdentity(name: name, email: email))
        close()
        workspace.saveAndSync()
    }

    func cancel() {
        close()
    }
}

struct IdentitySheetView: View {
    let model: IdentityModel

    private static let labelWidth: CGFloat = 80

    var body: some View {
        SheetLayout(
            title: String(localized: "Your Name for the History"),
            message: message
        ) {
            VStack(alignment: .leading, spacing: 8) {
                field(String(localized: "Name")) {
                    TextField(String(localized: "Name"), text: name)
                        .labelsHidden()
                }
                field(String(localized: "Email")) {
                    TextField(String(localized: "Email"), text: email)
                        .labelsHidden()
                        .onSubmit { model.save() }
                }
            }
        } buttons: {
            Button(String(localized: "Cancel")) { model.cancel() }
                .keyboardShortcut(.cancelAction)
            Button(String(localized: "Save")) { model.save() }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canSave)
        } status: {
            EmptyView()
        }
    }

    private var message: String {
        let why = String(localized: "Your notes are saved. Git also records each save in the history, signed with a name and email.")
        let who = model.hasRemote
            ? String(localized: "Anyone with access to the remote sees them.")
            : String(localized: "They stay on this Mac.")
        return why + " " + who
    }

    private func field(_ label: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: label)
                .frame(width: Self.labelWidth, alignment: .trailing)
            control()
        }
    }

    private var name: Binding<String> {
        Binding(get: { model.name }, set: { model.name = $0 })
    }

    private var email: Binding<String> {
        Binding(get: { model.email }, set: { model.email = $0 })
    }
}
