import AnclaEditor
import AppKit
import SwiftUI

/// A small page in a theme's colours and fonts, with its name below. Clicking it chooses the theme.
struct ThemeMiniature: View {
    static let width: CGFloat = 120
    static let height: CGFloat = 84
    static let textSize: CGFloat = 9
    private static let cornerRadius: CGFloat = 6
    private static let padding: CGFloat = 8

    let theme: Theme
    let variant: Variant
    let increasedContrast: Bool
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        let name = Localized.themeName(theme.name)
        Button(action: select) {
            VStack(spacing: 6) {
                page
                Text(verbatim: name)
                    .font(.callout)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var page: some View {
        let palette = theme.palette(variant, increasedContrast: increasedContrast)
        let type = theme.typography
        let ink = Color(nsColor: ThemeAttributes.color(palette.ink))
        let alignment: HorizontalAlignment = type.centersHeadings ? .center : .leading
        let headingSize = Self.textSize * CGFloat(type.headingScales[0])
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius)
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                if alignment == .center { Spacer(minLength: 0) }
                Text(verbatim: String(localized: "Notes"))
                    .font(font(type.body, weight: type.headingWeight, size: headingSize))
                    .foregroundStyle(ink)
                Spacer(minLength: 0)
            }
            .padding(.bottom, 2)
            Text(verbatim: String(localized: "A quiet page for"))
                .font(font(type.body, weight: .regular, size: Self.textSize))
                .foregroundStyle(ink)
            Text(verbatim: String(localized: "notes in markdown."))
                .font(font(type.body, weight: .regular, size: Self.textSize))
                .foregroundStyle(Color(nsColor: ThemeAttributes.color(palette.muted)))
        }
        .lineLimit(1)
        .padding(Self.padding)
        .frame(width: Self.width, height: Self.height, alignment: .topLeading)
        .background(shape.fill(Color(nsColor: ThemeAttributes.color(palette.paper))))
        .overlay(
            shape.strokeBorder(
                isSelected ? ink : Color(nsColor: ThemeAttributes.color(palette.rule)),
                lineWidth: isSelected ? 2 : 1))
    }

    private func font(_ family: FontFamily, weight: FontWeight, size: CGFloat) -> Font {
        Font(FontRegistry.font(family, weight: weight, italic: false, size: size) as CTFont)
    }
}
