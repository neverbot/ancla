import AnclaEditor
import AppKit
import SwiftUI

/// The folder's notes in their folders. A click on a note shows it (⌘-click: in a new window); a click on a folder
/// opens or closes it.
struct NoteListView: View {
    let model: PanelModel

    static let fontSize: CGFloat = 12.5
    static let rowHeight: CGFloat = 20
    static let indent: CGFloat = 14
    static let chevronWidth: CGFloat = 14

    var body: some View {
        let colors = model.colors
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.rows, id: \.node.path) { row in
                    rowView(row, colors: colors)
                }
            }
        }
        .scrollIndicators(.automatic)
    }

    private func rowView(_ row: FolderTree.Row, colors: PanelColors) -> some View {
        let node = row.node
        let isOpen = model.expanded.contains(node.path)
        let isCurrent = !node.isFolder && node.path == model.current
        return HStack(spacing: 0) {
            Group {
                if node.isFolder {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(colors.muted)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
            }
            .frame(width: Self.chevronWidth, alignment: .leading)
            Text(verbatim: node.name)
                .font(.system(size: Self.fontSize))
                .foregroundStyle(node.isFolder ? colors.muted : colors.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 4)
                .background(isCurrent ? RoundedRectangle(cornerRadius: 4).fill(colors.code) : nil)
                .padding(.horizontal, -4)
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(row.depth) * Self.indent)
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
        .onTapGesture {
            defer { model.onInteraction?() }
            if node.isFolder {
                let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                withAnimation(animated ? .easeOut(duration: 0.15) : nil) { model.toggleFolder(node.path) }
            } else {
                model.onOpen?(node.path, nil, NSEvent.modifierFlags.contains(.command))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: node.name))
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(node.isFolder ? (isOpen ? String(localized: "Expanded") : String(localized: "Collapsed")) : "")
    }
}
