/// A styled element that moves with the text: what the editor compares between two renderings.
public protocol Shiftable: Equatable {
    /// The characters whose attributes the element sets.
    var span: UTF16Range { get }
    /// The same element with every offset moved by `delta`.
    func shifted(by delta: Int) -> Self
}

extension UTF16Range {
    func shifted(by delta: Int) -> UTF16Range {
        UTF16Range(location: location + delta, length: length)
    }
}

extension StyleRun: Shiftable {
    public var span: UTF16Range { range }

    public func shifted(by delta: Int) -> StyleRun {
        let movedRole: Role = if case .listItem(let prefix) = role { .listItem(prefix: prefix.shifted(by: delta)) } else { role }
        return StyleRun(role: movedRole, range: range.shifted(by: delta))
    }
}

extension Marker: Shiftable {
    public var span: UTF16Range { range }

    public func shifted(by delta: Int) -> Marker {
        Marker(kind: kind, range: range.shifted(by: delta), owner: owner.shifted(by: delta), offCaret: offCaret)
    }
}

/// Finds the part of a note whose styling changed between two renderings, so only that part is styled again.
public enum RenderingDiff {
    /// The smallest range of the new text covering every element that differs between `old` and `new`, or nil when
    /// they match. Elements after the edit are compared with the old ones moved by the change in length. A differing
    /// old element counts both where it was and where it lies after that move, because the edit may be before or
    /// after it.
    public static func changedRange<Element: Shiftable>(
        old: [Element], new: [Element], oldLength: Int, newLength: Int
    ) -> UTF16Range? {
        let delta = newLength - oldLength
        let common = min(old.count, new.count)
        var prefix = 0
        while prefix < common, old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < common - prefix, old[old.count - 1 - suffix].shifted(by: delta) == new[new.count - 1 - suffix] {
            suffix += 1
        }
        var start = Int.max
        var end = Int.min
        func include(_ range: UTF16Range) {
            start = min(start, range.location)
            end = max(end, range.end)
        }
        for element in new[prefix..<(new.count - suffix)] { include(element.span) }
        for element in old[prefix..<(old.count - suffix)] {
            include(element.span)
            include(element.span.shifted(by: delta))
        }
        guard start <= end else { return nil }
        let lower = min(max(start, 0), newLength)
        let upper = min(max(end, lower), newLength)
        return UTF16Range(location: lower, length: upper - lower)
    }
}
