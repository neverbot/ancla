import AnclaEditor
import SwiftUI

/// Ancla ▸ Settings (⌘,): the theme, day or night, and the text size. Every change reaches the open notes at once.
struct SettingsView: View {
    let preferences: Preferences
    /// Supplies the variant and contrast the miniature pages are drawn in, the same as the notes'.
    let workspace: Workspace

    private static let themeSpacing: CGFloat = 12
    private static let percentWidth: CGFloat = 44
    private static let percentSpacing: CGFloat = 10
    /// The four miniatures side by side; the slider row ends where they end.
    private static var themeRowWidth: CGFloat {
        let count = CGFloat(ThemeName.allCases.count)
        return count * ThemeMiniature.width + (count - 1) * themeSpacing
    }

    var body: some View {
        Form {
            LabeledContent(String(localized: "Theme")) {
                HStack(alignment: .top, spacing: Self.themeSpacing) {
                    ForEach(ThemeName.allCases, id: \.self) { name in
                        ThemeMiniature(
                            theme: .builtIn(name), variant: workspace.variant,
                            increasedContrast: workspace.increasedContrast, isSelected: preferences.theme == name,
                            select: { preferences.theme = name })
                    }
                }
                .padding(.bottom, 8)
            }
            Picker(String(localized: "Appearance"), selection: appearance) {
                ForEach(Appearance.allCases, id: \.self) { choice in
                    Text(verbatim: Localized.appearanceName(choice)).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
            LabeledContent(String(localized: "Text size")) {
                HStack(spacing: Self.percentSpacing) {
                    Slider(value: textScale, in: TextScale.range, step: TextScale.step)
                        .frame(width: Self.themeRowWidth - Self.percentWidth - Self.percentSpacing)
                        .accessibilityLabel(Text(verbatim: String(localized: "Text size")))
                        .accessibilityValue(Text(verbatim: percent))
                    Text(verbatim: percent)
                        .monospacedDigit()
                        .frame(width: Self.percentWidth, alignment: .trailing)
                }
            }
        }
        .padding(24)
        // The label column grows with the longest label in the user's language, and the window with it.
        .fixedSize()
    }

    private var appearance: Binding<Appearance> {
        Binding(get: { preferences.appearance }, set: { preferences.appearance = $0 })
    }

    private var textScale: Binding<Double> {
        Binding(get: { preferences.textScale }, set: { preferences.textScale = $0 })
    }

    private var percent: String {
        preferences.textScale.formatted(.percent.precision(.fractionLength(0)))
    }
}
