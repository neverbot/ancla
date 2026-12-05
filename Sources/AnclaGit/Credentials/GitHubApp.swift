import Foundation

/// The GitHub App users sign in through. Sign-in is offered only when the app's client ID is configured; without
/// one, remotes on GitHub work with a pasted token.
public struct GitHubApp: Equatable, Sendable {
    /// `Info.plist` key holding the app's client ID. The client ID is public; the app holds no client secret.
    public static let clientIDKey = "AnclaGitHubClientID"
    /// `Info.plist` key holding the app's name in its GitHub address, which leads to its installation page.
    public static let slugKey = "AnclaGitHubAppSlug"
    /// Where users revoke the app's access to their account.
    public static let authorizationsURL = URL(string: "https://github.com/settings/apps/authorizations")!

    public let clientID: String
    public let slug: String?

    /// Nil when `clientID` is missing or does not have the shape of a GitHub App client ID (`Iv` followed by
    /// letters, digits and dots), which also rules out placeholder values.
    public init?(clientID: String?, slug: String?) {
        guard let clientID = clientID?.trimmingCharacters(in: .whitespacesAndNewlines), Self.isClientID(clientID) else { return nil }
        self.clientID = clientID
        let slug = slug?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.slug = Self.isSlug(slug) ? slug : nil
    }

    /// The app described by a bundle's information dictionary.
    public init?(info: [String: Any]) {
        self.init(clientID: info[Self.clientIDKey] as? String, slug: info[Self.slugKey] as? String)
    }

    /// The app configured in `bundle`'s `Info.plist`.
    public init?(bundle: Bundle = .main) {
        self.init(info: bundle.infoDictionary ?? [:])
    }

    /// The page where users install the app on their repositories, when the app's slug is known.
    public var installationURL: URL? {
        slug.flatMap { URL(string: "https://github.com/apps/\($0)/installations/new") }
    }

    private static func isClientID(_ value: String) -> Bool {
        guard value.hasPrefix("Iv"), (10...64).contains(value.count) else { return false }
        return value.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == ".") }
    }

    private static func isSlug(_ value: String) -> Bool {
        guard (1...64).contains(value.count), !value.hasPrefix("-") else { return false }
        return value.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.lowercaseLetters.contains($0) || CharacterSet.decimalDigits.contains($0) || $0 == "-") }
    }
}

/// A repository on github.com, named by its owner and its name.
public struct GitHubRepository: Equatable, Sendable {
    public let owner: String
    public let name: String

    public init(owner: String, name: String) {
        self.owner = owner
        self.name = name
    }

    /// The repository an HTTPS remote address on github.com points to; nil for any other address.
    public init?(remote url: URL) {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "github.com", url.port == nil else { return nil }
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count == 2 else { return nil }
        var name = parts[1]
        if name.lowercased().hasSuffix(".git") { name = String(name.dropLast(4)) }
        guard Self.isName(parts[0]), Self.isName(name) else { return nil }
        owner = parts[0]
        self.name = name
    }

    /// `owner/name`, as GitHub writes it.
    public var fullName: String { "\(owner)/\(name)" }

    private static func isName(_ value: String) -> Bool {
        guard !value.isEmpty, value != ".", value != ".." else { return false }
        return value.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0)) }
    }
}
