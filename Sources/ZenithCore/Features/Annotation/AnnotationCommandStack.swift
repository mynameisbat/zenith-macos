import Foundation
import CoreGraphics
import Observation
import Synchronization

/// Thread-safe reversible command stack managing vector annotation undo/redo history.
/// `@Observable` but not main-actor: a change is stored at once and announced on the main thread. Everything is one
/// history, so every property is tracked through `version`.
@Observable
public final class AnnotationCommandStack: Sendable {
    private struct State {
        var commands: [AnnotationCommand]
        var redoStack: [AnnotationCommand] = []
        var version = 0
    }

    @ObservationIgnored private let state: Mutex<State>

    public let maxCapacity: Int

    // MARK: - Initializer

    public init(maxCapacity: Int = 50, initialCommands: [AnnotationCommand] = []) {
        self.maxCapacity = max(1, maxCapacity)
        self.state = Mutex(State(commands: Array(initialCommands.suffix(max(1, maxCapacity)))))
    }

    // MARK: - Public State (Thread-Safe & Observable)

    public var commands: [AnnotationCommand] { read { $0.commands } }

    public var canUndo: Bool { read { !$0.commands.isEmpty } }

    public var canRedo: Bool { read { !$0.redoStack.isEmpty } }

    public var count: Int { read { $0.commands.count } }

    public var undoCount: Int { read { $0.commands.count } }

    public var redoCount: Int { read { $0.redoStack.count } }

    public var activeCrop: CropAnnotationCommand? {
        read { $0.commands.compactMap { $0 as? CropAnnotationCommand }.last }
    }

    public var version: Int {
        access(keyPath: \.version)
        return state.withLock { $0.version }
    }

    // MARK: - Mutating Actions

    public func push(_ command: AnnotationCommand) {
        state.withLock { state in
            state.commands.append(command)
            state.redoStack.removeAll()

            while state.commands.count > maxCapacity {
                state.commands.removeFirst()
            }
            state.version &+= 1
        }
        notifyChange()
    }

    @discardableResult
    public func undo() -> AnnotationCommand? {
        let undone: AnnotationCommand? = state.withLock { state in
            guard let last = state.commands.popLast() else { return nil }
            state.redoStack.append(last)
            state.version &+= 1
            return last
        }
        if undone != nil { notifyChange() }
        return undone
    }

    @discardableResult
    public func redo() -> AnnotationCommand? {
        let redone: AnnotationCommand? = state.withLock { state in
            guard let next = state.redoStack.popLast() else { return nil }
            state.commands.append(next)
            state.version &+= 1
            return next
        }
        if redone != nil { notifyChange() }
        return redone
    }

    public func replaceTop(_ command: AnnotationCommand) {
        state.withLock { state in
            if !state.commands.isEmpty {
                state.commands[state.commands.count - 1] = command
            } else {
                state.commands.append(command)
            }
            state.version &+= 1
        }
        notifyChange()
    }

    public func clear() {
        state.withLock { state in
            state.commands.removeAll()
            state.redoStack.removeAll()
            state.version &+= 1
        }
        notifyChange()
    }

    // MARK: - Private Helpers

    private func read<T: Sendable>(_ body: (State) -> T) -> T {
        access(keyPath: \.version)
        return state.withLock { body($0) }
    }

    private func notifyChange() {
        if Thread.isMainThread {
            withMutation(keyPath: \.version) {}
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.withMutation(keyPath: \.version) {}
            }
        }
    }
}
