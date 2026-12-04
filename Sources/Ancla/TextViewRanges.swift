import AnclaEditor
import AppKit

extension NSTextView {
    /// The selection as an engine range.
    var selectedUTF16Range: UTF16Range { UTF16Range(selectedRange()) }
}
