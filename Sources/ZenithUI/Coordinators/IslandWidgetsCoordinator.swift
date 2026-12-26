import AppKit
import ZenithCore
import ZenithFoundation

/// Connects the island widgets to their settings: starts the calendar model while the Calendar widget is on (asking
/// for access only when the user turns it on, never at launch) and plays a sound when a timer ends.
@MainActor
final class IslandWidgetsCoordinator {
    static let shared = IslandWidgetsCoordinator()

    private var calendarSubscription: ObservationSubscription?
    private var isStarted = false

    private let settings: IslandWidgetSettings
    /// Made only when the widget is used: not before the Calendar widget is on.
    private let calendarModel: () -> CalendarWidgetModel
    private let timer: FocusTimerService

    init(
        settings: IslandWidgetSettings = .shared,
        calendarModel: @autoclosure @escaping () -> CalendarWidgetModel = .shared,
        timer: FocusTimerService = .shared
    ) {
        self.settings = settings
        self.calendarModel = calendarModel
        self.timer = timer
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true

        let settings = settings
        let calendarModel = calendarModel

        timer.onFinish = { _ in
            let store = SettingsStore.shared
            guard store.soundEffectsEnabled, let sound = NSSound(named: "Glass") else { return }
            sound.volume = store.soundVolume
            sound.play()
        }

        // At launch: show the next event if the widget is on, without prompting.
        if settings.showCalendar {
            calendarModel().start()
        }

        // Later changes come from the Settings switch, so asking is expected then.
        calendarSubscription = .observe({ settings.showCalendar }, onChange: { isOn in
            let model = calendarModel()
            if isOn {
                model.start()
                if model.access == .notDetermined {
                    Task { await model.requestAccess() }
                }
            } else {
                model.stop()
            }
        })
    }
}
