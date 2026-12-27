import AppKit
import SwiftUI
import ZenithCore

/// A borderless floating panel that can take keyboard focus without becoming the main window.
private final class CommandPalettePanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        if modifiers == [.command], event.keyCode == KeyboardNavigationEngine.KeyCodes.keyW {
            CommandPaletteController.shared.hide(restoreFocus: true)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Zenith Command (⌃⌥C by default): type what you want to do, Return does it. Every tool of the island's Tools page, and
/// Settings and Quit, by name or by what it is for.
@MainActor
public final class CommandPaletteController: NSObject, NSWindowDelegate {
    public static let shared = CommandPaletteController()
    public static let panelSize = CGSize(width: 640, height: 420)

    private var panel: CommandPalettePanel?
    private let model: CommandPaletteModel
    private let choice = CommandPaletteDurationChoice()
    private var keyMonitor: Any?
    private var previousApplication: NSRunningApplication?

    private override init() {
        model = CommandPaletteModel(recents: CommandPaletteRecents(defaults: .standard)) { tool in
            // System and Displays are pages of the island: without the island there is nowhere to open them.
            guard tool == .system || tool == .displays else { return true }
            return Self.islandCanShowPages
        }
        super.init()
    }

    /// The island is on and not hidden by a full-screen app, so it can open a page.
    static var islandCanShowPages: Bool {
        let island = ZenithIslandState.shared
        return island.isEnabled && !island.isHiddenForFullscreen
    }

    public var isVisible: Bool { panel?.isVisible ?? false }

    public func toggle() {
        isVisible ? hide(restoreFocus: true) : show()
    }

    public func show() {
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApplication = frontmost
        }
        let panel = self.panel ?? makePanel()
        model.reset()
        choice.cancel()
        // A new root view per showing, so the field takes focus again and nothing of the last visit is left.
        let hosting = NSHostingView(rootView: makeView())
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        panel.setFrame(CommandPalettePlacement.frame(mouseLocation: NSEvent.mouseLocation, size: Self.panelSize), display: true)
        installKeyMonitor()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// `restoreFocus`: bring back the app the user was in (Escape, ⌘W, the shortcut again). Not when focus went
    /// somewhere on its own (the panel lost key because the user clicked elsewhere).
    public func hide(restoreFocus: Bool = false) {
        uninstallKeyMonitor()
        let wasVisible = isVisible
        panel?.orderOut(nil)
        if restoreFocus, wasVisible, let target = previousApplication, !target.isTerminated {
            target.activate()
        }
    }

    public func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    private func makePanel() -> CommandPalettePanel {
        let panel = CommandPalettePanel(contentRect: NSRect(origin: .zero, size: Self.panelSize))
        panel.delegate = self
        self.panel = panel
        return panel
    }

    private func makeView() -> CommandPaletteView {
        CommandPaletteView(
            model: model,
            choice: choice,
            onRun: { [weak self] item in self?.run(item) },
            onChoose: { [weak self] mode in self?.start(keepAwake: mode) },
            onAllTools: { [weak self] in self?.openAllTools() },
            onSettings: { [weak self] in self?.perform(.settings) { ZenithToolActions.run(.settings) } }
        )
    }

    // MARK: Running

    /// Runs the tool. Keep Awake is the exception that asks first (or stops, when it is on); Quit confirms.
    func run(_ item: CommandPaletteItem) {
        let tool = item.tool
        switch tool {
        case .keepAwake:
            if KeepAwakeService.shared.isActive {
                model.noteRun(tool)
                hide(restoreFocus: true)
                KeepAwakeService.shared.stop()
            } else {
                choice.begin()
            }
        case .quit:
            hide()
            confirmQuit()
        default:
            perform(tool) { ZenithToolActions.run(tool) }
        }
    }

    /// The island's Tools page: every tool in groups, and Edit Dock.
    func openAllTools() {
        hide()
        ZenithIslandState.shared.openPage(.tools)
    }

    /// The answer to "for how long?".
    func start(keepAwake mode: KeepAwakeMode) {
        choice.cancel()
        model.noteRun(.keepAwake)
        hide(restoreFocus: true)
        KeepAwakeService.shared.start(mode)
    }

    /// Hides the palette first (a capture must not have it in the picture), then gives the screen back to the app
    /// the user was in and runs the action there. The tools that open Zenith's own Settings window keep Zenith in front.
    private func perform(_ tool: IslandTool, action: @escaping @MainActor () -> Void) {
        model.noteRun(tool)
        let target = previousApplication
        hide()
        guard !tool.opensSettingsWindow, let target, !target.isTerminated else {
            action()
            return
        }
        target.activate()
        Task { @MainActor in
            // The other app needs a moment to come to the front: a capture started at once would still see the palette's fade.
            try? await Task.sleep(nanoseconds: 150_000_000)
            action()
        }
    }

    private func confirmQuit() {
        let confirmed = DestructiveConfirmation.confirm(
            title: "Quit Zenith?",
            message: "Everything Zenith is running stops, including Privacy Shield and Keep Awake.",
            destructiveTitle: "Quit"
        )
        if confirmed { ZenithToolActions.quit() }
    }

    // MARK: Keys

    /// Digits 1 to 9 on the main keys (`⌘1` … `⌘9`), by key code, so a keyboard layout cannot move them.
    private static let digitKeyCodes: [Int: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8]

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible, event.window === self.panel else { return event }
            return self.handle(event) ? nil : event
        }
    }

    /// True when the key was used. While a word is being composed (Vietnamese Telex, Japanese) every key belongs to
    /// the input method: Return would otherwise run a tool instead of committing the word.
    private func handle(_ event: NSEvent) -> Bool {
        if let editor = panel?.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        let code = Int(event.keyCode)

        if modifiers == [.command], let index = Self.digitKeyCodes[code] {
            if choice.isShowing {
                if let mode = choice.choices[safe: index] { start(keepAwake: mode) }
            } else if let item = model.results[safe: index] {
                run(item)
            }
            return true
        }
        if modifiers == [.control] {
            switch code {
            case 45: move(by: 1); return true   // ⌃N
            case 35: move(by: -1); return true  // ⌃P
            default: return false
            }
        }
        guard modifiers.isEmpty else { return false }
        switch code {
        case 125: move(by: 1); return true   // down
        case 126: move(by: -1); return true  // up
        case 36, 76: // Return, Enter
            if choice.isShowing {
                if let mode = choice.selected { start(keepAwake: mode) }
            } else if let item = model.selected {
                run(item)
            }
            return true
        case 53: // Escape: one step back each time
            if choice.isShowing {
                choice.cancel()
            } else if !model.query.isEmpty {
                model.query = ""
            } else {
                hide(restoreFocus: true)
            }
            return true
        default:
            return false
        }
    }

    private func move(by step: Int) {
        if choice.isShowing { choice.move(by: step) } else { model.moveSelection(by: step) }
    }

    private func uninstallKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
