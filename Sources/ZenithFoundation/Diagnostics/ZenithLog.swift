import Foundation
import os

/// The app's loggers, one per area, all under the bundle identifier. Paths, host names, clipboard text and error
/// descriptions are logged `.private`; codes, counts and sizes `.public`.
package enum ZenithLog {
    package enum Category: String, CaseIterable, Sendable {
        case app, aiAgents, annotation, capture, cleaner, cleaningMode, clipboard, commandHub, displays, homebrew
        case hotKeys, island, keepAwake, nowPlaying, photoCleaner, ports, privacyShield, process, recording
        case security, settings, snippets, sound, telemetry, updates, vision
    }

    private static let loggers: [Category: Logger] = Dictionary(uniqueKeysWithValues: Category.allCases.map {
        ($0, Logger(subsystem: AppConfiguration.bundleIdentifier, category: $0.rawValue))
    })

    package static func logger(_ category: Category) -> Logger {
        loggers[category]!  // every case is in the table
    }
}
