import AnclaEditor
import SwiftUI

/// Ancla ▸ Settings (⌘,): the theme, day or night, and the text size. Every change reaches the open notes at once.
struct SettingsView: View {
    let preferences: Preferences
    /// Supplies the variant and contrast the miniature pages are drawn in, the same as the notes'.
    let workspace: Workspace

    var body: some View {
        Form {
            LabeledContent(String(localized: "Theme")) {
                HStack(alignment: .top, spacing: 12) {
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
                HStack(spacing: 10) {
                    Slider(value: textScale, in: TextScale.range, step: TextScale.step)
                        .accessibilityLabel(Text(verbatim: String(localized: "Text size")))
                        .accessibilityValue(Text(verbatim: percent))
                    Text(verbatim: percent)
                        .monospacedDigit()
                        .frame(minWidth: 44, alignment: .trailing)
                }
            }
        }
        .padding(24)
        .frame(width: 640)
        .fixedSize(horizontal: false, vertical: true)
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
