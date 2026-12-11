import ActivityKit
import SwiftUI
import WidgetKit

@main
struct TermAIWidgets: WidgetBundle {
    var body: some Widget {
        RunLiveActivity()
    }
}

/// The agent's run on the Lock Screen and in the Dynamic Island.
struct RunLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RunActivityAttributes.self) { context in
            RunLockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Color.black.opacity(0.8))
                .activitySystemActionForegroundColor(Color.white)
        } dynamicIsland: { context in
            let look = RunLook(state: context.state)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: look.symbol)
                        .font(.title2)
                        .foregroundStyle(look.color)
                        .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RunClock(state: context.state)
                        .font(.title3)
                        .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(look.title)
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    RunDetail(attributes: context.attributes, state: context.state)
                        .padding(.horizontal, 6)
                }
            } compactLeading: {
                Image(systemName: look.symbol).foregroundStyle(look.color)
            } compactTrailing: {
                RunCompact(state: context.state)
            } minimal: {
                Image(systemName: look.symbol).foregroundStyle(look.color)
            }
            .keylineTint(look.color)
        }
    }
}

/// How a phase looks: its symbol, colour and words.
struct RunLook {
    let state: RunActivityAttributes.ContentState

    var symbol: String {
        switch state.phase {
        case "planning": return "list.bullet.clipboard"
        case "approval": return "hand.raised.fill"
        case "done": return "checkmark.circle.fill"
        case "failed": return "xmark.octagon.fill"
        case "stopped": return "stop.circle.fill"
        default: return "hammer.fill"
        }
    }

    var color: Color {
        switch state.phase {
        case "approval": return .orange
        case "done": return .green
        case "failed": return .red
        case "stopped": return .gray
        default: return Color(red: 0.42, green: 0.84, blue: 0.96)
        }
    }

    var title: String {
        switch state.phase {
        case "planning": return "Planning"
        case "approval": return "Needs your approval"
        case "done": return "Done"
        case "failed": return "Failed"
        case "stopped": return "Stopped"
        default: return "Working"
        }
    }
}

/// Counts up while the run goes, and shows how long it took once it is over.
struct RunClock: View {
    let state: RunActivityAttributes.ContentState

    var body: some View {
        if let ended = state.endedAt {
            Text(Self.duration(ended.timeIntervalSince(state.startedAt)))
                .monospacedDigit()
        } else {
            Text(state.startedAt, style: .timer)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 56)
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total >= 3_600 {
            return String(format: "%d:%02d:%02d", total / 3_600, total / 60 % 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The narrow right side of the island: a waiting approval, the plan's progress, or the clock.
struct RunCompact: View {
    let state: RunActivityAttributes.ContentState

    var body: some View {
        if state.phase == "approval" {
            Text("Allow?")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.orange)
        } else if state.planTotal > 0, state.endedAt == nil {
            Text("\(state.planDone)/\(state.planTotal)")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
        } else {
            RunClock(state: state)
                .font(.caption.weight(.semibold))
        }
    }
}

/// The step, the latest action, the plan's progress and where it runs.
struct RunDetail: View {
    let attributes: RunActivityAttributes
    let state: RunActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !state.step.isEmpty {
                Text(state.step)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
            }
            if !state.detail.isEmpty {
                Text(state.detail)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if state.planTotal > 0 {
                ProgressView(value: Double(min(state.planDone, state.planTotal)), total: Double(state.planTotal))
                    .tint(RunLook(state: state).color)
            }
            Text(attributes.place + " · " + attributes.title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct RunLockScreenView: View {
    let attributes: RunActivityAttributes
    let state: RunActivityAttributes.ContentState

    var body: some View {
        let look = RunLook(state: state)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: look.symbol).foregroundStyle(look.color)
                Text(look.title).font(.headline)
                Spacer(minLength: 8)
                RunClock(state: state).font(.subheadline)
            }
            RunDetail(attributes: attributes, state: state)
        }
        .foregroundStyle(Color.white)
        .padding(14)
    }
}
