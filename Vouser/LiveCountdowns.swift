import ActivityKit
import Foundation
import Observation

@MainActor
@Observable
final class LiveCountdowns {
    private(set) var isEnabled = true
    private(set) var runningStopIDs: Set<UUID> = []
    private(set) var scheduledStopIDs: Set<UUID> = []
    private(set) var failedStopIDs: Set<UUID> = []
    private(set) var queuedStopIDs: Set<UUID> = []
    private(set) var isSampleTestRunning = false

    static var extensionIssue: String? {
        guard let plugins = Bundle.main.builtInPlugInsURL,
              let files = try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil),
              let plugin = files.compactMap({ Bundle(url: $0) }).first(where: {
                  ($0.infoDictionary?["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String == "com.apple.widgetkit-extension"
              }), let executable = plugin.executableURL, FileManager.default.fileExists(atPath: executable.path) else {
            return L("未检测到实时活动扩展。请重新签名并保留 VouserLive.appex。", "Widget missing. Re-sign with VouserLive.appex included.")
        }
        guard let parent = Bundle.main.bundleIdentifier, plugin.bundleIdentifier?.hasPrefix(parent + ".") == true else {
            return L("扩展与主应用标识不匹配，请一起重新签名。", "Widget bundle ID mismatch. Re-sign both targets.")
        }
        return nil
    }

    private typealias Countdown = Activity<TripCountdownAttributes>
    private static let sampleStopID = UUID(uuidString: "DEADBEEF-0000-4000-8000-000000000001")!

    @ObservationIgnored private var frontmost = false
    @ObservationIgnored private var latestTrips: [Trip] = []
    @ObservationIgnored private var needsSync = false
    @ObservationIgnored private var sync: Task<Void, Never>?
    @ObservationIgnored private var wakeUp: Task<Void, Never>?
    @ObservationIgnored private var retryStopID: UUID?
    @ObservationIgnored private var tracked: [String: Countdown] = [:]
    @ObservationIgnored private var observers: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var dismissed: [UUID: Date] = [:]

    func update(_ trips: [Trip], frontmost: Bool? = nil) {
        latestTrips = trips
        if let frontmost { self.frontmost = frontmost }
        guard self.frontmost else {
            wakeUp?.cancel()
            wakeUp = nil
            return
        }
        needsSync = true
        guard sync == nil else { return }
        sync = Task {
            while needsSync && self.frontmost {
                needsSync = false
                await reconcile(latestTrips)
            }
            sync = nil
        }
    }

    func retry(_ stop: Stop, in trips: [Trip]) {
        retryStopID = stop.id
        dismissed.removeValue(forKey: stop.id)
        update(trips)
    }

    func startSampleTestActivity() async -> (Bool, String) {
        isEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        guard isEnabled else {
            DeveloperLog.shared.record("实时活动", "灵动岛测试未启动：系统未允许实时活动")
            return (false, L("请在系统设置中为 Vouser 开启「实时活动」。", "Enable Live Activities for Vouser in iOS Settings first."))
        }
        if let issue = Self.extensionIssue { return (false, issue) }
        await stopSampleTestActivity()
        let now = Date.now
        let eventTime = now.addingTimeInterval(45 * 60)
        let activeThemeID = UserDefaults.standard.string(forKey: "appTheme") ?? "indigo"
        let state = TripCountdownAttributes.ContentState(
            title: L("飞往东京羽田（示例）", "Flight to Tokyo Haneda (Demo)"),
            subtitle: L("上海虹桥 T1 → 东京羽田 T3", "SHA T1 → HND T3"),
            icon: "airplane",
            windowStart: now,
            eventTime: eventTime,
            timeLabel: eventTime.travelText("HH:mm", in: .current),
            isTransport: true,
            tripTitle: L("东京漫游", "Tokyo Escape"),
            kindLabel: L("航班", "Flight"),
            badgeInfo: "NH968 · Gate 18",
            arrivalLabel: L("预计 2 小时 50 分", "~2h 50m"),
            zoneLabel: "UTC+9",
            themeID: activeThemeID
        )
        let attributes = TripCountdownAttributes(stopID: Self.sampleStopID)
        let content = ActivityContent(state: state, staleDate: eventTime, relevanceScore: 95)
        do {
            let activity = try Countdown.request(attributes: attributes, content: content, pushType: nil)
            observe(activity)
            isSampleTestRunning = true
            DeveloperLog.shared.record("实时活动", "灵动岛示例实时活动已启动（ID \(activity.id.prefix(8))）")
            return (true, L("示例灵动岛实时活动已启动，可锁屏或返回主屏幕查看。", "Demo Live Activity started. Check Dynamic Island or Lock Screen."))
        } catch {
            DeveloperLog.shared.failure("实时活动", "灵动岛示例实时活动启动失败", error)
            return (false, L("启动失败：\(error.localizedDescription)", "Failed to start: \(error.localizedDescription)"))
        }
    }

    func stopSampleTestActivity() async {
        for activity in Countdown.activities where activity.attributes.stopID == Self.sampleStopID {
            forget(activity)
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        isSampleTestRunning = false
        DeveloperLog.shared.record("实时活动", "已结束示例灵动岛实时活动")
    }

    func status(for stop: Stop, at now: Date) -> String {
        guard isEnabled else { return L("系统已关闭实时活动", "Live Activities Off") }
        guard let launch = stop.liveActivationDate, let start = stop.start else { return L("需要开始时间", "Start Time Required") }
        if start <= now { return L("已到开始时间", "Started") }
        if dismissed[stop.id] == start { return L("已移除，可重新开启", "Dismissed · Retry") }
        if runningStopIDs.contains(stop.id) { return L("倒计时已在运行", "Live Countdown Active") }
        if scheduledStopIDs.contains(stop.id) { return launch > now ? L("已预约", "Scheduled") : L("等待系统启动", "Starting Soon") }
        if failedStopIDs.contains(stop.id) { return L("开启失败，可重试", "Failed · Retry") }
        if queuedStopIDs.contains(stop.id) { return L("排队等候", "Queued") }
        return L("尚未开启", "Not Started")
    }

    private func reconcile(_ trips: [Trip]) async {
        wakeUp?.cancel()
        isEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        let now = Date.now
        let retry = retryStopID
        retryStopID = nil
        let activeThemeID = UserDefaults.standard.string(forKey: "appTheme") ?? "indigo"
        let plans = trips.filter(\.schedulesAlerts).flatMap { trip in
            trip.stops.compactMap { stop -> CountdownPlan? in
                guard let launch = stop.liveActivationDate, let start = stop.start, start > now else { return nil }
                let placeText: String = {
                    if let route = stop.routeText, !route.isEmpty { return route }
                    let label = stop.navigablePlace.label
                    let addr = stop.navigablePlace.address.trimmed
                    if !label.isEmpty && !addr.isEmpty && addr != label {
                        return "\(label) · \(addr)"
                    }
                    return label.isEmpty ? addr : label
                }()
                let badgeInfo: String = {
                    if stop.isTransport, let journey = stop.journey {
                        let pieces = [journey.service.trimmed, journey.boarding.trimmed].filter { !$0.isEmpty }
                        if !pieces.isEmpty { return pieces.joined(separator: " · ") }
                    }
                    if let booking = stop.bookingEntries.first?.content.trimmed, !booking.isEmpty {
                        return "预约号 \(booking)"
                    }
                    if let note = stop.noteEntries.first?.content.trimmed, !note.isEmpty {
                        return String(note.prefix(36))
                    }
                    return ""
                }()
                let arrivalInfo: String = {
                    if let arrival = stop.arrivalLabel, !arrival.isEmpty {
                        return "到达 \(arrival)"
                    }
                    if let mins = stop.durationMinutes, mins > 0 {
                        if mins % 60 == 0 { return "预计 \(mins / 60) 小时" }
                        if mins > 60 { return "预计 \(mins / 60) 小时 \(mins % 60) 分" }
                        return "预计 \(mins) 分钟"
                    }
                    return ""
                }()
                let zoneText: String = {
                    let stopZone = stop.zone
                    if stopZone.secondsFromGMT(for: start) != TimeZone.current.secondsFromGMT(for: start) {
                        return stop.zoneID.zoneLabel
                    }
                    return ""
                }()
                let state = TripCountdownAttributes.ContentState(
                    title: String(stop.title.prefix(80)),
                    subtitle: String(placeText.prefix(110)),
                    icon: stop.displayIcon,
                    windowStart: launch,
                    eventTime: start,
                    timeLabel: start.travelText("HH:mm", in: stop.zone),
                    isTransport: stop.isTransport,
                    tripTitle: String(trip.title.prefix(24)),
                    kindLabel: stop.displayKind,
                    badgeInfo: String(badgeInfo.prefix(48)),
                    arrivalLabel: String(arrivalInfo.prefix(36)),
                    zoneLabel: String(zoneText.prefix(20)),
                    themeID: activeThemeID
                )
                return CountdownPlan(id: stop.id, state: state)
            }
        }
        dismissed = dismissed.filter { id, date in plans.contains { $0.id == id && $0.state.eventTime == date } }
        let available = plans.filter { dismissed[$0.id] == nil }.sorted { lhs, rhs in
            let left = Stop.countdownPriority(window: lhs.state.windowStart, event: lhs.state.eventTime, retry: lhs.id == retry, now: now)
            let right = Stop.countdownPriority(window: rhs.state.windowStart, event: rhs.state.eventTime, retry: rhs.id == retry, now: now)
            if left != right { return left < right }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        var selected = Array(available.prefix(4))
        if !selected.isEmpty { selected[0].relevance = 100 }
        let chosen = Dictionary(uniqueKeysWithValues: selected.map { ($0.id, $0) })
        queuedStopIDs = Set(available.dropFirst(selected.count).map(\.id))
        let activities = tracked.merging(Dictionary(uniqueKeysWithValues: Countdown.activities.map { ($0.id, $0) })) {
            _, systemActivity in systemActivity
        }
        var managed: Set<UUID> = []

        for activity in activities.values {
            let id = activity.attributes.stopID
            if id == Self.sampleStopID { continue }
            let previous = activity.content.state
            let state = activity.activityState
            if state == .dismissed || state == .ended {
                forget(activity)
                if state == .dismissed && id != retry && chosen[id]?.state.eventTime == previous.eventTime { dismissed[id] = previous.eventTime }
                continue
            }
            guard isEnabled, let wanted = chosen[id], id != retry, !managed.contains(id),
                  previous.windowStart == wanted.state.windowStart, previous.eventTime == wanted.state.eventTime,
                  state != .pending || previous.windowStart.addingTimeInterval(5) > now else {
                forget(activity)
                await activity.end(nil, dismissalPolicy: .immediate)
                continue
            }
            if previous != wanted.state || activity.content.relevanceScore != wanted.relevance { await activity.update(wanted.content) }
            managed.insert(id)
            observe(activity)
        }

        var failures: Set<UUID> = []
        if isEnabled && frontmost {
            for plan in selected where !managed.contains(plan.id) && dismissed[plan.id] == nil {
                guard frontmost else { break }
                guard plan.state.eventTime > .now else { continue }
                do {
                    let attributes = TripCountdownAttributes(stopID: plan.id)
                    let activity: Countdown
                    if plan.state.windowStart > .now {
                        do {
                            activity = try Countdown.request(
                                attributes: attributes, content: plan.content, pushType: nil, style: .standard,
                                alertConfiguration: AlertConfiguration(
                                    title: "Vouser 行程提醒", body: "下一项安排即将开始。", sound: .default
                                ),
                                start: plan.state.windowStart
                            )
                        } catch {
                            // The start time can pass between checking the clock and making the request.
                            guard plan.state.windowStart <= .now, plan.state.eventTime > .now else { throw error }
                            activity = try Countdown.request(attributes: attributes, content: plan.content, pushType: nil)
                        }
                    } else {
                        activity = try Countdown.request(attributes: attributes, content: plan.content, pushType: nil)
                    }
                    observe(activity)
                } catch {
                    failures.insert(plan.id)
                    if !failedStopIDs.contains(plan.id) {
                        DeveloperLog.shared.failure("实时活动", "无法启动行程倒计时", error)
                    }
                }
            }
        }
        failedStopIDs = failures
        refreshStates()
        guard isEnabled && frontmost else { return }
        let currentTime = Date.now
        var boundary = selected.flatMap { plan in
            [plan.state.windowStart.addingTimeInterval(5), plan.state.eventTime]
        }.filter { $0 > currentTime }.min()
        if !failures.isEmpty { boundary = min(boundary ?? .distantFuture, currentTime.addingTimeInterval(60)) }
        if let boundary {
            wakeUp = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(boundary.timeIntervalSince(currentTime))) }
                catch { return }
                guard let self else { return }
                update(latestTrips)
            }
        }
    }

    private func observe(_ activity: Countdown) {
        tracked[activity.id] = activity
        guard observers[activity.id] == nil else { return }
        observers[activity.id] = Task { [weak self] in
            for await state in activity.activityStateUpdates {
                guard let self, !Task.isCancelled else { return }
                if state == .dismissed || state == .ended {
                    let id = activity.attributes.stopID
                    if id == Self.sampleStopID { self.isSampleTestRunning = false }
                    if state == .dismissed && self.retryStopID != id && id != Self.sampleStopID {
                        self.dismissed[id] = activity.content.state.eventTime
                    }
                    self.forget(activity)
                    self.refreshStates()
                    if state == .dismissed { self.update(self.latestTrips) }
                    else if self.frontmost && id != Self.sampleStopID {
                        Task { [weak self] in
                            try? await Task.sleep(for: .seconds(30))
                            guard let self, self.frontmost else { return }
                            self.update(self.latestTrips)
                        }
                    }
                    return
                }
                self.refreshStates()
            }
        }
    }

    private func forget(_ activity: Countdown) {
        observers.removeValue(forKey: activity.id)?.cancel()
        tracked.removeValue(forKey: activity.id)
    }

    private func refreshStates() {
        scheduledStopIDs = Set(tracked.values.filter { $0.activityState == .pending }.map(\.attributes.stopID))
        runningStopIDs = Set(tracked.values.filter {
            $0.activityState == .active || $0.activityState == .stale
        }.map(\.attributes.stopID))
    }

    private struct CountdownPlan {
        let id: UUID
        let state: TripCountdownAttributes.ContentState
        var relevance: Double = 60

        var content: ActivityContent<TripCountdownAttributes.ContentState> {
            ActivityContent(state: state, staleDate: state.eventTime, relevanceScore: relevance)
        }
    }
}
