import AppKit

/// The page of a note window: the text in a centred column that scrolls under the transparent title bar, the save
/// indicator, and the notice shown in place of the text when the note cannot be edited.
@MainActor
final class EditorViewController: NSViewController {
    static let columnCharacters: CGFloat = 72
    static let minimumMargin: CGFloat = 48
    static let topInset: CGFloat = 56
    static let bottomSpace: CGFloat = 120

    let session: NoteSession
    let textView: EditorTextView
    let indicator = SaveIndicatorView()
    private let scrollView = NSScrollView()
    private let noticeLabel = NSTextField(wrappingLabelWithString: "")
    private var appliedColumn: (width: CGFloat, inset: CGFloat)?
    private var appliedTopInset: CGFloat?

    init(session: NoteSession) {
        self.session = session
        textView = TextKitSetup.makeTextView(columnWidth: 600)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let view = NSView()
        // The paper is a day colour: scrollers and the find bar use the light appearance.
        view.appearance = NSAppearance(named: .aqua)

        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = PlainLook.paper
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.documentView = textView
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        noticeLabel.font = .systemFont(ofSize: 13)
        noticeLabel.textColor = PlainLook.muted
        noticeLabel.alignment = .center
        noticeLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(noticeLabel)

        indicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(indicator)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            indicator.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            indicator.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
            indicator.widthAnchor.constraint(equalToConstant: SaveIndicatorView.diameter),
            indicator.heightAnchor.constraint(equalToConstant: SaveIndicatorView.diameter),
            noticeLabel.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            noticeLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            noticeLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
        ])
        self.view = view
        showSession()
    }

    /// Puts the session's text and notice on the page.
    func showSession() {
        textView.session = session
        textView.string = session.text
        textView.isEditable = !session.isReadOnly
        textView.isSelectable = session.notice?.hidesText != true
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.undoManager?.removeAllActions(withTarget: textView)
        scrollView.isHidden = session.notice?.hidesText == true
        noticeLabel.stringValue = session.notice?.text ?? ""
        noticeLabel.isHidden = session.notice == nil
        indicator.isEdited = session.isEdited
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        layoutColumn()
    }

    /// Centres a column of at most 72 digit widths, with at least 48 points on each side. Applied only when it
    /// changes: a new inset lays out the whole note again.
    private func layoutColumn() {
        let top = view.safeAreaInsets.top
        if appliedTopInset != top {
            appliedTopInset = top
            scrollView.contentInsets = NSEdgeInsets(top: top, left: 0, bottom: Self.bottomSpace, right: 0)
        }
        let width = scrollView.contentSize.width
        let digit = ("0" as NSString).size(withAttributes: [.font: PlainLook.bodyFont]).width
        let column = max(80, min((Self.columnCharacters * digit).rounded(), width - 2 * Self.minimumMargin))
        let inset = max(0, ((width - column) / 2).rounded(.down))
        if let appliedColumn, appliedColumn.width == column, appliedColumn.inset == inset { return }
        appliedColumn = (column, inset)
        textView.textContainerInset = NSSize(width: inset, height: Self.topInset)
        textView.textContainer?.size = NSSize(width: column, height: CGFloat.greatestFiniteMagnitude)
    }
}
