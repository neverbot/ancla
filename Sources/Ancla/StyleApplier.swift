import AnclaEditor
import AppKit

/// Turns a rendering into attributes on the text storage. It never changes a character and never registers undo:
/// attribute changes made directly on the storage are not undoable edits.
@MainActor
final class StyleApplier {
    var theme: ThemeAttributes {
        didSet { codeBlockParagraph = Self.codeBlockParagraph(theme) }
    }
    private var codeBlockParagraph: NSParagraphStyle
    /// The rendering whose attributes are on the text, for the parts applied so far.
    private(set) var rendering: EditorRendering?

    init(theme: ThemeAttributes) {
        self.theme = theme
        codeBlockParagraph = Self.codeBlockParagraph(theme)
    }

    /// Forgets the applied rendering, so the next one is applied to the whole text.
    func reset() {
        rendering = nil
    }

    /// Styles the paragraphs touched by `ranges` from `rendering`, in one editing pass, and keeps `rendering` as the
    /// applied one. `rendering` must describe the storage's current text.
    func apply(
        _ rendering: EditorRendering, revealed: RevealedLines, ranges: [UTF16Range], to storage: NSTextStorage
    ) {
        self.rendering = rendering
        let text = storage.string as NSString
        guard text.length > 0, text.length == rendering.utf16Length else { return }
        let paragraphs = Self.paragraphs(covering: ranges, in: text)
        guard !paragraphs.isEmpty else { return }
        storage.beginEditing()
        for paragraph in paragraphs {
            style(paragraph, rendering: rendering, revealed: revealed, text: text, storage: storage)
        }
        storage.endEditing()
    }

    /// The ranges of the markers whose look differs between two sets of revealed lines.
    func markersChanging(from old: RevealedLines, to new: RevealedLines) -> [UTF16Range] {
        guard let rendering else { return [] }
        return rendering.plan.markers.compactMap { marker in
            let before = MarkerVisibility.visibility(of: marker, revealed: old)
            let after = MarkerVisibility.visibility(of: marker, revealed: new)
            return before == after ? nil : marker.range
        }
    }

    /// The attributes for text typed at `location`: those of the character before it, unless that character is
    /// markup or there is none, then the base attributes. Text typed after a closing `)` or `*` is plain.
    func typingAttributes(at location: Int, in storage: NSTextStorage) -> [NSAttributedString.Key: Any] {
        guard location > 0, location <= storage.length else { return theme.base }
        if let rendering, rendering.utf16Length == storage.length,
           rendering.plan.markers.contains(where: { $0.range.location < location && location <= $0.range.end }) {
            return theme.base
        }
        var attributes = storage.attributes(at: location - 1, effectiveRange: nil)
        if (attributes[.font] as? NSFont)?.pointSize ?? 1 < 1 || attributes[.foregroundColor] as? NSColor == .clear {
            return theme.base
        }
        attributes[.anclaLink] = nil
        return attributes
    }

    // MARK: Styling one paragraph range

    private func style(
        _ range: NSRange, rendering: EditorRendering, revealed: RevealedLines, text: NSString, storage: NSTextStorage
    ) {
        storage.setAttributes(theme.base, range: range)
        let plan = rendering.plan
        var listItems: [(prefix: UTF16Range, part: NSRange)] = []
        for run in plan.runs {
            guard let part = Self.clip(run.range, to: range) else { continue }
            if case .listItem(let prefix) = run.role {
                listItems.append((prefix, part))
            } else {
                styleRun(run, part: part, rendering: rendering, storage: storage)
            }
        }
        var hidden: [NSRange] = []
        for marker in plan.markers {
            guard let part = Self.clip(marker.range, to: range) else { continue }
            switch MarkerVisibility.visibility(of: marker, revealed: revealed) {
            case .dimmed:
                storage.addAttribute(.foregroundColor, value: theme.muted, range: part)
            case .hidden:
                storage.addAttributes([.font: theme.hiddenFont, .foregroundColor: NSColor.clear], range: part)
                hidden.append(part)
            case .replaced:
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: part)
            }
        }
        collapseHiddenLines(hidden, text: text, storage: storage)
        // Measured once the markers are styled, so a hidden quote marker in the prefix takes no room.
        for (prefix, part) in listItems where prefix.length > 0 && prefix.end <= text.length {
            let width = storage.attributedSubstring(from: prefix.nsRange).size().width
            indent(part, storage: storage) { style in style.headIndent = max(style.headIndent, width) }
        }
    }

    private func styleRun(_ run: StyleRun, part: NSRange, rendering: EditorRendering, storage: NSTextStorage) {
        switch run.role {
        case .heading(let level):
            storage.addAttributes(
                [.font: theme.headingFont(level: level), .paragraphStyle: theme.headingParagraph(level: level)],
                range: part)
        case .emphasis:
            convertFonts(in: part, storage: storage, trait: .italicFontMask)
        case .strong:
            convertFonts(in: part, storage: storage, trait: .boldFontMask)
        case .strikethrough:
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: part)
        case .codeSpan:
            storage.addAttributes([.font: theme.codeFont, .anclaCodeSpan: true], range: part)
        case .codeBlock:
            storage.addAttributes([.font: theme.codeFont, .paragraphStyle: codeBlockParagraph], range: part)
        case .frontMatter:
            storage.addAttributes([.font: theme.codeFont, .foregroundColor: theme.muted], range: part)
        case .blockQuote:
            storage.addAttribute(.foregroundColor, value: theme.muted, range: part)
            convertFonts(in: part, storage: storage, trait: .italicFontMask)
            indent(part, storage: storage) { style in
                style.firstLineHeadIndent += 1.2 * self.theme.em
                style.headIndent += 1.2 * self.theme.em
            }
        case .link(let index):
            let broken = index < rendering.linkChecks.count && rendering.linkChecks[index]?.problem != nil
            let pattern: NSUnderlineStyle = broken ? [.single, .patternDot] : .single
            storage.addAttributes(
                [.underlineStyle: pattern.rawValue, .underlineColor: broken ? theme.amber : theme.muted,
                 .anclaLink: index],
                range: part)
        case .task(let done):
            if done { storage.addAttribute(.foregroundColor, value: theme.muted, range: part) }
        case .math, .thematicBreak, .image, .taskBox, .tableRow, .listItem:
            break
        }
    }

    private static func codeBlockParagraph(_ theme: ThemeAttributes) -> NSParagraphStyle {
        let style = ThemeAttributes.lineStyle(
            font: theme.codeFont, lineHeight: theme.bodyFont.pointSize * CGFloat(theme.theme.typography.lineHeight))
        style.firstLineHeadIndent = 16
        style.headIndent = 16
        style.tailIndent = -16
        return style
    }

    /// Gives every font in `range` the trait, keeping its family when the family has that face.
    private func convertFonts(in range: NSRange, storage: NSTextStorage, trait: NSFontTraitMask) {
        storage.enumerateAttribute(.font, in: range) { value, part, _ in
            guard let font = value as? NSFont, font.pointSize >= 1 else { return }
            storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: trait), range: part)
        }
    }

    /// Changes the paragraph style of each paragraph that `range` touches.
    private func indent(_ range: NSRange, storage: NSTextStorage, _ change: (NSMutableParagraphStyle) -> Void) {
        let paragraphs = (storage.string as NSString).paragraphRange(for: range)
        storage.enumerateAttribute(.paragraphStyle, in: paragraphs) { value, part, _ in
            let style = (value as? NSParagraphStyle ?? theme.bodyParagraph).mutableCopy() as! NSMutableParagraphStyle
            change(style)
            storage.addAttribute(.paragraphStyle, value: style, range: part)
        }
    }

    /// Lines made only of hidden characters, line break included, take no height.
    private func collapseHiddenLines(_ hidden: [NSRange], text: NSString, storage: NSTextStorage) {
        guard !hidden.isEmpty else { return }
        var merged: [NSRange] = []
        for range in hidden.sorted(by: { $0.location < $1.location }) {
            if let last = merged.last, range.location <= NSMaxRange(last) {
                merged[merged.count - 1] = NSUnionRange(last, range)
            } else {
                merged.append(range)
            }
        }
        for span in merged {
            var location = span.location
            while location < NSMaxRange(span) {
                let line = text.paragraphRange(for: NSRange(location: location, length: 0))
                if line.location >= span.location, NSMaxRange(line) <= NSMaxRange(span) {
                    storage.addAttribute(.paragraphStyle, value: theme.collapsedParagraph, range: line)
                }
                location = NSMaxRange(line)
            }
        }
    }

    // MARK: Ranges

    /// `ranges` expanded to whole paragraphs, sorted and merged.
    static func paragraphs(covering ranges: [UTF16Range], in text: NSString) -> [NSRange] {
        let length = text.length
        let expanded = ranges.map { range -> NSRange in
            let location = min(max(range.location, 0), length)
            let end = min(max(range.end, location), length)
            return text.paragraphRange(for: NSRange(location: location, length: end - location))
        }
        var merged: [NSRange] = []
        for range in expanded.sorted(by: { $0.location < $1.location }) where range.length > 0 {
            if let last = merged.last, range.location <= NSMaxRange(last) {
                merged[merged.count - 1] = NSUnionRange(last, range)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    /// The part of `range` inside `bounds`, or nil when they share no character.
    static func clip(_ range: UTF16Range, to bounds: NSRange) -> NSRange? {
        let start = max(range.location, bounds.location)
        let end = min(range.end, NSMaxRange(bounds))
        return end > start ? NSRange(location: start, length: end - start) : nil
    }
}
