import Foundation

/// Invented notes written to disk for snapshot mode.
enum SnapshotFixtures {
    /// Writes a small notes folder at `<directory>/fixture`, replacing any earlier one, and returns it.
    static func makeFolder(in directory: URL) throws -> URL {
        try make(at: directory.appendingPathComponent("fixture", isDirectory: true), notes: [
            "readme.md": """
                # Garden diary

                The roses came back after the frost. See [the setup guide](guides/setup.md) before planting.

                """,
            "guides/setup.md": """
                # Setup

                ## Install

                Dig a hole twice as wide as the pot. Back to the [diary](../readme.md).

                """,
        ])
    }

    /// Writes a folder with no notes at `<directory>/fixture-empty`, replacing any earlier one, and returns it.
    static func makeEmptyFolder(in directory: URL) throws -> URL {
        try make(at: directory.appendingPathComponent("fixture-empty", isDirectory: true), notes: [
            "seeds.txt": "Tomatoes, basil, peas.\n"
        ])
    }

    private static func make(at folder: URL, notes: [String: String]) throws -> URL {
        let manager = FileManager.default
        if manager.fileExists(atPath: folder.path) { try manager.removeItem(at: folder) }
        for (path, text) in notes {
            let file = folder.appendingPathComponent(path)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        return folder
    }
}
