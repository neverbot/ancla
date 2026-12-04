import AnclaEditor
import AppKit
import QuartzCore
import SwiftUI

/// The content of a note window: the page between two side panels. A panel either floats over the page, inset from
/// the window's edges, and closes when typing resumes; or is pinned beside it, the page narrowing to make room, and
/// stays open. The same panel view moves between the two places.
@MainActor
final class PanelHost: NSViewController {
    static let panelWidth: CGFloat = 280
    static let floatingInset: CGFloat = 8
    static let editorMinimumWidth: CGFloat = 360
    static let minimumHeight: CGFloat = 240
    /// Distance from the window's top to a header below the window buttons, past the title bar.
    static let headerGap: CGFloat = 18
    static let slideDuration: TimeInterval = 0.22
    static let slideTiming = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)

    private enum Placement: Equatable {
        case hidden, floating, pinned
    }

    let model: PanelModel
    private let split = NSSplitViewController()
    private let leftSlot = NSViewController()
    private let rightSlot = NSViewController()
    private let leftItem: NSSplitViewItem
    private let rightItem: NSSplitViewItem
    private let editorItem: NSSplitViewItem
    private let leftPanel: PanelChromeView
    private let rightPanel: PanelChromeView
    private var placements: [PanelSide: Placement] = [.left: .hidden, .right: .hidden]
    /// The constraints holding each panel in its current place.
    private var placeConstraints: [PanelSide: [NSLayoutConstraint]] = [:]
    /// For a floating panel, the constraint between its outer edge and the window's, animated to slide it.
    private var slideConstraints: [PanelSide: NSLayoutConstraint] = [:]

    init(editor: EditorViewController, model: PanelModel) {
        self.model = model
        leftPanel = PanelChromeView(side: .left, content: PanelView(model: model, side: .left))
        rightPanel = PanelChromeView(side: .right, content: PanelView(model: model, side: .right))
        leftSlot.view = NSView()
        rightSlot.view = NSView()
        leftItem = NSSplitViewItem(viewController: leftSlot)
        rightItem = NSSplitViewItem(viewController: rightSlot)
        editorItem = NSSplitViewItem(viewController: editor)
        super.init(nibName: nil, bundle: nil)
        for item in [leftItem, rightItem] {
            item.minimumThickness = Self.panelWidth
            item.maximumThickness = Self.panelWidth
            item.canCollapse = true
            item.isCollapsed = true
            // The page takes every change of the window's width.
            item.holdingPriority = NSLayoutConstraint.Priority(NSLayoutConstraint.Priority.defaultLow.rawValue + 10)
        }
        editorItem.minimumThickness = Self.editorMinimumWidth
        split.splitView = HairlessSplitView()
        split.splitView.isVertical = true
        split.addSplitViewItem(leftItem)
        split.addSplitViewItem(editorItem)
        split.addSplitViewItem(rightItem)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let view = NSView()
        addChild(split)
        split.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(split.view)
        NSLayoutConstraint.activate([
            split.view.topAnchor.constraint(equalTo: view.topAnchor),
            split.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            split.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            split.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        self.view = view
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        update(animated: false)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updatePaddings()
    }

    // MARK: - Actions

    /// Opens or closes a panel.
    func toggle(_ side: PanelSide) {
        model.setVisible(side, !model.isVisible(side))
        update(animated: true)
    }

    /// Closes the floating panels. Returns true when one was open.
    @discardableResult
    func closeFloating() -> Bool {
        var closed = false
        for side in [PanelSide.left, .right] where model.isVisible(side) && !model.isPinned(side) {
            model.setVisible(side, false)
            closed = true
        }
        if closed { update(animated: true) }
        return closed
    }

    func setTheme(_ theme: ThemeAttributes) {
        model.colors = PanelColors(theme)
        let appearance = NSAppearance(named: theme.variant == .night ? .darkAqua : .aqua)
        for panel in [leftPanel, rightPanel] {
            panel.appearance = appearance
            panel.setColors(theme)
        }
    }

    // MARK: - Placement

    private func placement(_ side: PanelSide) -> Placement {
        guard model.isVisible(side) else { return .hidden }
        return model.isPinned(side) ? .pinned : .floating
    }

    /// Moves each panel to where the model and the preferences want it: hidden, floating or pinned.
    func update(animated wanted: Bool) {
        guard isViewLoaded, view.window != nil else { return }
        let animated = wanted && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        makeRoomForPinnedPanels()
        for side in [PanelSide.left, .right] {
            let target = placement(side)
            let current = placements[side] ?? .hidden
            guard target != current else { continue }
            placements[side] = target
            move(side, from: current, to: target, animated: animated)
        }
        updatePaddings()
    }

    private func panel(_ side: PanelSide) -> PanelChromeView { side == .left ? leftPanel : rightPanel }
    private func item(_ side: PanelSide) -> NSSplitViewItem { side == .left ? leftItem : rightItem }
    private func slot(_ side: PanelSide) -> NSView { side == .left ? leftSlot.view : rightSlot.view }

    private func move(_ side: PanelSide, from current: Placement, to target: Placement, animated: Bool) {
        let panel = panel(side)
        switch target {
        case .pinned:
            attach(side, toSlot: true)
            panel.style = .pinned
            setCollapsed(side, false, animated: animated && current == .hidden)
        case .floating:
            if current == .pinned { setCollapsed(side, true, animated: false) }
            let slides = animated && current == .hidden
            attach(side, toSlot: false, offscreen: slides)
            panel.style = .floating
            if slides { slide(side, onscreen: true) }
        case .hidden:
            if current == .pinned {
                setCollapsed(side, true, animated: animated)
            } else if animated {
                slide(side, onscreen: false) { [weak self] in
                    guard let self, self.placements[side] == .hidden else { return }
                    self.detach(side)
                }
            } else {
                detach(side)
            }
        }
    }

    /// Puts the panel in its split item, filling it, or over the page.
    private func attach(_ side: PanelSide, toSlot: Bool, offscreen: Bool = false) {
        let panel = panel(side)
        detach(side)
        panel.translatesAutoresizingMaskIntoConstraints = false
        if toSlot {
            let slot = slot(side)
            slot.addSubview(panel)
            placeConstraints[side] = [
                panel.topAnchor.constraint(equalTo: slot.topAnchor),
                panel.bottomAnchor.constraint(equalTo: slot.bottomAnchor),
                panel.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
                panel.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            ]
        } else {
            view.addSubview(panel, positioned: .above, relativeTo: split.view)
            let inset = Self.floatingInset
            let edge = offscreen ? -(Self.panelWidth + 3 * inset) : inset
            let slide = side == .left
                ? panel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: edge)
                : view.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: edge)
            slideConstraints[side] = slide
            placeConstraints[side] = [
                panel.topAnchor.constraint(equalTo: view.topAnchor, constant: inset),
                view.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: inset),
                panel.widthAnchor.constraint(equalToConstant: Self.panelWidth),
                slide,
            ]
        }
        NSLayoutConstraint.activate(placeConstraints[side] ?? [])
        view.layoutSubtreeIfNeeded()
    }

    private func detach(_ side: PanelSide) {
        NSLayoutConstraint.deactivate(placeConstraints[side] ?? [])
        placeConstraints[side] = nil
        slideConstraints[side] = nil
        panel(side).removeFromSuperview()
    }

    private func slide(_ side: PanelSide, onscreen: Bool, completion: (@MainActor () -> Void)? = nil) {
        guard let constraint = slideConstraints[side] else {
            completion?()
            return
        }
        let inset = Self.floatingInset
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.slideDuration
            context.timingFunction = Self.slideTiming
            context.allowsImplicitAnimation = true
            constraint.constant = onscreen ? inset : -(Self.panelWidth + 3 * inset)
            view.layoutSubtreeIfNeeded()
        } completionHandler: {
            MainActor.assumeIsolated { completion?() }
        }
    }

    private func setCollapsed(_ side: PanelSide, _ collapsed: Bool, animated: Bool) {
        let item = item(side)
        guard item.isCollapsed != collapsed else { return }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.slideDuration
                context.timingFunction = Self.slideTiming
                context.allowsImplicitAnimation = true
                item.animator().isCollapsed = collapsed
            }
        } else {
            item.isCollapsed = collapsed
        }
    }

    /// The window is never narrower than the page's minimum plus the pinned panels: it grows when a panel is
    /// pinned in a narrow window, and its minimum size follows.
    private func makeRoomForPinnedPanels() {
        guard let window = view.window else { return }
        let pinned = [PanelSide.left, .right].filter { placement($0) == .pinned }.count
        let width = Self.editorMinimumWidth + CGFloat(pinned) * Self.panelWidth
        let content = window.contentRect(forFrameRect: window.frame)
        if content.width < width {
            var frame = window.frameRect(forContentRect: NSRect(
                x: content.minX, y: content.minY, width: width, height: content.height))
            if let screen = window.screen?.visibleFrame, frame.maxX > screen.maxX {
                frame.origin.x = max(screen.minX, screen.maxX - frame.width)
            }
            window.setFrame(frame, display: true)
        }
        window.contentMinSize = NSSize(width: width, height: Self.minimumHeight)
    }

    /// Room above each header: below the window buttons for the left panel and for a pinned right panel, close to
    /// the top for a floating right panel.
    private func updatePaddings() {
        guard isViewLoaded else { return }
        let header = view.safeAreaInsets.top + Self.headerGap
        let left = placements[.left] == .floating ? header - Self.floatingInset : header
        let right = placements[.right] == .pinned ? header : 14
        if model.leftTopPadding != left { model.leftTopPadding = left }
        if model.rightTopPadding != right { model.rightTopPadding = right }
    }
}

/// A split view without dividers: the pinned panels draw their own edge.
private final class HairlessSplitView: NSSplitView {
    override var dividerThickness: CGFloat { 0 }

    override func drawDivider(in rect: NSRect) {}
}

/// The surface a panel sits on. Floating: paper, rounded, a Rule border and a soft shadow. Pinned: the side colour,
/// square, with a Rule edge toward the page.
@MainActor
final class PanelChromeView: NSView {
    enum Style {
        case floating, pinned
    }

    static let cornerRadius: CGFloat = 10
    static let shadowOffset: CGFloat = 8
    static let shadowBlur: CGFloat = 24

    let side: PanelSide
    private let surface = NSView()
    private let edge = NSView()
    private let hosting: NSHostingView<PanelView>
    private var paper = NSColor.windowBackgroundColor
    private var sideColor = NSColor.windowBackgroundColor
    private var rule = NSColor.separatorColor
    private var shadowColor = NSColor.black
    private var shadowOpacity: Float = 0.08

    var style: Style = .floating {
        didSet { applyStyle() }
    }

    init(side: PanelSide, content: PanelView) {
        self.side = side
        hosting = NSHostingView(rootView: content)
        super.init(frame: NSRect(x: 0, y: 0, width: PanelHost.panelWidth, height: 400))
        wantsLayer = true
        layer?.masksToBounds = false
        surface.wantsLayer = true
        surface.layer?.masksToBounds = true
        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(hosting)
        edge.wantsLayer = true
        edge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(edge)
        let edgeAnchor = side == .left
            ? edge.trailingAnchor.constraint(equalTo: trailingAnchor)
            : edge.leadingAnchor.constraint(equalTo: leadingAnchor)
        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            hosting.topAnchor.constraint(equalTo: surface.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            hosting.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            edge.topAnchor.constraint(equalTo: topAnchor),
            edge.bottomAnchor.constraint(equalTo: bottomAnchor),
            edge.widthAnchor.constraint(equalToConstant: 1),
            edgeAnchor,
        ])
        applyStyle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var mouseDownCanMoveWindow: Bool { false }

    func setColors(_ theme: ThemeAttributes) {
        paper = theme.paper
        sideColor = ThemeAttributes.color(theme.palette.side)
        rule = theme.rule
        shadowColor = ThemeAttributes.color(theme.palette.shadow)
        shadowOpacity = Float(theme.palette.shadowOpacity)
        applyStyle()
    }

    private func applyStyle() {
        guard let layer, let surfaceLayer = surface.layer else { return }
        switch style {
        case .floating:
            surfaceLayer.backgroundColor = paper.cgColor
            surfaceLayer.cornerRadius = Self.cornerRadius
            surfaceLayer.borderWidth = 1
            surfaceLayer.borderColor = rule.cgColor
            layer.shadowColor = shadowColor.cgColor
            layer.shadowOpacity = shadowOpacity
            layer.shadowRadius = Self.shadowBlur / 2
            layer.shadowOffset = CGSize(width: 0, height: -Self.shadowOffset)
            edge.isHidden = true
        case .pinned:
            surfaceLayer.backgroundColor = sideColor.cgColor
            surfaceLayer.cornerRadius = 0
            surfaceLayer.borderWidth = 0
            layer.shadowOpacity = 0
            edge.layer?.backgroundColor = rule.cgColor
            edge.isHidden = false
        }
        updateShadowPath()
    }

    override func layout() {
        super.layout()
        updateShadowPath()
    }

    private func updateShadowPath() {
        guard style == .floating else {
            layer?.shadowPath = nil
            return
        }
        layer?.shadowPath = CGPath(
            roundedRect: bounds, cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: nil)
    }
}

/// A side panel's content: its header, then the note list or the backlinks.
struct PanelView: View {
    let model: PanelModel
    let side: PanelSide

    static let horizontalPadding: CGFloat = 18
    static let bottomPadding: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(
                title: side == .left ? String(localized: "Notes") : String(localized: "Backlinks"),
                pinned: model.isPinned(side), colors: model.colors
            ) { model.onTogglePin?(side) }
            switch side {
            case .left: NoteListView(model: model)
            case .right: BacklinksView(model: model)
            }
        }
        .padding(.top, side == .left ? model.leftTopPadding : model.rightTopPadding)
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.bottom, Self.bottomPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .environment(\.colorScheme, model.colors.night ? .dark : .light)
    }
}

/// The panel's title in small capitals and the pin button at its right.
struct PanelHeader: View {
    let title: String
    let pinned: Bool
    let colors: PanelColors
    let togglePin: () -> Void

    var body: some View {
        HStack(alignment: .center) {
            Text(verbatim: title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(11 * 0.06)
                .foregroundStyle(colors.muted)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button(action: togglePin) {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.system(size: 11))
                    .rotationEffect(.degrees(pinned ? 0 : 45))
                    .foregroundStyle(pinned ? colors.ink : colors.muted)
                    .opacity(pinned ? 1 : 0.7)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(pinned ? String(localized: "Unpin Panel") : String(localized: "Pin Panel"))
            .accessibilityLabel(pinned ? String(localized: "Unpin Panel") : String(localized: "Pin Panel"))
        }
    }
}

