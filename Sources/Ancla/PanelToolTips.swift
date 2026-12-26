import AppKit
import SwiftUI

/// A tool tip of a panel: the text shown while the pointer rests on `rect`, in the panel's hosting view, with the
/// origin at its top left.
struct PanelToolTip: Equatable, Sendable {
    let rect: CGRect
    let text: String
    /// The tip belongs to a row of the list, and is cut to it.
    var inList = true
}

/// A row of the note list as one layout pass placed it: the whole row and its name, in the same space as the tool
/// tips.
struct PanelRowFrame: Equatable, Sendable {
    let path: String
    let isFolder: Bool
    let rect: CGRect
    let label: CGRect
}

/// The tool tips of a panel's rows, the frame of the list that scrolls them and the frame of the panel's whole content,
/// all as one layout pass found them in the window's coordinate space, with the origin at its top left. Rows scrolled
/// out of the list keep their frames, under the header or below the panel: their tips are cut to the list.
struct PanelToolTips: Equatable, Sendable {
    var content: CGRect?
    var list: CGRect?
    var tips: [PanelToolTip] = []
    var rows: [PanelRowFrame] = []
    /// The frames of the rows' names, by path.
    var labels: [String: CGRect] = [:]
    /// Where the search field goes, when the panel shows one.
    var searchField: CGRect?

    /// `searchField` with the origin at the top left of the content.
    var placedSearchField: CGRect? {
        let origin = content?.origin ?? .zero
        return searchField?.offsetBy(dx: -origin.x, dy: -origin.y)
    }

    /// The tips cut to the list, without the parts outside it, with the origin at the top left of the content.
    var visible: [PanelToolTip] {
        let origin = content?.origin ?? .zero
        return tips.compactMap { tip in
            let rect = tip.inList ? list.map { tip.rect.intersection($0) } ?? tip.rect : tip.rect
            guard !rect.isEmpty, !rect.isNull else { return nil }
            return PanelToolTip(rect: rect.offsetBy(dx: -origin.x, dy: -origin.y), text: tip.text, inList: tip.inList)
        }
    }

    /// The rows that show at least partly in the list, their rectangles cut to it, with the origin at the top left of
    /// the content.
    var visibleRows: [PanelRowFrame] {
        let origin = content?.origin ?? .zero
        return rows.compactMap { row in
            let rect = list.map { row.rect.intersection($0) } ?? row.rect
            guard !rect.isEmpty, !rect.isNull else { return nil }
            let label = labels[row.path] ?? row.label
            return PanelRowFrame(
                path: row.path, isFolder: row.isFolder, rect: rect.offsetBy(dx: -origin.x, dy: -origin.y),
                label: label.offsetBy(dx: -origin.x, dy: -origin.y))
        }
    }
}

struct PanelToolTipsKey: PreferenceKey {
    static let defaultValue = PanelToolTips()

    static func reduce(value: inout PanelToolTips, nextValue: () -> PanelToolTips) {
        let next = nextValue()
        if let content = next.content { value.content = content }
        if let list = next.list { value.list = list }
        value.tips += next.tips
        value.rows += next.rows
        value.labels.merge(next.labels) { _, new in new }
        if let field = next.searchField { value.searchField = field }
    }
}

extension View {
    /// Shows `text` in a native tool tip while the pointer rests on this view, a row of the list unless `inList` is
    /// false.
    func panelToolTip(_ text: String, inList: Bool = true) -> some View {
        background(GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            let tip = PanelToolTip(rect: frame, text: text, inList: inList)
            Color.clear.preference(key: PanelToolTipsKey.self, value: PanelToolTips(tips: [tip]))
        })
    }

    /// Shows `text` in a native tool tip while the pointer rests on this label, when the label is narrower than
    /// `shown` set in `font` on one line, so its text ends in an ellipsis.
    func panelToolTip(_ text: String, whenTruncating shown: String, font: NSFont) -> some View {
        background(GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            let truncated = textWidth(shown, font: font) > frame.width + 0.5
            Color.clear.preference(
                key: PanelToolTipsKey.self,
                value: PanelToolTips(tips: truncated ? [PanelToolTip(rect: frame, text: text)] : []))
        })
    }

    /// Reports this view as the note-list row of `path`.
    func panelRow(_ path: String, isFolder: Bool) -> some View {
        background(GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            let row = PanelRowFrame(path: path, isFolder: isFolder, rect: frame, label: frame)
            Color.clear.preference(key: PanelToolTipsKey.self, value: PanelToolTips(rows: [row]))
        })
    }

    /// Reports this view as the name in the note-list row of `path`.
    func panelRowLabel(_ path: String) -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(
                key: PanelToolTipsKey.self, value: PanelToolTips(labels: [path: proxy.frame(in: .global)]))
        })
    }

    /// Marks this view as the place of the panel's search field.
    func panelSearchField() -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: PanelToolTipsKey.self, value: PanelToolTips(searchField: proxy.frame(in: .global)))
        })
    }

    /// Marks this view as the panel's whole content, which fills its hosting view: tips are placed from its origin.
    func panelToolTipContent() -> some View {
        // The reader reaches under the title bar as the content does: inside the safe area its origin would sit
        // below it.
        background(GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            Color.clear.preference(key: PanelToolTipsKey.self, value: PanelToolTips(content: frame))
        }.ignoresSafeArea())
    }

    /// Marks this view as the list whose rows carry tool tips: tips outside it are cut.
    func panelToolTipList() -> some View {
        background(GeometryReader { proxy in
            let frame = proxy.frame(in: .global)
            Color.clear.preference(key: PanelToolTipsKey.self, value: PanelToolTips(list: frame))
        })
    }
}

/// The width of `text` on one line in `font`.
private func textWidth(_ text: String, font: NSFont) -> CGFloat {
    (text as NSString).size(withAttributes: [.font: font]).width
}
