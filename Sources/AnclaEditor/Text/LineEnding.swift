import Foundation

/// The line ending a note uses most; new lines typed or pasted use it too.
public enum LineEnding: String, Sendable {
    case lf = "\n", crlf = "\r\n", cr = "\r"

    /// Counts on Unicode scalars: a Swift `Character` holds "\r\n" as one.
    /// Ties go to LF, then CRLF; a note with no line break uses LF.
    public static func dominant(in text: String) -> LineEnding {
        var lf = 0, crlf = 0, cr = 0
        var scalars = text.unicodeScalars.makeIterator()
        var pending = scalars.next()
        while let scalar = pending {
            pending = scalars.next()
            if scalar == "\r" {
                if pending == "\n" {
                    crlf += 1
                    pending = scalars.next()
                } else {
                    cr += 1
                }
            } else if scalar == "\n" {
                lf += 1
            }
        }
        if crlf > lf, crlf >= cr { return .crlf }
        if cr > lf, cr > crlf { return .cr }
        return .lf
    }

    /// `text` with every line break ("\r\n", "\r", "\n") replaced by this ending.
    public func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: rawValue)
    }
}
