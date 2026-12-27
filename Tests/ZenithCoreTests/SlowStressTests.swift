import Foundation
import Testing

extension Trait where Self == ConditionTrait {
    /// A stress or latency test that takes seconds, so an ordinary run leaves it out.
    ///
    ///     ZENITH_STRESS=1 ./scripts/test_each_suite.sh
    static var slowStress: Self {
        .enabled(if: ProcessInfo.processInfo.environment["ZENITH_STRESS"] == "1", "Slow stress test; set ZENITH_STRESS=1")
    }
}
