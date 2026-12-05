import Foundation

/// Removes secrets from text before it leaves the library: credentials in headers, in URLs, in form and JSON fields,
/// and anything shaped like a known access token.
public enum Redactor {
    public static let placeholder = "<redacted>"

    /// A value counts as a secret after `Basic`, `Bearer` or `token` only when it holds something other than
    /// lowercase letters, so ordinary words after them ("token authentication") stay.
    private static let rules: [(NSRegularExpression, String)] = [
        (#"(?i)\b(authorization:[ \t]*)[^\r\n]+"#, "$1\(placeholder)"),
        (#"(?i)\b(basic|bearer|token)([ \t]+)(?=[^\s<]*[^a-z\s<])[A-Za-z0-9._~+/=\-]{4,}"#, "$1$2\(placeholder)"),
        (#"\b([A-Za-z][A-Za-z0-9+.\-]*://)[^/@\s]+@"#, "$1\(placeholder)@"),
        (#"\b(access_token|refresh_token|device_code)=[^&\s"']+"#, "$1=\(placeholder)"),
        (#""(access_token|refresh_token|device_code)"[ \t]*:[ \t]*"[^"]*""#, "\"$1\":\"\(placeholder)\""),
        (#"\bgh[pousr]_[A-Za-z0-9_]{20,}"#, placeholder),
        (#"\bgithub_pat_[A-Za-z0-9_]{20,}"#, placeholder),
        (#"\bglpat-[A-Za-z0-9_\-]{20,}"#, placeholder),
    ].map { pattern, template in
        // The patterns are constants; a malformed one is a programming error caught by the tests.
        (try! NSRegularExpression(pattern: pattern), template)
    }

    /// The text with every secret replaced by `placeholder`. Redacting a redacted text changes nothing.
    public static func redact(_ text: String) -> String {
        var result = text
        for (expression, template) in rules {
            let range = NSRange(result.startIndex..., in: result)
            result = expression.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }
        return result
    }
}
