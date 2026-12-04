import AnclaEditor
import AppKit
import SwiftUI

/// The notes that link to the window's note, each with the lines holding the links. A click on a line shows that
/// note with the caret there (⌘-click: in a new window).
struct BacklinksView: View {
    let model: PanelModel

    static let fontSize: CGFloat = 12.5
    static let contextSize: CGFloat = 11.5

    var body: some View {
        let colors = model.colors
        if model.hasIndex, model.backlinks.isEmpty {
            Text(String(localized: "No notes link here."))
                .font(.system(size: Self.fontSize))
                .foregroundStyle(colors.muted)
        } else {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(model.backlinks) { group in
                        groupView(group, colors: colors)
                    }
                }
            }
            .scrollIndicators(.automatic)
        }
    }

    private func groupView(_ group: BacklinkGroup, colors: PanelColors) -> some View {
        let name = ((group.source as NSString).lastPathComponent as NSString).deletingPathExtension
        let folder = (group.source as NSString).deletingLastPathComponent
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: name)
                    .font(.system(size: Self.fontSize))
                    .foregroundStyle(colors.ink)
                    .lineLimit(1)
                if !folder.isEmpty {
                    Text(verbatim: folder)
                        .font(.system(size: Self.contextSize))
                        .foregroundStyle(colors.muted)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { open(group.source, line: group.entries.first?.line) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            ForEach(group.entries, id: \.line) { entry in
                Text(verbatim: entry.context)
                    .font(.system(size: Self.contextSize))
                    .foregroundStyle(colors.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { open(group.source, line: entry.line) }
                    .accessibilityAddTraits(.isButton)
            }
        }
    }

    private func open(_ path: String, line: Int?) {
        model.onOpen?(path, line, NSEvent.modifierFlags.contains(.command))
    }
}
