import AppKit
import SwiftUI
import CoreGraphics
import ZenithCore

/// Custom NSWindow for the annotation editor with key event dispatching.
public final class AnnotationWindow: NSWindow {
    public weak var eventDelegate: AnnotationWindowEventDelegate?

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { true }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let eventDelegate = eventDelegate, eventDelegate.handleKeyEquivalent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        if let eventDelegate = eventDelegate, eventDelegate.handleKeyDown(event) {
            return
        }
        super.keyDown(with: event)
    }

    public override func cancelOperation(_ sender: Any?) {
        eventDelegate?.handleEscape()
    }
}

/// Delegate protocol handling in-editor keyboard shortcuts.
@MainActor
public protocol AnnotationWindowEventDelegate: AnyObject {
    func handleKeyEquivalent(_ event: NSEvent) -> Bool
    func handleKeyDown(_ event: NSEvent) -> Bool
    func handleEscape()
}

public extension AnnotationWindowEventDelegate {
    func handleKeyDown(_ event: NSEvent) -> Bool { false }
}

/// Opens the post-capture annotation editor. Every picture gets a window of its own: a capture made while another one is
/// being annotated leaves that window, and what was drawn in it, alone.
@MainActor
public final class AnnotationWindowController {
    public static let shared = AnnotationWindowController()

    private var editors: [AnnotationEditorSession] = []

    public init() {}

    public var isVisible: Bool {
        editors.contains { $0.window.isVisible }
    }

    /// Presents the annotation editor for the captured image.
    public func present(
        image: CGImage,
        screen: NSScreen? = nil,
        pasteboardService: PasteboardServiceProtocol = PasteboardMonitor.shared,
        soundService: SoundServiceProtocol? = AudioFeedbackManager.shared,
        exportService: ImageExportServiceProtocol = ImageExportService.shared
    ) {
        let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first
        let geometry = Self.calculateWindowGeometry(for: image, on: targetScreen)

        let viewModel = AnnotationEditorViewModel(
            baseImage: image,
            canvasSize: geometry.canvasSize,
            imageScaleFactor: geometry.scaleFactor,
            pasteboardService: pasteboardService,
            soundService: soundService,
            exportService: exportService
        )
        let frame = EditorWindowGeometryCalculator.cascaded(
            geometry.windowFrame,
            over: editors.map(\.window.frame),
            in: targetScreen?.visibleFrame ?? geometry.windowFrame
        )
        let editor = AnnotationEditorSession(viewModel: viewModel, frame: frame, canvasSize: geometry.canvasSize)
        editor.onClose = { [weak self] closed in
            self?.editors.removeAll { $0 === closed }
        }
        editors.append(editor)
        editor.show()
    }

    // MARK: - Window Geometry Helper

    public struct WindowGeometry: Equatable, Sendable {
        public let windowFrame: NSRect
        public let canvasSize: CGSize
        public let scaleFactor: CGFloat

        public init(windowFrame: NSRect, canvasSize: CGSize, scaleFactor: CGFloat) {
            self.windowFrame = windowFrame
            self.canvasSize = canvasSize
            self.scaleFactor = scaleFactor
        }
    }

    public static func calculateWindowGeometry(for image: CGImage, on screen: NSScreen? = nil) -> WindowGeometry {
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let scale = screen?.backingScaleFactor ?? 2.0
        let geom = EditorWindowGeometryCalculator.calculateForEditor(
            imageWidth: image.width,
            imageHeight: image.height,
            displayVisibleFrame: visibleFrame,
            backingScaleFactor: scale
        )
        return WindowGeometry(
            windowFrame: geom.windowFrame,
            canvasSize: geom.canvasSize,
            scaleFactor: geom.scaleFactor
        )
    }
}

/// One open annotation editor: its window, its picture, and the keys pressed in it.
@MainActor
private final class AnnotationEditorSession: NSObject, NSWindowDelegate, AnnotationWindowEventDelegate {
    let window: AnnotationWindow
    private let viewModel: AnnotationEditorViewModel
    /// Called once the window has closed, whichever way (Copy, Save, Pin, Escape, ⌘W, the red button).
    var onClose: ((AnnotationEditorSession) -> Void)?
    private var isClosing = false

    init(viewModel: AnnotationEditorViewModel, frame: NSRect, canvasSize: CGSize) {
        self.viewModel = viewModel
        window = AnnotationWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()

        viewModel.onDismissRequest = { [weak self] in
            self?.dismiss()
        }

        let hostingView = NSHostingView(rootView: AnnotationEditorView(viewModel: viewModel))
        hostingView.autoresizingMask = [.width, .height]

        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .windowBackgroundColor
        window.hasShadow = true
        window.level = .floating
        window.collectionBehavior = [.fullScreenAuxiliary, .participatesInCycle]
        window.contentView = hostingView
        // Smaller than the toolbar needs would clip it.
        window.contentMinSize = NSSize(
            width: EditorWindowGeometryCalculator.usesCompactToolbar(canvasWidth: canvasSize.width)
                ? EditorWindowGeometryCalculator.compactToolbarWidth : EditorWindowGeometryCalculator.toolbarWidth,
            height: EditorWindowGeometryCalculator.compactMinimumHeight
        )
        window.delegate = self
        window.eventDelegate = self
    }

    func show() {
        window.alphaValue = 0.0
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1.0
        }
    }

    /// Fades out and closes the window.
    func dismiss() {
        guard !isClosing else { return }
        isClosing = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().alphaValue = 0.0
        } completionHandler: { [self] in
            MainActor.assumeIsolated {
                window.close()
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        isClosing = true
        // On the next turn: the window is in the middle of closing, and this object is what keeps it alive.
        DispatchQueue.main.async { [self] in
            onClose?(self)
            onClose = nil
        }
    }

    // MARK: - AnnotationWindowEventDelegate

    func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        guard !isClosing else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers ?? ""

        // Cmd+Q: Quit Application
        if flags == .command && chars.lowercased() == "q" {
            NSApp.terminate(nil)
            return true
        }

        // Cmd+W: Close Editor
        if flags == .command && chars.lowercased() == "w" {
            dismiss()
            return true
        }

        // Cmd+C: Copy & Dismiss
        if flags == .command && chars.lowercased() == "c" {
            viewModel.copyToClipboard()
            return true
        }

        // Cmd+P: Pin to the screen & Dismiss
        if flags == .command && chars.lowercased() == "p" {
            viewModel.pinToScreen()
            return true
        }

        // Cmd+S: Save & Dismiss
        if flags == .command && chars.lowercased() == "s" {
            viewModel.saveToDisk(parentWindow: window)
            return true
        }

        // Cmd+Z: Undo
        if flags == .command && chars.lowercased() == "z" {
            viewModel.undo()
            return true
        }

        // Shift+Cmd+Z: Redo
        if flags == [.command, .shift] && chars.lowercased() == "z" {
            viewModel.redo()
            return true
        }

        return false
    }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard !isClosing else { return false }
        // If inline text editing is active, pass all keystrokes to the text field
        if viewModel.textDraft != nil {
            return false
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // If Command, Control, or Option is pressed, let keyEquivalent / system menu handle it
        if !flags.isDisjoint(with: [.command, .control, .option]) {
            return false
        }
        guard let chars = event.charactersIgnoringModifiers?.lowercased(), !chars.isEmpty else {
            return false
        }

        switch chars {
        case "p":
            viewModel.selectedTool = .pen
            return true
        case "a":
            viewModel.selectedTool = .arrow
            return true
        case "r":
            viewModel.selectedTool = .rectangle
            return true
        case "t":
            viewModel.selectedTool = .text
            return true
        case "b":
            viewModel.selectedTool = .blur
            return true
        case "x":
            viewModel.selectedTool = .redact
            return true
        case "c":
            viewModel.selectedTool = .crop
            return true
        case "1"..."8":
            if let digit = Int(chars), digit >= 1, digit <= PresetColors.all.count {
                viewModel.selectedColor = PresetColors.all[digit - 1]
                return true
            }
        case "[":
            if viewModel.selectedStrokeWidth > 4.0 {
                viewModel.selectedStrokeWidth = 4.0
            } else {
                viewModel.selectedStrokeWidth = 2.0
            }
            return true
        case "]":
            if viewModel.selectedStrokeWidth < 4.0 {
                viewModel.selectedStrokeWidth = 4.0
            } else {
                viewModel.selectedStrokeWidth = 8.0
            }
            return true
        default:
            break
        }

        return false
    }

    func handleEscape() {
        guard !isClosing else { return }
        viewModel.handleEscape()
    }
}
