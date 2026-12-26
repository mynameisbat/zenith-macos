import AppKit
import SwiftUI
import ZenithCore

/// What the Match White panel shows besides the session: the patch on the displays, the hand sliders, closing.
@MainActor
final class WhiteBalanceMatchUIState: ObservableObject {
    /// The grey every display shows, in sRGB (macOS converts it for each display's profile, as it does for any app).
    enum Patch: Double, CaseIterable, Identifiable {
        case white = 1, light = 0.75, mid = 0.5, dark = 0.25
        var id: Double { rawValue }
        var title: String { "\(Int(rawValue * 100))%" }
    }

    @Published var patch: Patch = .white
    @Published var showsManual = false
    /// Cancel or Done was clicked and the last values are being written (Cancel can take a second or two).
    @Published var isClosing = false
}

/// The panel of Match White: borderless, above the patches, takes the keyboard (Return, Escape) without activating.
private final class WhiteBalancePanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        // `isFloatingPanel` sets the level itself, so it goes first.
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Match White: the same patch fills every display, and a panel on the built-in display asks how the external one
/// looks next to it (`DisplayWhiteBalanceSession`). Done keeps the colours, Cancel puts back what the display had.
@MainActor
final class WhiteBalanceMatchController: ObservableObject {
    static let shared = WhiteBalanceMatchController()

    @Published private(set) var session: DisplayWhiteBalanceSession?
    /// Bumped when a display's saved original changes, so Settings shows or hides "Restore Original".
    @Published private(set) var revision = 0
    let ui = WhiteBalanceMatchUIState()

    private var patchWindows: [NSWindow] = []
    private var panel: WhiteBalancePanel?

    var isRunning: Bool { session != nil }

    func start(displayID: UInt32, service: DisplayBrightnessService = .shared) {
        guard session == nil, let link = service.whiteBalanceLink(for: displayID) else { return }
        let session = DisplayWhiteBalanceSession(link: link)
        self.session = session
        ui.patch = .white
        ui.showsManual = false
        ui.isClosing = false
        showPatches()
        showPanel(session: session, service: service, displayID: displayID)
        Task { await session.load() }
    }

    /// Done (`keep`) or Cancel; the windows go once the last values are written.
    func close(keep: Bool) {
        guard let session, !ui.isClosing else { return }
        ui.isClosing = true
        Task {
            if keep { await session.finish() } else { await session.cancel() }
            tearDown()
        }
    }

    func restoreOriginalInSession() {
        guard let session else { return }
        Task {
            await session.restoreOriginal()
            revision += 1
        }
    }

    /// Settings' "Restore Original", without opening the panel.
    func restoreOriginal(displayID: UInt32, service: DisplayBrightnessService = .shared) {
        guard session == nil, let link = service.whiteBalanceLink(for: displayID) else { return }
        Task {
            await DisplayWhiteBalanceSession.restoreOriginal(using: link)
            revision += 1
            ToastHUDController.shared.show(message: "Display colours put back", icon: "circle.lefthalf.filled")
        }
    }

    // MARK: Windows

    private func showPatches() {
        for screen in NSScreen.screens {
            let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            window.isReleasedWhenClosed = false
            window.ignoresMouseEvents = true
            window.contentView = NSHostingView(rootView: WhiteBalancePatchView(ui: ui))
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            patchWindows.append(window)
        }
    }

    private func showPanel(session: DisplayWhiteBalanceSession, service: DisplayBrightnessService, displayID: UInt32) {
        let panel = WhiteBalancePanel()
        let view = WhiteBalanceMatchView(
            session: session, ui: ui, brightness: service, displayID: displayID,
            onDone: { [weak self] in self?.close(keep: true) },
            onCancel: { [weak self] in self?.close(keep: false) },
            onRestoreOriginal: { [weak self] in self?.restoreOriginalInSession() }
        )
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = [.preferredContentSize]
        panel.contentViewController = hosting
        let size = hosting.view.fittingSize
        // On the built-in display, the reference: the question is asked about the other one.
        let screen = NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDisplayIsBuiltin($0.uint32Value) != 0 } ?? false
        } ?? NSScreen.main ?? NSScreen.screens[0]
        // Anchored at the bottom: the panel grows upwards when "Adjust by Hand" opens.
        panel.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.minY + 48, width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
        self.panel = panel
    }

    private func tearDown() {
        panel?.orderOut(nil)
        panel?.contentViewController = nil
        panel = nil
        for window in patchWindows { window.orderOut(nil) }
        patchWindows = []
        session = nil
        ui.isClosing = false
        revision += 1
    }
}

/// One display's patch: a flat grey from the panel's choice.
private struct WhiteBalancePatchView: View {
    @ObservedObject var ui: WhiteBalanceMatchUIState

    var body: some View {
        Color(.sRGB, white: ui.patch.rawValue, opacity: 1)
            .ignoresSafeArea()
    }
}
