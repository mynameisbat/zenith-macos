import ZenithCore
import ZenithFoundation

/// Creates or removes the menu bar status item as Settings asks, now and whenever that changes.
@MainActor
final class MenuBarIconPresenter {
    private var observer: ObservationSubscription?

    func start(menuBar: MenuBarController, settings: IslandWidgetSettings) {
        apply(menuBar: menuBar, settings: settings)
        observer = .observe({ settings.needsMenuBarIcon }, onChange: { [weak self] _ in
            self?.apply(menuBar: menuBar, settings: settings)
        })
    }

    private func apply(menuBar: MenuBarController, settings: IslandWidgetSettings) {
        if settings.needsMenuBarIcon {
            menuBar.setup()
        } else {
            menuBar.teardown()
        }
    }
}
