import ActivityKit
import Foundation

/// What the Lock Screen and the Dynamic Island show while the agent works. Compiled into the app and into
/// the widget extension, so it must not use app types.
struct RunActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// planning, working, approval, done, failed or stopped
        var phase: String
        /// The plan's current step, when there is a plan.
        var step: String
        /// The latest action: a command, a file.
        var detail: String
        var planDone: Int
        var planTotal: Int
        var startedAt: Date
        /// Set once the run is over, so the clock stops.
        var endedAt: Date?
    }

    /// The chat's topic.
    var title: String
    /// Where it runs: `web1 · app` or `This iPhone`.
    var place: String
}
