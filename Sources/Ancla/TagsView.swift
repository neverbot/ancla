import AnclaCore
import AnclaEditor
import AppKit
import SwiftUI

/// The tags of the folder's notes, each with how many notes carry it. A click on a tag lists its notes under a row
/// naming the tag, which goes back to the tags; a click on a note shows it (⌘-click: in a new window). Names line up
/// with the top-level names of the note list.
struct TagsView: View {
    let model: PanelModel

    var body: some View {
        let colors = model.colors
        let fonts = model.fonts
        if let tag = model.selectedTag {
            VStack(alignment: .leading, spacing: 4) {
                tagHeader(tag, colors: colors, fonts: fonts)
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.taggedNotes, id: \.self) { path in
                            noteRow(path, colors: colors, fonts: fonts)
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .panelToolTipList()
            }
        } else if model.tags.isEmpty {
            if model.tagsRead {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: "No tags"))
                        .font(fonts.name)
                        .foregroundStyle(colors.muted)
                    Text(String(localized: "A note gets its tags from a tags: line in its front matter."))
                        .font(fonts.small)
                        .foregroundStyle(colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, CGFloat(fonts.type.chevronWidth))
            }
        } else {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.tags, id: \.name) { tag in
                        tagRow(tag, colors: colors, fonts: fonts)
                    }
                }
            }
            .scrollIndicators(.automatic)
            .panelToolTipList()
        }
    }

    /// The count of notes beside a tag: Muted, small, tabular digits.
    private func count(_ value: Int, fonts: PanelFonts, colors: PanelColors) -> some View {
        Text(verbatim: value.formatted())
            .font(fonts.small)
            .foregroundStyle(colors.muted)
            .monospacedDigit()
            .fixedSize()
    }

    private static func notesValue(_ count: Int) -> String {
        count == 1 ? String(localized: "1 note") : String(format: String(localized: "%lld notes"), count)
    }

    private func tagRow(_ tag: TagCount, colors: PanelColors, fonts: PanelFonts) -> some View {
        let type = fonts.type
        return HStack(spacing: 6) {
            Text(verbatim: tag.name)
                .font(fonts.name)
                .foregroundStyle(colors.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .panelToolTip(tag.name, whenTruncating: tag.name, font: fonts.nameFont)
            Spacer(minLength: 4)
            count(tag.count, fonts: fonts, colors: colors)
        }
        .padding(.leading, CGFloat(type.chevronWidth))
        .frame(height: CGFloat(type.rowHeight))
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            model.onInteraction?()
            model.selectTag(tag)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: tag.name))
        .accessibilityValue(Text(verbatim: Self.notesValue(tag.count)))
        .accessibilityAddTraits(.isButton)
    }

    /// The chosen tag above its notes: a back arrow in the column of the note list's disclosure arrows, the name in
    /// Ink semibold, the count at the trailing edge. A click anywhere on it shows the tags again.
    private func tagHeader(_ tag: TagCount, colors: PanelColors, fonts: PanelFonts) -> some View {
        let type = fonts.type
        return HStack(spacing: 0) {
            Image(systemName: "chevron.left")
                .font(.system(size: CGFloat(type.chevronSize), weight: .semibold))
                .foregroundStyle(colors.muted)
                .frame(width: CGFloat(type.chevronWidth), alignment: .center)
            Text(verbatim: tag.name)
                .font(fonts.current)
                .foregroundStyle(colors.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 10)
            count(tag.count, fonts: fonts, colors: colors)
        }
        .frame(height: CGFloat(type.rowHeight))
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .panelToolTip(String(localized: "Show All Tags"), inList: false)
        .onTapGesture {
            model.onInteraction?()
            model.leaveTag()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: tag.name))
        .accessibilityValue(Text(verbatim: Self.notesValue(tag.count)))
        .accessibilityHint(Text(String(localized: "Show All Tags")))
        .accessibilityAddTraits([.isHeader, .isButton])
    }

    private func noteRow(_ path: String, colors: PanelColors, fonts: PanelFonts) -> some View {
        let type = fonts.type
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let folder = (path as NSString).deletingLastPathComponent
        let isCurrent = path == model.current
        return ViewThatFits(in: .horizontal) {
            BacklinksView.titleRow(name: name, folder: folder, fonts: fonts, colors: colors, isWhole: true)
            BacklinksView.titleRow(name: name, folder: folder, fonts: fonts, colors: colors, isWhole: false)
        }
        .padding(.leading, CGFloat(type.chevronWidth))
        .padding(.trailing, 4)
        .frame(height: CGFloat(type.rowHeight))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isCurrent
            ? RoundedRectangle(cornerRadius: NoteListView.currentCornerRadius).fill(colors.code) : nil)
        .contentShape(Rectangle())
        .panelToolTip(path)
        .onTapGesture {
            defer { model.onInteraction?() }
            model.onOpen?(path, nil, NSEvent.modifierFlags.contains(.command))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: folder.isEmpty ? name : "\(name), \(folder)"))
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}
