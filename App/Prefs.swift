import Foundation
import Observation
import TermCore

/// Where a run is: still planning, or building.
enum RunPhase {
    case planning, building
}

/// Switches added in 0.9. They live in UserDefaults, so the saved settings file keeps its shape.
/// Screenshot mode starts from the defaults and saves nothing.
@MainActor
@Observable
final class Prefs {
    static let shared = Prefs()

    /// Plan first: every request starts in plan mode.
    private(set) var planMode = false
    /// After planning, the agent switches to building by itself.
    private(set) var autoBuild = true
    /// A full context is compacted without being asked.
    private(set) var autoCompact = true
    /// The run shows in the Dynamic Island and on the Lock Screen.
    private(set) var liveActivity = true
    /// A run keeps going while the app is in the background.
    private(set) var keepAlive = true
    /// The phase of the run that is going, if any.
    var phase: RunPhase?
    /// The gate of the run that is going. The mode chip flips it.
    @ObservationIgnored var gate: PlanGate?
    let persistent: Bool

    enum Key {
        static let planMode = "agent.planMode"
        static let autoBuild = "agent.autoBuild"
        static let autoCompact = "agent.autoCompact"
        static let liveActivity = "run.liveActivity"
        static let keepAlive = "run.keepAlive"
    }

    private init() {
        persistent = !ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("-demo") }
        guard persistent else { return }
        let defaults = UserDefaults.standard
        func saved(_ key: String, _ fallback: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
        }
        planMode = saved(Key.planMode, false)
        autoBuild = saved(Key.autoBuild, true)
        autoCompact = saved(Key.autoCompact, true)
        liveActivity = saved(Key.liveActivity, true)
        keepAlive = saved(Key.keepAlive, true)
    }

    func setPlanMode(_ value: Bool) {
        planMode = value
        save(value, Key.planMode)
        // Mid-run the switch acts at once: Build opens the tools, Plan closes them again.
        if let gate {
            gate.isPlanning = value
            phase = value ? .planning : .building
        }
    }

    func setAutoBuild(_ value: Bool) {
        autoBuild = value
        save(value, Key.autoBuild)
        gate?.autoBuild = value
    }

    func setAutoCompact(_ value: Bool) {
        autoCompact = value
        save(value, Key.autoCompact)
    }

    func setLiveActivity(_ value: Bool) {
        liveActivity = value
        save(value, Key.liveActivity)
    }

    func setKeepAlive(_ value: Bool) {
        keepAlive = value
        save(value, Key.keepAlive)
    }

    /// A new run: its gate starts in the chosen mode.
    func beginRun() -> PlanGate {
        let gate = PlanGate(planning: planMode, autoBuild: autoBuild)
        self.gate = gate
        phase = planMode ? .planning : .building
        return gate
    }

    func endRun() {
        gate = nil
        phase = nil
    }

    func save(_ value: Bool, _ key: String) {
        if persistent { UserDefaults.standard.set(value, forKey: key) }
    }
}
