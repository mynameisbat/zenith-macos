import Testing
import Foundation
import AppKit
@testable import ZenithCore

@MainActor
@Suite struct CommandPalettePlacementTests {
    private let size = CGSize(width: 640, height: 420)

    @Test("CMD-20: the palette is centred on the screen, in its upper part")
    func centred() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let frame = CommandPalettePlacement.frame(visibleFrame: visible, size: size)
        #expect(frame.size == size)
        #expect(frame.midX == visible.midX)
        // Its top edge is a fifth of the way down.
        #expect(abs(frame.maxY - (visible.maxY - 175)) < 0.5)
        #expect(frame.maxY > visible.midY + size.height / 2 - 1)
    }

    @Test("CMD-21: it follows a visible frame that does not start at the origin (second display, Dock, menu bar)")
    func offsetScreen() {
        let visible = NSRect(x: 1440, y: -200, width: 1920, height: 1055)
        let frame = CommandPalettePlacement.frame(visibleFrame: visible, size: size)
        #expect(visible.contains(frame))
        #expect(frame.midX == visible.midX)
    }

    @Test("CMD-22: a narrow or short screen narrows or raises it, never off the screen")
    func smallScreen() {
        let narrow = NSRect(x: 0, y: 0, width: 500, height: 700)
        let a = CommandPalettePlacement.frame(visibleFrame: narrow, size: size)
        #expect(narrow.contains(a))
        #expect(a.width == 500 - 2 * CommandPalettePlacement.sideMargin)
        let short = NSRect(x: 0, y: 0, width: 1280, height: 440)
        let b = CommandPalettePlacement.frame(visibleFrame: short, size: size)
        #expect(short.contains(b))
        let tiny = NSRect(x: 0, y: 0, width: 800, height: 300)
        #expect(tiny.contains(CommandPalettePlacement.frame(visibleFrame: tiny, size: size)))
    }

    @Test("CMD-23: an empty visible frame falls back to a 1920 x 1080 screen")
    func emptyFrame() {
        let frame = CommandPalettePlacement.frame(visibleFrame: .zero, size: size)
        #expect(frame.midX == 960)
        #expect(frame.maxY < 1080)
    }

    @Test("CMD-24: the duration choice lists the quick choices, wraps, and cancels back to the list")
    func durationChoice() {
        let choice = CommandPaletteDurationChoice()
        #expect(choice.choices == KeepAwakeMode.quickChoices)
        #expect(!choice.isShowing)
        choice.begin()
        #expect(choice.isShowing && choice.selected == .duration(15 * 60))
        choice.move(by: -1)
        #expect(choice.selected == .indefinite)
        choice.move(by: 1)
        #expect(choice.selectedIndex == 0)
        choice.select(2)
        #expect(choice.selected == .duration(2 * 3_600))
        choice.select(99)
        #expect(choice.selectedIndex == 2)
        choice.cancel()
        #expect(!choice.isShowing && choice.selectedIndex == 0)
    }
}
