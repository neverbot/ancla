import AnclaMath
import AppKit

/// The formulas a text view draws, offered to assistive apps as images labelled with their TeX, each placed where it
/// is drawn. Their characters stay in the text, which reads them as written.
@MainActor
final class MathAccessibility {
    private unowned let textView: NSTextView

    init(textView: NSTextView) {
        self.textView = textView
    }

    /// One element per formula drawn on the laid-out lines, in the order of the text.
    func elements() -> [AccessibleFormula] {
        guard let storage = textView.textStorage, let layout = textView.textLayoutManager,
              let content = layout.textContentManager
        else { return [] }
        var starts: [Int] = []
        let text = storage.string as NSString
        let all = NSRange(location: 0, length: storage.length)
        storage.enumerateAttributes(in: all) { attributes, range, _ in
            guard attributes[.anclaMath] != nil || attributes[.anclaBlock] is DisplayMathDecoration else { return }
            let start = text.paragraphRange(for: NSRange(location: range.location, length: 0)).location
            if starts.last != start { starts.append(start) }
        }
        let origin = textView.textContainerOrigin
        var elements: [AccessibleFormula] = []
        for start in starts {
            guard let location = content.location(content.documentRange.location, offsetBy: start),
                  let fragment = layout.textLayoutFragment(for: location) as? BlockLayoutFragment
            else { continue }
            let frame = fragment.layoutFragmentFrame
            for drawn in fragment.drawnMath() {
                let rect = drawn.rect.offsetBy(dx: frame.minX + origin.x, dy: frame.minY + origin.y)
                let element = AccessibleFormula()
                element.setAccessibilityRole(.image)
                element.setAccessibilityLabel(drawn.math.accessibilityLabel)
                element.setAccessibilityParent(textView)
                element.setAccessibilityFrame(NSAccessibility.screenRect(fromView: textView, rect: rect))
                elements.append(element)
            }
        }
        return elements
    }
}

/// A formula drawn in the text, labelled with its TeX. Used on the main thread only, as AppKit's accessibility is.
final class AccessibleFormula: NSAccessibilityElement, @unchecked Sendable {}
