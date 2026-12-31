import AnclaEditor
import AnclaGit
import AnclaOpen
import AppKit
import SwiftUI

/// The panes of Ancla ▸ Settings (⌘,), one per toolbar item, in toolbar order.
enum SettingsPane: String, CaseIterable {
    case general, appearance, editor, saving, git

    /// The panes with rows, which the toolbar shows.
    static var shown: [SettingsPane] { allCases.filter(\.hasRows) }

    var hasRows: Bool { true }

    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .appearance: String(localized: "Appearance")
        case .editor: String(localized: "Editor")
        case .saving: String(localized: "Saving")
        case .git: String(localized: "Git")
        }
    }

    /// An SF Symbol.
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .editor: "square.and.pencil"
        case .saving: "square.and.arrow.down"
        case .git: "arrow.triangle.branch"
        }
    }

    /// Every row label of every pane: the label column of each pane is as wide as the longest, so the controls
    /// start at one edge whichever pane shows.
    static var labels: [String] {
        [String(localized: "Theme"), String(localized: "Appearance"), String(localized: "Text size"),
         String(localized: "Automatic"), String(localized: "Account"), String(localized: "Name"),
         String(localized: "Email"), String(localized: "Initial branch"), String(localized: "Images"),
         String(localized: "Terminal command"), String(localized: "Note list")]
    }

    /// The pane's content. Every change reaches the open notes at once.
    @MainActor @ViewBuilder
    func view(workspace: Workspace, present: @escaping (AccountSheet.Kind) -> Void) -> some View {
        switch self {
        case .general:
            GeneralSettings(
                preferences: workspace.preferences, command: OpenCommand.linkCommand(app: SnapshotMode.appURL),
                isTranslocated: OpenCommand.isTranslocated(app: SnapshotMode.appURL), copy: Pasteboard.copy)
        case .appearance: AppearanceSettings(preferences: workspace.preferences, workspace: workspace)
        case .editor: EditorSettings(preferences: workspace.preferences)
        case .saving: SavingSettings(preferences: workspace.preferences)
        case .git: GitSettings(preferences: workspace.preferences, workspace: workspace, present: present)
        }
    }
}

/// Whether the note list shows every file, and the line that links the `ancla` command inside this copy of the app
/// into the `PATH`, with a button that copies it. An app running from a temporary copy shows how to install it
/// instead, since a link into that copy breaks once the app quits.
private struct GeneralSettings: View {
    let preferences: Preferences
    let command: String
    let isTranslocated: Bool
    /// Puts the text on the clipboard.
    let copy: (String) -> Void

    var body: some View {
        SettingsGrid.pane {
            SettingsGrid.row(
                String(localized: "Note list"),
                help: String(localized: "Files that are not notes show dimmed. A double click opens one in its default app."),
                helpIndent: SettingsGrid.checkboxIndent
            ) {
                Toggle(String(localized: "Show all files"), isOn: showsAllFiles)
            }
            SettingsGrid.separator
            if isTranslocated {
                SettingsGrid.row(String(localized: "Terminal command")) {
                    SettingsGrid.helpText(
                        String(localized: "Move Ancla to the folder where you keep it, for example Applications, then open it again to link the command."))
                        .frame(width: SettingsGrid.controlWidth, alignment: .leading)
                }
            } else {
                SettingsGrid.row(
                    String(localized: "Terminal command"),
                    help: String(localized: "Run this line once in Terminal; it asks for your password. Then “ancla <folder>” opens a folder in Ancla, and “ancla” alone opens the current one.")
                ) {
                    Text(verbatim: command)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: SettingsGrid.controlWidth, alignment: .leading)
                    Button(String(localized: "Copy")) { copy(command) }
                }
            }
        }
    }

    private var showsAllFiles: Binding<Bool> {
        Binding(get: { preferences.noteListShowsAllFiles }, set: { preferences.noteListShowsAllFiles = $0 })
    }
}

/// Writes plain text to the general pasteboard.
@MainActor
enum Pasteboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// The theme, day or night, and the text size.
private struct AppearanceSettings: View {
    let preferences: Preferences
    /// Supplies the variant and contrast the miniature pages are drawn in, the same as the notes'.
    let workspace: Workspace

    private static let percentWidth: CGFloat = 44
    private static let percentSpacing: CGFloat = 10

    var body: some View {
        SettingsGrid.pane {
            // The miniatures have no line of text to share a baseline with: the label sits at their top.
            GridRow(alignment: .top) {
                SettingsGrid.label(String(localized: "Theme"))
                HStack(alignment: .top, spacing: SettingsGrid.themeSpacing) {
                    ForEach(ThemeName.allCases, id: \.self) { name in
                        ThemeMiniature(
                            theme: .builtIn(name), variant: workspace.variant,
                            increasedContrast: workspace.increasedContrast, isSelected: preferences.theme == name,
                            select: { preferences.theme = name })
                    }
                }
            }
            SettingsGrid.row(String(localized: "Appearance")) {
                Picker(String(localized: "Appearance"), selection: appearance) {
                    ForEach(Appearance.allCases, id: \.self) { choice in
                        Text(verbatim: Localized.appearanceName(choice)).tag(choice)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }
            SettingsGrid.row(String(localized: "Text size")) {
                HStack(spacing: Self.percentSpacing) {
                    Slider(value: textScale, in: TextScale.range, step: TextScale.step)
                        .frame(width: SettingsGrid.controlWidth - Self.percentWidth - Self.percentSpacing)
                        .accessibilityLabel(Text(verbatim: String(localized: "Text size")))
                        .accessibilityValue(Text(verbatim: percent))
                    Text(verbatim: percent)
                        .monospacedDigit()
                        .frame(width: Self.percentWidth, alignment: .trailing)
                }
            }
        }
    }

    private var appearance: Binding<Appearance> {
        Binding(get: { preferences.appearance }, set: { preferences.appearance = $0 })
    }

    private var textScale: Binding<Double> {
        Binding(get: { preferences.textScale }, set: { preferences.textScale = $0 })
    }

    private var percent: String {
        preferences.textScale.formatted(.percent.precision(.fractionLength(0)))
    }
}

/// Where images dropped or pasted on a page are written.
private struct EditorSettings: View {
    let preferences: Preferences

    /// The note the help line's example is written from.
    private static let exampleNote = "posts/hello.md"

    var body: some View {
        SettingsGrid.pane {
            SettingsGrid.row(String(localized: "Images"), help: help) {
                Picker(String(localized: "Images"), selection: choice) {
                    ForEach(ImageFolderChoice.allCases, id: \.self) { choice in
                        Text(verbatim: Self.name(choice)).tag(choice)
                    }
                }
                .labelsHidden()
                .fixedSize()
                if let field = folderField {
                    TextField(text: field.text, prompt: Text(verbatim: field.placeholder)) {
                        Text(verbatim: String(localized: "Folder"))
                    }
                    .labelsHidden()
                    .frame(width: SettingsGrid.fieldWidth)
                }
            }
        }
    }

    static func name(_ choice: ImageFolderChoice) -> String {
        switch choice {
        case .namedAfterNote: String(localized: "In a folder named after the note")
        case .besideNote: String(localized: "Next to the note")
        case .subfolder: String(localized: "In a subfolder next to the note")
        case .repositoryFolder: String(localized: "In one folder for the whole repository")
        }
    }

    private var choice: Binding<ImageFolderChoice> {
        Binding(get: { preferences.imageFolder }, set: { preferences.imageFolder = $0 })
    }

    /// The folder field of the choices that take one: its text, stored as typed (nil when empty), and its default.
    private var folderField: (text: Binding<String>, placeholder: String)? {
        switch preferences.imageFolder {
        case .subfolder:
            (Binding(get: { preferences.imageSubfolder ?? "" }, set: { preferences.imageSubfolder = Self.stored($0) }),
             ImagePlacement.defaultSubfolder)
        case .repositoryFolder:
            (Binding(get: { preferences.imageRepositoryFolder ?? "" },
                     set: { preferences.imageRepositoryFolder = Self.stored($0) }),
             ImagePlacement.defaultRepositoryFolder)
        case .namedAfterNote, .besideNote:
            nil
        }
    }

    private static func stored(_ value: String) -> String? {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : value
    }

    /// Where an image of an example note goes; after a folder that cannot be used, what is used instead.
    private var help: String {
        let placement = preferences.imagePlacement
        let typed: String? = switch placement.choice {
        case .subfolder: placement.subfolder
        case .repositoryFolder: placement.repositoryFolder
        case .namedAfterNote, .besideNote: nil
        }
        let folder = placement.folder(forNote: Self.exampleNote)
        let example = Self.exampleNote + " → " + (folder.isEmpty ? "" : folder + "/") + "image.png"
        guard let typed, ImagePlacement.problem(typed) != nil else { return example }
        let fallback = placement.choice == .subfolder ? placement.effectiveSubfolder : placement.effectiveRepositoryFolder
        return String(format: String(localized: "This folder cannot be used. Images go to “%@”."), fallback)
            + "\n" + example
    }
}

/// Automatic saving and the pause after which it records the history.
private struct SavingSettings: View {
    let preferences: Preferences

    var body: some View {
        SettingsGrid.pane {
            SettingsGrid.row(
                String(localized: "Automatic"),
                help: String(localized: "Writes notes as you stop typing. In a git repository, records the changes and sends them to the remote after this pause, when you leave a note, and at least every 30 minutes."),
                helpIndent: SettingsGrid.checkboxIndent
            ) {
                Toggle(String(localized: "Save automatically"), isOn: autoSave)
                // The label is ours: a disabled popup leaves its own label in full ink.
                HStack(alignment: .firstTextBaseline, spacing: SettingsGrid.columnSpacing) {
                    Text(verbatim: String(localized: "Record history after"))
                        .foregroundStyle(preferences.autoSave ? Color.primary : Color(nsColor: .disabledControlTextColor))
                        .accessibilityHidden(true)
                    Picker(String(localized: "Record history after"), selection: idleMinutes) {
                        ForEach(Preferences.historyIdleChoices, id: \.self) { minutes in
                            Text(verbatim: Self.idleName(minutes)).tag(minutes)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!preferences.autoSave)
                }
                .padding(.leading, SettingsGrid.checkboxIndent)
            }
        }
    }

    private var autoSave: Binding<Bool> {
        Binding(get: { preferences.autoSave }, set: { preferences.autoSave = $0 })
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
}

/// For a folder that is a git repository, the account its remote is reached with and the name and email address
/// commits carry; and the branch a new history starts on.
private struct GitSettings: View {
    let preferences: Preferences
    /// Supplies the open folder's repository.
    let workspace: Workspace
    /// Shows a sheet on the Settings window.
    let present: (AccountSheet.Kind) -> Void

    var body: some View {
        SettingsGrid.pane {
            if let git = workspace.git, git.isRepository {
                AccountSettings(git: git, preferences: preferences, canSignIn: workspace.canSignInToGitHub,
                                present: present)
                SettingsGrid.separator
            }
            SettingsGrid.row(String(localized: "Initial branch"), help: initialBranchNote) {
                TextField(text: initialBranch, prompt: Text(verbatim: GitRepository.defaultInitialBranch)) {
                    Text(verbatim: String(localized: "Initial branch"))
                }
                .labelsHidden()
                .frame(width: SettingsGrid.fieldWidth)
            }
        }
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
}

/// The two columns every settings row shares: labels end at one edge, controls start a fixed distance after it, and
/// help text sits under the control it explains. Rows align their label with the first line of text in the control.
/// Every pane has the same width and the same label column, so switching panes moves no control.
@MainActor
enum SettingsGrid {
    /// Around the grid, from the window's edges.
    static let margin: CGFloat = 20
    /// Between the label column and the control column.
    static let columnSpacing: CGFloat = 8
    /// Between rows of one group.
    static let rowSpacing: CGFloat = 12
    /// Between controls stacked in one row.
    static let stackSpacing: CGFloat = 8
    /// Between a control and the help text under it.
    static let helpSpacing: CGFloat = 4
    /// Above and below a separator, added to the row spacing.
    static let separatorPadding: CGFloat = 8
    /// Where a regular checkbox's title starts, from its box's leading edge. Controls that depend on a checkbox, and
    /// the help text under it, start there.
    static let checkboxIndent: CGFloat = 20
    /// Between theme miniatures.
    static let themeSpacing: CGFloat = 12
    /// The control column: as wide as the theme miniatures side by side.
    static var controlWidth: CGFloat {
        let count = CGFloat(ThemeName.allCases.count)
        return count * ThemeMiniature.width + (count - 1) * themeSpacing
    }
    /// Every text field.
    static var fieldWidth: CGFloat { controlWidth / 2 }
    /// The label column: the longest label of any pane in the user's language, in the system font labels use.
    static let labelWidth: CGFloat = {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let widest = SettingsPane.labels.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return ceil(widest) + 1
    }()

    /// One pane: its rows in the two columns, the window's margins around them, as wide as every other pane.
    static func pane<Content: View>(@ViewBuilder _ rows: () -> Content) -> some View {
        Grid(alignment: .leading, horizontalSpacing: columnSpacing, verticalSpacing: rowSpacing) {
            rows()
        }
        // At its ideal size first: a grid offered a fixed width squeezes the theme names under the miniatures.
        .fixedSize()
        .frame(width: labelWidth + columnSpacing + controlWidth, alignment: .topLeading)
        .padding(margin)
    }

    /// A label in the label column, trailing against the controls.
    static func label(_ text: String) -> some View {
        Text(verbatim: text)
            .frame(width: labelWidth, alignment: .trailing)
    }

    /// A labelled row: the controls stacked at the control column's leading edge, then the help text, indented by
    /// `helpIndent` when it explains a checkbox.
    static func row<Content: View>(
        _ title: String, help: String? = nil, helpIndent: CGFloat = 0, @ViewBuilder content: () -> Content
    ) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            label(title)
            VStack(alignment: .leading, spacing: helpSpacing) {
                VStack(alignment: .leading, spacing: stackSpacing) {
                    content()
                }
                if let help {
                    helpText(help)
                        .padding(.leading, helpIndent)
                        .frame(width: controlWidth, alignment: .leading)
                }
            }
        }
    }

    /// Explanatory text, wrapping within the control column.
    static func helpText(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A rule across both columns between groups of rows.
    static var separator: some View {
        Divider()
            .gridCellUnsizedAxes(.horizontal)
            .padding(.vertical, separatorPadding)
    }
}

/// The account the open folder's remote is reached with, and the name and email address commits carry when the
/// repository has none of its own. The account shows only for an HTTPS remote.
private struct AccountSettings: View {
    let git: GitController
    let preferences: Preferences
    let canSignIn: Bool
    let present: (AccountSheet.Kind) -> Void

    var body: some View {
        if let host = git.remoteHost {
            SettingsGrid.row(String(localized: "Account")) {
                VStack(alignment: .leading, spacing: SettingsGrid.stackSpacing) {
                    account(host)
                }
                // Read when Settings shows the folder, and again when its remote's host changes.
                .task(id: host) {
                    if git.account == .unknown { await git.refreshAccount() }
                }
            }
        }
        SettingsGrid.row(String(localized: "Name")) {
            TextField(text: name, prompt: namePrompt) { Text(verbatim: String(localized: "Name")) }
                .labelsHidden()
                .frame(width: SettingsGrid.fieldWidth)
        }
        SettingsGrid.row(String(localized: "Email"), help: identityNote) {
            TextField(text: email, prompt: emailPrompt) { Text(verbatim: String(localized: "Email")) }
                .labelsHidden()
                .frame(width: SettingsGrid.fieldWidth)
        }
    }

    /// The account's state on the first line and its buttons under it, all from the control column's leading edge.
    @ViewBuilder private func account(_ host: String) -> some View {
        switch git.account {
        case .unknown:
            ProgressView()
                .controlSize(.small)
        case .gitHub(let login):
            status(login.map { String(format: String(localized: "Signed in to GitHub as %@"), $0) }
                ?? String(localized: "Signed in to GitHub"))
            Button(String(localized: "Sign Out")) { signOut() }
        case .token:
            status(String(format: String(localized: "A token is saved for %@"), host))
            Button(String(localized: "Remove Token")) { remove() }
        case .none:
            HStack(spacing: SettingsGrid.columnSpacing) {
                if canSignIn, host == "github.com" {
                    Button(String(localized: "Sign In with GitHub…")) { present(.signIn(host: host)) }
                }
                Button(String(localized: "Use a Token…")) { present(.token(host: host)) }
            }
        case .unreadable(let error):
            status(Self.unreadable(error))
            Button(String(localized: "Try Again")) { Task { await git.refreshAccount() } }
        }
    }

    /// One state line, wrapping within the control column.
    private func status(_ text: String) -> some View {
        Text(verbatim: text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: SettingsGrid.controlWidth, alignment: .leading)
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

    /// The repository's own identity, which its commits carry whatever the fields hold. Empty otherwise: a field
    /// with no prompt would show its label as one.
    private var namePrompt: Text {
        Text(verbatim: git.repositoryIdentity.map { String(format: String(localized: "From this repository: %@"), $0.name) } ?? "")
    }

    private var emailPrompt: Text {
        Text(verbatim: git.repositoryIdentity?.email ?? "")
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
