/// Where a numbered line starts in a text.
public enum LineOffset {
    /// The UTF-16 offset of the start of the 1-based `line` of `text`. "\n", "\r\n" and a bare "\r" each end a
    /// line, as in the index's line numbers. A line at or below 1 starts at 0; one past the last line gives the
    /// text's length.
    public static func utf16Offset(ofLine line: Int, in text: String) -> Int {
        guard line > 1 else { return 0 }
        var current = 1
        var offset = 0
        var scalars = text.unicodeScalars.makeIterator()
        var pending = scalars.next()
        while let scalar = pending {
            pending = scalars.next()
            offset += scalar.utf16.count
            var ends = scalar == "\n"
            if scalar == "\r" {
                ends = true
                if pending == "\n" {
                    offset += 1
                    pending = scalars.next()
                }
            }
            if ends {
                current += 1
                if current == line { return offset }
            }
        }
        return offset
    }
}
