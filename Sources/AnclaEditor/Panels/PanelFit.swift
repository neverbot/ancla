/// How many pinned panels fit beside the page.
public enum PanelFit {
    public static let panelWidth: Double = 280
    public static let pageMinimumWidth: Double = 360

    /// The narrowest content that holds the page and `pinned` panels beside it.
    public static func requiredWidth(pinned: Int) -> Double {
        pageMinimumWidth + Double(pinned) * panelWidth
    }

    /// The pinned panels of `order` (oldest pin first) that fit in `available` points beside the page; the newest
    /// pins are left out first.
    public static func fitting<Side>(_ order: [Side], available: Double) -> [Side] {
        var fitting = order
        while !fitting.isEmpty, requiredWidth(pinned: fitting.count) > available { fitting.removeLast() }
        return fitting
    }
}
