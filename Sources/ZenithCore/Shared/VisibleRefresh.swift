import Foundation

/// A refresh loop for a page that is on screen: at once, then every `interval`, and not at all while nobody can see it.
/// Cancelling the task ends it.
@MainActor
public func refreshWhileVisible(_ isVisible: Bool, every interval: Duration, _ refresh: @MainActor () -> Void) async {
    guard isVisible else { return }
    while !Task.isCancelled {
        refresh()
        try? await Task.sleep(for: interval)
    }
}
