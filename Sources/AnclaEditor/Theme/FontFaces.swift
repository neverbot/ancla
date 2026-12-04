/// PostScript names of the bundled font files, used to load them by name once they are registered.
public enum FontFaces {
    /// The face for a family, weight and slant. Families without a semibold face (mono, duo) use their bold.
    public static func postScriptName(_ family: FontFamily, weight: FontWeight, italic: Bool) -> String {
        switch family {
        case .mono:
            switch (weight, italic) {
            case (.regular, false): "IBMPlexMono"
            case (.regular, true): "IBMPlexMono-Italic"
            case (.semibold, false), (.bold, false): "IBMPlexMono-Bold"
            case (.semibold, true), (.bold, true): "IBMPlexMono-BoldItalic"
            }
        case .sans:
            switch (weight, italic) {
            case (.regular, false): "IBMPlexSans"
            case (.regular, true): "IBMPlexSans-Italic"
            case (.semibold, false): "IBMPlexSans-SmBld"
            case (.semibold, true): "IBMPlexSans-SmBldItalic"
            case (.bold, false): "IBMPlexSans-Bold"
            case (.bold, true): "IBMPlexSans-BoldItalic"
            }
        case .serif:
            switch (weight, italic) {
            case (.regular, false): "SourceSerif4-Regular"
            case (.regular, true): "SourceSerif4-It"
            case (.semibold, false): "SourceSerif4-Semibold"
            case (.semibold, true): "SourceSerif4-SemiboldIt"
            case (.bold, false): "SourceSerif4-Bold"
            case (.bold, true): "SourceSerif4-BoldIt"
            }
        case .duo:
            switch (weight, italic) {
            case (.regular, false): "iAWriterDuoS-Regular"
            case (.regular, true): "iAWriterDuoS-Italic"
            case (.semibold, false), (.bold, false): "iAWriterDuoS-Bold"
            case (.semibold, true), (.bold, true): "iAWriterDuoS-BoldItalic"
            }
        }
    }
}
