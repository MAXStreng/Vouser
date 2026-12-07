import ActivityKit
import SwiftUI
import WidgetKit

@main
struct VouserCountdownWidget: Widget {
    private let accent = Color(red: 0.28, green: 0.31, blue: 0.75)
    private let islandAccent = Color(red: 0.79, green: 0.83, blue: 1)
    private let islandSuccess = Color(red: 0.48, green: 0.91, blue: 0.65)
    private let ink = Color(red: 0.11, green: 0.13, blue: 0.23)
    private let background = Color(red: 0.96, green: 0.96, blue: 1)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripCountdownAttributes.self) { context in
            lockScreen(context)
                .activityBackgroundTint(background)
                .activitySystemActionForegroundColor(accent)
                .widgetURL(context.attributes.detailURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    status(context, color: islandAccent)
                        .padding(.leading, 5)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    plannedTime(context)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(islandAccent)
                        .padding(.trailing, 5)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            details(context, titleColor: .white, routeColor: .white.opacity(0.72))
                            Spacer(minLength: 0)
                            countdown(context, compact: false)
                                .foregroundStyle(.white)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            details(context, titleColor: .white, routeColor: .white.opacity(0.72))
                            countdown(context, compact: false)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                    .frame(minHeight: 54)
                    .padding(.horizontal, 9)
                    .padding(.top, 3)
                    .padding(.bottom, 5)
                }
            } compactLeading: {
                Image(systemName: context.state.icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(islandAccent)
                    .accessibilityLabel(context.state.isTransport ? "交通出发" : "行程开始")
            } compactTrailing: {
                countdown(context, compact: true)
                    .foregroundStyle(islandAccent)
            } minimal: {
                Image(systemName: context.isStale ? "checkmark" : context.state.icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(context.isStale ? islandSuccess : islandAccent)
                    .accessibilityLabel(statusText(context))
            }
            .widgetURL(context.attributes.detailURL)
            .keylineTint(islandAccent)
        }
    }

    private func lockScreen(_ context: ActivityViewContext<TripCountdownAttributes>) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                status(context, color: accent)
                Spacer()
                plannedTime(context)
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(accent)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    details(context, titleColor: ink, routeColor: ink.opacity(0.67))
                    Spacer(minLength: 0)
                    countdown(context, compact: false)
                        .foregroundStyle(ink)
                }
                VStack(alignment: .leading, spacing: 7) {
                    details(context, titleColor: ink, routeColor: ink.opacity(0.67))
                    countdown(context, compact: false)
                        .foregroundStyle(ink)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 17)
        .padding(.vertical, 13)
    }

    private func statusText(_ context: ActivityViewContext<TripCountdownAttributes>) -> String {
        if context.isStale { return context.state.isTransport ? "已到出发时间" : "已到开始时间" }
        return context.state.isTransport ? "即将出发" : "即将开始"
    }

    private func status(_ context: ActivityViewContext<TripCountdownAttributes>, color: Color) -> some View {
        Label(statusText(context), systemImage: context.state.icon)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.78)
    }

    private func plannedTime(_ context: ActivityViewContext<TripCountdownAttributes>) -> some View {
        let time = context.state.timeLabel.split(separator: " ", maxSplits: 1).first.map(String.init)
            ?? context.state.timeLabel
        return Text(time)
            .monospacedDigit()
            .lineLimit(1)
            .accessibilityLabel("计划时刻 \(time)")
    }

    private func details(_ context: ActivityViewContext<TripCountdownAttributes>,
                         titleColor: Color, routeColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(context.state.title)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(titleColor)
                .lineLimit(2)
                .privacySensitive()
            if !context.state.subtitle.isEmpty {
                Text(context.state.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(routeColor)
                    .lineLimit(1)
                    .privacySensitive()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func countdown(_ context: ActivityViewContext<TripCountdownAttributes>,
                                        compact: Bool) -> some View {
        let size: CGFloat = compact ? 14 : 32
        let width: CGFloat = compact ? 52 : 108
        let label = context.state.isTransport ? "距离出发" : "距离开始"

        Group {
            if context.isStale {
                Text(compact ? "到时" : "现在").accessibilityLabel(statusText(context))
            } else {
                Text(timerInterval: context.state.windowStart...context.state.eventTime,
                     countsDown: true, showsHours: true)
                    .accessibilityLabel(label)
            }
        }
        .font(.system(size: size, weight: .bold, design: .rounded))
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .lineLimit(1)
        .minimumScaleFactor(compact ? 0.64 : 0.73)
        .frame(width: width, alignment: .trailing)
        .layoutPriority(1)
    }
}
