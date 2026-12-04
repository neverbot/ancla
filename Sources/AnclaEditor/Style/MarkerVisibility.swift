public enum MarkerVisibility {
    /// How a marker shows given the lines covered by the selection (each from `NSString.lineRange(for:)`).
    public static func visibility(of marker: Marker, revealed: [UTF16Range]) -> Visibility {
        revealed.contains { marker.owner.intersects($0) } ? .dimmed : marker.offCaret
    }
}
