import AnclaEditor
import AppKit
import SwiftUI

/// The folder's notes in their folders. A click on a note shows it (⌘-click: in a new window); a click on a folder
/// opens or closes it. The window's own note is marked across the row.
struct NoteListView: View {
    let model: PanelModel

    static let currentCornerRadius: CGFloat = 4

    var body: some View {
        let colors = model.colors
        let fonts = model.fonts
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.rows, id: \.node.path) { row in
                    rowView(row, colors: colors, fonts: fonts)
                }
            }
        }
        .scrollIndicators(.automatic)
        .panelToolTipList()
    }

    private func rowView(_ row: FolderTree.Row, colors: PanelColors, fonts: PanelFonts) -> some View {
        let node = row.node
        let type = fonts.type
        let isOpen = model.expanded.contains(node.path)
        let isCurrent = !node.isFolder && node.path == model.current
        return HStack(spacing: 0) {
            Group {
                if node.isFolder {
                    Image(systemName: "chevron.right")
                        .font(.system(size: CGFloat(type.chevronSize), weight: .semibold))
                        .foregroundStyle(colors.muted)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
            }
            .frame(width: CGFloat(type.chevronWidth), alignment: .center)
            Text(verbatim: node.name)
                .font(isCurrent ? fonts.current : fonts.name)
                .foregroundStyle(node.isFolder ? colors.muted : colors.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                // A name that ends in an ellipsis shows its whole path while the pointer rests on it.
                .panelToolTip(
                    node.path, whenTruncating: node.name, font: isCurrent ? fonts.currentFont : fonts.nameFont)
            Spacer(minLength: 4)
        }
        .padding(.leading, CGFloat(row.depth) * CGFloat(type.indent))
        .frame(height: CGFloat(type.rowHeight))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isCurrent ? RoundedRectangle(cornerRadius: Self.currentCornerRadius).fill(colors.code) : nil)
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
