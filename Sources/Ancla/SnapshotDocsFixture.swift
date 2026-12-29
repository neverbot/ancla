#if ANCLA_DEVELOPMENT
import AppKit

/// The invented notes of a kitchen garden that the documentation's screenshots show, written to disk for snapshot
/// mode.
enum SnapshotDocsFixture {
    /// Writes the notes at `<directory>/garden`, replacing any earlier copy, and returns the folder.
    static func makeFolder(in directory: URL) throws -> URL {
        let folder = directory.appendingPathComponent("garden", isDirectory: true)
        let manager = FileManager.default
        if manager.fileExists(atPath: folder.path) { try manager.removeItem(at: folder) }
        for (path, text) in notes {
            let file = folder.appendingPathComponent(path)
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let picture = folder.appendingPathComponent("layout/beds.png")
        try manager.createDirectory(at: picture.deletingLastPathComponent(), withIntermediateDirectories: true)
        try planPNG().write(to: picture)
        return folder
    }

    /// The harvest log with both sides of a merge that could not join them.
    static let harvestLogInConflict = """
        # Harvest log

        The first and the best of each crop, as it comes in.

        ## July

        <<<<<<< mine
        The first tomatoes came in on the 12th: a bowl of cherries and two plums.
        =======
        The first tomatoes came in on the 14th, after two days of sun.
        >>>>>>> origin

        The beans started a week later and have not stopped since.

        """

    static let notes: [String: String] = [
        "readme.md": """
            # Kitchen garden

            Notes on the beds behind the house, from the first seed to the last jar of sauce. Each bed has its own \
            page: [tomatoes](beds/tomatoes.md), [beans](beds/beans.md) and [herbs](beds/herbs.md). The \
            [season plan](season-plan.md) says what happens when, and the [recipes](recipes/readme.md) say what \
            happens after.

            ## This week

            - [x] Turn the compost
            - [x] Sow the second row of beans
            - [ ] Tie in the tomatoes
            - [ ] Net the strawberries before the birds find them

            The [layout](layout.md) shows where each bed sits, and [watering](watering.md) keeps the schedule.

            """,
        "beds/tomatoes.md": """
            # Tomatoes

            Planted out after the [last frost](../frost-dates.md), six plants stand along the north fence, where \
            the wall keeps the warmth of the afternoon. They are sown indoors in March and fed **every week** once \
            the first flowers open.

            ## Varieties

            | Variety | Fruit | Days to harvest |
            |:--------|:------|----------------:|
            | Cherry Red | Small and sweet | 65 |
            | Plum Yellow | Long, for sauce | 75 |
            | Big Stripe | Large, for slicing | 85 |

            ## Care

            - Pinch out the side shoots every few days.
            - Water at the base, never on the leaves.
            - Tie the stems to their canes as they grow.

            The ripe ones go into the [summer sauce](../recipes/summer-sauce.md), the green ones into the \
            [chutney](../recipes/chutney.md).

            """,
        "beds/beans.md": """
            ---
            tags: [beds, summer]
            ---

            # Beans

            Two rows of climbing beans on a tunnel of canes in the south bed. The seeds go straight into the soil \
            in May, a second row three weeks later. Pick them young and often, and they keep coming until the first frost.

            Some of them follow the tomatoes into the [summer sauce](../recipes/summer-sauce.md).

            """,
        "beds/herbs.md": """
            ---
            tags: [beds]
            ---

            # Herbs

            Thyme, sage and rosemary in the dry east bed, basil between the [tomatoes](tomatoes.md). The basil \
            comes from seed every spring; the others stay. Cut them often, and never more than a third at a time.

            """,
        "recipes/readme.md": """
            # Recipes

            What the beds turn into.

            - [Summer sauce](summer-sauce.md), for the glut of August.
            - [Green tomato chutney](chutney.md), for the fruit that never ripens.

            """,
        "recipes/summer-sauce.md": """
            ---
            tags: [recipes, summer]
            ---

            # Summer sauce

            For a large pot, enough for six jars.

            - 3 kg of ripe tomatoes, the plum ones if there are any
            - 2 onions and 4 cloves of garlic
            - A handful of basil from the [herbs](../beds/herbs.md)

            1. Soften the onions and garlic in olive oil.
            2. Add the tomatoes, chopped, and simmer for an hour.
            3. Stir in the basil at the end and fill the jars while hot.

            """,
        "recipes/chutney.md": """
            ---
            tags: [recipes, autumn]
            ---

            # Green tomato chutney

            The last tomatoes of the year, picked green before the frost, cooked slowly with apples, onions, \
            sugar and vinegar until the spoon leaves a trail.

            """,
        "layout.md": """
            # Layout

            The beds seen from the bedroom window, drawn in April. North is at the top.

            ![The beds seen from above](layout/beds.png)

            The path between the beds is wide enough for the barrow.

            """,
        "season-plan.md": """
            # Season plan

            The year in the beds, from the first tray of seeds to the last harvest.

            ```mermaid
            flowchart LR
              Sow --> Transplant --> Harden[Harden off] --> Plant[Plant out] --> Harvest
            ```

            Seeds start indoors in March. The seedlings move to pots in April and spend May hardening off by \
            the door before they go into the beds.

            """,
        "spacing.md": """
            # Spacing

            How many plants fit in a bed. A bed of width $w$ and length $l$ has an area of $A = w l$. With \
            plants set $s$ apart in a square grid, it holds

            $$
            n = \\frac{w \\, l}{s^2}
            $$

            plants. Each one wants about $v$ litres a week, so the whole bed drinks

            $$
            V = \\sum_{i=1}^{n} v_i \\approx \\frac{v \\, w \\, l}{s^2}
            $$

            litres, less after a week of rain.

            """,
        "watering.md": """
            # Watering

            Water **early**, before the sun reaches the beds, and *never* on the leaves. The timer on the tap runs \
            the schedule below; the card in the shed holds a copy.

            ## Schedule

            | Bed | Days | Minutes |
            |:----|:-----|--------:|
            | North | Monday, Thursday | 20 |
            | South | Tuesday, Friday | 15 |
            | East | Saturday | 10 |

            The timer reads its program from a small text file, `timer.txt`:

            ```yaml
            north: { days: [mon, thu], minutes: 20 }
            south: { days: [tue, fri], minutes: 15 }
            east: { days: [sat], minutes: 10 }
            ```

            ## In a dry week

            1. Water the seedlings first.
            2. Then the [tomatoes](beds/tomatoes.md) and the beans.
            3. Leave the herbs: they like it dry.

            > Rain in the forecast? Skip a day, and check the soil with a finger first.

            ---

            Changed after the long dry spell in July.

            """,
        "harvest-log.md": """
            # Harvest log

            The first and the best of each crop, as it comes in.

            ## July

            The first tomatoes came in on the 12th: a bowl of cherries and two plums.

            The beans started a week later and have not stopped since.

            """,
    ]

    /// A plan of the garden seen from above: a lawn, a gravel path, three beds with their plants and a small pond,
    /// 1200 × 560 pixels.
    static func planPNG() throws -> Data {
        let width = 1200
        let height = 560
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CocoaError(.fileWriteUnknown) }
        func colour(_ red: Double, _ green: Double, _ blue: Double) -> CGColor {
            CGColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        }
        func rounded(_ rect: CGRect, _ radius: CGFloat, _ fill: CGColor) {
            context.setFillColor(fill)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ fill: CGColor) {
            context.setFillColor(fill)
            context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }
        context.translateBy(x: 0, y: -50)
        // Lawn, then the path running down the middle and across the bottom.
        context.setFillColor(colour(0.80, 0.86, 0.70))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height + 100))
        rounded(CGRect(x: 560, y: 0, width: 80, height: 700), 0, colour(0.90, 0.86, 0.76))
        rounded(CGRect(x: 0, y: 40, width: 1200, height: 70), 0, colour(0.90, 0.86, 0.76))
        let soil = colour(0.55, 0.42, 0.32)
        let leaf = colour(0.30, 0.52, 0.32)
        // North bed: tomatoes with their fruit.
        rounded(CGRect(x: 80, y: 400, width: 440, height: 180), 18, soil)
        for column in 0..<6 {
            let x = CGFloat(130 + column * 70)
            dot(x, 490, 28, leaf)
            dot(x + 10, 500, 7, colour(0.82, 0.30, 0.24))
            dot(x - 9, 480, 6, colour(0.82, 0.30, 0.24))
        }
        // South bed: two rows of beans.
        rounded(CGRect(x: 680, y: 400, width: 440, height: 180), 18, soil)
        for row in 0..<2 {
            for column in 0..<10 {
                dot(CGFloat(715 + column * 41), CGFloat(450 + row * 80), 15, colour(0.38, 0.60, 0.34))
            }
        }
        // East bed: herbs in clumps.
        rounded(CGRect(x: 680, y: 150, width: 440, height: 200), 18, soil)
        let herbs = [colour(0.48, 0.62, 0.50), colour(0.56, 0.58, 0.66), colour(0.36, 0.50, 0.40)]
        for (index, x) in [740, 840, 940, 1040].enumerated() {
            dot(CGFloat(x), 250, 38, herbs[index % herbs.count])
        }
        // The pond and its stones.
        dot(300, 250, 95, colour(0.55, 0.70, 0.80))
        dot(300, 250, 70, colour(0.45, 0.62, 0.76))
        for angle in stride(from: 0.0, to: 2 * Double.pi, by: Double.pi / 6) {
            dot(300 + 110 * CGFloat(cos(angle)), 250 + 110 * CGFloat(sin(angle)), 10, colour(0.72, 0.70, 0.66))
        }
        guard let image = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        return png
    }
}
#endif
