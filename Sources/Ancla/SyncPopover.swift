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
    /// Images in the image folders of saved notes that no note links to, offered for deletion.
    var unusedImages: [String] = []
    /// While `.checking` the list is not shown; while `.deleting` its buttons are disabled.
    var imageCheck: GitController.ImageCheck = .idle
    /// Runs an action the popover offers.
    @ObservationIgnored var perform: (SyncAction) -> Void = { _ in }
    /// Deletes the unused images (true) or keeps them (false).
    @ObservationIgnored var settleUnusedImages: (Bool) -> Void = { _ in }
}

/// The popover opened from the page's indicator: a short title and a sentence about the folder, the changes it is
/// about, when it last synced, and the buttons that apply.
@MainActor
final class SyncPopover: NSObject, NSPopoverDelegate {
    static let width: CGFloat = 300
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
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: SyncText.title(summary.headline))
                .font(.system(size: 13, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let sentence = SyncText.sentence(summary.headline) {
                Text(verbatim: sentence)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            if let detail = SyncText.detail(summary.headline) {
                Text(verbatim: detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .help(detail)
                    .padding(.top, 6)
            }
            if summary.headline == .conflict {
                conflicts(summary)
                    .padding(.top, 8)
                Text(verbatim: SyncText.renamedTwice)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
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
                .padding(.top, 8)
            }
            if let lastSynced = model.lastSynced {
                // Kept current while the popover stays open.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(verbatim: SyncText.lastSynced(lastSynced, now: context.date))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 8)
            }
            if SyncText.asksForCredential(summary.headline), let main = summary.actions.first {
                credential(main, other: summary.actions.dropFirst().first)
                    .padding(.top, 12)
            } else if !summary.actions.isEmpty {
                row(summary.actions)
                    .padding(.top, 12)
            }
            if !model.unusedImages.isEmpty, model.imageCheck != .checking {
                Divider()
                    .padding(.top, 12)
                unusedImages(model.unusedImages)
                    .padding(.top, 12)
            }
        }
        .font(.system(size: 13))
        .padding(SyncPopover.padding)
        .frame(width: SyncPopover.width, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    /// One row, trailing; the last action is the main one and shows in the accent colour.
    private func row(_ actions: [SyncAction]) -> some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                if index == actions.count - 1 {
                    button(action).buttonStyle(MainButtonStyle(height: 21, radius: 5))
                } else {
                    button(action)
                }
            }
        }
    }

    private func button(_ action: SyncAction) -> some View {
        Button(SyncText.title(action)) { model.perform(action) }
            .fixedSize()
            .disabled(model.isSyncing)
    }

    /// The images no note links to any more, a few of them by path, with Keep and Delete.
    private func unusedImages(_ paths: [String]) -> some View {
        let shown = paths.prefix(SyncText.unusedImageLines)
        return VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: SyncText.unusedImagesTitle(paths.count))
                .font(.system(size: 13, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, path in
                    Text(verbatim: path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(path)
                }
                if paths.count > shown.count {
                    Text(verbatim: String(format: String(localized: "and %lld more"), paths.count - shown.count))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11))
            .padding(.top, 8)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button(String(localized: "Keep")) { model.settleUnusedImages(false) }
                    .fixedSize()
                    .disabled(model.imageCheck != .idle)
                Button(String(localized: "Delete")) { model.settleUnusedImages(true) }
                    .fixedSize()
                    .disabled(model.imageCheck != .idle)
                    .buttonStyle(MainButtonStyle(height: 21, radius: 5))
                    .accessibilityHint(Text(verbatim: SyncText.unusedImagesHint(paths.count)))
            }
            .padding(.top, 12)
        }
        .accessibilityElement(children: .contain)
    }

    /// The way to give a credential as a button across the popover, and the other way, if there is one, as a link
    /// under it.
    private func credential(_ main: SyncAction, other: SyncAction?) -> some View {
        VStack(spacing: 8) {
            Button { model.perform(main) } label: {
                Text(verbatim: SyncText.title(main)).frame(maxWidth: .infinity)
            }
            .buttonStyle(MainButtonStyle(height: 28, radius: 6))
            .disabled(model.isSyncing)
            if let other {
                Button(SyncText.alternative(other)) { model.perform(other) }
                    .buttonStyle(.link)
                    .font(.system(size: 12))
                    .disabled(model.isSyncing)
            }
        }
        .frame(maxWidth: .infinity)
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
}

/// The popover's main button: white text on the accent colour, at the height of the system's buttons beside it.
/// The system's prominent style turns grey whenever the app is not active, as in snapshot runs; a transient popover
/// is only open while the app is active, so its main button keeps the accent colour throughout.
private struct MainButtonStyle: ButtonStyle {
    let height: CGFloat
    let radius: CGFloat
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(minHeight: height)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.accentColor)
                    .brightness(configuration.isPressed ? -0.12 : 0)
                    .shadow(color: .black.opacity(0.12), radius: 0.5, y: 0.5))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// The popover's words, in the user's language: a short title for each state and, where it helps, one sentence.
enum SyncText {
    static func title(_ headline: SyncSummary.Headline) -> String {
        switch headline {
        case .notRepository:
            String(localized: "Saved as files only")
        case .syncing:
            String(localized: "Syncing…")
        case .conflict:
            String(localized: "Changes overlap")
        case .problem(let problem):
            problemTitle(problem)
        case .noteUnsaved:
            String(localized: "Note not saved")
        case .unsaved(let count):
            count == 1
                ? String(localized: "1 change not saved")
                : String(format: String(localized: "%lld changes not saved"), count)
        case .ahead(let count):
            count == 1
                ? String(localized: "1 change to send")
                : String(format: String(localized: "%lld changes to send"), count)
        case .behind(let count):
            count == 1
                ? String(localized: "1 new change on the remote")
                : String(format: String(localized: "%lld new changes on the remote"), count)
        case .saved(let hasRemote):
            hasRemote ? String(localized: "Saved and synced") : String(localized: "Saved")
        }
    }

    /// The sentence under the title, when the title alone does not say enough.
    static func sentence(_ headline: SyncSummary.Headline) -> String? {
        switch headline {
        case .notRepository:
            String(localized: "This folder is not a git repository, so its notes have no history.")
        case .conflict:
            String(localized: "Changes here and on the remote touch the same lines. Open each note, keep what you want, and save.")
        case .problem(let problem):
            problemSentence(problem)
        case .ahead(let count):
            count == 1
                ? String(localized: "It is saved here and has not reached the remote yet.")
                : String(localized: "They are saved here and have not reached the remote yet.")
        case .saved(false):
            String(localized: "This folder has no remote to sync with.")
        case .syncing, .noteUnsaved, .unsaved, .behind, .saved(true):
            nil
        }
    }

    /// Whether the state asks for a sign-in or a token, offered as one wide button.
    static func asksForCredential(_ headline: SyncSummary.Headline) -> Bool {
        switch headline {
        case .problem(.needsCredential), .problem(.signInAgain): true
        default: false
        }
    }

    static func problemTitle(_ problem: SyncProblem) -> String {
        switch problem {
        case .unsupportedRemote, .unsupportedPushURL:
            String(localized: "Change the remote to HTTPS")
        case .needsCredential:
            String(localized: "Sign in to sync")
        case .signInAgain:
            String(localized: "Sign in again to sync")
        case .notInstalled:
            String(localized: "Access needed")
        case .repositoryNotFound:
            String(localized: "Repository not found")
        case .keychainLocked:
            String(localized: "Keychain locked")
        case .keychainDenied:
            String(localized: "Keychain access needed")
        case .identityMissing:
            String(localized: "Add your name")
        case .offline:
            String(localized: "Remote out of reach")
        case .cancelled:
            String(localized: "Syncing was stopped")
        case .remoteMovedAgain:
            String(localized: "The remote changed")
        case .repositoryBusy:
            String(localized: "Operation in progress")
        case .blockedByLocalChanges:
            String(localized: "Save to bring in changes")
        case .needsManualUpdate:
            String(localized: "Changes to apply by hand")
        case .incomplete:
            String(localized: "Some files not updated")
        case .interruptedUpdate(.completed):
            String(localized: "Update finished")
        case .interruptedUpdate, .unfinishedUpdate:
            String(localized: "Update interrupted")
        case .conflictMarkers:
            String(localized: "Conflict markers left")
        case .other:
            String(localized: "Syncing stopped")
        }
    }

    /// What went wrong and, where the user can do something, what.
    static func problemSentence(_ problem: SyncProblem) -> String? {
        switch problem {
        case .unsupportedRemote(let url):
            remoteSentence(url)
        case .unsupportedPushURL:
            String(localized: "The remote has a separate address for sending changes, and it is not HTTPS. Change it in the repository's settings.")
        case .needsCredential(let host):
            String(format: String(localized: "%@ needs to know who you are before this folder can send and receive changes."), host)
        case .signInAgain(let host):
            String(format: String(localized: "The sign-in for %@ has ended. Sign in again before this folder can send and receive changes."), host)
        case .notInstalled:
            String(localized: "ancla cannot reach this repository on GitHub yet. Allow access to it, or, if it was renamed, change the folder's remote address to the new name.")
        case .repositoryNotFound(let host):
            host == "github.com"
                ? String(localized: "GitHub does not show this repository to your account. It may have been renamed, or ancla may need access to it.")
                : String(format: String(localized: "%@ has no repository at this folder's remote address, or does not show it to your account."), host)
        case .keychainLocked:
            String(localized: "Unlock it in Keychain Access. ancla syncs again when you come back.")
        case .keychainDenied:
            String(localized: "macOS asks again after each update of ancla before it reads the saved sign-in. Sync again and choose Always Allow.")
        case .identityMissing:
            String(localized: "Your notes are saved. Add a name to keep them in the history.")
        case .offline:
            String(localized: "Your changes are kept here and sync when the remote can be reached.")
        case .cancelled:
            String(localized: "Your changes are kept here.")
        case .remoteMovedAgain:
            String(localized: "It changed again while syncing. Sync again to finish.")
        case .repositoryBusy(let operation):
            String(format: String(localized: "An operation started outside ancla (%@) is not finished. Finish it there to sync."), operation)
        case .blockedByLocalChanges:
            String(localized: "The remote's changes touch these notes, which have unsaved edits.")
        case .needsManualUpdate(_, let reason):
            manualSentence(reason)
        case .incomplete:
            String(localized: "These files could not be updated from the remote and were left as they were.")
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
            nil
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
            String(localized: "This folder's remote uses SSH, which ancla does not support.")
        case .insecureHTTP:
            String(localized: "This folder's remote uses plain HTTP, which would send your sign-in unprotected.")
        case .gitProtocol:
            String(localized: "This folder's remote uses the git protocol, which ancla does not support.")
        case .https, .local, .unknown:
            String(localized: "ancla cannot sync with this folder's remote address.")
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

    /// How many unused images are listed by path; the rest are counted.
    static let unusedImageLines = 4

    static func unusedImagesTitle(_ count: Int) -> String {
        count == 1
            ? String(localized: "1 image is no longer used")
            : String(format: String(localized: "%lld images are no longer used"), count)
    }

    static func unusedImagesHint(_ count: Int) -> String {
        count == 1
            ? String(localized: "Deletes the image from the folder. The next save records it.")
            : String(localized: "Deletes the images from the folder. The next save records them.")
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

    /// An action offered as a quiet link under the main one.
    static func alternative(_ action: SyncAction) -> String {
        switch action {
        case .useToken: String(localized: "Use a token instead")
        default: title(action)
        }
    }

    static func title(_ action: SyncAction) -> String {
        switch action {
        case .save: String(localized: "Save")
        case .syncNow: String(localized: "Sync Now")
        case .signIn: String(localized: "Sign In with GitHub…")
        case .useToken: String(localized: "Use a Token…")
        case .useHTTPSAddress: String(localized: "Use the HTTPS Address")
        case .allowAccess: String(localized: "Allow Access on GitHub…")
        case .enterIdentity: String(localized: "Add Name and Email…")
        case .undoMerge: String(localized: "Undo the Merge")
        case .showInFinder: String(localized: "Show in Finder")
        case .keepFolder: String(localized: "Keep as It Is")
        case .startHistory: String(localized: "Start a History…")
        case .connectRemote: String(localized: "Connect a Remote…")
        case .saveAnyway: String(localized: "Save Anyway")
        case .openNote(let path): path
        case .keep(.mine, _): String(localized: "Keep Mine")
        case .keep(.theirs, _): String(localized: "Keep Theirs")
        }
    }
}
