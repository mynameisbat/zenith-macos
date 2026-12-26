import CoreGraphics
import Testing
import ZenithCore
import ZenithTestSupport
@testable import ZenithUI

@MainActor
@Suite("Annotation editor view model")
struct AnnotationEditorViewModelTests {
    private func makeModel() throws -> AnnotationEditorViewModel {
        let context = try #require(CGContext(
            data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return AnnotationEditorViewModel(
            baseImage: try #require(context.makeImage()), canvasSize: CGSize(width: 40, height: 40),
            imageScaleFactor: 1, pasteboardService: MockPasteboardService(), soundService: MockSoundService()
        )
    }

    @Test("A drag adds one mark, which undo takes away and redo brings back")
    func drawUndoRedo() throws {
        let model = try makeModel()
        model.selectedTool = .rectangle
        model.handleDragChanged(at: CGPoint(x: 30, y: 30), start: CGPoint(x: 5, y: 5))
        model.handleDragEnded(at: CGPoint(x: 30, y: 30), start: CGPoint(x: 5, y: 5))
        #expect(model.commandStack.canUndo)

        model.undo()
        #expect(!model.commandStack.canUndo)
        #expect(model.commandStack.canRedo)

        model.redo()
        #expect(model.commandStack.canUndo)
    }
}
