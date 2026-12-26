/// One thing Zenith does when it launches, when it quits, or both. `AppComposition` puts them in order.
@MainActor
package struct LifecycleStep {
    package let name: String
    /// The launch work. A step that only has something to do on quit leaves it out.
    package let start: @MainActor () -> Void
    /// The quit work; nil when there is none.
    package let stop: (@MainActor () -> Void)?

    package init(
        _ name: String,
        start: @escaping @MainActor () -> Void = {},
        stop: (@MainActor () -> Void)? = nil
    ) {
        self.name = name
        self.start = start
        self.stop = stop
    }
}
