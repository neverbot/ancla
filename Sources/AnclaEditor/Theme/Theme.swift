import Foundation

public enum ThemeName: String, CaseIterable, Sendable {
    case typewriter, paper, book, sans
}

/// Day is dark ink on light paper; night is light ink on dark paper.
public enum Variant: String, CaseIterable, Sendable {
    case day, night
}

/// The bundled type families.
public enum FontFamily: String, CaseIterable, Sendable {
    case mono, sans, serif, duo
}

/// The bundled math faces.
public enum MathFamily: String, CaseIterable, Sendable {
    case latinModern, libertinus, fira
}

public enum FontWeight: String, CaseIterable, Sendable {
    case regular, semibold, bold
}

public struct Palette: Equatable, Sendable {
    public let paper, ink, muted, code, rule, amber: RGB
    /// Shadow colour and opacity of floating surfaces.
    public let shadow: RGB
    public let shadowOpacity: Double

    public init(
        paper: RGB, ink: RGB, muted: RGB, code: RGB, rule: RGB, amber: RGB, shadow: RGB, shadowOpacity: Double
    ) {
        self.paper = paper
        self.ink = ink
        self.muted = muted
        self.code = code
        self.rule = rule
        self.amber = amber
        self.shadow = shadow
        self.shadowOpacity = shadowOpacity
    }

    /// Background of a pinned panel: paper mixed 55 % toward code.
    public var side: RGB { paper.mixed(toward: code, fraction: 0.55) }

    /// Muted for small text on the Code background (a code block's language): Muted moved toward Ink in steps of
    /// 5 % until it reaches 4.5:1 against Code.
    public var mutedOnCode: RGB {
        var fraction = 0.0
        var result = muted
        while RGB.contrast(result, code) < 4.5, fraction < 1 {
            fraction = min(fraction + 0.05, 1)
            result = muted.mixed(toward: ink, fraction: fraction)
        }
        return result
    }
}

public struct Typography: Equatable, Sendable {
    public let body: FontFamily
    /// Points at text scale 1.
    public let bodySize: Double
    public let lineHeight: Double
    /// h1…h6 sizes relative to the body.
    public let headingScales: [Double]
    public let headingWeight: FontWeight
    public let headingLineHeight: Double
    public let centersHeadings: Bool
    /// Code, tables and front matter, relative to the body; always IBM Plex Mono.
    public let codeScale: Double
    /// The face of formulas.
    public let math: MathFamily
    /// Note names, backlinks and search results in the side panels.
    public let panel: FontFamily

    public init(
        body: FontFamily, bodySize: Double, lineHeight: Double, headingScales: [Double], headingWeight: FontWeight,
        headingLineHeight: Double, centersHeadings: Bool, codeScale: Double, math: MathFamily = .latinModern,
        panel: FontFamily? = nil
    ) {
        self.body = body
        self.panel = panel ?? body
        self.bodySize = bodySize
        self.lineHeight = lineHeight
        self.headingScales = headingScales
        self.headingWeight = headingWeight
        self.headingLineHeight = headingLineHeight
        self.centersHeadings = centersHeadings
        self.codeScale = codeScale
        self.math = math
    }
}

public struct Theme: Equatable, Sendable {
    public let name: ThemeName
    public let typography: Typography
    private let day: Palette
    private let night: Palette

    public init(name: ThemeName, typography: Typography, day: Palette, night: Palette) {
        self.name = name
        self.typography = typography
        self.day = day
        self.night = night
    }

    /// Contrast that Muted and Amber reach against Paper when the system asks for increased contrast.
    public static let increasedContrastTarget = 7.0

    /// The colours for `variant`. With `increasedContrast`, Muted and Amber move toward Ink in steps of 5 % until
    /// they reach `increasedContrastTarget` against Paper; the other colours stay.
    public func palette(_ variant: Variant, increasedContrast: Bool) -> Palette {
        let base = variant == .day ? day : night
        guard increasedContrast else { return base }
        func strengthened(_ colour: RGB) -> RGB {
            var fraction = 0.0
            var result = colour
            while RGB.contrast(result, base.paper) < Theme.increasedContrastTarget, fraction < 1 {
                fraction = min(fraction + 0.05, 1)
                result = colour.mixed(toward: base.ink, fraction: fraction)
            }
            return result
        }
        return Palette(
            paper: base.paper, ink: base.ink, muted: strengthened(base.muted), code: base.code, rule: base.rule,
            amber: strengthened(base.amber), shadow: base.shadow, shadowOpacity: base.shadowOpacity
        )
    }

    public static func builtIn(_ name: ThemeName) -> Theme {
        switch name {
        case .typewriter: typewriter
        case .paper: paper
        case .book: book
        case .sans: sans
        }
    }

    private static let scaledHeadings: [Double] = [1.73, 1.44, 1.2, 1, 1, 1]

    private static func dayPalette(
        paper: UInt32, ink: UInt32, muted: UInt32, code: UInt32, rule: UInt32, amber: UInt32
    ) -> Palette {
        Palette(
            paper: RGB(hex: paper), ink: RGB(hex: ink), muted: RGB(hex: muted), code: RGB(hex: code),
            rule: RGB(hex: rule), amber: RGB(hex: amber), shadow: RGB(hex: ink), shadowOpacity: 0.08
        )
    }

    private static func nightPalette(
        paper: UInt32, ink: UInt32, muted: UInt32, code: UInt32, rule: UInt32, amber: UInt32
    ) -> Palette {
        Palette(
            paper: RGB(hex: paper), ink: RGB(hex: ink), muted: RGB(hex: muted), code: RGB(hex: code),
            rule: RGB(hex: rule), amber: RGB(hex: amber), shadow: RGB(hex: 0x000000), shadowOpacity: 0.4
        )
    }

    private static let typewriter = Theme(
        name: .typewriter,
        typography: Typography(
            body: .mono, bodySize: 16, lineHeight: 1.5, headingScales: [1, 1, 1, 1, 1, 1], headingWeight: .regular,
            headingLineHeight: 1.5, centersHeadings: true, codeScale: 1, panel: .sans
        ),
        day: dayPalette(
            paper: 0xf9f9f7, ink: 0x1c1b19, muted: 0x6f6c66, code: 0xecebe7, rule: 0xdcdad4, amber: 0xa0621a
        ),
        night: nightPalette(
            paper: 0x1d1c1a, ink: 0xdedad2, muted: 0x9a958b, code: 0x282724, rule: 0x36342f, amber: 0xd39a52
        )
    )

    private static let paper = Theme(
        name: .paper,
        typography: Typography(
            body: .duo, bodySize: 17.3, lineHeight: 1.6, headingScales: scaledHeadings, headingWeight: .bold,
            headingLineHeight: 1.25, centersHeadings: false, codeScale: 0.92
        ),
        day: dayPalette(
            paper: 0xf6f1e6, ink: 0x2a2520, muted: 0x74695b, code: 0xebe3d3, rule: 0xd9cfbc, amber: 0x9c5d17
        ),
        night: nightPalette(
            paper: 0x1f1b16, ink: 0xe3dacb, muted: 0xa39885, code: 0x2a251e, rule: 0x3a3329, amber: 0xd49a55
        )
    )

    private static let book = Theme(
        name: .book,
        typography: Typography(
            body: .serif, bodySize: 18.7, lineHeight: 1.55, headingScales: scaledHeadings, headingWeight: .semibold,
            headingLineHeight: 1.25, centersHeadings: false, codeScale: 0.85, math: .libertinus
        ),
        day: dayPalette(
            paper: 0xf8f4ec, ink: 0x22201c, muted: 0x716a5f, code: 0xece6da, rule: 0xdad3c5, amber: 0x9c5d17
        ),
        night: nightPalette(
            paper: 0x1b1a17, ink: 0xe0dbd1, muted: 0x9d978c, code: 0x27251f, rule: 0x37342d, amber: 0xd49a55
        )
    )

    private static let sans = Theme(
        name: .sans,
        typography: Typography(
            body: .sans, bodySize: 17.3, lineHeight: 1.55, headingScales: scaledHeadings, headingWeight: .semibold,
            headingLineHeight: 1.25, centersHeadings: false, codeScale: 0.88, math: .fira
        ),
        day: dayPalette(
            paper: 0xf7f8f8, ink: 0x1b1d1f, muted: 0x6b7075, code: 0xe8eaec, rule: 0xd6d9dc, amber: 0x9a5f16
        ),
        night: nightPalette(
            paper: 0x191b1d, ink: 0xdcdfe2, muted: 0x959ba1, code: 0x24272a, rule: 0x33373b, amber: 0xd39a52
        )
    )
}
