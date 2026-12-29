// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Ancla",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AnclaCore", targets: ["AnclaCore"]),
        .library(name: "AnclaEditor", targets: ["AnclaEditor"]),
        .library(name: "AnclaGit", targets: ["AnclaGit"]),
        .executable(name: "ancla-cli", targets: ["ancla-cli"]),
        .executable(name: "Ancla", targets: ["Ancla"]),
        .executable(name: "ancla-docs", targets: ["ancla-docs"]),
        .executable(name: "ancla-open", targets: ["ancla-open"]),
    ],
    dependencies: [
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-markdown.git", exact: "0.5.4"),
        .package(url: "https://github.com/2389-research/MermaidKit.git", exact: "2.13.0"),
    ],
    targets: [
        // The tree-sitter release is the git submodule in `tree-sitter/`, compiled as released: `lib.c` includes every
        // other runtime source file.
        .target(
            name: "CTreeSitter",
            sources: ["tree-sitter/lib/src/lib.c"],
            publicHeadersPath: "tree-sitter/lib/include",
            cSettings: [
                .headerSearchPath("tree-sitter/lib/src"),
                .unsafeFlags(["-w"]),
                .define("_POSIX_C_SOURCE", to: "200112L"),
                .define("_DEFAULT_SOURCE"),
                .define("_DARWIN_C_SOURCE"),
            ]
        ),
        // libgit2's release is the git submodule in `libgit2/`, compiled as released. Ours: the build configuration,
        // `features/git2_features.h`, and `include/`, which holds the module map and links to the release's public
        // headers, so that `#include "git2/…"` finds them from any target. The excluded files are the
        // parts this build does not compile: other platforms, other TLS and hash backends, build files and templates.
        // Clang modules are off for these sources: with them, the system `search.h` declares a `struct entry` that
        // clashes with the one in `indexer.c`.
        .target(
            name: "CLibgit2",
            exclude: [
                "features",
                "libgit2/deps/llhttp/CMakeLists.txt",
                "libgit2/deps/llhttp/LICENSE-MIT",
                "libgit2/deps/xdiff/CMakeLists.txt",
                "libgit2/src/libgit2/CMakeLists.txt",
                "libgit2/src/libgit2/config.cmake.in",
                "libgit2/src/libgit2/experimental.h.in",
                "libgit2/src/libgit2/git2.rc",
                "libgit2/src/util/CMakeLists.txt",
                "libgit2/src/util/git2_features.h.in",
                "libgit2/src/util/allocators/win32_leakcheck.c",
                "libgit2/src/util/hash/common_crypto.c",
                "libgit2/src/util/hash/common_crypto.h",
                "libgit2/src/util/hash/mbedtls.c",
                "libgit2/src/util/hash/mbedtls.h",
                "libgit2/src/util/hash/openssl.c",
                "libgit2/src/util/hash/openssl.h",
                "libgit2/src/util/hash/win32.c",
                "libgit2/src/util/hash/win32.h",
                "libgit2/src/util/win32",
            ],
            sources: ["libgit2/src/libgit2", "libgit2/src/util", "libgit2/deps/xdiff", "libgit2/deps/llhttp"],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("libgit2/src"),
                .headerSearchPath("features"),
                .headerSearchPath("libgit2/src/libgit2"),
                .headerSearchPath("libgit2/src/util"),
                .headerSearchPath("libgit2/deps/xdiff"),
                .headerSearchPath("libgit2/deps/llhttp"),
                .define("_FILE_OFFSET_BITS", to: "64"),
                .define("SHA1DC_NO_STANDARD_INCLUDES", to: "1"),
                .define("SHA1DC_CUSTOM_INCLUDE_SHA1_C", to: "\"git2_util.h\""),
                .define("SHA1DC_CUSTOM_INCLUDE_UBC_CHECK_C", to: "\"git2_util.h\""),
                .unsafeFlags(["-w", "-fno-modules"]),
            ],
            linkerSettings: [.linkedLibrary("z"), .linkedLibrary("iconv")]
        ),
        // Our own C wrappers for the variadic `git_libgit2_opts`, which Swift cannot call.
        .target(name: "CLibgit2Options", dependencies: ["CLibgit2"]),
        .target(
            name: "AnclaCore",
            dependencies: ["CTreeSitter", .product(name: "TreeSitterMarkdown", package: "tree-sitter-markdown")]
        ),
        .target(name: "AnclaCLI", dependencies: ["AnclaCore"]),
        .executableTarget(name: "ancla-cli", dependencies: ["AnclaCLI"]),
        // The `ancla` command inside the app bundle, `Contents/SharedSupport/bin/ancla`: opens a folder in the app
        // that holds it. Its product has another name, since `ancla` and the app's `Ancla` are one file name on a
        // case-insensitive volume.
        .target(name: "AnclaOpen"),
        .executableTarget(name: "ancla-open", dependencies: ["AnclaOpen"]),
        .target(name: "AnclaEditor", dependencies: ["AnclaCore"]),
        .target(name: "AnclaGit", dependencies: ["CLibgit2", "CLibgit2Options"]),
        // The SwiftMath release is the git submodule in `SwiftMath/`; `MathBundle` and `MathRender` link to its
        // sources, compiled as released in one module with our additions in `Additions/`. The math fonts are not a
        // SwiftPM resource: scripts/make-app.sh copies the three the themes use from the release's `mathFonts.bundle`
        // into the app, which names its folder through `MathFontsFolder`. Warnings in the released sources are
        // silenced.
        .target(
            name: "SwiftMath",
            exclude: ["SwiftMath"],
            sources: ["Additions", "MathBundle", "MathRender"],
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
            name: "Ancla",
            dependencies: ["AnclaCore", "AnclaEditor", "AnclaGit", "AnclaMath", "AnclaDiagrams", "AnclaOpen"],
            swiftSettings: [.define("ANCLA_DEVELOPMENT", .when(configuration: .debug))]
        ),
        // The documentation site's generator: markdown pages through the engine's parser into static HTML.
        .target(
            name: "AnclaSite",
            dependencies: [
                "AnclaCore", "AnclaEditor", "AnclaDiagrams", .product(name: "MermaidLayout", package: "MermaidKit"),
            ]
        ),
        .executableTarget(name: "ancla-docs", dependencies: ["AnclaSite"]),
        .testTarget(name: "AnclaCoreTests", dependencies: ["AnclaCore", "AnclaCLI", "AnclaOpen"]),
        .testTarget(
            name: "AnclaEditorTests", dependencies: ["AnclaEditor", "AnclaCore", "AnclaMath", "AnclaDiagrams"],
            exclude: ["Fixtures"]
        ),
        .testTarget(name: "AnclaGitTests", dependencies: ["AnclaGit", "CLibgit2", "CLibgit2Options"]),
        .testTarget(name: "AnclaSiteTests", dependencies: ["AnclaSite", "AnclaCore"]),
    ],
    cLanguageStandard: .c11
)
