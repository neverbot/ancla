import AnclaGit
import AppKit
import SwiftUI

/// A sheet about the folder's repository, its remote's account or the commit identity, attached to a note window or
/// to Settings: GitHub sign-in, a pasted token, the name and email address for commits, starting a history, or
/// connecting a remote.
@MainActor
final class AccountSheet {
    enum Kind: Equatable {
        case signIn(host: String)
        case token(host: String)
        /// Asked when a save needs a name and an email address; the save runs again once they are given.
        case identity
        /// Asked before the folder is made a git repository.
        case startHistory
        /// The address of an existing repository to add as the remote.
        case connectRemote
    }

    static let width: CGFloat = 400

    let kind: Kind
    /// The sheet's window while it shows.
    private(set) var window: NSWindow?
    private weak var parent: NSWindow?
    private var onEnd: (() -> Void)?
    private(set) var signIn: SignInModel?
    private(set) var token: TokenModel?
    private(set) var identity: IdentityModel?
    private(set) var startHistory: StartHistoryModel?
    private(set) var connectRemote: ConnectRemoteModel?

    init(kind: Kind, workspace: Workspace, git: GitController) {
        self.kind = kind
        let close: () -> Void = { [weak self] in self?.close() }
        switch kind {
        case .signIn(let host):
            if let flow = workspace.signInFlow {
                signIn = SignInModel(host: host, flow: flow, git: git, close: close)
            }
        case .token(let host):
            token = TokenModel(host: host, remote: git.remote?.url, git: git, close: close)
        case .identity:
            identity = IdentityModel(workspace: workspace, git: git, close: close)
        case .startHistory:
            startHistory = StartHistoryModel(
                git: git, initialBranch: { [weak workspace] in workspace?.initialBranch ?? GitRepository.defaultInitialBranch },
                close: close)
        case .connectRemote:
            connectRemote = ConnectRemoteModel(git: git, close: close) { [weak self, weak workspace] in
                workspace?.remoteConnected(on: self?.parent)
            }
        }
    }

    private var content: AnyView? {
        if let signIn { return AnyView(SignInSheetView(model: signIn)) }
        if let token { return AnyView(TokenSheetView(model: token)) }
        if let identity { return AnyView(IdentitySheetView(model: identity)) }
        if let startHistory { return AnyView(StartHistorySheetView(model: startHistory)) }
        if let connectRemote { return AnyView(ConnectRemoteSheetView(model: connectRemote)) }
        return nil
    }

    /// Attaches the sheet to `parent`; `onEnd` runs once it is gone.
    func present(on parent: NSWindow, onEnd: @escaping () -> Void) {
        guard let content else {
            onEnd()
            return
        }
        let hosting = NSHostingController(rootView: content)
        hosting.sizingOptions = [.preferredContentSize]
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.contentViewController = hosting
        window.isReleasedWhenClosed = false
        self.window = window
        self.parent = parent
        self.onEnd = onEnd
        parent.beginSheet(window) { [weak self] _ in
            MainActor.assumeIsolated { self?.ended() }
        }
        focusFirstField()
        signIn?.start()
    }

    /// Puts the caret in the sheet's first text field, once the hosted view has laid out its controls. A sheet
    /// without fields leaves the keyboard to its default button.
    private func focusFirstField() {
        guard let window, let view = window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        if let field = Self.firstField(in: view) {
            window.makeFirstResponder(field)
        }
    }

    private static func firstField(in view: NSView) -> NSTextField? {
        // Top to bottom: fields further up the sheet come first.
        let ordered = view.subviews.sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
        for subview in ordered {
            if let field = subview as? NSTextField, field.isEditable, !field.isHidden { return field }
            if let found = firstField(in: subview) { return found }
        }
        return nil
    }

    func close() {
        signIn?.stop()
        token?.forget()
        guard let window else { return }
        if let parent = window.sheetParent ?? parent {
            parent.endSheet(window)
        } else {
            window.orderOut(nil)
            ended()
        }
    }

    private func ended() {
        window = nil
        let onEnd = self.onEnd
        self.onEnd = nil
        onEnd?()
    }
}

/// The layout every account sheet shares: a title, one or two sentences, the sheet's own content, the buttons on
/// one row at the trailing edge, and a quiet status line under them.
struct SheetLayout<Content: View, Buttons: View, Status: View>: View {
    let title: String
    let message: String
    @ViewBuilder let content: () -> Content
    @ViewBuilder let buttons: () -> Buttons
    @ViewBuilder let status: () -> Status

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: title)
                .font(.system(size: 13, weight: .semibold))
            Text(verbatim: message)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            content()
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                buttons()
            }
            .padding(.top, 4)
            status()
        }
        .padding(20)
        .frame(width: AccountSheet.width, alignment: .leading)
    }
}

/// A small spinning indicator beside a quiet sentence, as a sheet's status line.
struct SheetProgress: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.small)
            Text(verbatim: text)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// A quiet sentence under a sheet's buttons.
struct SheetNote: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .multilineTextAlignment(.trailing)
    }
}
