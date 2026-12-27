import Foundation
import Testing
import ZenithCore
import ZenithTestSupport
@testable import ZenithUI

/// The calendar prompt is for the user who turns the widget on, never for a launch.
@MainActor
@Suite("IslandWidgetsCoordinatorTests")
struct IslandWidgetsCoordinatorTests {
    private final class Rig {
        let settings: IslandWidgetSettings
        let provider = MockUpcomingEventProvider(state: .notDetermined)
        var modelsMade = 0
        private var model: CalendarWidgetModel?

        @MainActor
        init(showCalendar: Bool) throws {
            let defaults = try #require(TestDefaults.make("island-widgets.\(UUID().uuidString)"))
            defaults.set(showCalendar, forKey: IslandWidgetSettings.Keys.showCalendar)
            settings = IslandWidgetSettings(userDefaults: defaults, island: nil)
        }

        @MainActor
        func calendar() -> CalendarWidgetModel {
            if let model { return model }
            modelsMade += 1
            let made = CalendarWidgetModel(provider: provider, island: nil)
            model = made
            return made
        }

        @MainActor
        func coordinator() -> IslandWidgetsCoordinator {
            IslandWidgetsCoordinator(
                settings: settings, calendarModel: self.calendar(),
                timer: FocusTimerService(island: nil, autoTick: false)
            )
        }
    }

    @Test("At launch with the widget off, the calendar is not touched")
    func launchOff() throws {
        let rig = try Rig(showCalendar: false)
        let coordinator = rig.coordinator()
        coordinator.start()
        #expect(rig.modelsMade == 0)
        #expect(rig.provider.requestCount == 0)
    }

    @Test("At launch with the widget on, events are read without asking")
    func launchOn() throws {
        let rig = try Rig(showCalendar: true)
        let coordinator = rig.coordinator()
        coordinator.start()
        defer { rig.calendar().stop() }
        #expect(rig.calendar().isStarted)
        #expect(rig.provider.requestCount == 0)
    }

    @Test("Turning the widget on asks for access; turning it off stops reading")
    func turnedOn() async throws {
        let rig = try Rig(showCalendar: false)
        let coordinator = rig.coordinator()
        coordinator.start()
        defer { rig.calendar().stop() }

        rig.settings.showCalendar = true
        #expect(await waitUntil { rig.provider.requestCount == 1 })
        #expect(await waitUntil { rig.calendar().access == .granted })
        #expect(rig.calendar().isStarted)

        rig.settings.showCalendar = false
        #expect(await waitUntil { !rig.calendar().isStarted })
        #expect(rig.provider.requestCount == 1)
        withExtendedLifetime(coordinator) {}
    }
}
