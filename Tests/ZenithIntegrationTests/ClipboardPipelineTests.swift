import AppKit
import Testing
@testable import ZenithCore
import ZenithTestSupport

/// A private pasteboard through the real monitor, store, privacy settings and history view model.
@MainActor
@Suite("ClipboardPipelineTests")
struct ClipboardPipelineTests {
    private final class Rig {
        let pasteboard = NSPasteboard.withUniqueName()
        let app = MockFrontmostApplicationProvider(bundleIdentifier: "com.example.editor")
        let sound = MockSoundService()
        let monitor: PasteboardMonitor
        let privacy: ClipboardPrivacySettings
        let settings: SettingsStore
        let store: ClipboardStore
        let model: ClipboardHistoryViewModel

        /// The long polling interval leaves the polling to `copy`, so a test says when the monitor looks.
        @MainActor
        init(pollingInterval: TimeInterval = 3_600) throws {
            let defaults = try #require(TestDefaults.make("clipboard-pipeline.\(UUID().uuidString)"))
            monitor = PasteboardMonitor(pasteboard: pasteboard, pollingInterval: pollingInterval, frontmostApplication: app)
            privacy = ClipboardPrivacySettings(userDefaults: defaults, monitor: monitor)
            settings = SettingsStore(userDefaults: defaults)
            store = ClipboardStore(pasteboardService: monitor, settingsStore: settings)
            store.soundService = sound
            store.startMonitoring()
            model = ClipboardHistoryViewModel(store: store, pasteboardService: monitor)
        }

        deinit {
            monitor.stopMonitoring()
            pasteboard.releaseGlobally()
        }

        @MainActor
        func copy(_ text: String, markedWith marker: String? = nil) {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            if let marker { pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType(marker)) }
            monitor.checkForChanges()
        }

        @MainActor
        var shown: [String] {
            model.items.map { item in
                switch item.payload {
                case .plainText(let text): text
                case .richText(_, let plain): "rich:\(plain)"
                case .image: "image"
                }
            }
        }

        /// Copies and waits until the list shows it first. Copies are processed in order, so once it does,
        /// everything copied before has been dealt with.
        @MainActor
        func copyAndWait(_ text: String) async -> Bool {
            copy(text)
            return await waitUntil { self.shown.first == text }
        }
    }

    @Test("A copy appears in the list, found by the monitor's own polling")
    func copyAppears() async throws {
        let rig = try Rig(pollingInterval: 0.05)
        rig.pasteboard.clearContents()
        rig.pasteboard.setString("hello", forType: .string)
        #expect(await waitUntil { rig.shown == ["hello"] })
        #expect(rig.sound.newCopySoundCount == 1)
    }

    @Test("A password marked as concealed, and a copy from an ignored app, never reach the list")
    func privateCopies() async throws {
        let rig = try Rig()
        rig.copy("hunter2", markedWith: "org.nspasteboard.ConcealedType")
        rig.app.bundleIdentifier = "com.bitwarden.desktop"
        rig.copy("from the password manager")
        rig.app.bundleIdentifier = "com.example.editor"
        #expect(await rig.copyAndWait("ordinary"))
        #expect(rig.shown == ["ordinary"])
        #expect(rig.sound.newCopySoundCount == 1)
    }

    @Test("Pasting from the history is not taken for a new copy")
    func ownWrite() async throws {
        let rig = try Rig()
        let rtf = try #require(NSAttributedString(string: "styled").rtf(from: NSRange(location: 0, length: 6)))
        rig.pasteboard.clearContents()
        rig.pasteboard.setData(rtf, forType: .rtf)
        rig.pasteboard.setString("styled", forType: .string)
        rig.monitor.checkForChanges()
        #expect(await waitUntil { rig.shown == ["rich:styled"] })

        // As plain text the pasteboard holds something the history does not: only the monitor knowing its own
        // write keeps it from being added.
        rig.model.selectItem(rig.model.items[0], variant: .plainText)
        #expect(rig.pasteboard.string(forType: .string) == "styled")
        #expect(rig.pasteboard.data(forType: .rtf) == nil)
        rig.monitor.checkForChanges()
        #expect(await rig.copyAndWait("next"))
        #expect(rig.shown == ["next", "rich:styled"])
        #expect(rig.sound.newCopySoundCount == 2)
    }

    @Test("A tracking link is cleaned, both in the list and on the pasteboard, and listed once")
    func cleansLink() async throws {
        let rig = try Rig()
        rig.privacy.cleanLinksOnCopy = true
        rig.copy("https://example.com/page?utm_source=mail&id=7")
        #expect(await waitUntil { !rig.shown.isEmpty })
        #expect(rig.pasteboard.string(forType: .string) == "https://example.com/page?id=7")
        rig.monitor.checkForChanges()
        #expect(await rig.copyAndWait("after"))
        #expect(rig.shown == ["after", "https://example.com/page?id=7"])
    }

    @Test("A full history drops the oldest copies but keeps the pinned one; clearing keeps it until asked for all")
    func capacityAndClearing() async throws {
        let rig = try Rig()
        rig.settings.historyLimit = 5
        #expect(await rig.copyAndWait("keep me"))
        rig.model.togglePinSelectedItem()
        for number in 1...8 {
            #expect(await rig.copyAndWait("copy \(number)"))
        }
        #expect(rig.shown == ["copy 8", "copy 7", "copy 6", "copy 5", "keep me"])

        rig.model.clearHistory()
        #expect(rig.shown == ["keep me"])
        rig.model.clearHistory(includePinned: true)
        #expect(rig.shown.isEmpty && rig.store.items.isEmpty)
    }
}
