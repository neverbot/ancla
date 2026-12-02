// swift-tools-version: 6.0
import PackageDescription

/// Vendored C sources are compiled as shipped, warnings silenced. See third-party-licenses.md.
let vendoredC: [CSetting] = [.headerSearchPath("src"), .unsafeFlags(["-w"])]

let package = Package(
    name: "Ancla",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AnclaCore", targets: ["AnclaCore"]),
        .executable(name: "ancla-cli", targets: ["ancla-cli"]),
    ],
    targets: [
        // `lib.c` includes every other runtime source file.
        .target(
            name: "CTreeSitter",
            sources: ["src/lib.c"],
            publicHeadersPath: "include",
            cSettings: vendoredC + [
                .define("_POSIX_C_SOURCE", to: "200112L"),
                .define("_DEFAULT_SOURCE"),
                .define("_DARWIN_C_SOURCE"),
            ]
        ),
        .target(
            name: "CTreeSitterMarkdown",
            sources: ["src/parser.c", "src/scanner.c"],
            publicHeadersPath: "include",
            cSettings: vendoredC
        ),
        .target(
            name: "CTreeSitterMarkdownInline",
            sources: ["src/parser.c", "src/scanner.c"],
            publicHeadersPath: "include",
            cSettings: vendoredC
        ),
        .target(
            name: "AnclaCore",
            dependencies: ["CTreeSitter", "CTreeSitterMarkdown", "CTreeSitterMarkdownInline"]
        ),
        .target(name: "AnclaCLI", dependencies: ["AnclaCore"]),
        // Installed as `ancla`; the product cannot be called that here because an `Ancla` executable would share the
        // build directory on a case-insensitive file system.
        .executableTarget(name: "ancla-cli", dependencies: ["AnclaCLI"]),
        .testTarget(name: "AnclaCoreTests", dependencies: ["AnclaCore", "AnclaCLI"]),
    ],
    cLanguageStandard: .c11
)
