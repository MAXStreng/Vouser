import ActivityKit
import SwiftUI
import WidgetKit

@main
struct VouserCountdownWidget: Widget {
    private let mint = Color(red: 0.64, green: 0.97, blue: 0.85)
    private let background = Color(red: 0.08, green: 0.15, blue: 0.17)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripCountdownAttributes.self) { context in
            HStack(spacing: 13) {
                Image(systemName: context.state.icon)
                    .font(.title2.weight(.semibold)).foregroundStyle(mint)
                    .frame(width: 42, height: 42)
                    .background(mint.opacity(0.14), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.isStale ? "已到时间" : context.state.isTransport ? "即将出发" : "下一项安排")
                        .font(.caption.weight(.medium)).foregroundStyle(mint)
                    Text(context.state.title).font(.headline).lineLimit(1).privacySensitive()
                    if !context.state.subtitle.isEmpty {
                        Text(context.state.subtitle).font(.caption).lineLimit(1).privacySensitive()
                    }
                }
                Spacer(minLength: 3)
                VStack(alignment: .trailing, spacing: 4) {
                    countdown(context, compact: false)
                    Text(context.state.timeLabel).font(.caption2).foregroundStyle(mint)
                        .lineLimit(1)
                }
            }
            .padding(15)
            .foregroundStyle(.white)
            .activityBackgroundTint(background)
            .activitySystemActionForegroundColor(mint)
            .widgetURL(context.attributes.detailURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.isTransport ? "即将出发" : "下一项", systemImage: context.state.icon)
                        .font(.caption.weight(.semibold)).foregroundStyle(mint).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    countdown(context, compact: false)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(context.state.title).font(.headline).lineLimit(1).privacySensitive()
                            if !context.state.subtitle.isEmpty {
                                Text(context.state.subtitle).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1).privacySensitive()
                            }
                        }
                        Spacer()
                        Text(context.state.timeLabel).font(.caption2).foregroundStyle(mint)
                            .lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.icon).foregroundStyle(mint)
            } compactTrailing: {
                countdown(context, compact: true)
            } minimal: {
                Image(systemName: context.isStale ? "clock.badge.checkmark" : context.state.icon)
                    .foregroundStyle(mint)
            }
            .widgetURL(context.attributes.detailURL)
            .keylineTint(mint)
        }
    }

    @ViewBuilder private func countdown(_ context: ActivityViewContext<TripCountdownAttributes>,
                                        compact: Bool) -> some View {
        if context.isStale {
            Text(compact ? "到时" : "已到时间").font(compact ? .caption2.bold() : .subheadline.weight(.semibold))
        } else {
            Text(timerInterval: context.state.windowStart...context.state.eventTime,
                 countsDown: true, showsHours: true)
                .font(compact ? .caption2.weight(.semibold) : .headline)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(width: compact ? 53 : 72, alignment: .trailing)
                .lineLimit(1).minimumScaleFactor(0.7)
                .accessibilityLabel("距离开始")
        }
    }
}

