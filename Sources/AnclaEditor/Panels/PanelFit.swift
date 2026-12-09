/// How wide the side panels are, and how many pinned panels fit beside the page.
public enum PanelFit {
    public static let defaultPanelWidth: Double = 280
    public static let minimumPanelWidth: Double = 200
    public static let maximumPanelWidth: Double = 480
    public static let pageMinimumWidth: Double = 360

    /// `width` inside the range a panel may take; the default width when it is not a finite number.
    public static func clampedWidth(_ width: Double) -> Double {
        guard width.isFinite else { return defaultPanelWidth }
        return min(max(width, minimumPanelWidth), maximumPanelWidth)
    }

    /// The narrowest content that holds the page and pinned panels of `widths` beside it.
    public static func requiredWidth(panels widths: [Double]) -> Double {
        widths.reduce(pageMinimumWidth) { $0 + clampedWidth($1) }
    }

    /// The narrowest content that holds the page and `pinned` panels of the default width beside it.
    public static func requiredWidth(pinned: Int) -> Double {
        requiredWidth(panels: Array(repeating: defaultPanelWidth, count: pinned))
    }

    /// The pinned panels of `order` (oldest pin first) that fit in `available` points beside the page, each as
    /// wide as `width` says; the newest pins are left out first.
    public static func fitting<Side>(
        _ order: [Side], available: Double, width: (Side) -> Double = { _ in defaultPanelWidth }
    ) -> [Side] {
        var fitting = order
        while !fitting.isEmpty, requiredWidth(panels: fitting.map(width)) > available { fitting.removeLast() }
        return fitting
    }
}
