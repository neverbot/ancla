import Foundation

/// The text size multiplier: 0.8× to 2×, in steps of 0.1.
public enum TextScale {
    public static let range: ClosedRange<Double> = 0.8...2.0
    public static let step = 0.1
    public static let standard = 1.0

    /// `scale` inside `range`, rounded to one decimal. Not-a-number gives `standard`.
    public static func clamped(_ scale: Double) -> Double {
        guard !scale.isNaN else { return standard }
        let bounded = min(max(scale, range.lowerBound), range.upperBound)
        return (bounded * 10).rounded() / 10
    }

    public static func bigger(_ scale: Double) -> Double {
        clamped(clamped(scale) + step)
    }

    public static func smaller(_ scale: Double) -> Double {
        clamped(clamped(scale) - step)
    }
}
