import AnclaCore
import Foundation

/// One markdown page of the site's content.
public struct SitePage: Equatable, Sendable {
    /// The path of the markdown file, relative to the content folder, with `/` between components.
    public let sourcePath: String
    public let metadata: PageMetadata
    public let markdown: String

    /// The path of the HTML file: the source path with `.html` for `.md`.
    public var outputPath: String { SitePaths.htmlPath(sourcePath) }
}

public struct SiteBuildError: Error, CustomStringConvertible {
    public let path: String
    public let message: String

    public var description: String { "\(path): \(message)" }
}

/// Builds the pages of the site from markdown and a template.
///
/// The template's placeholders: `{{title}}` (the page title), `{{root}}` (the relative path from the page to the
/// site's root, empty or ending in `/`), `{{index}}` (the index panel), `{{section}}`, `{{content}}` and
/// `{{pager}}` (previous and next links).
public struct SiteBuilder {
    public let template: String
    public let version: String
    /// Every file in the content folder, markdown or not, relative to it: links to anything else are errors.
    public let contentFiles: Set<String>
    public var drawDiagram: (String) throws -> String?
    /// The screenshots pages can show, keyed by file name.
    public let shots: [String: SiteShot]

    /// The folder pages name screenshots in: `![alt](shots/<name>.png)`.
    public static let shotsFolder = "shots/"

    public init(
        template: String, version: String, contentFiles: Set<String>,
        drawDiagram: @escaping (String) throws -> String? = { _ in nil },
        shots: [String: SiteShot] = [:]
    ) {
        self.template = template
        self.version = version
        self.contentFiles = contentFiles
        self.drawDiagram = drawDiagram
        self.shots = shots
    }

    /// What a build makes: the HTML of every page, keyed by output path, and the screenshots the pages show.
    public struct Build {
        public let pages: [String: String]
        public let shots: [SiteShot]
    }

    /// Reads the front matter of each `(path, markdown)` pair and orders the pages by section, then order, then path.
    public static func pages(_ files: [(path: String, markdown: String)]) throws -> [SitePage] {
        try files.map { file in
            do throws(PageMetadataError) {
                let metadata = try PageMetadata(MarkdownDocument(file.markdown))
                return SitePage(sourcePath: file.path, metadata: metadata, markdown: file.markdown)
            } catch {
                throw SiteBuildError(path: file.path, message: error.description)
            }
        }.sorted {
            ($0.metadata.section, $0.metadata.order, $0.sourcePath) < ($1.metadata.section, $1.metadata.order, $1.sourcePath)
        }
    }

    /// The HTML of every page, keyed by output path. A page whose links reach no file of the content fails the build.
    public func build(_ pages: [SitePage]) throws -> [String: String] {
        try site(pages).pages
    }

    /// The HTML of every page and the screenshots they show. A page whose links reach no file of the content, or
    /// that names a screenshot missing from `shots`, fails the build.
    public func site(_ pages: [SitePage]) throws -> Build {
        var used: [String: SiteShot] = [:]
        guard pages.contains(where: { $0.outputPath == "index.html" }) else {
            throw SiteBuildError(path: "index.md", message: "the site has no index page")
        }
        var output: [String: String] = [:]
        for (position, page) in pages.enumerated() {
            var broken: [String] = []
            var shown: [SiteShot] = []
            let renderer = HTMLRenderer(
                rewriteLink: { destination in
                    let (href, target) = SitePaths.rewrite(destination, from: page.sourcePath)
                    if let target, !contentFiles.contains(target) { broken.append(destination) }
                    return href
                },
                drawDiagram: drawDiagram,
                figure: { destination, alt in
                    guard let target = SitePaths.rewrite(destination, from: page.sourcePath).target,
                          target.hasPrefix(Self.shotsFolder) else { return nil }
                    let name = String(target.dropFirst(Self.shotsFolder.count))
                    guard let shot = shots[name] else {
                        throw SiteBuildError(path: page.sourcePath, message: "no screenshot \(target)")
                    }
                    shown.append(shot)
                    let folder = SitePaths.relative(SiteShot.outputFolder + name, from: page.outputPath)
                    return shot.figure(prefix: String(folder.dropLast(name.count)), alt: alt)
                })
            let content: String
            do {
                content = try renderer.render(page.markdown)
            } catch let error as SiteBuildError {
                throw error
            } catch {
                throw SiteBuildError(path: page.sourcePath, message: "\(error)")
            }
            if !broken.isEmpty {
                throw SiteBuildError(
                    path: page.sourcePath, message: "links to missing files: " + broken.joined(separator: ", "))
            }
            let root = SitePaths.root(of: page.outputPath)
            let previous = position > 0 ? pages[position - 1] : nil
            let next = position + 1 < pages.count ? pages[position + 1] : nil
            let values = [
                "title": escapeHTML(page.metadata.title),
                "root": root,
                "index": index(pages, current: page),
                "section": escapeHTML(page.metadata.section.rawValue),
                "content": content,
                "pager": pager(previous: previous, next: next, from: page),
            ]
            output[page.outputPath] = Self.fill(template, values)
            for shot in shown { used[shot.name] = shot }
        }
        return Build(pages: output, shots: used.values.sorted { $0.name < $1.name })
    }

    /// The index panel's content: its head with the version, then each section's pages.
    func index(_ pages: [SitePage], current: SitePage) -> String {
        var html = "<div class=\"head\"><span>Index</span><span>v\(escapeHTML(version))</span></div>\n"
        for section in SiteSection.allCases {
            let listed = pages.filter { $0.metadata.section == section }
            guard !listed.isEmpty else { continue }
            html += "<p class=\"g\">\(section.rawValue)</p>\n<ul>"
            for page in listed {
                let currentAttribute = page == current ? " aria-current=\"page\"" : ""
                let href = escapeHTML(SitePaths.relative(page.outputPath, from: current.outputPath))
                html += "<li><a href=\"\(href)\"\(currentAttribute)>\(escapeHTML(page.metadata.title))</a></li>"
            }
            html += "</ul>\n"
        }
        return html
    }

    func pager(previous: SitePage?, next: SitePage?, from page: SitePage) -> String {
        func link(_ target: SitePage, label: String, className: String?) -> String {
            let href = escapeHTML(SitePaths.relative(target.outputPath, from: page.outputPath))
            let classAttribute = className.map { " class=\"\($0)\"" } ?? ""
            return "<a\(classAttribute) href=\"\(href)\" rel=\"\(label == "Next" ? "next" : "prev")\">"
                + "<small>\(label)</small><span>\(escapeHTML(target.metadata.title))</span></a>"
        }
        let before = previous.map { link($0, label: "Previous", className: nil) } ?? "<span></span>"
        let after = next.map { link($0, label: "Next", className: "next") } ?? "<span></span>"
        return before + "\n  " + after
    }

    /// `template` with each `{{name}}` replaced by its value. Values are inserted once, never scanned again.
    static func fill(_ template: String, _ values: [String: String]) -> String {
        var result = ""
        var rest = Substring(template)
        while let open = rest.range(of: "{{") {
            result += rest[..<open.lowerBound]
            let afterOpen = rest[open.upperBound...]
            guard let close = afterOpen.range(of: "}}") else {
                result += rest[open.lowerBound...]
                return result
            }
            let name = String(afterOpen[..<close.lowerBound])
            if let value = values[name] {
                result += value
            } else {
                result += rest[open.lowerBound..<close.upperBound]
            }
            rest = afterOpen[close.upperBound...]
        }
        return result + rest
    }
}

/// Paths of the site, all relative and with `/` between components.
public enum SitePaths {
    /// `guide/links.md` → `guide/links.html`.
    public static func htmlPath(_ markdownPath: String) -> String {
        markdownPath.hasSuffix(".md") ? String(markdownPath.dropLast(3)) + ".html" : markdownPath
    }

    /// The prefix that leads from the page at `path` back to the root: `""` or `../`, repeated.
    public static func root(of path: String) -> String {
        String(repeating: "../", count: path.split(separator: "/").count - 1)
    }

    /// The relative link from the page at `from` to the file at `to`.
    public static func relative(_ to: String, from: String) -> String {
        var fromParts = from.split(separator: "/").dropLast().map(String.init)
        var toParts = to.split(separator: "/").map(String.init)
        while let first = fromParts.first, toParts.count > 1, first == toParts.first {
            fromParts.removeFirst()
            toParts.removeFirst()
        }
        return String(repeating: "../", count: fromParts.count) + toParts.joined(separator: "/")
    }

    /// The `href` for `destination` as written in the page at `page`, and the content file it reaches, if it is a
    /// relative link. A link to a `.md` file is rewritten to its `.html` page; a link with a scheme, a fragment
    /// alone or an absolute path is kept as written and reaches no content file.
    public static func rewrite(_ destination: String, from page: String) -> (href: String, target: String?) {
        if destination.isEmpty || destination.hasPrefix("#") || destination.hasPrefix("/") || hasScheme(destination) {
            return (destination, nil)
        }
        var path = destination
        var fragment = ""
        if let hash = destination.firstIndex(of: "#") {
            path = String(destination[..<hash])
            fragment = String(destination[hash...])
        }
        let decoded = path.removingPercentEncoding ?? path
        var parts = page.split(separator: "/").dropLast().map(String.init)
        for component in decoded.split(separator: "/", omittingEmptySubsequences: true) {
            switch component {
            case ".": continue
            case "..": if parts.popLast() == nil { return (destination, "../" + decoded) }
            default: parts.append(String(component))
            }
        }
        let target = parts.joined(separator: "/")
        let href = path.hasSuffix(".md") ? String(path.dropLast(3)) + ".html" + fragment : destination
        return (href, target)
    }

    /// Whether `destination` starts with a URL scheme (`https:`, `mailto:`…).
    static func hasScheme(_ destination: String) -> Bool {
        guard let colon = destination.firstIndex(of: ":") else { return false }
        let scheme = destination[..<colon]
        guard let first = scheme.first, first.isASCII, first.isLetter else { return false }
        return scheme.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) }
    }
}
