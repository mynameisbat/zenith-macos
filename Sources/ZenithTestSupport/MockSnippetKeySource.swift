import Foundation
import ZenithCore

/// Sends whatever a test tells it to.
@MainActor
public final class MockSnippetKeySource: SnippetKeySource {
    public var allowsStart: Bool
    public private(set) var startCount = 0
    private var handler: (@MainActor (SnippetKeyInput) -> Void)?

    public init(allowsStart: Bool = true) {
        self.allowsStart = allowsStart
    }

    public var isRunning: Bool { handler != nil }

    public func start(_ handler: @escaping @MainActor (SnippetKeyInput) -> Void) -> Bool {
        startCount += 1
        guard allowsStart else { return false }
        self.handler = handler
        return true
    }

    public func stop() {
        handler = nil
    }

    /// Delivers one input, as the tap would.
    public func send(_ input: SnippetKeyInput) {
        handler?(input)
    }

    /// Types each character of `text` as its own key press.
    public func type(_ text: String) {
        for character in text { send(.characters(String(character))) }
    }
}
