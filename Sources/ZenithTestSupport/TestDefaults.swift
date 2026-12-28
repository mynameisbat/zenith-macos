import Foundation
import Synchronization

/// Throwaway `UserDefaults` suites for tests.
///
/// `UserDefaults(suiteName:)` writes `~/Library/Preferences/<suite>.plist` for the machine running the tests, and the
/// tests used a fresh UUID suite each time and never removed it: tens of thousands of files piled up there. Suites
/// made here are all named `zenith.tests.*`, which `scripts/test_each_suite.sh` deletes after each suite. (Cleaning up
/// inside the process does not work: `removePersistentDomain` only empties the plist, and `cfprefsd` writes pending
/// changes back after the process is gone.)
package enum TestDefaults {
    private struct Registry {
        var names: Set<String> = []
        var hookInstalled = false
    }

    private static let registry = Mutex(Registry())

    package static let prefix = "zenith.tests."

    /// Same as `UserDefaults(suiteName:)`, with the name prefixed so the file it creates can be recognised.
    package static func make(_ requestedName: String) -> UserDefaults? {
        let suiteName = requestedName.hasPrefix(prefix) ? requestedName : prefix + requestedName
        guard let defaults = UserDefaults(suiteName: suiteName) else { return nil }
        let installsHook = registry.withLock {
            // A run that crashed never reached the hook below, so its values are still there: empty the suite the
            // first time this process asks for it.
            if $0.names.insert(suiteName).inserted {
                UserDefaults.standard.removePersistentDomain(forName: suiteName)
            }
            defer { $0.hookInstalled = true }
            return !$0.hookInstalled
        }
        if installsHook { atexit { TestDefaults.removeAll() } }
        return defaults
    }

    fileprivate static func removeAll() {
        let names = registry.withLock { $0.names }
        let preferences = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Preferences", isDirectory: true)
        for name in names {
            UserDefaults.standard.removePersistentDomain(forName: name)
            // Only files this helper named: "<suite>.plist" for a suite it created.
            if let preferences {
                try? FileManager.default.removeItem(at: preferences.appendingPathComponent("\(name).plist"))
            }
        }
    }
}
