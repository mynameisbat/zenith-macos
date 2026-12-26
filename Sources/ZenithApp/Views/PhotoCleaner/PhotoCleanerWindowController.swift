import AppKit
import Combine
import SwiftUI
import ZenithCore

@MainActor
final class PhotoCleanerWindowController: NSObject, NSWindowDelegate, ObservableObject {
    static let shared = PhotoCleanerWindowController { .interactive() }
    private let makeModel: @MainActor () -> PhotoCleanerModel

    init(makeModel: @escaping @MainActor () -> PhotoCleanerModel) {
        self.makeModel = makeModel
        super.init()
    }

    private(set) var window: NSWindow?
    private var model: PhotoCleanerModel?
    private var observation: AnyCancellable?
    private var scheduler: Task<Void, Never>?
    private var dismiss: Task<Void, Never>?
    private var noticePanel: NSPanel?
    @Published private(set) var activity: PhotoActivity?

    private func currentModel() -> PhotoCleanerModel {
        if let model { return model }
        let created = makeModel()
        model = created
        observation = created.$phase.combineLatest(created.$progress)
            .map { phase, progress in phase == .scanning ? PhotoActivity(progress) : nil }
            .removeDuplicates()
            .sink { [weak self] in self?.activity = $0 }
        return created
    }

    func startScheduling() {
        guard scheduler == nil else { return }
        scheduler = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkSchedule()
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
            }
        }
    }

    func stopScheduling() {
        scheduler?.cancel()
        scheduler = nil
        hideNotice()
        model?.close()
    }

    private func checkSchedule() async {
        guard model != nil || PhotoAutomation.hasSavedPlan else { return }
        let current = currentModel()
        guard let due = current.automation.next, due <= Date() else { return }
        // Never replace a foreground review, even one with no marks yet.
        guard window == nil || current.phase == .ready else { return }
        let count = await current.runScheduled()
        guard model === current, !Task.isCancelled else { return }
        if count > 0 { notify(count, session: current.session) }
        else if window == nil && !current.busy { current.close() }
    }

    func drop(_ urls: [URL]) {
        show(restoringSchedule: false)
        guard let model, window?.attachedSheet == nil, NSApp.modalWindow == nil else { return }
        Task { await model.scanDropped(urls) }
    }

    private func hideNotice() {
        dismiss?.cancel()
        dismiss = nil
        noticePanel?.orderOut(nil)
        noticePanel = nil
    }

    /// Local, nonactivating and clickable. Nothing is posted to a system or lock-screen history.
    private func notify(_ count: Int, session: UUID) {
        guard let frame = NSScreen.main?.visibleFrame else { return }
        hideNotice()
        let panel = NSPanel(contentRect: NSRect(x: frame.maxX - 356, y: frame.maxY - 100, width: 340, height: 82),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.contentView = NSHostingView(rootView: PhotoScanNotice(count: count) { [weak self] in
            guard let self, let model = self.model, model.session == session else { return }
            self.hideNotice()
            model.openScheduledResults()
            self.show()
        })
        noticePanel = panel
        panel.orderFrontRegardless()
        dismiss = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            self?.hideNotice()
            if self?.window == nil, self?.model?.session == session { self?.model?.close() }
        }
    }

    func show(restoringSchedule: Bool = true) {
        let window = presentationWindow(restoringSchedule: restoringSchedule)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func presentationWindow(restoringSchedule: Bool = true) -> NSWindow {
        if let window { return window }

        let model = currentModel()
        if restoringSchedule, model.sources.isEmpty, model.automation.frequency != .off {
            Task { await model.restoreSchedule() }
        }
        let window = PhotoWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
                                 styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                 backing: .buffered, defer: false)
        window.model = model
        window.title = String(localized: "Clean Photos")
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        let host = NSHostingView(rootView: PhotoCleanerView(model: model))
        host.sizingOptions = []
        window.contentView = host
        window.contentMinSize = NSSize(width: 760, height: 520)
        window.center()
        self.model = model
        self.window = window
        return window
    }

    func windowDidBecomeKey(_ notification: Notification) {
        Task { [weak model] in await model?.refreshAccess() }
    }

    func windowWillClose(_ notification: Notification) {
        hideNotice()
        observation = nil
        activity = nil
        model?.close()
        model = nil
        window = nil
    }

    static func chooseFolders(_ model: PhotoCleanerModel) {
        guard let window = shared.window, window.attachedSheet == nil, !model.busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.beginSheetModal(for: window) { response in
            guard response == .OK else { return }
            let urls = panel.urls
            Task { await model.addFolders(urls) }
        }
    }
}

final class PhotoWindow: NSWindow {
    weak var model: PhotoCleanerModel?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, isKeyWindow, let model, handle(event, model: model) { return }
        super.sendEvent(event)
    }

    func handle(_ event: NSEvent, model: PhotoCleanerModel) -> Bool {
        guard PhotoShortcutScope.accepts(key: event.type == .keyDown, editing: firstResponder is NSText,
                                         modal: attachedSheet != nil || NSApp.modalWindow != nil ||
                                             model.confirmClearCache || model.confirmClearHistory,
                                         busy: model.busy) else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if case .confirmation = model.layer {
            if [36, 76, 53].contains(event.keyCode) { model.back(); return true }
            if event.keyCode == 49 { return true }
            return false
        }
        if flags.isEmpty && event.keyCode == 53 && model.layer != .grid {
            model.back()
            return true
        }
        if model.page.isCatalog, flags.isEmpty, let id = model.focus {
            switch event.keyCode {
            case 49: if model.layer == .preview { model.back() } else { model.openPreview(id) }
            case 123: model.movePhoto(-1)
            case 124: model.movePhoto(1)
            default: return false
            }
            return true
        }
        guard model.reviewingGroups, let id = model.focus,
              [.grid, .compare, .preview].contains(model.layer) else { return false }
        if flags == .command && model.layer == .grid {
            if event.charactersIgnoringModifiers?.lowercased() == "a" { model.smartSelect(); return true }
            if event.keyCode == 51 { model.review(); return true }
        }
        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case 49: if model.layer == .preview { model.back() } else { model.openPreview(id) }
        case 123: model.movePhoto(-1)
        case 124: model.movePhoto(1)
        case 125: model.moveGroup(1)
        case 126: model.moveGroup(-1)
        case 36, 76: model.toggle(id)
        default:
            guard event.charactersIgnoringModifiers?.lowercased() == "k" else { return false }
            model.keep(id)
        }
        return true
    }
}
