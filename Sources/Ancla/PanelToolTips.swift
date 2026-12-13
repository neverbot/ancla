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

/// The tool tips of a panel's rows, the frame of the list that scrolls them and the frame of the panel's whole content,
/// all as one layout pass found them in the window's coordinate space, with the origin at its top left. Rows scrolled
/// out of the list keep their frames, under the header or below the panel: their tips are cut to the list.
struct PanelToolTips: Equatable, Sendable {
    var content: CGRect?
    var list: CGRect?
    var tips: [PanelToolTip] = []

    /// The tips cut to the list, without the parts outside it, with the origin at the top left of the content.
    var visible: [PanelToolTip] {
        let origin = content?.origin ?? .zero
        return tips.compactMap { tip in
            let rect = tip.inList ? list.map { tip.rect.intersection($0) } ?? tip.rect : tip.rect
            guard !rect.isEmpty, !rect.isNull else { return nil }
            return PanelToolTip(rect: rect.offsetBy(dx: -origin.x, dy: -origin.y), text: tip.text, inList: tip.inList)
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
