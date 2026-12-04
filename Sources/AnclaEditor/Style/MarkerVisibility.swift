public enum MarkerVisibility {
    /// How a marker shows given the lines covered by the selection.
    ///
    /// Pass one range per selection range: the union of the lines it covers, from `NSString.lineRange(for:)` on that
    /// selection range (so a select-all is a single range). Build the `RevealedLines` once per rendering and reuse it
    /// for every marker.
    public static func visibility(of marker: Marker, revealed: RevealedLines) -> Visibility {
        revealed.intersects(marker.owner) ? .dimmed : marker.offCaret
    }

    /// The same for a single marker; prefer the `RevealedLines` form when deciding many markers.
    public static func visibility(of marker: Marker, revealed: [UTF16Range]) -> Visibility {
        visibility(of: marker, revealed: RevealedLines(revealed))
    }
}

/// The ranges of lines covered by the selection, sorted and merged so that asking whether an element touches them
/// is a binary search.
public struct RevealedLines: Equatable, Sendable {
    /// Sorted by location, with ends in the same order: overlapping non-empty ranges are merged, and empty ranges
    /// strictly inside a non-empty one are dropped (it already answers for them). Empty ranges at an edge of a
    /// non-empty range stay, because `UTF16Range.intersects` treats them differently.
    private let ranges: [UTF16Range]

    public init(_ ranges: [UTF16Range]) {
        let sorted = ranges.sorted { ($0.location, $0.length) < ($1.location, $1.length) }
        var spans: [UTF16Range] = []
        for range in sorted where range.length > 0 {
            if let last = spans.last, range.location < last.end {
                let end = max(last.end, range.end)
                spans[spans.count - 1] = UTF16Range(location: last.location, length: end - last.location)
            } else {
                spans.append(range)
            }
        }
        var empties: [UTF16Range] = []
        var spanIndex = 0
        for range in sorted where range.length == 0 && empties.last != range {
            while spanIndex < spans.count, spans[spanIndex].end <= range.location { spanIndex += 1 }
            let inside = spanIndex < spans.count && spans[spanIndex].location < range.location
            if !inside { empties.append(range) }
        }
        var merged: [UTF16Range] = []
        merged.reserveCapacity(spans.count + empties.count)
        var spanCursor = 0
        var emptyCursor = 0
        while spanCursor < spans.count || emptyCursor < empties.count {
            if emptyCursor == empties.count
                || (spanCursor < spans.count && spans[spanCursor].location < empties[emptyCursor].location) {
                merged.append(spans[spanCursor])
                spanCursor += 1
            } else {
                merged.append(empties[emptyCursor])
                emptyCursor += 1
            }
        }
        self.ranges = merged
    }

    /// True when `owner` intersects one of the ranges, as `UTF16Range.intersects` decides.
    public func intersects(_ owner: UTF16Range) -> Bool {
        // The first range starting after the owner's end cannot intersect it, nor can any later one.
        var low = 0
        var high = ranges.count
        while low < high {
            let middle = (low + high) / 2
            if ranges[middle].location <= owner.end { low = middle + 1 } else { high = middle }
        }
        // Ends are sorted too, so walk back only while a range still reaches the owner's start.
        var index = low - 1
        while index >= 0, ranges[index].end >= owner.location {
            if ranges[index].intersects(owner) { return true }
            index -= 1
        }
        return false
    }
}
