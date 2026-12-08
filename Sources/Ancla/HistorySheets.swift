import AnclaGit
import Foundation
import Observation
import SwiftUI

/// Asks before making the open folder a git repository, then makes it one. The folder's files are left as they are.
@Observable @MainActor
final class StartHistoryModel {
    private(set) var isWorking = false
    /// Why the history was not started, under the buttons.
    private(set) var message: String?
    @ObservationIgnored private let git: GitController
    /// The branch the history starts on, read when the user confirms.
    @ObservationIgnored private let initialBranch: () -> String
    @ObservationIgnored private let close: () -> Void

    init(git: GitController, initialBranch: @escaping () -> String, close: @escaping () -> Void) {
        self.git = git
        self.initialBranch = initialBranch
        self.close = close
    }

    func start() {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        Task {
            let started = await git.startHistory(initialBranch: initialBranch())
            isWorking = false
            if started {
                close()
            } else {
                message = String(localized: "The history could not be started in this folder.")
            }
        }
    }

    func cancel() {
        close()
    }
}

struct StartHistorySheetView: View {
    let model: StartHistoryModel

    var body: some View {
        SheetLayout(
            title: String(localized: "Start a History for This Folder?"),
            message: String(localized: "ancla makes this folder a git repository, so each save is kept in its history. Your files stay as they are, and you can connect a remote later to sync them.")
        ) {
            EmptyView()
        } buttons: {
            Button(String(localized: "Cancel")) { model.cancel() }
                .keyboardShortcut(.cancelAction)
            Button(String(localized: "Start History")) { model.start() }
                .keyboardShortcut(.defaultAction)
                .disabled(model.isWorking)
        } status: {
            if let message = model.message {
                SheetNote(text: message)
            }
        }
    }
}

/// The HTTPS address of an existing repository, typed or pasted, added as the folder's remote. Once added, the
/// folder signs in or syncs as with any remote.
@Observable @MainActor
final class ConnectRemoteModel {
    var address = "" {
        didSet { failure = nil }
    }
    private(set) var isWorking = false
    /// Why the address was not added, under the buttons.
    private(set) var failure: String?
    @ObservationIgnored private let git: GitController
    @ObservationIgnored private let close: () -> Void
    /// Told once the remote is added and the sheet is gone.
    @ObservationIgnored private let connected: () -> Void

    init(git: GitController, close: @escaping () -> Void, connected: @escaping () -> Void) {
        self.git = git
        self.close = close
        self.connected = connected
    }

    var typed: TypedRemoteAddress { TypedRemoteAddress(address) }

    var canConnect: Bool { !isWorking && typed.url != nil }

    /// What is wrong with the address as typed; nil while it is empty or usable.
    var problem: String? {
        switch typed {
        case .empty, .https: nil
        case .notHTTPS(let suggestion?):
            String(format: String(localized: "ancla syncs over HTTPS only. This repository's HTTPS address is %@."), suggestion.absoluteString)
        case .notHTTPS(nil):
            String(localized: "ancla syncs over HTTPS only. Paste the address that starts with https://.")
        case .invalid:
            String(localized: "This is not a repository address.")
        }
    }

    func connect() {
        guard canConnect, let url = typed.url else { return }
        isWorking = true
        failure = nil
        Task {
            let added = await git.connectRemote(url)
            isWorking = false
            if added {
                close()
                connected()
            } else {
                failure = String(localized: "The address could not be added. This repository's settings may change it to one that is not HTTPS.")
            }
        }
    }

    func cancel() {
        close()
    }
}

struct ConnectRemoteSheetView: View {
    let model: ConnectRemoteModel

    private static let labelWidth: CGFloat = 80

    var body: some View {
        SheetLayout(
            title: String(localized: "Connect a Remote"),
            message: String(localized: "Paste the HTTPS address of a repository that already exists, for example an empty one created on GitHub. Your notes sync with it from then on.")
        ) {
            HStack(spacing: 8) {
                Text(verbatim: String(localized: "Address"))
                    .frame(width: Self.labelWidth, alignment: .trailing)
                TextField(text: address, prompt: Text(verbatim: "https://github.com/name/notes")) {
                    Text(verbatim: String(localized: "Address"))
                }
                .labelsHidden()
                .onSubmit { model.connect() }
            }
            .disabled(model.isWorking)
        } buttons: {
            Button(String(localized: "Cancel")) { model.cancel() }
                .keyboardShortcut(.cancelAction)
            Button(String(localized: "Connect")) { model.connect() }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canConnect)
        } status: {
            if model.isWorking {
                SheetProgress(text: String(localized: "Connecting…"))
            } else if let text = model.failure ?? model.problem {
                SheetNote(text: text)
            }
        }
    }

    private var address: Binding<String> {
        Binding(get: { model.address }, set: { model.address = $0 })
    }
}
