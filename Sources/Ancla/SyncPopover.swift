import AnclaCore
import AnclaGit
import AppKit
import Observation
import SwiftUI

/// What the popover shows, kept current while it is open.
@Observable @MainActor
final class SyncPopoverModel {
    var summary = SyncSummary(headline: .notRepository)
    var lastSynced: Date?
    var isSyncing = false
    /// Runs an action the popover offers.
    @ObservationIgnored var perform: (SyncAction) -> Void = { _ in }
}

/// The popover opened from the page's indicator: one plain sentence about the folder, the changes it is about,
/// when it last synced, and the buttons that apply.
@MainActor
final class SyncPopover: NSObject, NSPopoverDelegate {
    static let width: CGFloat = 280
    static let padding: CGFloat = 12

    let model = SyncPopoverModel()
    private var popover: NSPopover?
    /// The time stamp of the event that closed the popover last. A click on the indicator closes a transient
    /// popover before the indicator hears of it; that same click must not open it again.
    private var closingEvent: TimeInterval?

    var isShown: Bool { popover?.isShown == true }

    /// The popover's window while it is shown.
    var window: NSWindow? { popover?.contentViewController?.view.window }

    /// Opens the popover above `view`, in the light or dark system appearance that matches the page.
    func show(relativeTo view: NSView, night: Bool) {
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = !SnapshotMode.isActive
        popover.appearance = NSAppearance(named: night ? .darkAqua : .aqua)
        popover.delegate = self
        let hosting = NSHostingController(rootView: SyncPopoverView(model: model))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        self.popover = popover
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }

    func close() {
        popover?.performClose(nil)
    }

    /// Whether `event` is the one that just closed the popover.
    func closed(by event: NSEvent) -> Bool {
        closingEvent == event.timestamp
    }

    func popoverWillClose(_ notification: Notification) {
        closingEvent = NSApp.currentEvent?.timestamp
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
    }
}

private struct SyncPopoverView: View {
    let model: SyncPopoverModel

    var body: some View {
        let summary = model.summary
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: SyncText.headline(summary.headline))
                .fixedSize(horizontal: false, vertical: true)
            if let detail = SyncText.detail(summary.headline) {
                Text(verbatim: detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .help(detail)
            }
            if summary.headline == .conflict {
                conflicts(summary)
                Text(verbatim: SyncText.renamedTwice)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !summary.lines.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(summary.lines.enumerated()), id: \.offset) { _, line in
                        Text(verbatim: SyncText.line(line))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if summary.hiddenLines > 0 {
                        Text(verbatim: String(format: String(localized: "and %lld more"), summary.hiddenLines))
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 11))
            }
            if let lastSynced = model.lastSynced {
                // Kept current while the popover stays open.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(verbatim: SyncText.lastSynced(lastSynced, now: context.date))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            if !summary.actions.isEmpty {
                // One row, trailing; one button per line when the row does not fit, as in longer languages.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        buttons(summary.actions)
                    }
                    VStack(alignment: .trailing, spacing: 6) {
                        buttons(summary.actions)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .controlSize(.small)
                .padding(.top, 2)
            }
        }
        .font(.system(size: 13))
        .padding(SyncPopover.padding)
        .frame(width: SyncPopover.width, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    /// The conflicted paths: a note opens on a click; any other file is resolved here, keeping one side.
    private func conflicts(_ summary: SyncSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(summary.lines.enumerated()), id: \.offset) { _, line in
                let path = SyncText.line(line)
                if LinkResolver.isMarkdown(path) {
                    Button { model.perform(.openNote(path)) } label: {
                        Text(verbatim: path).lineLimit(1).truncationMode(.middle)
                    }
                    .buttonStyle(.link)
                    .accessibilityHint(Text(verbatim: String(localized: "Opens the note")))
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: path).lineLimit(1).truncationMode(.middle)
                        HStack(spacing: 6) {
                            Button(String(localized: "Keep Mine")) { model.perform(.keep(.mine, path: path)) }
                            Button(String(localized: "Keep Theirs")) { model.perform(.keep(.theirs, path: path)) }
                        }
                        .controlSize(.small)
                        .disabled(model.isSyncing)
                    }
                }
            }
            if summary.hiddenLines > 0 {
                Text(verbatim: String(format: String(localized: "and %lld more"), summary.hiddenLines))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 11))
    }

    private func buttons(_ actions: [SyncAction]) -> some View {
        ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
            Button(SyncText.title(action)) { model.perform(action) }
                .fixedSize()
                .disabled(model.isSyncing)
        }
    }
}

/// The popover's sentences, in the user's language.
enum SyncText {
    static func headline(_ headline: SyncSummary.Headline) -> String {
        switch headline {
        case .notRepository:
            String(localized: "This folder is not a git repository. Notes are saved as files only.")
        case .syncing:
            String(localized: "Syncing…")
        case .conflict:
            String(localized: "Changes here and on the remote touch the same lines. Open each note, keep what you want, and save.")
        case .problem(let problem):
            problemSentence(problem)
        case .noteUnsaved:
            String(localized: "This note is not saved yet.")
        case .unsaved(let count):
            count == 1
                ? String(localized: "1 change is not saved yet.")
                : String(format: String(localized: "%lld changes are not saved yet."), count)
        case .ahead(let count):
            count == 1
                ? String(localized: "1 saved change has not reached the remote.")
                : String(format: String(localized: "%lld saved changes have not reached the remote."), count)
        case .behind(let count):
            count == 1
                ? String(localized: "The remote has 1 change this folder does not have yet.")
                : String(format: String(localized: "The remote has %lld changes this folder does not have yet."), count)
        case .saved(let hasRemote):
            hasRemote
                ? String(localized: "Everything is saved and synced.")
                : String(localized: "Everything is saved. This folder has no remote to sync with.")
        }
    }

    /// What went wrong and, where the user can do something, what.
    static func problemSentence(_ problem: SyncProblem) -> String {
        switch problem {
        case .unsupportedRemote(let url):
            remoteSentence(url)
        case .unsupportedPushURL:
            String(localized: "The remote has a separate address for sending changes, and it is not HTTPS. Change it to HTTPS in the repository's settings to sync.")
        case .needsCredential(let host):
            String(format: String(localized: "%@ asks who you are before this folder can sync. Sign in or use a token."), host)
        case .signInAgain(let host):
            String(format: String(localized: "The sign-in for %@ has ended. Sign in again to sync."), host)
        case .notInstalled:
            String(localized: "ancla cannot reach this repository on GitHub yet. Allow access to it, or, if it was renamed, change the folder's remote address to the new name.")
        case .repositoryNotFound(let host):
            host == "github.com"
                ? String(localized: "GitHub does not show this repository to your account. It may have been renamed, or ancla may need access to it.")
                : String(format: String(localized: "%@ has no repository at this folder's remote address, or does not show it to your account."), host)
        case .keychainLocked:
            String(localized: "The keychain is locked. Unlock it, then sync again.")
        case .keychainDenied:
            String(localized: "macOS asks again after each update of ancla before it reads the saved sign-in, and access was not allowed. Sync again and choose Always Allow.")
        case .identityMissing:
            String(localized: "Your notes are saved. Add a name to keep them in the history.")
        case .offline:
            String(localized: "The remote could not be reached. Your changes are kept here and sync when it can be.")
        case .cancelled:
            String(localized: "Syncing was stopped.")
        case .remoteMovedAgain:
            String(localized: "The remote changed again while syncing. Sync again to finish.")
        case .repositoryBusy(let operation):
            String(format: String(localized: "An operation started outside ancla (%@) is not finished. Finish it there to sync."), operation)
        case .blockedByLocalChanges:
            String(localized: "Save to bring in the remote's changes.")
        case .needsManualUpdate(_, let reason):
            manualSentence(reason)
        case .incomplete:
            String(localized: "Some files could not be updated from the remote and were left as they were.")
        case .interruptedUpdate(.rolledBack):
            String(localized: "An update from the remote was interrupted. These files were left as they were; check them.")
        case .interruptedUpdate(.completed):
            String(localized: "An update from the remote that was interrupted has finished.")
        case .interruptedUpdate(.abandoned):
            String(localized: "An update from the remote was interrupted and could not be finished. The folder was left as it is.")
        case .unfinishedUpdate:
            String(localized: "An update from the remote was interrupted and could not be undone. Keep the folder as it is to save again.")
        case .conflictMarkers:
            String(localized: "These notes still have conflict markers, so nothing was saved to the history. Remove the markers and save, or save anyway.")
        case .other:
            String(localized: "Syncing stopped.")
        }
    }

    /// The error's own words, untranslated, for a problem the app has no sentence of its own for.
    static func detail(_ headline: SyncSummary.Headline) -> String? {
        guard case .problem(.other(let message)) = headline, !message.isEmpty else { return nil }
        return message
    }

    private static func remoteSentence(_ url: RemoteURL) -> String {
        switch url {
        case .ssh:
            String(localized: "This folder's remote uses SSH, which ancla does not support. Change it to HTTPS to sync.")
        case .insecureHTTP:
            String(localized: "This folder's remote uses plain HTTP, which would send your sign-in unprotected. Change it to HTTPS to sync.")
        case .gitProtocol:
            String(localized: "This folder's remote uses the git protocol, which ancla does not support. Change it to HTTPS to sync.")
        case .https, .local, .unknown:
            String(localized: "ancla cannot sync with this folder's remote address. Change it to HTTPS to sync.")
        }
    }

    private static func manualSentence(_ reason: IntegrateResult.ManualReason) -> String {
        switch reason {
        case .symbolicLink:
            String(localized: "The remote's changes include symbolic links, which ancla does not apply on its own.")
        case .caseCollision:
            String(localized: "The remote's changes rename files or folders by letter case only, which this Mac takes as the same name. Move your own files out of them and sync again.")
        case .fileFolder:
            String(localized: "The remote has a file where this folder has a folder of the same name, or the other way round. Rename one of them, save, and sync again.")
        case .submodule:
            String(localized: "The remote's changes touch a submodule, which ancla does not update.")
        }
    }

    /// Said under the conflicted paths: rename detection is off, so a renamed note can show under both names.
    static var renamedTwice: String {
        String(localized: "A note renamed on one side may show twice, under its old and new names.")
    }

    static func line(_ line: SyncSummary.Line) -> String {
        switch line {
        case .path(let path): path
        case .change(let change):
            switch change.kind {
            case .added: String(format: String(localized: "Add %@"), change.path)
            case .modified, .typeChanged: String(format: String(localized: "Update %@"), change.path)
            case .deleted: String(format: String(localized: "Remove %@"), change.path)
            case .renamed(let from): String(format: String(localized: "Rename %@ to %@"), from, change.path)
            }
        }
    }

    static func lastSynced(_ date: Date, now: Date = Date()) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        let relative = now.timeIntervalSince(date) < 60
            ? String(localized: "just now")
            : formatter.localizedString(for: date, relativeTo: now)
        return String(format: String(localized: "Last synced %@"), relative)
    }

    static func title(_ action: SyncAction) -> String {
        switch action {
        case .save: String(localized: "Save")
        case .syncNow: String(localized: "Sync Now")
        case .signIn: String(localized: "Sign In…")
        case .useToken: String(localized: "Use a Token…")
        case .useHTTPSAddress: String(localized: "Use the HTTPS Address")
        case .allowAccess: String(localized: "Allow Access on GitHub…")
        case .enterIdentity: String(localized: "Add Name and Email…")
        case .undoMerge: String(localized: "Undo the Merge")
        case .showInFinder: String(localized: "Show in Finder")
        case .keepFolder: String(localized: "Keep the Folder as It Is")
        case .startHistory: String(localized: "Start a History…")
        case .connectRemote: String(localized: "Connect a Remote…")
        case .saveAnyway: String(localized: "Save Anyway")
        case .openNote(let path): path
        case .keep(.mine, _): String(localized: "Keep Mine")
        case .keep(.theirs, _): String(localized: "Keep Theirs")
        }
    }
}
