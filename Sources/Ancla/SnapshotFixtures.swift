#if ANCLA_DEVELOPMENT
import AnclaGit
import AppKit

/// Invented notes written to disk for snapshot mode.
enum SnapshotFixtures {
    /// Writes a small notes folder at `<directory>/fixture`, replacing any earlier one, and returns it.
    static func makeFolder(in directory: URL) throws -> URL {
        // The performance run also types into a note of a megabyte.
        // The memory run opens the long table, the same lines with no delimiter row, or the long note.
        let huge = PerfProbe.isRequested || SnapshotMode.memoryNote != nil
            ? ["huge.md": longNote(kilobytes: 1024), "table-3000.md": longTable(rows: 3000),
               "table-3000-plain.md": longTable(rows: 3000, delimited: false),
               "wide-table-3000.md": wideTable(rows: 3000),
               "wide-table-3000-plain.md": wideTable(rows: 3000, delimited: false)] : [:]
        // The example notes that bundles with snapshot mode carry (`Contents/Resources/examples`).
        var examples: [String: String] = [:]
        if let folder = Bundle.main.resourceURL?.appendingPathComponent("examples"),
           let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) {
            for name in names where name.hasSuffix(".md") {
                examples[name] = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            }
        }
        _ = try make(at: directory.appendingPathComponent("fixture", isDirectory: true), notes: huge.merging(examples) {
            first, _ in first
        }.merging([
            "readme.md": """
                ---
                title: Garden diary
                season: spring
                ---

                # Garden diary

                The roses came back after the *frost*, and the **tulips** never left. Old ~~mistakes~~ stay \
                here, \\*escaped\\* too, next to the `soil.ph` readings. Read \
                [the setup guide](guides/setup.md#install) before planting, and the \
                [watering notes](guides/water.md) that nobody wrote. Seeds come from \
                <https://example.org/seeds> or the [seed shop](https://example.org). The [[compost]] page and \
                the [harvest log][log] sit with the rest. Each row holds about $x$ plants.

                ## Tasks

                - [x] Dig the north bed
                - [ ] Plant the bulbs
                - Water the beds
                  - North twice a week
                  - South once a week

                1. Mulch in *autumn*
                2. Rake the leaves

                > A garden is never finished.
                > It only rests in winter.

                ```sh
                water --bed north --litres 4
                ```

                    rake --bed south
                    sweep --path

                | Bed | Plants | Litres |
                |:----|:------:|-------:|
                | North | Roses and a long row of lavender by the wall | 4 |
                | South | Tulips | 12 |

                ---

                ### Soil

                #### Compost

                ##### Leaves

                ###### Worms

                ![Beds seen from above](img/shapes.png)

                Back to [Tasks](#tasks).

                [log]: journal/2026/day.md

                """,
            "compost.md": """
                # Compost

                Green and brown layers, turned every month. Back to the [diary](readme.md).

                """,
            "journal/2026/day.md": "# A day in the garden\r\n\r\nRain in the morning, sun after lunch. Back to the "
                + "[diary](../../readme.md).\r\n\r\n- [ ] Tie up the peas\r\n",
            "guides/setup.md": """
                # Setup

                Pick a spot with morning sun and shelter from the wind. Clear the weeds and stones, then loosen the \
                soil to the depth of a spade.

                ## Soil

                Mix in a bucket of compost for every square metre. Sandy soil wants more; heavy clay wants grit as \
                well, so the roots do not sit in water through the winter.

                Test the soil a week later. Most beds do well between 6 and 7.

                ## Tools

                - A spade and a fork
                - A rake for the surface
                - A watering can with a fine rose

                ## Install

                Dig a hole twice as wide as the pot. Back to the [diary](../readme.md).

                """,
            "links.md": """
                # Links

                Before planting read [how to install](guides/setup.md#install) and keep the \
                [watering notes](guides/water.md) close. The [seed shop](https://example.com/seeds) opens at nine, \
                and [this one](javascript:alert(1)) never opens. The [sowing script](tools/sow.command) stays shut.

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
            "preview.md": """
                # Preview

                The beds this spring.

                ```mermaid
                flowchart LR
                  Sow --> Water --> Harvest
                ```

                $$
                w = 4 \\times n + \\frac{l}{2}
                $$

                | Bed | Plants | Litres |
                |:----|:------:|-------:|
                | North | **Roses** | 4 |
                | South | Tulips | 12 |

                | Bed | Plants growing along the north wall under the old apple tree and the hedge |
                |:----|:-----|
                | North | Roses |

                $$ w = 4 \\times n + \\frac{l}{2} + \\sum_{i=1}^{n} b_i + \\frac{\\pi r^2}{2} + c_1 + c_2 + c_3 + c_4 $$

                $$
                w = \\frac{4
                $$

                ```swift
                let beds = ["north", "south"]
                ```

                The end.

                """,
            "frames.md": """
                ---
                title: Garden plan
                season: spring
                ---

                # Frames

                A paragraph before the blocks.

                ```swift
                let beds = ["north", "south"]
                for bed in beds { water(bed, litres: 4) }
                ```

                | Bed | Plants | Litres |
                |:----|:------:|-------:|
                | North | **Roses** and `lavender` | 4 |
                | South | [Tulips](guides/setup.md) \\| *bulbs* | 12 |

                $$
                w = 4 \\times n
                $$

                The end.

                """,
            "tables.md": """
                # Tables

                The beds and what grows in them.

                | Bed | Plants | Litres | Notes |
                |:----|:------:|-------:|-------|
                | North | Roses and a long row of lavender by the wall, with *thyme* between them | 4 | Water **early**, see [the setup guide](guides/setup.md) |
                | South | Tulips | 12 | `ph 6.5` and ~~sand~~ grit |
                | East | Beans \\| peas | 7 |
                | West | Herbs | 2 | Mint | dropped |
                | Pergola | Averyveryverylongwordthatnolinecanholdinthiscolumnatanysize | 30 | Shade |

                After the table.

                - Tools for the beds:

                  | Tool | Use |
                  |------|-----|
                  | Spade | Digging the beds |
                  | Rake | Levelling the soil |

                > A quoted table:
                >
                > | Month | Task |
                > |:-----:|------|
                > | March | Sow the *peas* |
                > | May | Plant out |

                The end.

                """,
            "spacing.md": """
                # Spacing

                A paragraph before the code.
                ```sh
                water --bed north --litres 4
                ```
                A paragraph after the code.

                A paragraph before the gap.

                ```sh
                water --bed south --litres 2
                ```

                A paragraph after the gap.

                1. Dig the bed
                2. Sow the seeds in rows:

                       sow --row 3 --depth 2
                3. Water the rows
                4. Rake the paths:

                       rake --path east

                5. Rest

                > A quoted line.
                > ```sh
                > water --bed west
                > ```
                > The end of the quote.

                Before the formula.
                $$
                w = 4 \\times n
                $$
                After the formula.

                Before the diagram.
                ```mermaid
                flowchart LR
                  Sow --> Water
                ```
                After the diagram.

                Before the table.
                | Bed | Litres |
                |:----|-------:|
                | North | 4 |

                After the table.

                - Tools:
                  | Tool | Use |
                  |------|-----|
                  | Rake | Paths |
                - Seeds

                The end of the beds, the end of the paths, the end of the rows and the end of the note, written long \
                enough to fill the page below the table so the page can scroll down to it.

                """,
            "scrolling.md": scrollingNote(),
            "deleting.md": deletingNote(),
            "long.md": longNote(kilobytes: 50),
            "table.md": longTable(rows: 300),
            "wide-table.md": wideTable(rows: 300),
            "code.md": longCodeBlock(lines: 500),
            "images.md": """
                # Images

                A drawing of the beds, from the shapes folder:

                ![Beds seen from above](img/shapes.png)

                The same drawing ![inline](img/shapes.png) inside a sentence stays text.

                ![A remote picture](https://example.com/garden.png)

                ![A vector plan](img/plan.svg)

                ![A linked copy](img/linked.png)

                The end.

                """,
            "tools/sow.command": """
                echo sow

                """,
            "img/plan.svg": """
                <svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><rect width="10" height="10"/></svg>

                """,
        ]) { kept, _ in kept })
        let folder = directory.appendingPathComponent("fixture", isDirectory: true)
        try shapesPNG().write(to: folder.appendingPathComponent("img/shapes.png"))
        try latinNote().write(to: folder.appendingPathComponent("latin.md"))
        // A symbolic link is never read, even to a file inside the folder.
        try FileManager.default.createSymbolicLink(
            atPath: folder.appendingPathComponent("img/linked.png").path, withDestinationPath: "shapes.png")
        return folder
    }

    /// An invented note saved in Windows Latin 1 by an older editor, with CRLF line endings.
    static func latinNote() throws -> Data {
        let text = """
            # Café garden\r
            \r
            The “old” seed list from the señora’s shed: 5 € a packet, ¿why not?\r
            \r
            - Jalapeño\r
            - Piñon\r
            - Crème fraîche for the soup\r

            """
        guard let data = text.data(using: .windowsCP1252) else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        return data
    }

    /// An invented picture: a few coloured shapes on a light ground, 960 × 480 pixels.
    static func shapesPNG() throws -> Data {
        let width = 960
        let height = 480
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CocoaError(.fileWriteUnknown) }
        context.setFillColor(CGColor(srgbRed: 0.93, green: 0.90, blue: 0.82, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(srgbRed: 0.36, green: 0.55, blue: 0.38, alpha: 1))
        context.fillEllipse(in: CGRect(x: 80, y: 120, width: 260, height: 260))
        context.setFillColor(CGColor(srgbRed: 0.80, green: 0.42, blue: 0.30, alpha: 1))
        context.fill(CGRect(x: 400, y: 80, width: 200, height: 320))
        context.setFillColor(CGColor(srgbRed: 0.25, green: 0.40, blue: 0.65, alpha: 1))
        context.move(to: CGPoint(x: 680, y: 80))
        context.addLine(to: CGPoint(x: 900, y: 80))
        context.addLine(to: CGPoint(x: 790, y: 400))
        context.closePath()
        context.fillPath()
        guard let image = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        return png
    }

    /// Synthetic sections (a heading, a paragraph with emphasis, strong, a code span and two links, a list with a
    /// task, a fenced block and a small table) repeated to about `kilobytes` KB, a blank line between sections.
    static func longNote(kilobytes: Int) -> String {
        var text = "# Long note\n\n"
        var section = 1
        while text.utf8.count < kilobytes * 1024 {
            text += """
                ## Section \(section)

                Paragraph \(section) has *emphasis*, **strong words**, a `code span`, a link to the \
                [readme](readme.md) and one to [setup](guides/setup.md#install) in the middle of a sentence that \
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

    /// Paragraphs that fill more than a page, a table, a paragraph, a fenced code block and more paragraphs.
    static func scrollingNote() -> String {
        let filler = (1...24).map { "Paragraph \($0) of the beds, long enough to fill a line of the column." }
        return "# Scrolling\n\n" + filler.joined(separator: "\n\n") + """


            | Bed | Plants | Litres |
            |:----|:------:|-------:|
            | North | Roses and a long row of lavender by the wall, with thyme between them | 4 |
            | South | Tulips | 12 |
            | East | Beans and peas | 7 |

            Between the table and the code.

            ```sh
            water --bed north --litres 4
            water --bed south --litres 12
            water --bed east --litres 7
            ```

            After the code.

            """ + "\n" + filler.joined(separator: "\n\n") + "\n"
    }

    /// Sections of several pages, each with a heading, a paragraph with a link, a list, a table, a fenced code
    /// block, a math block, a diagram and plain paragraphs.
    static func deletingNote() -> String {
        (1...10).map { section in
            let plain = (1...4).map { "Line \($0) of section \(section), plain words about the beds and the paths." }
            return """
                ## Section \(section)

                Paragraph \(section) has *emphasis* and a link to the [readme](readme.md) in a sentence that goes on \
                for a while so that it wraps across more than one line of the column.

                - First point of section \(section)
                - [ ] A task to do

                | Bed | Plants | Litres |
                |:----|:------:|-------:|
                | North \(section) | Roses and lavender | 4 |
                | South \(section) | Tulips | 12 |

                \(plain[0])

                ```swift
                let section = \(section)
                print(section * 2)
                ```

                $$
                w_{\(section)} = 4 \\times n + \\frac{l}{2}
                $$

                \(plain[1])

                ```mermaid
                flowchart LR
                  Sow\(section) --> Water\(section) --> Harvest\(section)
                ```

                \(plain[2])

                \(plain[3])

                """
        }.joined(separator: "\n")
    }

    /// A note holding one table of `rows` body rows nearly as wide as the column; without its delimiter row, the
    /// same lines are a paragraph.
    static func wideTable(rows: Int, delimited: Bool = true) -> String {
        var text = "# Wide table\n\n| Row | Notes | Litres |\n" + (delimited ? "|:----|:------|------:|\n" : "")
        for row in 1...rows {
            let notes = "water the bed by the wall early, then rake the path and turn"
            text += "| \(row) | \(notes) | \(row * 3) |\n"
        }
        return text + "\nThe end.\n"
    }

    /// A note holding one table of `rows` body rows and three columns; without its delimiter row, the same lines
    /// are a paragraph.
    static func longTable(rows: Int, delimited: Bool = true) -> String {
        var text = "# Table\n\n| Row | Name | Value |\n" + (delimited ? "|:----|:-----:|------:|\n" : "")
        for row in 1...rows {
            text += "| \(row) | bed \(row % 7) | \(row * 3) |\n"
        }
        return text + "\nThe end.\n"
    }

    /// A note holding one fenced code block of `lines` lines.
    static func longCodeBlock(lines: Int) -> String {
        var text = "# Code\n\n```swift\n"
        for line in 1...lines {
            text += "let value\(line) = water(bed: \(line % 7), litres: \(line % 5))\n"
        }
        return text + "```\n\nThe end.\n"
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

/// A GitHub that answers sign-in with an invented code and then either keeps waiting or lets the code expire.
/// Snapshot runs sign in through it; nothing reaches the network.
final class SnapshotGitHub: FormPoster, @unchecked Sendable {
    enum Outcome { case waits, expires }

    static let userCode = "XXXX-XXXX"
    private let outcome: Outcome

    init(_ outcome: Outcome) {
        self.outcome = outcome
    }

    /// A sign-in flow that asks this GitHub, polling every `interval`.
    static func flow(_ outcome: Outcome, interval: Duration = .milliseconds(50)) -> GitHubDeviceFlow {
        GitHubDeviceFlow(
            clientID: "Iv1.snapshotclient", poster: SnapshotGitHub(outcome),
            sleep: { _ in try await Task.sleep(for: interval) })
    }

    func post(_ url: URL, form: [String: String]) async throws -> (Int, Data) {
        let body: String
        switch url.path {
        case "/login/device/code":
            body = #"{"device_code":"snapshot-device-code","user_code":"\#(Self.userCode)","verification_uri":"https://github.com/login/device","expires_in":900,"interval":5}"#
        default:
            body = outcome == .expires ? #"{"error":"expired_token"}"# : #"{"error":"authorization_pending"}"#
        }
        return (200, Data(body.utf8))
    }

    func get(_ url: URL, bearer: String) async throws -> (Int, Data) {
        throw DeviceFlowError.network
    }
}
#endif
