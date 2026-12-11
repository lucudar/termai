import ActivityKit
import AVFoundation
import Foundation
import TermCore
import UIKit

/// The Live Activity of the run that is going: the Dynamic Island and the Lock Screen show what the agent is doing.
@MainActor
final class RunActivityController {
    static let shared = RunActivityController()

    var activity: Activity<RunActivityAttributes>?
    var state: RunActivityAttributes.ContentState?
    var lastPush = Date.distantPast
    var pending: Task<Void, Never>?

    /// Ends activities left behind by a run that never finished, e.g. when the app was closed mid-run.
    func endStale() {
        for stale in Activity<RunActivityAttributes>.activities {
            Task { await stale.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func begin(title: String, place: String, planning: Bool) {
        finish(phase: "stopped", detail: "")
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = RunActivityAttributes(title: title.isEmpty ? "TermAI" : String(title.prefix(60)), place: place)
        let first = RunActivityAttributes.ContentState(phase: planning ? "planning" : "working", step: "", detail: "",
                                                       planDone: 0, planTotal: 0, startedAt: Date(), endedAt: nil)
        do {
            activity = try Activity<RunActivityAttributes>.request(
                attributes: attributes, content: ActivityContent(state: first, staleDate: nil), pushType: nil)
            state = first
            lastPush = Date()
        } catch {
            activity = nil
            state = nil
        }
    }

    /// Changes what the activity shows. Updates are spaced out: the system budgets them.
    func update(_ change: (inout RunActivityAttributes.ContentState) -> Void) {
        guard let activity, var next = state else { return }
        change(&next)
        guard next != state else { return }
        state = next
        pending?.cancel()
        let wait = max(0, 0.4 - Date().timeIntervalSince(lastPush))
        pending = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            guard !Task.isCancelled, let self, let latest = self.state else { return }
            self.lastPush = Date()
            await activity.update(ActivityContent(state: latest, staleDate: nil))
        }
    }

    /// Ends the activity with its last state. The Lock Screen keeps the result for a while.
    func finish(phase: String, detail: String) {
        pending?.cancel()
        pending = nil
        guard let activity, var last = state else { return }
        self.activity = nil
        state = nil
        last.phase = phase
        if !detail.isEmpty { last.detail = detail }
        last.endedAt = Date()
        let content = ActivityContent(state: last, staleDate: nil)
        Task { await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(15 * 60))) }
    }
}

/// Keeps a run going while the app is in the background, by playing silence. Without it iOS suspends the
/// app about half a minute after it leaves the screen, and the run waits until the app is opened again.
@MainActor
final class BackgroundKeepAlive {
    static let shared = BackgroundKeepAlive()

    var engine: AVAudioEngine?
    var player: AVAudioPlayerNode?
    var watchdog: Task<Void, Never>?

    func start() {
        // An interruption (a call) stops the engine; start it again.
        if let engine, !engine.isRunning { stop() }
        guard engine == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100) else { return }
            buffer.frameLength = 44_100
            if let samples = buffer.floatChannelData {
                samples[0].update(repeating: 0, count: Int(buffer.frameLength))
            }
            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            try engine.start()
            player.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
            player.play()
            self.engine = engine
            self.player = player
        } catch {
            stop()
            return
        }
        // A safety stop: never play silence for hours because a run got stuck.
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45 * 60 * 1_000_000_000)
            if !Task.isCancelled { self?.stop() }
        }
    }

    func stop() {
        watchdog?.cancel()
        watchdog = nil
        let wasPlaying = engine != nil
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        if wasPlaying {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }
}

@MainActor
extension AppModel {
    /// A run started: show it in the Dynamic Island and keep the app going in the background.
    func beginRunActivity() {
        let prefs = Prefs.shared
        if prefs.keepAlive { BackgroundKeepAlive.shared.start() }
        guard prefs.liveActivity else { return }
        RunActivityController.shared.begin(title: session.title, place: placeName, planning: prefs.phase == .planning)
    }

    /// The activity's line for a tool call: `$ make test`, `edit config.py`.
    func noteRunStep(_ summary: String) {
        guard summary != Plan.toolName else { return }
        var line = summary.replacingOccurrences(of: "\n", with: " ")
        if line.hasPrefix("ssh "), let marker = line.range(of: " $ "), marker.upperBound < line.endIndex {
            line = "$ " + String(line[marker.upperBound...])
        }
        if line.count > 90 { line = String(line.prefix(89)) + "…" }
        RunActivityController.shared.update { $0.detail = line }
    }

    /// The plan's progress and the step it is on.
    func noteRunPlan(_ steps: [PlanStep]) {
        guard !steps.isEmpty else { return }
        let done = steps.filter { $0.status == .completed }.count
        let current = steps.first(where: { $0.status == .inProgress }) ?? steps.first(where: { $0.status == .pending })
        let step = current?.step ?? ""
        RunActivityController.shared.update { state in
            state.planDone = done
            state.planTotal = steps.count
            state.step = step
        }
    }

    func runActivityPhase(_ phase: String) {
        RunActivityController.shared.update { $0.phase = phase }
    }

    /// The run is over: `done`, `failed` or `stopped`.
    func endRunActivity(_ phase: String) {
        BackgroundKeepAlive.shared.stop()
        RunActivityController.shared.finish(phase: phase, detail: "")
    }
}
