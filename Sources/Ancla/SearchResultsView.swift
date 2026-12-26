import AnclaEditor
import AppKit
import SwiftUI

/// The search field's place at the top of the note list: a Code-coloured box with a magnifying glass, room for the
/// AppKit field that `PanelHostingView` lays over it, and a button that ends the search.
struct SearchFieldSlot: View {
    let model: PanelModel

    static let cornerRadius: CGFloat = 6

    var body: some View {
        let colors = model.colors
        let type = model.fonts.type
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: CGFloat(type.chevronSize) + 2, weight: .medium))
                .foregroundStyle(colors.muted)
                .accessibilityHidden(true)
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: CGFloat(type.rowHeight))
                .panelSearchField()
            Button {
                model.onEndSearch?()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: CGFloat(type.chevronSize) + 2))
                    .foregroundStyle(colors.muted)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .panelToolTip(String(localized: "Show the Note List"), inList: false)
            .accessibilityLabel(String(localized: "Show the Note List"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: Self.cornerRadius).fill(colors.code))
    }
}

/// The notes holding the search field's text, each with its matching lines, the matched text marked. A click on a
/// line shows that note with the match selected (⌘-click: in a new window); a click on a note's name shows its first
/// match. The match chosen with the arrow keys sits on the Code background.
struct SearchResultsView: View {
    let model: PanelModel

    var body: some View {
        let colors = model.colors
        let fonts = model.fonts
        if model.searchResults.isEmpty {
            Text(model.searchFinished ? String(localized: "No matches") : String(localized: "Searching…"))
                .font(fonts.name)
                .foregroundStyle(colors.muted)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(model.searchResults) { result in
                            groupView(result, colors: colors, fonts: fonts)
                        }
                        if model.searchCapped {
                            Text(verbatim: String(
                                format: String(localized: "Only the first %@ matches show."),
                                SearchOptions.defaultMaxMatches.formatted()))
                                .font(fonts.small)
                                .foregroundStyle(colors.muted)
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .panelToolTipList()
                .onChange(of: model.searchSelection) { _, pick in
                    guard let pick else { return }
                    proxy.scrollTo(pick)
                }
            }
        }
    }

    private func groupView(_ result: SearchFileResult, colors: PanelColors, fonts: PanelFonts) -> some View {
        let name = ((result.path as NSString).lastPathComponent as NSString).deletingPathExtension
        let folder = (result.path as NSString).deletingLastPathComponent
        let expanded = model.searchExpanded.contains(result.path)
        let shown = expanded ? result.matches.count : min(result.matches.count, PanelModel.searchShownLimit)
        let hidden = result.matches.count - shown
        let count = result.matches.count.formatted()
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    BacklinksView.titleRow(name: name, folder: folder, fonts: fonts, colors: colors, isWhole: true)
                    BacklinksView.titleRow(name: name, folder: folder, fonts: fonts, colors: colors, isWhole: false)
                }
                Spacer(minLength: 4)
                Text(verbatim: count)
                    .font(fonts.small)
                    .foregroundStyle(colors.muted)
                    .monospacedDigit()
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .panelToolTip(result.path)
            .onTapGesture { open(PanelModel.SearchPick(path: result.path, index: 0)) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: folder.isEmpty ? name : "\(name), \(folder)"))
            .accessibilityValue(Text(verbatim: result.matches.count == 1
                ? String(localized: "1 match") : String(format: String(localized: "%lld matches"), result.matches.count)))
            .accessibilityAddTraits(.isButton)
            ForEach(0..<shown, id: \.self) { position in
                matchRow(result, position: position, colors: colors, fonts: fonts)
            }
            if hidden > 0 {
                Text(verbatim: String(format: String(localized: "%lld more"), hidden))
                    .font(fonts.small)
                    .foregroundStyle(colors.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        model.onInteraction?()
                        model.toggleSearchExpanded(result.path)
                    }
                    .accessibilityAddTraits(.isButton)
            }
        }
    }

    private func matchRow(
        _ result: SearchFileResult, position: Int, colors: PanelColors, fonts: PanelFonts
    ) -> some View {
        let pick = PanelModel.SearchPick(path: result.path, index: position)
        let match = result.matches[position]
        let isSelected = model.searchSelection == pick
        return Text(Self.attributed(match.excerpt, colors: colors, fonts: fonts))
            .font(fonts.small)
            .foregroundStyle(colors.muted)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Self.selectionInset)
            .padding(.vertical, 2)
            .background(isSelected
                ? RoundedRectangle(cornerRadius: NoteListView.currentCornerRadius).fill(colors.code) : nil)
            .contentShape(Rectangle())
            .id(pick)
            .onTapGesture { open(pick) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: match.excerpt.text))
            .accessibilityValue(Text(verbatim: String(format: String(localized: "Line %lld"), match.line)))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// How far a match's text sits inside its row, whose background shows when it is chosen; the list clips
    /// anything drawn past its edges.
    static let selectionInset: CGFloat = 4

    /// `excerpt` with the matched text in Ink, semibold, on the Code background.
    static func attributed(_ excerpt: SearchExcerpt, colors: PanelColors, fonts: PanelFonts) -> AttributedString {
        var result = AttributedString(excerpt.text)
        let text = excerpt.text
        let range = excerpt.highlight
        guard range.lowerBound < range.upperBound, range.upperBound <= text.utf16.count else { return result }
        let lower = String.Index(utf16Offset: range.lowerBound, in: text)
        let upper = String.Index(utf16Offset: range.upperBound, in: text)
        guard let start = AttributedString.Index(lower, within: result),
              let end = AttributedString.Index(upper, within: result)
        else { return result }
        result[start..<end].foregroundColor = colors.ink
        result[start..<end].font = fonts.smallStrong
        result[start..<end].backgroundColor = colors.code
        return result
    }

    private func open(_ pick: PanelModel.SearchPick) {
        model.onInteraction?()
        model.openMatch(pick, newWindow: NSEvent.modifierFlags.contains(.command))
    }
}
