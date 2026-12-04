import Foundation

/// Invented notes written to disk for snapshot mode.
enum SnapshotFixtures {
    /// Writes a small notes folder at `<directory>/fixture`, replacing any earlier one, and returns it.
    static func makeFolder(in directory: URL) throws -> URL {
        try make(at: directory.appendingPathComponent("fixture", isDirectory: true), notes: [
            "readme.md": """
                # Garden diary

                The roses came back after the *frost*, and the **tulips** never left. See [the setup guide](guides/setup.md)
                before planting, the [watering notes](guides/water.md) that are not written, and `soil.ph` readings.
                Seeds came from <https://example.com/seeds>. Old ~~mistakes~~ stay here, \\*escaped\\* too.

                ## Tasks

                - [x] Dig the north bed
                - [ ] Plant the bulbs
                1. Water twice a week
                2. Mulch in *autumn*

                > A garden is never finished.

                ```sh
                water --bed north --litres 4
                ```

                | Bed | Plants | Litres |
                |:----|:------:|-------:|
                | North | Roses | 4 |
                | South | Tulips | 2 |

                ---

                Back to [Tasks](#tasks).

                """,
            "guides/setup.md": """
                # Setup

                ## Install

                Dig a hole twice as wide as the pot. Back to the [diary](../readme.md).

                """,
            "blocks.md": """
                # Blocks

                Text with `inline code` before the blocks.

                ```swift
                let beds = ["north", "south"]
                for bed in beds { water(bed, litres: 4) }
                ```

                | Bed | Plants | Litres |
                |:----|:------:|-------:|
                | North | Roses and a long row of lavender | 4 |
                | South | Tulips | 12 |

                > Water early, before the sun reaches the beds.

                ---

                - [x] Mend the fence
                - [ ] Order seeds
                - [ ] Turn the compost

                The end.

                """,
            "long.md": longNote(kilobytes: 50),
        ])
    }

    /// Synthetic sections (a heading, a paragraph with emphasis, strong, a code span and two links, a list with a
    /// task, a fenced block and a small table) repeated to about `kilobytes` KB.
    static func longNote(kilobytes: Int) -> String {
        var text = "# Long note\n\n"
        var section = 1
        while text.utf8.count < kilobytes * 1024 {
            text += """
                ## Section \(section)

                Paragraph \(section) has *emphasis*, **strong words**, a `code span`, a link to the
                [readme](readme.md) and one to [setup](guides/setup.md#install) in the middle of a sentence that
                goes on for a while so that it wraps across more than one line of the column.

                - First point of section \(section)
                - [ ] A task to do
                - [x] A task done

                ```swift
                let section = \(section)
                print(section * 2)
                ```

                | Name | Value |
                |------|------:|
                | a | \(section) |

                """
            section += 1
        }
        return text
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
