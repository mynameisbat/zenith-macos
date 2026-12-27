import AppKit
import ZenithCore

/// Pictures pinned to the screen: each is a borderless window above other windows that shows one picture, to copy
/// from or compare with while working in another app. Drag to move, scroll or pinch to zoom, ⌥-scroll for opacity,
/// double-click or Escape to close; the context menu copies, saves or annotates it.
///
/// Pins are opened from the annotation editor (Pin), a clipboard image's context menu (Pin to Screen) and the Pin Area
/// shortcut, which pins the chosen area exactly where it was. Geometry is `PinnedImageLayout` (Core, tested).
@MainActor
final class PinnedImageController {
    static let shared = PinnedImageController()

    private(set) var pins: [PinnedImagePanel] = []

    /// Choose an area, and pin it where it was.
    func pinArea() {
        CaptureOverlayController.shared.startAreaCapture { [weak self] image in
            guard let image else { return }
            let area = CaptureOverlayController.shared.lastAreaCaptureRect
            self?.pin(image, anchor: area)
        }
    }

    /// Pins `image`. `naturalSize` is its size in points at 100% (by default its pixels over the screen's scale);
    /// `anchor` is where it was on screen, in AppKit coordinates, if it should stay there.
    @discardableResult
    func pin(_ image: CGImage, naturalSize: CGSize? = nil, anchor: CGRect? = nil) -> PinnedImagePanel {
        let screen = Self.screen(for: anchor)
        let scale = screen?.backingScaleFactor ?? 2
        let natural = naturalSize ?? CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        // Only pins that were not placed on their own cascade, so two pictures pinned from the editor never stack exactly.
        let cascade = anchor == nil ? pins.filter { !$0.wasAnchored }.count : 0
        let placement = PinnedImageLayout.initialPlacement(
            naturalSize: natural, anchor: anchor, visibleFrame: visible, cascadeIndex: cascade
        )
        let panel = PinnedImagePanel(
            image: image, naturalSize: natural, frame: placement.frame, scale: placement.scale, wasAnchored: anchor != nil
        )
        panel.onClose = { [weak self, weak panel] in
            guard let self, let panel else { return }
            self.pins.removeAll { $0 === panel }
        }
        pins.append(panel)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            panel.animator().alphaValue = panel.opacity
        }
        AccessibilityAnnouncer.announce(String(localized: "Picture pinned to the screen"))
        return panel
    }

    /// Pins the image of a clipboard item; the picture's own DPI decides its size at 100%.
    func pin(imageData: Data) {
        guard let nsImage = NSImage(data: imageData),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            ToastHUDController.shared.show(message: "This picture cannot be read", icon: "exclamationmark.triangle.fill")
            return
        }
        // An NSImage's size follows the picture's DPI: a 144-dpi screenshot is half its pixel size, as on screen.
        pin(cgImage, naturalSize: nsImage.size.width >= 1 && nsImage.size.height >= 1 ? nsImage.size : nil)
    }

    func closeAll() {
        for pin in pins { pin.closePin(animated: true) }
    }

    private static func screen(for anchor: CGRect?) -> NSScreen? {
        if let anchor {
            let centre = CGPoint(x: anchor.midX, y: anchor.midY)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(centre) }) { return screen }
        }
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
    }
}

/// One pinned picture. Non-activating, so clicking it never takes the front app's place; it still takes keys
/// (Escape, ⌘C, ⌘S, ⌘0, arrows) once clicked.
@MainActor
final class PinnedImagePanel: NSPanel {
    let image: CGImage
    let naturalSize: CGSize
    let wasAnchored: Bool
    private(set) var scale: CGFloat
    private(set) var opacity: CGFloat = 1
    var onClose: (() -> Void)?
    private var isClosing = false

    init(image: CGImage, naturalSize: CGSize, frame: CGRect, scale: CGFloat, wasAnchored: Bool) {
        self.image = image
        self.naturalSize = naturalSize
        self.scale = scale
        self.wasAnchored = wasAnchored
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true  // sets the level itself, so it comes before `level`
        level = .floating
        hidesOnDeactivate = false  // Zenith is almost never the active app
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = PinnedImageView(frame: NSRect(origin: .zero, size: frame.size), image: image)
        view.autoresizingMask = [.width, .height]
        view.panel = self
        contentView = view
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private var pinView: PinnedImageView? { contentView as? PinnedImageView }

    // MARK: Zoom and opacity

    func zoom(to newScale: CGFloat, around focus: CGPoint? = nil) {
        let result = PinnedImageLayout.zoomed(frame: frame, naturalSize: naturalSize, to: newScale, around: focus)
        scale = result.scale
        setFrame(result.frame, display: true)
        pinView?.flashZoom(PinnedImageLayout.percentText(scale))
    }

    func setOpacity(_ value: CGFloat) {
        opacity = value
        alphaValue = value
        pinView?.flashZoom(PinnedImageLayout.percentText(value))
    }

    // MARK: Actions

    func copyPicture() {
        PasteboardMonitor.shared.writeImageToPasteboard(image)
        AudioFeedbackManager.shared.playNewCopySound()
        ToastHUDController.shared.show(message: "Copied to Clipboard!", icon: "checkmark.circle.fill")
    }

    func savePicture() {
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.png]
        savePanel.canCreateDirectories = true
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        savePanel.nameFieldStringValue = "Pinned \(formatter.string(from: Date())).png"
        NSApp.activate(ignoringOtherApps: true)
        guard savePanel.runModal() == .OK, let url = savePanel.url else { return }
        guard let data = ImageExportService.shared.exportToPNG(image: image) else {
            ToastHUDController.shared.show(message: "Save Failed: Image encoding failed", icon: "exclamationmark.triangle.fill")
            return
        }
        do {
            try data.write(to: url, options: .atomic)
            ToastHUDController.shared.show(message: "Saved to Disk!", icon: "arrow.down.doc.fill")
        } catch {
            ToastHUDController.shared.show(verbatim: error.localizedDescription, icon: "exclamationmark.triangle.fill")
        }
    }

    /// Opens the picture in the annotation editor; the pin goes, the editor can pin the result again.
    func annotatePicture() {
        let picture = image
        closePin(animated: false)
        AnnotationWindowController.shared.present(image: picture)
    }

    func closePin(animated: Bool) {
        guard !isClosing else { return }
        isClosing = true
        guard animated else { finishClosing(); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.finishClosing() }
        }
    }

    private func finishClosing() {
        orderOut(nil)
        close()
        onClose?()
        onClose = nil
    }

    override func cancelOperation(_ sender: Any?) {
        closePin(animated: true)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command) else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c": copyPicture()
        case "s": savePicture()
        case "w": closePin(animated: true)
        case "0": zoom(to: 1)
        case "=", "+": zoom(to: scale * 1.25)
        case "-": zoom(to: scale / 1.25)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    // MARK: Menu

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        func item(_ title: String, _ action: Selector, _ key: String = "", _ tag: Int = 0) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.tag = tag
            return item
        }
        menu.addItem(item(String(localized: "Copy"), #selector(menuCopy), "c"))
        menu.addItem(item(String(localized: "Save…"), #selector(menuSave), "s"))
        menu.addItem(item(String(localized: "Annotate…"), #selector(menuAnnotate)))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Actual Size"), #selector(menuActualSize), "0"))
        let opacityItem = NSMenuItem(title: String(localized: "Opacity"), action: nil, keyEquivalent: "")
        let opacityMenu = NSMenu()
        for (index, level) in PinnedImageOpacity.levels.enumerated() {
            let entry = item(PinnedImageLayout.percentText(level), #selector(menuOpacity(_:)), "", index)
            entry.state = abs(level - opacity) < 0.01 ? .on : .off
            opacityMenu.addItem(entry)
        }
        opacityItem.submenu = opacityMenu
        menu.addItem(opacityItem)
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Close"), #selector(menuClose)))
        if PinnedImageController.shared.pins.count > 1 {
            menu.addItem(item(String(localized: "Close All Pinned Pictures"), #selector(menuCloseAll)))
        }
        return menu
    }

    @objc private func menuCopy() { copyPicture() }
    @objc private func menuSave() { savePicture() }
    @objc private func menuAnnotate() { annotatePicture() }
    @objc private func menuActualSize() { zoom(to: 1) }
    @objc private func menuOpacity(_ sender: NSMenuItem) {
        guard PinnedImageOpacity.levels.indices.contains(sender.tag) else { return }
        setOpacity(PinnedImageOpacity.levels[sender.tag])
    }
    @objc private func menuClose() { closePin(animated: true) }
    @objc private func menuCloseAll() { PinnedImageController.shared.closeAll() }
}

/// The picture, a close button while the pointer is on it, and the zoom or opacity for a moment after a change.
@MainActor
final class PinnedImageView: NSView {
    weak var panel: PinnedImagePanel?
    private let closeButton: NSButton
    private let badge = NSTextField(labelWithString: "")
    private var hideBadge: DispatchWorkItem?
    private var hoverArea: NSTrackingArea?
    private static let cornerRadius: CGFloat = 8

    init(frame: NSRect, image: CGImage) {
        closeButton = NSButton(
            image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: String(localized: "Close")) ?? NSImage(),
            target: nil, action: nil
        )
        super.init(frame: frame)
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        layer?.minificationFilter = .trilinear
        layer?.cornerRadius = Self.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor

        closeButton.isBordered = false
        closeButton.symbolConfiguration = .init(pointSize: 18, weight: .semibold)
            .applying(.init(paletteColors: [.white, NSColor.black.withAlphaComponent(0.55)]))
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.isHidden = true
        closeButton.setAccessibilityLabel(String(localized: "Close"))
        closeButton.toolTip = String(localized: "Close (Esc)")
        addSubview(closeButton)

        badge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        badge.textColor = .white
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor
        badge.layer?.cornerRadius = 9
        badge.isHidden = true
        addSubview(badge)

        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Pinned picture"))
        toolTip = nil
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        closeButton.frame = NSRect(x: 6, y: bounds.height - 30, width: 24, height: 24)
        let width = max(48, badge.intrinsicContentSize.width + 16)
        badge.frame = NSRect(x: bounds.width - width - 8, y: 8, width: width, height: 18)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { setPointerInside(true) }
    override func mouseExited(with event: NSEvent) { setPointerInside(false) }

    /// The close button shows only while the pointer is on the picture (also for `--render-screenshots`).
    func setPointerInside(_ inside: Bool) { closeButton.isHidden = !inside }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        if event.clickCount >= 2 {
            panel?.closePin(animated: true)
            return
        }
        window?.performDrag(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        panel?.makeMenu()
    }

    override func scrollWheel(with event: NSEvent) {
        guard let panel else { return }
        // A trackpad sends pixels, a wheel sends lines; ten pixels are taken as a line.
        let lines = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 10 : event.scrollingDeltaY
        guard lines != 0 else { return }
        if event.modifierFlags.contains(.option) {
            // One step per gesture would be hard to stop on; a step per notch or every few lines of a swipe.
            opacityScroll += lines
            guard abs(opacityScroll) >= 1 else { return }
            panel.setOpacity(PinnedImageOpacity.step(from: panel.opacity, direction: opacityScroll > 0 ? -1 : 1))
            opacityScroll = 0
            return
        }
        panel.zoom(to: PinnedImageLayout.scale(afterScrolling: lines, from: panel.scale), around: NSEvent.mouseLocation)
    }

    private var opacityScroll: CGFloat = 0

    override func magnify(with event: NSEvent) {
        guard let panel else { return }
        panel.zoom(to: panel.scale * (1 + event.magnification), around: NSEvent.mouseLocation)
    }

    override func keyDown(with event: NSEvent) {
        guard let panel else { return super.keyDown(with: event) }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        var origin = panel.frame.origin
        switch event.keyCode {
        case 123: origin.x -= step  // ←
        case 124: origin.x += step  // →
        case 125: origin.y -= step  // ↓
        case 126: origin.y += step  // ↑
        case 53: panel.closePin(animated: true); return  // Escape
        default: return super.keyDown(with: event)
        }
        panel.setFrameOrigin(origin)
    }

    /// Shows `text` in the corner for a moment (the zoom or the opacity after a change).
    func flashZoom(_ text: String) {
        badge.stringValue = text
        badge.isHidden = false
        needsLayout = true
        hideBadge?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.badge.isHidden = true }
        hideBadge = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    @objc private func closeClicked() {
        panel?.closePin(animated: true)
    }
}
