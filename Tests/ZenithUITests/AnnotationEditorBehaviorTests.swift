import CoreGraphics
import Foundation
import ImageIO
import Testing
import ZenithCore
import ZenithTestSupport
@testable import ZenithUI

@MainActor
@Suite("AnnotationEditorBehaviorTests")
struct AnnotationEditorBehaviorTests {
    private final class Spy {
        var notices: [String] = []
        var dismissals = 0
        var saveURL: URL?
        let pasteboard = MockPasteboardService()
        let sound = MockSoundService()
    }

    /// A 200 × 160 pixel picture shown on a 100 × 80 canvas (a Retina capture).
    private func makeModel(_ spy: Spy) throws -> AnnotationEditorViewModel {
        let context = try #require(CGContext(
            data: nil, width: 200, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let model = AnnotationEditorViewModel(
            baseImage: try #require(context.makeImage()), canvasSize: CGSize(width: 100, height: 80),
            imageScaleFactor: 2, pasteboardService: spy.pasteboard, soundService: spy.sound,
            chooseSaveURL: { _ in spy.saveURL },
            notify: { message, _ in spy.notices.append(String(localized: message)) }
        )
        model.onDismissRequest = { spy.dismissals += 1 }
        return model
    }

    private func drag(_ model: AnnotationEditorViewModel, _ tool: AnnotationTool, from start: CGPoint, to end: CGPoint) {
        model.selectedTool = tool
        model.handleDragChanged(at: end, start: start)
        model.handleDragEnded(at: end, start: start)
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zenith-annotation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func size(ofImageAt url: URL) throws -> (Int, Int, String) {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return (image.width, image.height, try #require(CGImageSourceGetType(source)) as String)
    }

    @Test("A click-sized drag leaves no mark with any shape tool")
    func accidentalDrags() throws {
        let model = try makeModel(Spy())
        for tool in [AnnotationTool.arrow, .rectangle, .blur, .redact, .crop] {
            drag(model, tool, from: CGPoint(x: 10, y: 10), to: CGPoint(x: 12, y: 12))
        }
        #expect(model.commandStack.count == 0)
        #expect(model.committedCropRect == nil)
        #expect(model.activePreviewCommand == nil && model.activeCropRect == nil)
    }

    @Test("Undo and redo walk the marks, and a new mark drops what was undone")
    func undoRedo() throws {
        let model = try makeModel(Spy())
        drag(model, .rectangle, from: .zero, to: CGPoint(x: 30, y: 30))
        drag(model, .arrow, from: .zero, to: CGPoint(x: 40, y: 10))
        model.undo()
        #expect(model.commandStack.count == 1 && model.commandStack.canRedo)
        model.redo()
        #expect(model.commandStack.count == 2)
        model.undo()
        drag(model, .pen, from: .zero, to: CGPoint(x: 20, y: 20))
        #expect(model.commandStack.count == 2)
        #expect(!model.commandStack.canRedo)
    }

    @Test("A crop is taken back with Escape, not by undo, and Escape closes only when nothing is left to cancel")
    func crop() throws {
        let spy = Spy()
        let model = try makeModel(spy)
        drag(model, .rectangle, from: .zero, to: CGPoint(x: 30, y: 30))
        drag(model, .crop, from: CGPoint(x: 60, y: 50), to: CGPoint(x: 10, y: 10))
        #expect(model.committedCropRect == CGRect(x: 10, y: 10, width: 50, height: 40))
        #expect(model.commandStack.count == 1, "a crop is not a mark")

        model.undo()
        #expect(model.committedCropRect != nil)
        model.redo()

        model.handleEscape()
        #expect(model.committedCropRect == nil)
        #expect(model.commandStack.count == 1)
        #expect(spy.dismissals == 0)
        model.handleEscape()
        #expect(spy.dismissals == 1)
    }

    @Test("A text draft is kept when another box is started or it is committed, and dropped when blank or cancelled")
    func textDraft() throws {
        let spy = Spy()
        let model = try makeModel(spy)
        model.selectedTool = .text
        model.handleTap(at: CGPoint(x: 10, y: 10))
        model.textDraft?.text = "first"
        model.handleTap(at: CGPoint(x: 50, y: 50))
        #expect(model.commandStack.count == 1)
        #expect(model.textDraft?.origin == CGPoint(x: 50, y: 50))

        model.textDraft?.text = "   "
        model.commitTextDraft()
        #expect(model.commandStack.count == 1)
        #expect(model.textDraft == nil)

        model.handleTap(at: CGPoint(x: 20, y: 20))
        model.textDraft?.text = "never"
        model.handleEscape()
        #expect(model.textDraft == nil)
        #expect(model.commandStack.count == 1)
        #expect(spy.dismissals == 0)
    }

    @Test("Copying includes the text still being typed and closes the editor")
    func copy() throws {
        let spy = Spy()
        let model = try makeModel(spy)
        model.selectedTool = .text
        model.handleTap(at: CGPoint(x: 10, y: 10))
        model.textDraft?.text = "typed"
        model.copyToClipboard()
        #expect(model.commandStack.count == 1)
        #expect(spy.pasteboard.copiedImages.map(\.width) == [200])
        #expect(spy.dismissals == 1)
    }

    @Test("The saved picture has the crop's size in pixels, in the format of the chosen name", arguments: [
        ("shot.png", "public.png"), ("shot.JPG", "public.jpeg")
    ])
    func savedCrop(name: String, type: String) throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let spy = Spy()
        spy.saveURL = directory.appendingPathComponent(name)
        let model = try makeModel(spy)
        drag(model, .crop, from: CGPoint(x: 10, y: 10), to: CGPoint(x: 60, y: 50))
        model.saveToDisk(parentWindow: nil)

        let saved = try size(ofImageAt: try #require(spy.saveURL))
        #expect(saved == (100, 80, type))
        #expect(spy.dismissals == 1)
        #expect(spy.sound.shutterSoundCount == 1)
    }

    @Test("Cancelling the save panel writes nothing and keeps the editor")
    func saveCancelled() throws {
        let spy = Spy()
        let model = try makeModel(spy)
        model.saveToDisk(parentWindow: nil)
        #expect(spy.dismissals == 0)
        #expect(spy.notices.isEmpty)
    }

    @Test("A save that fails is reported, and the editor stays with its marks")
    func saveFailed() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let spy = Spy()
        spy.saveURL = directory.appendingPathComponent("missing/shot.png")
        let model = try makeModel(spy)
        drag(model, .rectangle, from: .zero, to: CGPoint(x: 30, y: 30))
        model.saveToDisk(parentWindow: nil)

        let prefix = String(localized: "Save Failed: \("")")
        #expect(spy.notices.count == 1)
        #expect(spy.notices.first?.hasPrefix(prefix) == true)
        #expect(spy.dismissals == 0)
        #expect(spy.sound.shutterSoundCount == 0)
        #expect(model.commandStack.count == 1)
    }
}
