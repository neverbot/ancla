import CoreText
import Foundation

/// The `ancla-docs` command: builds the documentation site from a site folder.
///
/// The site folder holds `content/` (the markdown pages, and any file they link to), `template.html` and `static/`
/// (copied into `assets/`). Fonts given with `--font` go to `assets/fonts/`, with the licence given with
/// `--font-licence`. Screenshots come from the folder given with `--shots`; those the pages show, and their night
/// versions, go to `assets/shots/`, with the pictures named `readme-…` that the repository's readme shows. The output also gets an empty `.nojekyll`.
public enum SiteCommand {
    static let usage = """
        usage: ancla-docs --site <folder> --output <folder> --version <version> \
        [--font <file>]... [--font-licence <file>] [--shots <folder>] [--leave <path>]...
               ancla-docs --clean --output <folder> [--leave <path>]...
        """

    struct Options {
        var site: URL?
        var output: URL?
        var version: String?
        var fonts: [URL] = []
        var fontLicence: URL?
        var shots: URL?
        var leave: [String] = []
        var clean = false
    }

    /// Runs the command; returns its exit code: 0 ok, 1 failed, 2 usage.
    public static func run(_ arguments: [String]) -> Int32 {
        guard let options = parse(arguments) else {
            printError(usage)
            return 2
        }
        do {
            guard let outputFolder = options.output else { throw SiteOutputError(message: usage) }
            let output = SiteOutput(folder: outputFolder, leave: options.leave)
            if options.clean {
                try output.clean()
                print("removed the site from \(outputFolder.path)")
                return 0
            }
            guard let site = options.site, let version = options.version else {
                printError(usage)
                return 2
            }
            let files = try build(
                site: site, version: version, fonts: options.fonts, fontLicence: options.fontLicence,
                shots: options.shots)
            try output.write(files)
            print("wrote \(files.count) files to \(outputFolder.path)")
            return 0
        } catch {
            printError("ancla-docs: \(error)")
            return 1
        }
    }

    static func parse(_ arguments: [String]) -> Options? {
        var options = Options()
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            if argument == "--clean" {
                options.clean = true
                continue
            }
            guard let value = rest.popFirst() else { return nil }
            switch argument {
            case "--site": options.site = URL(fileURLWithPath: value)
            case "--output": options.output = URL(fileURLWithPath: value)
            case "--version": options.version = value
            case "--font": options.fonts.append(URL(fileURLWithPath: value))
            case "--font-licence": options.fontLicence = URL(fileURLWithPath: value)
            case "--shots": options.shots = URL(fileURLWithPath: value)
            case "--leave": options.leave.append(value)
            default: return nil
            }
        }
        return options
    }

    /// Every file of the site, keyed by its path in the output.
    public static func build(
        site: URL, version: String, fonts: [URL], fontLicence: URL?, shots shotsFolder: URL? = nil
    ) throws -> [String: Data] {
        let content = site.appendingPathComponent("content")
        let contentFiles = try files(in: content)
        var markdown: [(path: String, markdown: String)] = []
        var output: [String: Data] = [:]
        for path in contentFiles {
            let url = content.appendingPathComponent(path)
            if path.hasSuffix(".md") {
                markdown.append((path, try String(contentsOf: url, encoding: .utf8)))
            } else {
                output[path] = try Data(contentsOf: url)
            }
        }

        for font in fonts {
            CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
            output["assets/fonts/" + font.lastPathComponent] = try Data(contentsOf: font)
        }
        if let fontLicence {
            output["assets/fonts/" + fontLicence.lastPathComponent] = try Data(contentsOf: fontLicence)
        }
        let staticFolder = site.appendingPathComponent("static")
        for path in try files(in: staticFolder) {
            output["assets/" + path] = try Data(contentsOf: staticFolder.appendingPathComponent(path))
        }
        output[".nojekyll"] = Data()

        var shotFiles: [String: Data] = [:]
        if let shotsFolder {
            for path in try files(in: shotsFolder) where !path.contains("/") {
                shotFiles[path] = try Data(contentsOf: shotsFolder.appendingPathComponent(path))
            }
        }

        let template = try String(contentsOf: site.appendingPathComponent("template.html"), encoding: .utf8)
        let diagrams = DiagramSVG()
        let builder = SiteBuilder(
            template: template, version: version, contentFiles: Set(contentFiles),
            drawDiagram: { try diagrams.figure($0) }, shots: try SiteShot.shots(shotFiles))
        let built = try builder.site(try SiteBuilder.pages(markdown))
        for (path, html) in built.pages {
            output[path] = Data(html.utf8)
        }
        for shot in built.shots {
            for name in shot.hasNight ? [shot.name, shot.nightName] : [shot.name] {
                output[SiteShot.outputFolder + name] = shotFiles[name]
            }
        }
        // The repository's readme shows these from the published site; no page names them.
        for (name, data) in shotFiles where name.hasPrefix(SiteShot.readmePrefix) {
            output[SiteShot.outputFolder + name] = data
        }
        return output
    }

    /// The files under `folder`, relative to it, skipping names that start with `.`.
    static func files(in folder: URL) throws -> [String] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles],
            errorHandler: nil) else { throw SiteOutputError(message: "cannot read \(folder.path)") }
        let base = folder.standardizedFileURL.path + "/"
        var found: [String] = []
        for case let url as URL in enumerator where try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            found.append(String(url.standardizedFileURL.path.dropFirst(base.count)))
        }
        return found.sorted()
    }

    static func printError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}
