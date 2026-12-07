/// Byte ranges merged for overlap queries in logarithmic time. A range overlaps the set exactly when it overlaps one
/// of the ranges the set was built from, as `ByteRange.overlaps` decides.
struct ByteRangeSet {
    /// Sorted by start; ends never decrease.
    private let merged: [ByteRange]

    init(_ ranges: [ByteRange]) {
        var merged: [ByteRange] = []
        for range in ranges.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            if let last = merged.last, range.start < last.end {
                merged[merged.count - 1] = ByteRange(last.start, max(last.end, range.end))
            } else {
                merged.append(range)
            }
        }
        self.merged = merged
    }

    func overlaps(_ range: ByteRange) -> Bool {
        var low = 0, high = merged.count
        while low < high {
            let middle = (low + high) / 2
            if merged[middle].end > range.start { high = middle } else { low = middle + 1 }
        }
        return low < merged.count && merged[low].overlaps(range)
    }
}
