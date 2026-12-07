/// Finds the tables of one rendering in the rendering before it, across one edit of the text.
public enum TableMatching {
    /// For each table of `new`, its index in `old`, or nil when the edit changed it or made it. Tables before the edit
    /// keep their range; tables after it keep their length and move by `lengthChange`, the change in the text's
    /// length.
    public static func previousIndices(old: [UTF16Range], new: [UTF16Range], lengthChange: Int) -> [Int?] {
        var matched = [Int?](repeating: nil, count: new.count)
        var before = 0
        while before < old.count, before < new.count, old[before] == new[before] {
            matched[before] = before
            before += 1
        }
        var after = 0
        while after < old.count - before, after < new.count - before {
            let previous = old[old.count - 1 - after]
            let current = new[new.count - 1 - after]
            guard current.length == previous.length, current.location == previous.location + lengthChange else { break }
            matched[new.count - 1 - after] = old.count - 1 - after
            after += 1
        }
        return matched
    }
}
