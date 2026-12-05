import Foundation

/// Removes secrets from text before it leaves the library: values the caller knows to be secret, credentials in
/// headers, in URLs, in form and JSON fields, and anything shaped like a known access token.
public enum Redactor {
    public static let placeholder = "<redacted>"

    /// A value counts as a secret after `Basic`, `Bearer` or `token` only when it holds something other than
    /// lowercase letters and dots, so ordinary words after them ("token expired.") stay. A trailing dot is
    /// punctuation, not part of the value.
    private static let rules: [(NSRegularExpression, String)] = [
        (#"(?i:\bauthorization:)([ \t]*)[^\r\n]+"#, "Authorization:$1\(placeholder)"),
        (
            #"\b((?i:basic|bearer|token))([ \t]+)(?=[A-Za-z0-9._~+/=\-]*[A-Z0-9_~+/=\-])[A-Za-z0-9_~+/=\-]{4,}(?:\.[A-Za-z0-9_~+/=\-]+)*"#,
            "$1$2\(placeholder)"
        ),
        // Up to the last `@` before the host, so a raw `@` inside the password does not split it.
        (#"\b([A-Za-z][A-Za-z0-9+.\-]*://)[^/?#\s]*@"#, "$1\(placeholder)@"),
        (#"\b(access_token|refresh_token|device_code|password)=[^&\s"']+"#, "$1=\(placeholder)"),
        (#""(access_token|refresh_token|device_code|token|password)"[ \t]*:[ \t]*"[^"]*""#, "\"$1\":\"\(placeholder)\""),
        (#"gh[pousr]_[A-Za-z0-9_]{20,}"#, placeholder),
        (#"github_pat_[A-Za-z0-9_]{20,}"#, placeholder),
        (#"glpat-[A-Za-z0-9_\-]{20,}"#, placeholder),
    ].map { pattern, template in
        // The patterns are constants; a malformed one is a programming error caught by the tests.
        (try! NSRegularExpression(pattern: pattern), template)
    }

    /// The text with every secret replaced by `placeholder`: each of `secrets` wherever it appears (as given and
    /// percent-encoded), then every shape the rules know. Redacting a redacted text changes nothing.
    public static func redact(_ text: String, secrets: [String] = []) -> String {
        var result = text
        for secret in secrets where !secret.isEmpty {
            result = result.replacingOccurrences(of: secret, with: placeholder)
            if let encoded = secret.addingPercentEncoding(withAllowedCharacters: .alphanumerics), encoded != secret {
                result = result.replacingOccurrences(of: encoded, with: placeholder, options: .caseInsensitive)
            }
        }
        for (expression, template) in rules {
            let range = NSRange(result.startIndex..., in: result)
            result = expression.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }
        return result
    }
}
