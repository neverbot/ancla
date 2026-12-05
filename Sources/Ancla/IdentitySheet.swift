import AnclaGit
import Observation
import SwiftUI

/// The name and email address commits are signed with, asked once when a save needs them and nothing provides
/// them. They are kept in the app's settings; the repository's configuration is never written.
@Observable @MainActor
final class IdentityModel {
    var name: String
    var email: String
    @ObservationIgnored private weak var workspace: Workspace?
    @ObservationIgnored private let close: () -> Void

    init(workspace: Workspace, git: GitController, close: @escaping () -> Void) {
        self.workspace = workspace
        self.close = close
        let preferences = workspace.preferences
        let suggested = git.gitHubIdentity
        name = preferences.commitName ?? suggested?.name ?? ""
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
            title: String(localized: "Your Name for Saved Changes"),
            message: String(localized: "Saved changes carry a name and an email address. They are stored with each change in the repository.")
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
