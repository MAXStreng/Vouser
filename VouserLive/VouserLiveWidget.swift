import ActivityKit
import SwiftUI
import WidgetKit

@main
struct VouserCountdownWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripCountdownAttributes.self) { context in
            LockScreenLiveCard(context: context)
                .widgetURL(context.attributes.detailURL)
        } dynamicIsland: { context in
            let theme = LiveActivityTheme(id: context.state.themeID)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(theme.islandAccent.opacity(0.20))
                                .frame(width: 30, height: 30)
                            Image(systemName: context.state.icon)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(theme.islandAccent)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            if !context.state.kindLabel.isEmpty {
                                Text(context.state.kindLabel)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.68))
                                    .lineLimit(1)
                            }
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(context.isStale ? theme.success : theme.islandAccent)
                                    .frame(width: 6, height: 6)
                                Text(statusText(context))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(context.isStale ? theme.success : theme.islandAccent)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(cleanTime(context.state.timeLabel))
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        let meta = !context.state.zoneLabel.isEmpty ? context.state.zoneLabel : context.state.tripTitle
                        if !meta.isEmpty {
                            Text(meta)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.68))
                                .lineLimit(1)
                        }
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(context.state.title)
                                    .font(.system(size: 17, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .privacySensitive()
                                if !context.state.subtitle.isEmpty {
                                    Label(context.state.subtitle,
                                          systemImage: context.state.isTransport ? "arrow.triangle.swap" : "mappin.and.ellipse")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.75))
                                        .lineLimit(1)
                                        .privacySensitive()
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            VStack(alignment: .trailing, spacing: 1) {
                                countdownText(context, size: 24, width: 96, compact: false)
                                    .foregroundStyle(context.isStale ? theme.success : .white)
                                Text(countdownCaption(context))
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.62))
                            }
                        }

                        if !context.isStale && context.state.windowStart < context.state.eventTime {
                            ProgressView(timerInterval: context.state.windowStart...context.state.eventTime,
                                         countsDown: false) {
                                EmptyView()
                            } currentValueLabel: {
                                EmptyView()
                            }
                            .progressViewStyle(.linear)
                            .tint(theme.islandAccent)
                            .scaleEffect(x: 1, y: 1.15, anchor: .center)
                        }

                        if !context.state.badgeInfo.isEmpty || !context.state.arrivalLabel.isEmpty {
                            HStack(spacing: 6) {
                                if !context.state.badgeInfo.isEmpty {
                                    Label(context.state.badgeInfo,
                                          systemImage: context.state.isTransport ? "ticket.fill" : "number")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(theme.islandAccent)
                                        .lineLimit(1)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(theme.islandAccent.opacity(0.16), in: .capsule)
                                        .privacySensitive()
                                }
                                if !context.state.arrivalLabel.isEmpty {
                                    Label(context.state.arrivalLabel, systemImage: "clock")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.84))
                                        .lineLimit(1)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(.white.opacity(0.12), in: .capsule)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 2)
                    .padding(.bottom, 4)
                }
            } compactLeading: {
                ZStack {
                    Circle()
                        .fill(theme.islandAccent.opacity(0.22))
                        .frame(width: 22, height: 22)
                    Image(systemName: context.isStale ? "checkmark" : context.state.icon)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(context.isStale ? theme.success : theme.islandAccent)
                }
                .accessibilityLabel(context.state.isTransport ? "交通出发" : "行程开始")
            } compactTrailing: {
                countdownText(context, size: 13, width: 52, compact: true)
                    .foregroundStyle(context.isStale ? theme.success : theme.islandAccent)
            } minimal: {
                Image(systemName: context.isStale ? "checkmark.circle.fill" : context.state.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(context.isStale ? theme.success : theme.islandAccent)
                    .accessibilityLabel(statusText(context))
            }
            .widgetURL(context.attributes.detailURL)
            .keylineTint(theme.islandAccent)
        }
    }
}

private struct LockScreenLiveCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let context: ActivityViewContext<TripCountdownAttributes>

    var body: some View {
        let theme = LiveActivityTheme(id: context.state.themeID)
        let isDark = colorScheme == .dark
        let accent = isDark ? theme.darkAccent : theme.lightAccent
        let primaryInk = isDark ? Color(red: 0.96, green: 0.97, blue: 1.0) : Color(red: 0.09, green: 0.11, blue: 0.20)
        let secondaryInk = isDark ? Color(red: 0.78, green: 0.81, blue: 0.90) : Color(red: 0.34, green: 0.38, blue: 0.50)
        let cardBg = isDark ? theme.darkLockBg : theme.lightLockBg
        let chipBg = isDark ? Color.white.opacity(0.10) : accent.opacity(0.10)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(accent.opacity(isDark ? 0.22 : 0.14))
                        .frame(width: 28, height: 28)
                    Image(systemName: context.state.icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                }

                HStack(spacing: 5) {
                    Circle()
                        .fill(context.isStale ? theme.success : accent)
                        .frame(width: 6, height: 6)
                    Text(statusText(context))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(context.isStale ? theme.success : accent)
                    if !context.state.kindLabel.isEmpty {
                        Text("· \(context.state.kindLabel)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(secondaryInk)
                    }
                }
                .lineLimit(1)

                Spacer(minLength: 6)

                if !context.state.tripTitle.isEmpty {
                    Text(context.state.tripTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(secondaryInk)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(chipBg, in: .capsule)
                }

                HStack(spacing: 3) {
                    Text(cleanTime(context.state.timeLabel))
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(accent)
                    if !context.state.zoneLabel.isEmpty {
                        Text(context.state.zoneLabel)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(secondaryInk)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(accent.opacity(isDark ? 0.18 : 0.12), in: .capsule)
            }

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.state.title)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(primaryInk)
                        .lineLimit(1)
                        .privacySensitive()
                    if !context.state.subtitle.isEmpty {
                        Label(context.state.subtitle,
                              systemImage: context.state.isTransport ? "arrow.triangle.swap" : "mappin.and.ellipse")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                            .privacySensitive()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 2) {
                    countdownText(context, size: 28, width: 108, compact: false)
                        .foregroundStyle(context.isStale ? theme.success : primaryInk)
                    Text(countdownCaption(context))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(secondaryInk)
                }
            }

            if !context.isStale && context.state.windowStart < context.state.eventTime {
                ProgressView(timerInterval: context.state.windowStart...context.state.eventTime,
                             countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .progressViewStyle(.linear)
                .tint(accent)
                .scaleEffect(x: 1, y: 1.25, anchor: .center)
            }

            if !context.state.badgeInfo.isEmpty || !context.state.arrivalLabel.isEmpty {
                HStack(spacing: 8) {
                    if !context.state.badgeInfo.isEmpty {
                        Label(context.state.badgeInfo,
                              systemImage: context.state.isTransport ? "ticket.fill" : "number")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(accent.opacity(isDark ? 0.18 : 0.11), in: .capsule)
                            .privacySensitive()
                    }
                    if !context.state.arrivalLabel.isEmpty {
                        Label(context.state.arrivalLabel, systemImage: "clock")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(chipBg, in: .capsule)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(secondaryInk.opacity(0.75))
                }
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxHeight: 154)
        .activityBackgroundTint(cardBg)
        .activitySystemActionForegroundColor(accent)
    }
}

private struct LiveActivityTheme {
    let lightAccent: Color
    let darkAccent: Color
    let islandAccent: Color
    let lightLockBg: Color
    let darkLockBg: Color
    let success = Color(red: 0.42, green: 0.89, blue: 0.62)

    init(id: String) {
        switch id {
        case "ocean":
            lightAccent = Self.rgb(0x0E63B8)
            darkAccent = Self.rgb(0x7EC5FF)
            islandAccent = Self.rgb(0x88CCFF)
            lightLockBg = Self.rgb(0xF1F7FF)
            darkLockBg = Self.rgb(0x111A27)
        case "emerald":
            lightAccent = Self.rgb(0x16795A)
            darkAccent = Self.rgb(0x76E0B8)
            islandAccent = Self.rgb(0x7EE6BF)
            lightLockBg = Self.rgb(0xF1FAF6)
            darkLockBg = Self.rgb(0x101E19)
        case "sunset":
            lightAccent = Self.rgb(0xC4511E)
            darkAccent = Self.rgb(0xFFAE7A)
            islandAccent = Self.rgb(0xFFB585)
            lightLockBg = Self.rgb(0xFFF6F0)
            darkLockBg = Self.rgb(0x201612)
        case "rose":
            lightAccent = Self.rgb(0xBF3367)
            darkAccent = Self.rgb(0xFF9BC3)
            islandAccent = Self.rgb(0xFFA6C9)
            lightLockBg = Self.rgb(0xFFF3F8)
            darkLockBg = Self.rgb(0x21141C)
        case "slate":
            lightAccent = Self.rgb(0x3A4459)
            darkAccent = Self.rgb(0xC6CEE0)
            islandAccent = Self.rgb(0xCFD6E8)
            lightLockBg = Self.rgb(0xF3F5FA)
            darkLockBg = Self.rgb(0x161922)
        default:
            lightAccent = Self.rgb(0x4045BA)
            darkAccent = Self.rgb(0xA8AEFF)
            islandAccent = Self.rgb(0xB4BAFF)
            lightLockBg = Self.rgb(0xF4F5FF)
            darkLockBg = Self.rgb(0x141726)
        }
    }

    private static func rgb(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 255) / 255,
              green: Double((value >> 8) & 255) / 255,
              blue: Double(value & 255) / 255)
    }
}

private func statusText(_ context: ActivityViewContext<TripCountdownAttributes>) -> String {
    if context.isStale { return context.state.isTransport ? "已到出发时间" : "已到开始时间" }
    return context.state.isTransport ? "即将出发" : "即将开始"
}

private func countdownCaption(_ context: ActivityViewContext<TripCountdownAttributes>) -> String {
    if context.isStale { return "请及时前往" }
    return context.state.isTransport ? "后出发" : "后开始"
}

private func cleanTime(_ raw: String) -> String {
    raw.split(separator: " ", maxSplits: 1).first.map(String.init) ?? raw
}

@ViewBuilder
private func countdownText(_ context: ActivityViewContext<TripCountdownAttributes>,
                           size: CGFloat, width: CGFloat, compact: Bool) -> some View {
    let label = context.state.isTransport ? "距离出发" : "距离开始"
    Group {
        if context.isStale || context.state.windowStart >= context.state.eventTime {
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
    .minimumScaleFactor(compact ? 0.64 : 0.72)
    .frame(maxWidth: width, alignment: .trailing)
    .layoutPriority(1)
}
