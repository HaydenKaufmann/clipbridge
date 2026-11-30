import ActivityKit
import SwiftUI
import WidgetKit

/// A send to the dongle, in the Dynamic Island and on the Lock Screen:
/// "Sending to Work Mac 42%", then "Sent" for a moment.
struct TransferLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: TransferAttributes.self) { context in
      LockScreenView(context: context)
        .padding(16)
        .activityBackgroundTint(Color.black.opacity(0.85))
        .activitySystemActionForegroundColor(.white)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Image(systemName: icon(context.state.phase))
            .foregroundStyle(accent)
            .font(.title2)
        }
        DynamicIslandExpandedRegion(.trailing) {
          Text(percent(context.state))
            .font(.system(.title3, design: .monospaced).weight(.bold))
            .foregroundStyle(accent)
        }
        DynamicIslandExpandedRegion(.bottom) {
          VStack(alignment: .leading, spacing: 6) {
            Text(title(context))
              .font(.system(.subheadline, design: .monospaced))
              .lineLimit(1)
            ProgressView(value: context.state.progress)
              .tint(accent)
          }
        }
      } compactLeading: {
        Image(systemName: icon(context.state.phase)).foregroundStyle(accent)
      } compactTrailing: {
        Text(percent(context.state))
          .font(.system(.caption, design: .monospaced).weight(.bold))
          .foregroundStyle(accent)
      } minimal: {
        Image(systemName: icon(context.state.phase)).foregroundStyle(accent)
      }
    }
  }
}

private let accent = Color(red: 0.73, green: 0.76, blue: 1.0)

private func icon(_ phase: String) -> String {
  switch phase {
  case "sent": return "checkmark.circle.fill"
  case "stopped": return "exclamationmark.circle"
  default: return "arrow.up.circle"
  }
}

private func percent(_ s: TransferAttributes.ContentState) -> String {
  switch s.phase {
  case "sent": return "Sent"
  case "stopped": return "—"
  default: return "\(Int((s.progress * 100).rounded()))%"
  }
}

private func title(_ context: ActivityViewContext<TransferAttributes>) -> String {
  switch context.state.phase {
  case "sent": return "Sent to \(context.attributes.dongle)"
  case "stopped": return "Didn't finish sending"
  default: return "Sending to \(context.attributes.dongle)"
  }
}

private struct LockScreenView: View {
  let context: ActivityViewContext<TransferAttributes>

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: icon(context.state.phase))
        .font(.title)
        .foregroundStyle(accent)
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(title(context))
            .font(.system(.subheadline, design: .monospaced).weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
          Spacer()
          Text(percent(context.state))
            .font(.system(.subheadline, design: .monospaced).weight(.bold))
            .foregroundStyle(accent)
        }
        ProgressView(value: context.state.progress).tint(accent)
      }
    }
  }
}
