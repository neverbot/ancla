import AnclaEditor
import AppKit
import SwiftUI

/// The notes that link to the window's note, each with the lines holding the links. A click on a line shows that
/// note with the caret there (⌘-click: in a new window).
struct BacklinksView: View {
    let model: PanelModel

    var body: some View {
        let colors = model.colors
        let fonts = model.fonts
        if model.backlinksRead, model.backlinks.isEmpty {
            Text(String(localized: "No notes link here."))
                .font(fonts.name)
                .foregroundStyle(colors.muted)
        } else {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(model.backlinks) { group in
                        groupView(group, colors: colors, fonts: fonts)
                    }
                }
            }
            .scrollIndicators(.automatic)
            .panelToolTipList()
        }
    }

    private func groupView(_ group: BacklinkGroup, colors: PanelColors, fonts: PanelFonts) -> some View {
        let name = ((group.source as NSString).lastPathComponent as NSString).deletingPathExtension
        let folder = (group.source as NSString).deletingLastPathComponent
        return VStack(alignment: .leading, spacing: 4) {
            // Whole when both fit; otherwise the name gives way first and the folder keeps a readable width.
            ViewThatFits(in: .horizontal) {
                Self.titleRow(name: name, folder: folder, fonts: fonts, colors: colors, isWhole: true)
                Self.titleRow(name: name, folder: folder, fonts: fonts, colors: colors, isWhole: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .panelToolTip(group.source)
            .onTapGesture { open(group.source, line: group.entries.first?.line) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            ForEach(group.shown, id: \.line) { entry in
                Text(Self.attributed(entry.context, underline: colors.muted))
                    .font(fonts.small)
                    .foregroundStyle(colors.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { open(group.source, line: entry.line) }
                    .accessibilityAddTraits(.isButton)
            }
            if let next = group.nextHiddenLine {
                Text(verbatim: String(format: String(localized: "%lld more"), group.hiddenCount))
                    .font(fonts.small)
                    .foregroundStyle(colors.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { open(group.source, line: next) }
                    .accessibilityAddTraits(.isButton)
            }
        }
    }

    /// A note's name with its folder beside it, both at their full width when `isWhole`.
    static func titleRow(
        name: String, folder: String, fonts: PanelFonts, colors: PanelColors, isWhole: Bool
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: name)
                .font(fonts.name)
                .foregroundStyle(colors.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .fixedSize(horizontal: isWhole, vertical: false)
                .layoutPriority(1)
            if !folder.isEmpty {
                Text(verbatim: folder)
                    .font(fonts.small)
                    .foregroundStyle(colors.muted)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .fixedSize(horizontal: isWhole, vertical: false)
                    .frame(minWidth: isWhole ? nil : fonts.type.folderMinimumWidth, alignment: .leading)
            }
        }
    }

    /// `context` with the link to the note underlined.
    static func attributed(_ context: BacklinkContext, underline color: Color) -> AttributedString {
        var result = AttributedString(context.text)
        guard let range = context.underline else { return result }
        let utf16 = context.text.utf16
        let lower = String.Index(utf16Offset: range.lowerBound, in: context.text)
        let upper = String.Index(utf16Offset: range.upperBound, in: context.text)
        guard lower < upper, upper <= utf16.endIndex,
              let start = AttributedString.Index(lower, within: result),
              let end = AttributedString.Index(upper, within: result)
        else { return result }
        result[start..<end].underlineStyle = Text.LineStyle(pattern: .solid, color: color)
        return result
    }

    private func open(_ path: String, line: Int?) {
        model.onInteraction?()
        model.onOpen?(path, line, NSEvent.modifierFlags.contains(.command))
    }
}
