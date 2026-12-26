import Foundation

/// An error a feature throws: a localized message for the user (`errorDescription`), a stable code and a private
/// detail for the log.
package protocol ZenithError: LocalizedError, Sendable {
    var category: ZenithLog.Category { get }
    /// Stable, lower-case and dotted ("proxy.port_in_use"). Never localized.
    var code: String { get }
    /// Paths, host names and the like: logged as private, never shown.
    var privateDetail: String? { get }
}

extension ZenithError {
    package var privateDetail: String? { nil }
}
