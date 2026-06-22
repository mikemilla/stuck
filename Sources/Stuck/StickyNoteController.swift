import AppKit

private final class StickyWindow: NSWindow {
    /// Set while any view is performing a window drag; all `cursorUpdate` overrides check this.
    var isPerformingNoteDrag = false
    var onCommandF: (() -> Void)?
    var onCommandDelete: (() -> Void)?
    var onCommandC: (() -> Void)?
    var onCommandL: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            if event.charactersIgnoringModifiers == "f" { onCommandF?(); return }
            if event.charactersIgnoringModifiers == "c" { onCommandC?(); return }
            if event.charactersIgnoringModifiers == "l" { onCommandL?(); return }
            if event.keyCode == 51 { onCommandDelete?(); return }
        }
        super.keyDown(with: event)
    }

    /// Runs a custom event loop that moves the window and keeps `closedHand` as the cursor
    /// for the entire duration.  Unlike `performDrag(with:)`, the system never gets a chance
    /// to reset the cursor because we drive the loop ourselves and disable cursor-rect updates.
    private static let dragScreenInset: CGFloat = 40

    func performManualDrag(with mouseDownEvent: NSEvent) {
        isPerformingNoteDrag = true
        NSCursor.closedHand.set()
        disableCursorRects()
        defer {
            enableCursorRects()
            isPerformingNoteDrag = false
        }

        let startScreen = convertPoint(toScreen: mouseDownEvent.locationInWindow)
        let startOrigin = frame.origin

        while true {
            guard let event = nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp],
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true
            ) else { continue }

            if event.type == .leftMouseUp { break }

            let currentScreen = convertPoint(toScreen: event.locationInWindow)
            let dx = currentScreen.x - startScreen.x
            let dy = currentScreen.y - startScreen.y
            var newOrigin = NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)

            let inset = Self.dragScreenInset
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(currentScreen) }) {
                let bounds = screen.visibleFrame
                newOrigin.x = min(max(newOrigin.x, bounds.minX + inset - frame.width), bounds.maxX - inset)
                newOrigin.y = min(max(newOrigin.y, bounds.minY + inset - frame.height), bounds.maxY - inset)
            }

            setFrameOrigin(newOrigin)
            NSCursor.closedHand.set()
        }
    }
}

/// Transparent shell: draggable cursor only in the **padding** around the stack (not over buttons or the note body).
private final class NoteRootChromeView: NSView {
    var useOpenHandCursor = false {
        didSet { if useOpenHandCursor != oldValue { updateTrackingAreas() } }
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func layout() {
        super.layout()
        // Stack size can change without our bounds changing (e.g. text reflow); margin strips must stay accurate.
        updateTrackingAreas()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { ($0.userInfo?["noteCursor"] as? Bool) == true }.forEach { removeTrackingArea($0) }
        let opts: NSTrackingArea.Options = [.activeInKeyWindow, .activeInActiveApp, .cursorUpdate]
        layoutSubtreeIfNeeded()
        guard let stack = subviews.first else { return }
        let b = bounds
        let s = stack.frame
        let strips: [NSRect] = [
            NSRect(x: b.minX, y: b.minY, width: b.width, height: max(0, s.minY - b.minY)),
            NSRect(x: b.minX, y: s.maxY, width: b.width, height: max(0, b.maxY - s.maxY)),
            NSRect(x: b.minX, y: s.minY, width: max(0, s.minX - b.minX), height: s.height),
            NSRect(x: s.maxX, y: s.minY, width: max(0, b.maxX - s.maxX), height: s.height),
        ]
        for r in strips where r.width > 1 && r.height > 1 {
            addTrackingArea(NSTrackingArea(rect: r, options: opts, owner: self, userInfo: ["noteCursor": true]))
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        if (window as? StickyWindow)?.isPerformingNoteDrag == true {
            NSCursor.closedHand.set()
            return
        }
        if useOpenHandCursor {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard useOpenHandCursor else {
            super.mouseDown(with: event)
            return
        }
        (window as? StickyWindow)?.performManualDrag(with: event)
        NSCursor.openHand.set()
    }
}

/// Forwards ⌘Return / ⌘Enter to save while the text view is first responder.
/// When `draggingMovesWindow` is true (saved mode): deferred window drag (after a small move) and **double-click** calls `onDoubleClickSavedMode` to edit — same pattern as `NoteClipView` for empty space below the text.
private final class NoteTextView: NSTextView {
    var onCommandReturn: (() -> Void)?
    var onEscape: (() -> Void)?
    /// Edit mode only: ⌘+ / ⌘= / ⌘− (and keypad ±).
    var onCommandIncreaseFont: (() -> Void)?
    var onCommandDecreaseFont: (() -> Void)?
    var onDoubleClickSavedMode: (() -> Void)?
    var onCommandF: (() -> Void)?
    var onCommandDelete: (() -> Void)?
    var onCommandC: (() -> Void)?
    var onCommandL: (() -> Void)?
    var draggingMovesWindow = false {
        didSet { if draggingMovesWindow != oldValue { updateTrackingAreas() } }
    }

    private var pendingDragEvent: NSEvent?
    private var didStartWindowDrag = false
    private var clickedLink: URL?

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        draggingMovesWindow ? true : super.acceptsFirstMouse(for: event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { ($0.userInfo?["noteCursor"] as? Bool) == true }.forEach { removeTrackingArea($0) }
        let opts: NSTrackingArea.Options = [.activeInKeyWindow, .activeInActiveApp, .inVisibleRect, .cursorUpdate]
        addTrackingArea(NSTrackingArea(rect: bounds, options: opts, owner: self, userInfo: ["noteCursor": true]))
    }

    override func mouseDown(with event: NSEvent) {
        if draggingMovesWindow {
            if event.clickCount >= 2 {
                pendingDragEvent = nil
                didStartWindowDrag = false
                onDoubleClickSavedMode?()
                return
            }
            clickedLink = linkUnderMouse(with: event)
            pendingDragEvent = event
            didStartWindowDrag = false
            if clickedLink == nil {
                NSCursor.closedHand.set()
            }
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if draggingMovesWindow {
            guard let start = pendingDragEvent, !didStartWindowDrag else { return }
            let dx = event.locationInWindow.x - start.locationInWindow.x
            let dy = event.locationInWindow.y - start.locationInWindow.y
            if hypot(dx, dy) < 4 { return }
            didStartWindowDrag = true
            pendingDragEvent = nil
            clickedLink = nil
            (window as? StickyWindow)?.performManualDrag(with: start)
            didStartWindowDrag = false
            NSCursor.openHand.set()
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if draggingMovesWindow {
            let wasDrag = didStartWindowDrag
            let link = clickedLink
            pendingDragEvent = nil
            didStartWindowDrag = false
            clickedLink = nil
            if !wasDrag, let link {
                NSWorkspace.shared.open(link)
            }
            NSCursor.openHand.set()
            return
        }
        super.mouseUp(with: event)
    }

    override func cursorUpdate(with event: NSEvent) {
        if (window as? StickyWindow)?.isPerformingNoteDrag == true
            || pendingDragEvent != nil || didStartWindowDrag {
            NSCursor.closedHand.set()
            return
        }
        if draggingMovesWindow {
            if linkUnderMouse(with: event) != nil {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.openHand.set()
            }
            return
        }
        super.cursorUpdate(with: event)
    }

    private func linkUnderMouse(with event: NSEvent) -> URL? {
        guard let tc = textContainer, let lm = layoutManager, let ts = textStorage else { return nil }
        let local = convert(event.locationInWindow, from: nil)
        let inset = textContainerInset
        let textPoint = NSPoint(x: local.x - inset.width, y: local.y - inset.height)
        let idx = lm.characterIndex(for: textPoint, in: tc, fractionOfDistanceBetweenInsertionPoints: nil)
        guard idx < ts.length else { return nil }
        if let link = ts.attribute(.link, at: idx, effectiveRange: nil) {
            if let u = link as? URL { return u }
            if let s = link as? String { return URL(string: s) }
        }
        return nil
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        if event.modifierFlags.contains(.command) {
            if event.keyCode == 36 || event.keyCode == 76 {
                onCommandReturn?()
                return
            }
            if event.charactersIgnoringModifiers == "f" {
                onCommandF?()
                return
            }
            if event.charactersIgnoringModifiers == "c" {
                if !draggingMovesWindow, selectedRange().length > 0 {
                    super.keyDown(with: event)
                } else {
                    onCommandC?()
                }
                return
            }
            if event.charactersIgnoringModifiers == "l", !draggingMovesWindow {
                onCommandL?()
                return
            }
            if event.keyCode == 51 {
                onCommandDelete?()
                return
            }
            if !draggingMovesWindow {
                let minusKeys: Set<UInt16> = [27, 78]
                let plusKeys: Set<UInt16> = [24, 69, 81]
                if minusKeys.contains(event.keyCode) {
                    onCommandDecreaseFont?()
                    return
                }
                if plusKeys.contains(event.keyCode) {
                    onCommandIncreaseFont?()
                    return
                }
            }
        }
        super.keyDown(with: event)
    }
}

/// Empty region below short text still needs to initiate window drags in saved mode (deferred drag + double-click to edit, same as `NoteTextView`).
private final class NoteClipView: NSClipView {
    weak var dragStateSource: NoteTextView?
    var onDoubleClickWhenDragging: (() -> Void)?

    private var pendingDragEvent: NSEvent?
    private var didStartWindowDrag = false

    override var mouseDownCanMoveWindow: Bool {
        if dragStateSource?.draggingMovesWindow == true { return false }
        return super.mouseDownCanMoveWindow
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        if dragStateSource?.draggingMovesWindow == true { return true }
        return super.acceptsFirstMouse(for: event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { ($0.userInfo?["noteCursor"] as? Bool) == true }.forEach { removeTrackingArea($0) }
        let opts: NSTrackingArea.Options = [.activeInKeyWindow, .activeInActiveApp, .inVisibleRect, .cursorUpdate]
        addTrackingArea(NSTrackingArea(rect: bounds, options: opts, owner: self, userInfo: ["noteCursor": true]))
    }

    override func cursorUpdate(with event: NSEvent) {
        if (window as? StickyWindow)?.isPerformingNoteDrag == true
            || pendingDragEvent != nil || didStartWindowDrag {
            NSCursor.closedHand.set()
            return
        }
        if dragStateSource?.draggingMovesWindow == true {
            NSCursor.openHand.set()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard dragStateSource?.draggingMovesWindow == true else {
            super.mouseDown(with: event)
            return
        }
        if event.clickCount >= 2 {
            pendingDragEvent = nil
            didStartWindowDrag = false
            onDoubleClickWhenDragging?()
            return
        }
        pendingDragEvent = event
        didStartWindowDrag = false
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragStateSource?.draggingMovesWindow == true,
              let start = pendingDragEvent, !didStartWindowDrag else {
            super.mouseDragged(with: event)
            return
        }
        let dx = event.locationInWindow.x - start.locationInWindow.x
        let dy = event.locationInWindow.y - start.locationInWindow.y
        if hypot(dx, dy) < 4 { return }

        didStartWindowDrag = true
        pendingDragEvent = nil
        (window as? StickyWindow)?.performManualDrag(with: start)
        didStartWindowDrag = false
        NSCursor.openHand.set()
    }

    override func mouseUp(with event: NSEvent) {
        if dragStateSource?.draggingMovesWindow == true {
            pendingDragEvent = nil
            didStartWindowDrag = false
            NSCursor.openHand.set()
            return
        }
        super.mouseUp(with: event)
    }
}

/// Button with hover highlight and pressed dimming for the floating toolbar.
private final class ToolBarButton: NSButton {
    private var isHovered = false
    private var isPressed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        updateBackgroundForState()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { ($0.userInfo?["hover"] as? Bool) == true }.forEach { removeTrackingArea($0) }
        let opts: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect]
        addTrackingArea(NSTrackingArea(rect: bounds, options: opts, owner: self, userInfo: ["hover": true]))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateBackgroundForState()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        updateBackgroundForState()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        updateBackgroundForState()
        super.mouseDown(with: event)
        isPressed = false
        isHovered = bounds.contains(convert(NSEvent.mouseLocation, from: nil)) || isMousePoint(convert(NSEvent.mouseLocation, from: nil), in: bounds)
        updateBackgroundForState()
    }

    private func updateBackgroundForState() {
        if !isEnabled {
            layer?.backgroundColor = NSColor.clear.cgColor
            alphaValue = 0.4
            return
        }
        alphaValue = 1.0
        if isPressed {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.25).cgColor
        } else if isHovered {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }

    override var isEnabled: Bool {
        didSet { updateBackgroundForState() }
    }
}

/// Toolbar container that can be made invisible and click-through without collapsing layout.
private final class ToolBarContainerView: NSView {
    var passThrough = false
    override func hitTest(_ point: NSPoint) -> NSView? {
        if passThrough { return nil }
        return super.hitTest(point)
    }
}

/// One sticky note: **editing** (type + Save) or **saved** (drag anywhere + Edit).
final class StickyNoteController: NSObject, NSWindowDelegate {
    var onClose: (() -> Void)?
    /// Called whenever something worth persisting changes (text, style, position).
    var onStateChanged: (() -> Void)?

    private enum Mode { case editing, saved }

    private let window: NSWindow
    private let rootChrome = NoteRootChromeView()
    private let labelChrome = NSView()
    private let scrollView = NSScrollView()
    private let clipView = NoteClipView()
    private let textView = NoteTextView()
    private let saveButton = ToolBarButton()
    private let editButton = ToolBarButton()
    private let decreaseFontButton = ToolBarButton()
    private let increaseFontButton = ToolBarButton()
    private let textColorButton = ToolBarButton()
    private let fontFamilyButton = ToolBarButton()
    private let alignmentButton = ToolBarButton()
    private let closeButton = ToolBarButton()
    private let toolBar = ToolBarContainerView()
    private let toolBarStack = NSStackView()
    private let rootStack = NSStackView()

    private var scrollViewHeightConstraint: NSLayoutConstraint!
    private var labelWidthConstraint: NSLayoutConstraint!
    private var textChangeObserver: NSObjectProtocol?

    /// Empty / short notes start this narrow; width grows with the longest line up to `maxLabelWidth`.
    private static let minLabelWidth: CGFloat = 96
    private static let maxLabelWidth: CGFloat = 520
    private static let labelCornerRadius: CGFloat = 12
    private static let labelBackgroundAlpha: CGFloat = 0.7
    private static let defaultNoteFontSize: CGFloat = 48
    private static let minNoteFontSize: CGFloat = 24
    private static let maxNoteFontSize: CGFloat = 120
    /// Larger steps → fewer sizes between min and max (nine levels from 24 to 120).
    private static let noteFontSizeStep: CGFloat = 12
    /// Uniform inset from the window content to the stack (label + buttons).
    private static let contentPadding: CGFloat = 12
    /// Space between the black label and the floating button row.
    private static let labelToButtonsSpacing: CGFloat = 6
    /// Baseline minimum height of the text area; actual minimum also scales with `noteFontSize`.
    private static let minTextAreaHeight: CGFloat = 52

    private static let textColors: [NSColor] = [
        .white,
        NSColor(calibratedRed: 1.0, green: 0.23, blue: 0.19, alpha: 1.0),   // red
        NSColor(calibratedRed: 1.0, green: 0.58, blue: 0.0, alpha: 1.0),    // orange
        NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.04, alpha: 1.0),   // yellow
        NSColor(calibratedRed: 0.2, green: 0.84, blue: 0.29, alpha: 1.0),   // green
        NSColor(calibratedRed: 0.35, green: 0.78, blue: 0.98, alpha: 1.0),  // cyan
        NSColor(calibratedRed: 0.0, green: 0.48, blue: 1.0, alpha: 1.0),    // blue
        NSColor(calibratedRed: 0.69, green: 0.32, blue: 0.87, alpha: 1.0),  // purple
        NSColor(calibratedRed: 1.0, green: 0.18, blue: 0.53, alpha: 1.0),   // pink
    ]
    private var textColorIndex: Int = 0

    private static let fontFamilies: [(name: String, weight: NSFont.Weight)] = [
        ("System",          .bold),
        ("Avenir Next",     .bold),
        ("Georgia",         .bold),
        ("Futura",          .bold),
        ("Didot",           .bold),
        ("Copperplate",     .bold),
        ("American Typewriter", .bold),
    ]
    private var fontFamilyIndex: Int = 0

    /// Inset between the toolbar chrome and the button row (all sides).
    private static let toolBarPadding: CGFloat = 2
    private static let iconButtonSize: CGFloat = 44
    private static let toolBarHeight: CGFloat = iconButtonSize + toolBarPadding * 2
    private static let toolBarCornerRadius: CGFloat = 10
    /// Cycles with the alignment toolbar button: center → left → right.
    private static let textAlignments: [NSTextAlignment] = [.center, .left, .right]
    /// Minimum width so the editing toolbar row fits (8 buttons + spacing + horizontal insets).
    private static let minWidthForToolBar: CGFloat = 8 * iconButtonSize + 7 * 2 + toolBarPadding * 2

    private static var initialStackContentWidth: CGFloat {
        max(minLabelWidth, minWidthForToolBar)
    }

    private var noteFontSize: CGFloat = 48
    /// Default: center (index 0).
    private var textAlignmentIndex: Int = 0

    private var noteFont: NSFont {
        let entry = Self.fontFamilies[fontFamilyIndex % Self.fontFamilies.count]
        if entry.name == "System" {
            return NSFont.systemFont(ofSize: noteFontSize, weight: entry.weight)
        }
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: entry.name,
            .traits: [NSFontDescriptor.TraitKey.weight: entry.weight],
        ])
        return NSFont(descriptor: descriptor, size: noteFontSize)
            ?? NSFont.systemFont(ofSize: noteFontSize, weight: entry.weight)
    }

    private var currentTextColor: NSColor {
        Self.textColors[textColorIndex % Self.textColors.count]
    }

    private func currentTextAlignment() -> NSTextAlignment {
        Self.textAlignments[textAlignmentIndex % Self.textAlignments.count]
    }

    private func paragraphStyleForTyping() -> NSParagraphStyle {
        let m = NSMutableParagraphStyle()
        m.alignment = currentTextAlignment()
        return m
    }

    override init() {
        let initialSize = Self.initialContentSize()
        let rect = NSRect(origin: .zero, size: initialSize)
        window = StickyWindow(
            contentRect: rect,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()

        window.isReleasedWhenClosed = false
        window.delegate = self
        (window as? StickyWindow)?.onCommandF = { [weak self] in self?.cycleFontFamily() }
        (window as? StickyWindow)?.onCommandDelete = { [weak self] in self?.closeNote() }
        (window as? StickyWindow)?.onCommandC = { [weak self] in self?.cycleTextColor() }
        (window as? StickyWindow)?.onCommandL = { [weak self] in self?.cycleTextAlignment() }
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.collectionBehavior = [.managed, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.isMovable = true
        window.isMovableByWindowBackground = true

        let content = window.contentView!
        content.wantsLayer = false

        rootChrome.translatesAutoresizingMaskIntoConstraints = false

        // Instagram story–style label: semi-transparent black behind text.
        labelChrome.translatesAutoresizingMaskIntoConstraints = false
        labelChrome.wantsLayer = true
        labelChrome.layer?.backgroundColor = NSColor.black.withAlphaComponent(Self.labelBackgroundAlpha).cgColor
        labelChrome.layer?.cornerRadius = Self.labelCornerRadius
        labelChrome.layer?.masksToBounds = true

        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.horizontalScrollElasticity = .none
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.isRichText = true
        textView.allowsUndo = true
        textView.isAutomaticLinkDetectionEnabled = true
        textView.linkTextAttributes = [
            .foregroundColor: NSColor(calibratedRed: 0.45, green: 0.7, blue: 1.0, alpha: 1.0),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand,
        ]
        textView.textColor = .white
        textView.insertionPointColor = .white
        textView.isAutomaticQuoteSubstitutionEnabled = true
        textView.isAutomaticDashSubstitutionEnabled = true
        textView.textContainerInset = NSSize(width: 12, height: 10)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        applyNoteFontSize(updateWindow: false)
        textView.onCommandReturn = { [weak self] in
            self?.save()
        }
        textView.onEscape = { [weak self] in
            guard let self else { return }
            if self.textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.closeNote()
            }
        }
        textView.onCommandIncreaseFont = { [weak self] in
            self?.increaseNoteFontSize()
        }
        textView.onCommandDecreaseFont = { [weak self] in
            self?.decreaseNoteFontSize()
        }
        textView.onDoubleClickSavedMode = { [weak self] in
            self?.edit()
        }
        textView.onCommandF = { [weak self] in
            self?.cycleFontFamily()
        }
        textView.onCommandDelete = { [weak self] in
            self?.closeNote()
        }
        textView.onCommandC = { [weak self] in
            self?.cycleTextColor()
        }
        textView.onCommandL = { [weak self] in
            self?.cycleTextAlignment()
        }

        clipView.drawsBackground = false
        clipView.dragStateSource = textView
        clipView.onDoubleClickWhenDragging = { [weak self] in
            self?.edit()
        }
        scrollView.contentView = clipView
        scrollView.documentView = textView

        scrollViewHeightConstraint = scrollView.heightAnchor.constraint(equalToConstant: minTextAreaHeightForNote())
        labelWidthConstraint = labelChrome.widthAnchor.constraint(equalToConstant: Self.minLabelWidth)

        labelChrome.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: labelChrome.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: labelChrome.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: labelChrome.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: labelChrome.bottomAnchor),
            scrollViewHeightConstraint,
            labelWidthConstraint,
        ])

        styleToolBarIconButton(closeButton, symbolName: "trash", fallbackTitle: "Del", action: #selector(closeNote))
        closeButton.toolTip = "Delete note (⌘⌫)"
        styleToolBarIconButton(decreaseFontButton, symbolName: "textformat.size.smaller", fallbackTitle: "A−", action: #selector(decreaseNoteFontSize))
        decreaseFontButton.toolTip = "Smaller text (⌘−)"
        styleToolBarIconButton(increaseFontButton, symbolName: "textformat.size.larger", fallbackTitle: "A+", action: #selector(increaseNoteFontSize))
        increaseFontButton.toolTip = "Larger text (⌘+)"
        styleToolBarIconButton(textColorButton, symbolName: "paintbrush.pointed.fill", fallbackTitle: "C", action: #selector(cycleTextColor))
        textColorButton.toolTip = "Text color (⌘C)"
        updateTextColorButtonTint()
        styleToolBarIconButton(fontFamilyButton, symbolName: "textformat", fallbackTitle: "F", action: #selector(cycleFontFamily))
        fontFamilyButton.toolTip = "Font style (⌘F)"
        styleToolBarIconButton(alignmentButton, symbolName: "text.aligncenter", fallbackTitle: "¶", action: #selector(cycleTextAlignment))
        alignmentButton.toolTip = "Text alignment (⌘L)"
        updateAlignmentButtonSymbol()
        styleToolBarIconButton(saveButton, symbolName: "checkmark.circle.fill", fallbackTitle: "Save", action: #selector(save))
        saveButton.toolTip = "Save note (⌘↵)"
        styleFloatingActionButton(editButton, action: #selector(edit), isPrimary: false)
        updateFontStepperButtons()

        toolBarStack.orientation = .horizontal
        toolBarStack.alignment = .centerY
        toolBarStack.spacing = 2
        toolBarStack.distribution = .fillEqually
        toolBarStack.translatesAutoresizingMaskIntoConstraints = false
        toolBarStack.addArrangedSubview(closeButton)
        toolBarStack.addArrangedSubview(decreaseFontButton)
        toolBarStack.addArrangedSubview(increaseFontButton)
        toolBarStack.addArrangedSubview(textColorButton)
        toolBarStack.addArrangedSubview(fontFamilyButton)
        toolBarStack.addArrangedSubview(alignmentButton)
        toolBarStack.addArrangedSubview(saveButton)
        toolBarStack.addArrangedSubview(editButton)

        toolBar.translatesAutoresizingMaskIntoConstraints = false
        toolBar.wantsLayer = true
        toolBar.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        toolBar.layer?.cornerRadius = Self.toolBarCornerRadius
        toolBar.layer?.masksToBounds = true
        toolBar.addSubview(toolBarStack)
        NSLayoutConstraint.activate([
            toolBar.heightAnchor.constraint(equalToConstant: Self.toolBarHeight),
            toolBarStack.leadingAnchor.constraint(equalTo: toolBar.leadingAnchor, constant: Self.toolBarPadding),
            toolBarStack.trailingAnchor.constraint(equalTo: toolBar.trailingAnchor, constant: -Self.toolBarPadding),
            toolBarStack.centerYAnchor.constraint(equalTo: toolBar.centerYAnchor),
        ])

        rootStack.orientation = .vertical
        rootStack.alignment = .centerX
        rootStack.spacing = Self.labelToButtonsSpacing
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(toolBar)
        rootStack.addArrangedSubview(labelChrome)

        content.addSubview(rootChrome)
        rootChrome.addSubview(rootStack)
        let pad = Self.contentPadding
        NSLayoutConstraint.activate([
            rootChrome.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            rootChrome.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            rootChrome.topAnchor.constraint(equalTo: content.topAnchor),
            rootChrome.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            rootStack.leadingAnchor.constraint(equalTo: rootChrome.leadingAnchor, constant: pad),
            rootStack.trailingAnchor.constraint(equalTo: rootChrome.trailingAnchor, constant: -pad),
            rootStack.topAnchor.constraint(equalTo: rootChrome.topAnchor, constant: pad),
            rootStack.bottomAnchor.constraint(equalTo: rootChrome.bottomAnchor, constant: -pad),
        ])

        window.minSize = NSSize(
            width: Self.initialStackContentWidth + Self.contentPadding * 2,
            height: Self.contentPadding * 2 + Self.minTextAreaHeight + Self.labelToButtonsSpacing + Self.toolBarHeight
        )

        textChangeObserver = NotificationCenter.default.addObserver(
            forName: NSText.didChangeNotification,
            object: textView,
            queue: .main
        ) { [weak self] _ in
            self?.updateContentSizing(preserveWindowTop: true)
            self?.onStateChanged?()
        }

        applyMode(.editing)
        updateContentSizing(preserveWindowTop: false)
        let placedSize = window.contentView?.bounds.size ?? initialSize
        Self.placeCenteredInVisibleFrame(window, size: placedSize)
    }

    deinit {
        if let textChangeObserver {
            NotificationCenter.default.removeObserver(textChangeObserver)
        }
    }

    private static func initialContentSize() -> NSSize {
        let textH = estimatedMinTextHeightForDefaultFont()
        let h = Self.contentPadding * 2 + textH + Self.labelToButtonsSpacing + Self.toolBarHeight
        return NSSize(width: Self.initialStackContentWidth + Self.contentPadding * 2, height: h)
    }

    private static func estimatedMinTextHeightForDefaultFont() -> CGFloat {
        let inset: CGFloat = 20
        return max(Self.minTextAreaHeight, ceil(Self.defaultNoteFontSize * 1.2) + inset)
    }

    private func minTextAreaHeightForNote() -> CGFloat {
        let inset = textView.textContainerInset
        return max(Self.minTextAreaHeight, ceil(noteFontSize * 1.15) + inset.height * 2)
    }

    /// Width of the label: longest line (single-line measure per paragraph) plus insets, clamped to `minLabelWidth`…`maxLabelWidth`.
    private func clampedLabelWidthFromText() -> CGFloat {
        guard let storage = textView.textStorage, storage.length > 0 else {
            return Self.minLabelWidth
        }
        let insetW = textView.textContainerInset.width * 2
        let linePad = (textView.textContainer?.lineFragmentPadding ?? 5) * 2
        let huge = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let opts: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let ns = storage.string as NSString
        var maxLine: CGFloat = 0
        var i = 0
        while i < ns.length {
            var lineStart = 0
            var lineEnd = 0
            var contentsEnd = 0
            ns.getLineStart(&lineStart, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: i, length: 1))
            let len = max(0, contentsEnd - lineStart)
            if len > 0 {
                let r = NSRange(location: lineStart, length: len)
                let sub = storage.attributedSubstring(from: r)
                let rect = sub.boundingRect(with: huge, options: opts, context: nil)
                maxLine = max(maxLine, ceil(rect.width))
            }
            i = lineEnd
        }
        let raw = maxLine + insetW + linePad
        return min(max(raw, Self.minLabelWidth), Self.maxLabelWidth)
    }

    /// Measures text height — always returns the full natural height (no cap, no scrolling).
    private func measuredTextAreaHeight() -> CGFloat {
        guard let lm = textView.layoutManager, let tc = textView.textContainer else {
            return minTextAreaHeightForNote()
        }
        let minH = minTextAreaHeightForNote()
        scrollViewHeightConstraint.constant = 100_000
        window.contentView?.layoutSubtreeIfNeeded()
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let inset = textView.textContainerInset
        let natural = ceil(used.height + inset.height * 2)
        return max(natural, minH)
    }

    private func updateContentSizing(preserveWindowTop: Bool) {
        let labelW = clampedLabelWidthFromText()
        let stackW = max(labelW, Self.minWidthForToolBar)
        labelWidthConstraint.constant = labelW

        window.contentView?.layoutSubtreeIfNeeded()

        let textH = measuredTextAreaHeight()
        scrollViewHeightConstraint.constant = textH

        window.contentView?.layoutSubtreeIfNeeded()

        let contentW = stackW + Self.contentPadding * 2
        let contentH = Self.contentPadding * 2 + textH + Self.labelToButtonsSpacing + Self.toolBarHeight

        let oldFrame = window.frame
        let oldTop = oldFrame.maxY
        window.setContentSize(NSSize(width: contentW, height: contentH))
        if preserveWindowTop {
            var f = window.frame
            f.origin.y = oldTop - f.height
            window.setFrame(f, display: true)
        }
    }

    private func applyNoteFontSize(updateWindow: Bool) {
        let f = noteFont
        let color = currentTextColor
        let ps = paragraphStyleForTyping()
        textView.font = f
        if let storage = textView.textStorage, storage.length > 0 {
            let full = NSRange(location: 0, length: storage.length)
            storage.addAttribute(.font, value: f, range: full)
            storage.addAttribute(.foregroundColor, value: color, range: full)
            storage.addAttribute(.paragraphStyle, value: ps, range: full)
        }
        textView.textColor = color
        textView.insertionPointColor = color
        textView.typingAttributes = [
            .font: f,
            .foregroundColor: color,
            .paragraphStyle: ps,
        ]
        if updateWindow {
            updateContentSizing(preserveWindowTop: true)
        }
    }

    private func applyTextColor() {
        let color = currentTextColor
        let ps = paragraphStyleForTyping()
        if let storage = textView.textStorage, storage.length > 0 {
            storage.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: storage.length))
        }
        textView.textColor = color
        textView.insertionPointColor = color
        textView.typingAttributes[.foregroundColor] = color
        textView.typingAttributes[.paragraphStyle] = ps
    }

    private func applyParagraphAlignmentToFullDocument() {
        let ps = paragraphStyleForTyping()
        if let storage = textView.textStorage, storage.length > 0 {
            storage.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: storage.length))
        }
        var ta = textView.typingAttributes
        ta[.paragraphStyle] = ps
        textView.typingAttributes = ta
    }

    private func updateAlignmentButtonSymbol() {
        let name: String
        switch currentTextAlignment() {
        case .left: name = "text.alignleft"
        case .center: name = "text.aligncenter"
        case .right: name = "text.alignright"
        default: name = "text.aligncenter"
        }
        let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: "Text alignment")?.withSymbolConfiguration(cfg) {
            symbol.isTemplate = true
            alignmentButton.image = symbol
            alignmentButton.imagePosition = .imageOnly
        }
    }

    @objc private func cycleTextAlignment() {
        textAlignmentIndex = (textAlignmentIndex + 1) % Self.textAlignments.count
        applyParagraphAlignmentToFullDocument()
        updateAlignmentButtonSymbol()
        updateContentSizing(preserveWindowTop: true)
        onStateChanged?()
    }

    private func styleToolBarIconButton(_ button: NSButton, symbolName: String, fallbackTitle: String, action: Selector) {
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isBordered = false
        button.bezelStyle = .inline
        button.focusRingType = .none
        let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        if let symbol {
            symbol.isTemplate = true
            button.image = symbol
            button.imagePosition = .imageOnly
        } else {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: NSColor.white,
            ]
            button.attributedTitle = NSAttributedString(string: fallbackTitle, attributes: attrs)
        }
        if #available(macOS 11.0, *) {
            button.contentTintColor = .white
        }
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Self.iconButtonSize),
            button.heightAnchor.constraint(equalToConstant: Self.iconButtonSize),
        ])
    }

    private func updateTextColorButtonTint() {
        if #available(macOS 11.0, *) {
            textColorButton.contentTintColor = currentTextColor
        }
    }

    private func updateFontStepperButtons() {
        decreaseFontButton.isEnabled = noteFontSize > Self.minNoteFontSize
        increaseFontButton.isEnabled = noteFontSize < Self.maxNoteFontSize
    }

    @objc private func decreaseNoteFontSize() {
        let next = max(Self.minNoteFontSize, noteFontSize - Self.noteFontSizeStep)
        guard next != noteFontSize else { return }
        noteFontSize = next
        applyNoteFontSize(updateWindow: true)
        updateFontStepperButtons()
        onStateChanged?()
    }

    @objc private func increaseNoteFontSize() {
        let next = min(Self.maxNoteFontSize, noteFontSize + Self.noteFontSizeStep)
        guard next != noteFontSize else { return }
        noteFontSize = next
        applyNoteFontSize(updateWindow: true)
        updateFontStepperButtons()
        onStateChanged?()
    }

    @objc private func cycleTextColor() {
        textColorIndex = (textColorIndex + 1) % Self.textColors.count
        applyTextColor()
        updateTextColorButtonTint()
        onStateChanged?()
    }

    @objc private func cycleFontFamily() {
        fontFamilyIndex = (fontFamilyIndex + 1) % Self.fontFamilies.count
        applyNoteFontSize(updateWindow: true)
        fontFamilyButton.toolTip = "Font: \(Self.fontFamilies[fontFamilyIndex].name) (⌘F)"
        onStateChanged?()
    }

    private func styleFloatingActionButton(_ button: ToolBarButton, action: Selector, isPrimary: Bool) {
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isBordered = false
        button.bezelStyle = .inline
        button.focusRingType = .none
        let weight: NSFont.Weight = isPrimary ? .semibold : .regular
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: weight),
            .foregroundColor: NSColor.white,
        ]
        let title = isPrimary ? "Save" : "Edit"
        button.attributedTitle = NSAttributedString(string: title, attributes: attrs)
        button.toolTip = isPrimary ? "Save note (⌘↵)" : "Edit note"
        if #available(macOS 11.0, *) {
            button.contentTintColor = .white
        }
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Self.iconButtonSize),
            button.heightAnchor.constraint(equalToConstant: Self.iconButtonSize),
        ])
    }

    // MARK: - Placement

    private static func placeCenteredInVisibleFrame(_ window: NSWindow, size: NSSize) {
        let screen = screenForPlacement() ?? NSScreen.main ?? NSScreen.screens.first
        guard let s = screen else {
            window.setContentSize(size)
            window.center()
            return
        }
        let vf = s.visibleFrame
        window.setContentSize(size)
        var f = window.frame
        f.origin.x = vf.midX - f.width / 2
        f.origin.y = vf.midY - f.height / 2
        f.origin.x = min(max(f.origin.x, vf.minX), vf.maxX - f.width)
        f.origin.y = min(max(f.origin.y, vf.minY), vf.maxY - f.height)
        window.setFrame(f, display: true)
    }

    private static func screenForPlacement() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
    }

    // MARK: - Actions

    func showEditing() {
        applyMode(.editing)
        updateContentSizing(preserveWindowTop: false)
        let sz = window.contentView?.bounds.size ?? NSSize(width: Self.initialStackContentWidth + Self.contentPadding * 2, height: 200)
        Self.placeCenteredInVisibleFrame(window, size: sz)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        window.setIsVisible(true)
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: textView.string.utf16.count, length: 0))
    }

    private func detectLinks() {
        guard let storage = textView.textStorage else { return }
        let full = NSRange(location: 0, length: storage.length)
        storage.removeAttribute(.link, range: full)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        detector?.enumerateMatches(in: storage.string, options: [], range: full) { result, _, _ in
            guard let result, let url = result.url else { return }
            storage.addAttribute(.link, value: url, range: result.range)
        }
    }

    @objc private func save() {
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        detectLinks()
        applyMode(.saved)
        updateContentSizing(preserveWindowTop: true)
        onStateChanged?()
    }

    // MARK: - Persistence

    /// Snapshot of the note's current text, styling and on-screen position.
    func currentState() -> NoteState {
        let origin = window.frame.origin
        return NoteState(
            text: textView.string,
            x: Double(origin.x),
            y: Double(origin.y),
            colorIndex: textColorIndex,
            fontFamilyIndex: fontFamilyIndex,
            alignmentIndex: textAlignmentIndex,
            fontSize: Double(noteFontSize)
        )
    }

    /// Rebuilds a note from a saved snapshot and shows it (in saved mode) without
    /// stealing focus or recentering — used when restoring on launch.
    func restore(from state: NoteState) {
        textColorIndex = state.colorIndex
        fontFamilyIndex = state.fontFamilyIndex
        textAlignmentIndex = state.alignmentIndex
        noteFontSize = state.fontSize

        textView.string = state.text
        applyNoteFontSize(updateWindow: false)   // re-applies font/color/alignment to the whole document
        updateTextColorButtonTint()
        updateAlignmentButtonSymbol()
        updateFontStepperButtons()
        fontFamilyButton.toolTip = "Font: \(Self.fontFamilies[fontFamilyIndex % Self.fontFamilies.count].name) (⌘F)"
        detectLinks()

        applyMode(.saved)
        updateContentSizing(preserveWindowTop: false)
        window.setFrameOrigin(NSPoint(x: state.x, y: state.y))
        window.orderFrontRegardless()
        window.setIsVisible(true)
    }

    func windowDidMove(_ notification: Notification) {
        onStateChanged?()
    }

    @objc private func edit() {
        applyMode(.editing)
        updateContentSizing(preserveWindowTop: true)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        textView.window?.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: textView.string.utf16.count, length: 0))
    }

    func hide() {
        window.makeFirstResponder(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.1
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().alphaValue = 0
        } completionHandler: {
            self.window.ignoresMouseEvents = true
        }
    }

    func show() {
        window.ignoresMouseEvents = false
        window.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().alphaValue = 1
        }
    }

    @objc private func closeNote() {
        window.close()
    }

    private func applyMode(_ mode: Mode) {
        let isEditing = mode == .editing
        switch mode {
        case .editing:
            rootChrome.useOpenHandCursor = false
            textView.draggingMovesWindow = false
            textView.isEditable = true
            textView.isSelectable = true
            window.isMovableByWindowBackground = false
            saveButton.isHidden = false
            editButton.isHidden = true
        case .saved:
            rootChrome.useOpenHandCursor = true
            textView.isEditable = false
            textView.isSelectable = false
            textView.draggingMovesWindow = true
            window.isMovableByWindowBackground = false
            saveButton.isHidden = true
            editButton.isHidden = false
        }
        closeButton.isHidden = !isEditing
        decreaseFontButton.isHidden = !isEditing
        increaseFontButton.isHidden = !isEditing
        textColorButton.isHidden = !isEditing
        fontFamilyButton.isHidden = !isEditing
        alignmentButton.isHidden = !isEditing
        toolBar.alphaValue = isEditing ? 1 : 0
        toolBar.passThrough = !isEditing
        rootChrome.updateTrackingAreas()
        clipView.updateTrackingAreas()
        textView.updateTrackingAreas()
        if mode == .editing {
            NSCursor.arrow.set()
        }
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
