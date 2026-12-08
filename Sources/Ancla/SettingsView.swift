import AnclaEditor
import AnclaGit
import AppKit
import SwiftUI

/// Ancla ▸ Settings (⌘,): the theme, day or night, the text size, automatic saving, and for a folder that is a git
/// repository the account its remote is reached with and the name and email address commits carry. Every change
/// reaches the open notes at once.
struct SettingsView: View {
    let preferences: Preferences
    /// Supplies the variant and contrast the miniature pages are drawn in, the same as the notes', and the open
    /// folder's repository.
    let workspace: Workspace
    /// Shows a sheet on the Settings window.
    let present: (AccountSheet.Kind) -> Void

    private static let themeSpacing: CGFloat = 12
    private static let percentWidth: CGFloat = 44
    private static let percentSpacing: CGFloat = 10
    /// The four miniatures side by side; the slider row ends where they end.
    private static var themeRowWidth: CGFloat {
        let count = CGFloat(ThemeName.allCases.count)
        return count * ThemeMiniature.width + (count - 1) * themeSpacing
    }

    var body: some View {
        Form {
            LabeledContent(String(localized: "Theme")) {
                HStack(alignment: .top, spacing: Self.themeSpacing) {
                    ForEach(ThemeName.allCases, id: \.self) { name in
                        ThemeMiniature(
                            theme: .builtIn(name), variant: workspace.variant,
                            increasedContrast: workspace.increasedContrast, isSelected: preferences.theme == name,
                            select: { preferences.theme = name })
                    }
                }
                .padding(.bottom, 8)
            }
            Picker(String(localized: "Appearance"), selection: appearance) {
                ForEach(Appearance.allCases, id: \.self) { choice in
                    Text(verbatim: Localized.appearanceName(choice)).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            LabeledContent(String(localized: "Text size")) {
                HStack(spacing: Self.percentSpacing) {
                    Slider(value: textScale, in: TextScale.range, step: TextScale.step)
                        .frame(width: Self.themeRowWidth - Self.percentWidth - Self.percentSpacing)
                        .accessibilityLabel(Text(verbatim: String(localized: "Text size")))
                        .accessibilityValue(Text(verbatim: percent))
                    Text(verbatim: percent)
                        .monospacedDigit()
                        .frame(width: Self.percentWidth, alignment: .trailing)
                }
            }
            Divider()
                .padding(.vertical, 6)
            LabeledContent(String(localized: "Saving")) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(String(localized: "Save automatically"), isOn: autoSave)
                    Picker(String(localized: "Record history after"), selection: idleMinutes) {
                        ForEach(Preferences.historyIdleChoices, id: \.self) { minutes in
                            Text(verbatim: Self.idleName(minutes)).tag(minutes)
                        }
                    }
                    .fixedSize()
                    .disabled(!preferences.autoSave)
                    footnote(String(localized: "Writes the notes as you stop typing. In a git repository, it records the changes in the history and sends them to the remote after this pause, when you leave a note, and at least every 30 minutes."))
                }
            }
            LabeledContent(String(localized: "Initial branch")) {
                VStack(alignment: .leading, spacing: 6) {
                    TextField(text: initialBranch, prompt: Text(verbatim: GitRepository.defaultInitialBranch)) {
                        Text(verbatim: String(localized: "Initial branch"))
                    }
                    .labelsHidden()
                    .frame(width: Self.themeRowWidth / 2)
                    footnote(initialBranchNote)
                }
            }
            if let git = workspace.git, git.isRepository {
                AccountSettings(git: git, preferences: preferences, canSignIn: workspace.canSignInToGitHub,
                                width: Self.themeRowWidth, present: present)
            }
        }
        .padding(24)
        // The label column grows with the longest label in the user's language, and the window with it.
        .fixedSize()
    }

    private var appearance: Binding<Appearance> {
        Binding(get: { preferences.appearance }, set: { preferences.appearance = $0 })
    }

    private var textScale: Binding<Double> {
        Binding(get: { preferences.textScale }, set: { preferences.textScale = $0 })
    }

    private var autoSave: Binding<Bool> {
        Binding(get: { preferences.autoSave }, set: { preferences.autoSave = $0 })
    }

    /// Empty for the default; stored as typed, so an illegal name stays visible with its note.
    private var initialBranch: Binding<String> {
        Binding(get: { preferences.initialBranch ?? "" }, set: { value in
            preferences.initialBranch = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
        })
    }

    private var initialBranchNote: String {
        let typed = preferences.initialBranch?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if typed.isEmpty || GitRepository.isValidBranchName(typed) {
            return String(localized: "The branch a new history starts on.")
        }
        return String(format: String(localized: "This is not a valid branch name. New histories start on %@."),
                      GitRepository.defaultInitialBranch)
    }

    private var idleMinutes: Binding<Int> {
        Binding(get: { preferences.historyIdleMinutes }, set: { preferences.historyIdleMinutes = $0 })
    }

    static func idleName(_ minutes: Int) -> String {
        switch minutes {
        case 5: String(localized: "5 minutes")
        case 10: String(localized: "10 minutes")
        case 20: String(localized: "20 minutes")
        default: String(localized: "30 minutes")
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(width: Self.themeRowWidth, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var percent: String {
        preferences.textScale.formatted(.percent.precision(.fractionLength(0)))
    }
}

/// The account the open folder's remote is reached with, and the name and email address commits carry when the
/// repository has none of its own. The account shows only for an HTTPS remote.
private struct AccountSettings: View {
    let git: GitController
    let preferences: Preferences
    let canSignIn: Bool
    let width: CGFloat
    let present: (AccountSheet.Kind) -> Void

    var body: some View {
        Divider()
            .padding(.vertical, 6)
        if let host = git.remoteHost {
            LabeledContent(String(localized: "Account")) {
                account(host)
                    .frame(width: width, alignment: .leading)
            }
            // Read when Settings shows the folder, and again when its remote's host changes.
            .task(id: host) {
                if git.account == .unknown { await git.refreshAccount() }
            }
        }
        LabeledContent(String(localized: "Name")) {
            TextField(text: name, prompt: namePrompt) { Text(verbatim: String(localized: "Name")) }
                .labelsHidden()
                .frame(width: width / 2)
        }
        LabeledContent(String(localized: "Email")) {
            VStack(alignment: .leading, spacing: 6) {
                TextField(text: email, prompt: emailPrompt) { Text(verbatim: String(localized: "Email")) }
                    .labelsHidden()
                    .frame(width: width / 2)
                Text(verbatim: identityNote)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: width, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func account(_ host: String) -> some View {
        switch git.account {
        case .unknown:
            ProgressView()
                .controlSize(.small)
        case .gitHub(let login):
            row(login.map { String(format: String(localized: "Signed in to GitHub as %@"), $0) }
                ?? String(localized: "Signed in to GitHub")) {
                Button(String(localized: "Sign Out")) { signOut() }
            }
        case .token:
            row(String(format: String(localized: "A token is saved for %@"), host)) {
                Button(String(localized: "Remove Token")) { remove() }
            }
        case .none:
            HStack(spacing: 8) {
                if canSignIn, host == "github.com" {
                    Button(String(localized: "Sign In with GitHub…")) { present(.signIn(host: host)) }
                }
                Button(String(localized: "Use a Token…")) { present(.token(host: host)) }
            }
        case .unreadable(let error):
            row(Self.unreadable(error)) {
                Button(String(localized: "Try Again")) { Task { await git.refreshAccount() } }
            }
        }
    }

    private func row(_ text: String, @ViewBuilder _ button: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            button()
        }
    }

    static func unreadable(_ error: CredentialError) -> String {
        switch error {
        case .keychainLocked:
            String(localized: "The keychain is locked. Unlock it to see the saved sign-in.")
        case .keychainDenied:
            String(localized: "macOS did not let ancla read the saved sign-in. After each update of ancla macOS asks again; choose Always Allow.")
        default:
            String(localized: "The saved sign-in could not be read.")
        }
    }

    private var identityNote: String {
        git.repositoryIdentity == nil
            ? String(localized: "Saved changes carry this name and email address.")
            : String(localized: "This repository has a name and email address of its own. These apply to repositories without one.")
    }

    /// The repository's own identity, which its commits carry whatever the fields hold.
    private var namePrompt: Text? {
        git.repositoryIdentity.map { Text(verbatim: String(format: String(localized: "From this repository: %@"), $0.name)) }
    }

    private var emailPrompt: Text? {
        git.repositoryIdentity.map { Text(verbatim: $0.email) }
    }

    /// Removes the account and, once it is gone, opens GitHub's page where its authorisation is revoked: only
    /// GitHub can revoke it.
    private func signOut() {
        Task {
            guard await removeAccount() else { return }
            NSWorkspace.shared.open(GitHubApp.authorizationsURL)
        }
    }

    private func remove() {
        Task { await removeAccount() }
    }

    /// Removes the saved credential; when the keychain refuses, says why and returns false.
    @discardableResult
    private func removeAccount() async -> Bool {
        do {
            try await git.removeAccount()
            return true
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "The saved sign-in could not be removed.")
            alert.informativeText = (error as? CredentialError) == .keychainLocked
                ? String(localized: "The keychain is locked. Unlock it and try again.")
                : String(localized: "The keychain did not allow it. Try again.")
            if let window = NSApp.keyWindow {
                alert.beginSheetModal(for: window) { _ in }
            } else {
                alert.runModal()
            }
            return false
        }
    }

    private var name: Binding<String> {
        Binding(get: { preferences.commitName ?? "" }, set: { preferences.commitName = Self.stored($0) })
    }

    private var email: Binding<String> {
        Binding(get: { preferences.commitEmail ?? "" }, set: { preferences.commitEmail = Self.stored($0) })
    }

    /// Nil for an empty field, so the identity that follows in the order applies.
    private static func stored(_ value: String) -> String? {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
    }
}
