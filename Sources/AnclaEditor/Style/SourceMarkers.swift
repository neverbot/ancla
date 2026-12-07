import Foundation

/// The characters the source view shows in Muted: every marker of a plan (heading signs, emphasis and code
/// delimiters, link markup and destinations, list bullets and numbers, task boxes, quote signs, thematic breaks,
/// table pipes and delimiter rows, fences, escapes, front-matter fences) and the dollars around math.
public enum SourceMarkers {
    /// Sorted, disjoint ranges of `text`, which `plan` was made from.
    public static func ranges(in plan: StylePlan, text: NSString) -> [UTF16Range] {
        var ranges = plan.markers.map(\.range)
        let length = text.length
        let dollar = unichar(UInt8(ascii: "$"))
        for run in plan.runs {
            guard case .math = run.role, run.range.length >= 2, run.range.end <= length else { continue }
            var opening = 0
            while opening < 2, opening < run.range.length, text.character(at: run.range.location + opening) == dollar {
                opening += 1
            }
            var closing = 0
            while closing < opening, run.range.length - closing > opening,
                  text.character(at: run.range.end - 1 - closing) == dollar {
                closing += 1
            }
            if opening > 0 { ranges.append(UTF16Range(location: run.range.location, length: opening)) }
            if closing > 0 { ranges.append(UTF16Range(location: run.range.end - closing, length: closing)) }
        }
        ranges.sort { $0.location < $1.location }
        var merged: [UTF16Range] = []
        for range in ranges where range.length > 0 {
            if let last = merged.last, range.location <= last.end {
                merged[merged.count - 1] = last.union(range)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    /// The ranges among sorted, disjoint `ranges` that intersect `bounds`, found by binary search.
    public static func ranges(_ ranges: [UTF16Range], within bounds: UTF16Range) -> ArraySlice<UTF16Range> {
        var low = 0
        var high = ranges.count
        while low < high {
            let middle = (low + high) / 2
            if ranges[middle].end <= bounds.location { low = middle + 1 } else { high = middle }
        }
        var end = low
        while end < ranges.count, ranges[end].location < bounds.end { end += 1 }
        return ranges[low..<end]
    }
}
