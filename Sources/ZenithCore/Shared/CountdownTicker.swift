import Foundation

/// Drives a countdown that shows seconds: once a second while someone can see the screen, and once at its end while
/// nobody can.
@MainActor
final class CountdownTicker {
    private struct Countdown {
        let remaining: @MainActor () -> TimeInterval?
        let tick: @MainActor () -> Void
    }

    private let sleep: @MainActor (Duration) async -> Void
    private var countdown: Countdown?
    private var task: Task<Void, Never>?
    private var isSystemVisible = true

    /// - Parameter sleep: waits that long. The clock goes on while the Mac sleeps, so a countdown that ran out meanwhile
    ///   ends as soon as it wakes.
    init(sleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0, clock: .continuous) }) {
        self.sleep = sleep
    }

    var isRunning: Bool { task != nil }

    /// Replaces a countdown started before.
    func start(remaining: @escaping @MainActor () -> TimeInterval?, tick: @escaping @MainActor () -> Void) {
        countdown = Countdown(remaining: remaining, tick: tick)
        run()
    }

    func stop() {
        task?.cancel()
        task = nil
        countdown = nil
    }

    /// Becoming visible brings the countdown up to date at once.
    func setSystemVisible(_ isVisible: Bool) {
        guard isVisible != isSystemVisible else { return }
        isSystemVisible = isVisible
        if isVisible { countdown?.tick() }
        if countdown != nil { run() }
    }

    private func run() {
        task?.cancel()
        task = Task { [weak self, sleep] in
            while !Task.isCancelled {
                guard let wait = self?.nextWait else { return }
                await sleep(wait)
                guard let self, !Task.isCancelled else { return }
                self.countdown?.tick()
            }
        }
    }

    private var nextWait: Duration {
        .seconds(isSystemVisible ? 1 : max(1, countdown?.remaining() ?? 1))
    }
}
