import Foundation
import Synchronization

package enum ErrorPresentation: Sendable {
    case logOnly
    /// The user is waiting for the result: show the message.
    case notice
}

package struct ErrorReport: Sendable, Equatable {
    package let category: ZenithLog.Category
    package let code: String
    /// What was being done, in English, for the log. Not shown and free of user data.
    package let operation: String
    package let message: String
    package let privateDetail: String?
    package let presentation: ErrorPresentation

    package init(
        category: ZenithLog.Category,
        code: String,
        operation: String,
        message: String,
        privateDetail: String? = nil,
        presentation: ErrorPresentation = .logOnly
    ) {
        self.category = category
        self.code = code
        self.operation = operation
        self.message = message
        self.privateDetail = privateDetail
        self.presentation = presentation
    }
}

/// Where a failure goes when it is not returned or thrown further.
package protocol ErrorReporting: Sendable {
    /// `category` applies to errors that do not name their own (`ZenithError` does).
    func report(_ error: any Error, operation: String, category: ZenithLog.Category, presentation: ErrorPresentation)
}

package final class ErrorReporter: ErrorReporting {
    package enum LogLevel: Sendable {
        case error
        /// A cancellation: something the user or the app asked for.
        case debug
    }

    package typealias LogSink = @Sendable (ErrorReport, LogLevel) -> Void
    package typealias Presenter = @MainActor @Sendable (ErrorReport) -> Void

    package static let shared = ErrorReporter()

    private let log: LogSink
    private let presenter = Mutex<Presenter?>(nil)

    package init(log: @escaping LogSink = ErrorReporter.writeToLog) {
        self.log = log
    }

    /// Sets who shows notices. Only the first call counts; returns false for a later one.
    @discardableResult
    package func setPresenter(_ presenter: @escaping Presenter) -> Bool {
        self.presenter.withLock { current in
            guard current == nil else { return false }
            current = presenter
            return true
        }
    }

    package func report(
        _ error: any Error,
        operation: String,
        category: ZenithLog.Category,
        presentation: ErrorPresentation
    ) {
        let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
        let shown: ErrorPresentation = cancelled ? .logOnly : presentation
        let report: ErrorReport
        if let error = error as? any ZenithError {
            report = ErrorReport(
                category: error.category, code: error.code, operation: operation,
                message: error.errorDescription ?? error.localizedDescription,
                privateDetail: error.privateDetail, presentation: shown
            )
        } else {
            let system = error as NSError
            report = ErrorReport(
                category: category, code: "\(system.domain).\(system.code)", operation: operation,
                message: error.localizedDescription, privateDetail: error.localizedDescription, presentation: shown
            )
        }
        log(report, cancelled ? .debug : .error)
        guard report.presentation == .notice, let presenter = presenter.withLock({ $0 }) else { return }
        Task { @MainActor in presenter(report) }
    }

    package static let writeToLog: LogSink = { report, level in
        let logger = ZenithLog.logger(report.category)
        logger.log(
            level: level == .debug ? .debug : .error,
            "\(report.operation, privacy: .public) [\(report.code, privacy: .public)] \(report.privateDetail ?? "", privacy: .private)"
        )
    }
}
