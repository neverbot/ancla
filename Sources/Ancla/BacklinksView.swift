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
            ForEach(group.shown, id: \.line) { entry in
                Text(Self.attributed(entry.context, underline: colors.muted))
                    .font(.system(size: Self.contextSize))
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
                    .font(.system(size: Self.contextSize))
                    .foregroundStyle(colors.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { open(group.source, line: next) }
                    .accessibilityAddTraits(.isButton)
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
