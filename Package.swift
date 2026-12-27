// swift-tools-version: 6.0
import PackageDescription

/// Vendored C sources are compiled as shipped, warnings silenced. See third-party-licenses.md.
let vendoredC: [CSetting] = [.headerSearchPath("src"), .unsafeFlags(["-w"])]

let package = Package(
    name: "Ancla",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AnclaCore", targets: ["AnclaCore"]),
        .library(name: "AnclaEditor", targets: ["AnclaEditor"]),
        .library(name: "AnclaGit", targets: ["AnclaGit"]),
        .executable(name: "ancla-cli", targets: ["ancla-cli"]),
        .executable(name: "Ancla", targets: ["Ancla"]),
    ],
    dependencies: [
        .package(url: "https://github.com/2389-research/MermaidKit.git", exact: "2.9.1"),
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
        // `features/git2_features.h` is the build configuration; the module map is in `include/`. Clang modules
        // are off for these sources: with them, the system `search.h` declares a `struct entry` that clashes with
        // the one in `indexer.c`.
        .target(
            name: "CLibgit2",
            exclude: ["features", "deps/llhttp/LICENSE-MIT"],
            sources: ["src/libgit2", "src/util", "deps/xdiff", "deps/llhttp"],
            publicHeadersPath: "include",
            cSettings: vendoredC + [
                .headerSearchPath("features"),
                .headerSearchPath("src/libgit2"),
                .headerSearchPath("src/util"),
                .headerSearchPath("deps/xdiff"),
                .headerSearchPath("deps/llhttp"),
                .define("_FILE_OFFSET_BITS", to: "64"),
                .define("SHA1DC_NO_STANDARD_INCLUDES", to: "1"),
                .define("SHA1DC_CUSTOM_INCLUDE_SHA1_C", to: "\"git2_util.h\""),
                .define("SHA1DC_CUSTOM_INCLUDE_UBC_CHECK_C", to: "\"git2_util.h\""),
                .unsafeFlags(["-fno-modules"]),
            ],
            linkerSettings: [.linkedLibrary("z"), .linkedLibrary("iconv")]
        ),
        // Our own C wrappers for the variadic `git_libgit2_opts`, which Swift cannot call.
        .target(name: "CLibgit2Options", dependencies: ["CLibgit2"]),
        .target(
            name: "AnclaCore",
            dependencies: ["CTreeSitter", "CTreeSitterMarkdown", "CTreeSitterMarkdownInline"]
        ),
        .target(name: "AnclaCLI", dependencies: ["AnclaCore"]),
        .executableTarget(name: "ancla-cli", dependencies: ["AnclaCLI"]),
        .target(name: "AnclaEditor", dependencies: ["AnclaCore"]),
        .target(name: "AnclaGit", dependencies: ["CLibgit2", "CLibgit2Options"]),
        // SwiftMath's sources as released, in `SwiftMath/`, and our additions, in `Additions/`. The math fonts are
        // not a SwiftPM resource: scripts/make-app.sh copies `mathFonts.bundle` into the app, which names its folder
        // through `MathFontsFolder`. Warnings in the released sources are silenced.
        .target(
            name: "SwiftMath",
            exclude: ["SwiftMath/mathFonts.bundle"],
            swiftSettings: [.swiftLanguageMode(.v5), .unsafeFlags(["-suppress-warnings"])]
        ),
        .target(name: "AnclaMath", dependencies: ["AnclaEditor", "SwiftMath"]),
        .target(
            name: "AnclaDiagrams",
            dependencies: [
                "AnclaEditor",
                .product(name: "MermaidLayout", package: "MermaidKit"),
                .product(name: "MermaidRender", package: "MermaidKit"),
            ]
        ),
        // Snapshot mode and the performance probe exist in debug builds, and in release builds made with
        // `-Xswiftc -DANCLA_DEVELOPMENT` (`scripts/make-app.sh --development`).
        .executableTarget(
            name: "Ancla", dependencies: ["AnclaCore", "AnclaEditor", "AnclaGit", "AnclaMath", "AnclaDiagrams"],
            swiftSettings: [.define("ANCLA_DEVELOPMENT", .when(configuration: .debug))]
        ),
        .testTarget(name: "AnclaCoreTests", dependencies: ["AnclaCore", "AnclaCLI"]),
        .testTarget(
            name: "AnclaEditorTests", dependencies: ["AnclaEditor", "AnclaCore", "AnclaMath", "AnclaDiagrams"],
            exclude: ["Fixtures"]
        ),
        .testTarget(name: "AnclaGitTests", dependencies: ["AnclaGit", "CLibgit2", "CLibgit2Options"]),
    ],
    cLanguageStandard: .c11
)
