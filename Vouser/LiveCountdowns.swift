import ActivityKit
import Foundation
import Observation

@MainActor
@Observable
final class LiveCountdowns {
    private(set) var isEnabled = true
    private(set) var activeStopIDs: Set<UUID> = []
    private(set) var failedStopIDs: Set<UUID> = []

    @ObservationIgnored private var frontmost = false
    @ObservationIgnored private var requestedTrips: [Trip]?
    @ObservationIgnored private var sync: Task<Void, Never>?
    @ObservationIgnored private let key = "VouserLiveCountdownRegistrations"

    func update(_ trips: [Trip], frontmost: Bool? = nil) {
        if let frontmost { self.frontmost = frontmost }
        guard self.frontmost else { return }
        requestedTrips = trips
        guard sync == nil else { return }
        sync = Task {
            while let data = requestedTrips, self.frontmost {
                requestedTrips = nil
                await reconcile(data)
            }
            sync = nil
        }
    }

    func retry(_ stop: Stop, in trips: [Trip]) {
        var records = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        records.removeValue(forKey: stop.id.uuidString)
        UserDefaults.standard.set(records, forKey: key)
        update(trips)
    }

    func status(for stop: Stop, at now: Date = .now) -> String {
        guard isEnabled else { return "系统已关闭实时活动" }
        guard let launch = stop.liveActivationDate, let start = stop.start else { return "需要开始时间" }
        if start <= now { return "已到开始时间" }
        if activeStopIDs.contains(stop.id) { return launch > now ? "已预约" : "倒计时已在运行" }
        if failedStopIDs.contains(stop.id) { return "未开启，可重试" }
        return "等待安排"
    }

    private func reconcile(_ trips: [Trip]) async {
        isEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
        let now = Date.now
        let plans = trips.filter(\.schedulesAlerts).flatMap(\.stops).compactMap { stop -> CountdownPlan? in
            guard let launch = stop.liveActivationDate, let start = stop.start, start > now else { return nil }
            let state = TripCountdownAttributes.ContentState(
                title: String(stop.title.prefix(80)),
                subtitle: String((stop.routeText ?? stop.navigablePlace.label).prefix(110)),
                icon: stop.displayIcon, windowStart: launch, eventTime: start,
                timeLabel: start.travelText("HH:mm", in: stop.zone), isTransport: stop.isTransport
            )
            return CountdownPlan(id: stop.id, state: state)
        }.sorted { lhs, rhs in
            lhs.state.windowStart == rhs.state.windowStart ? lhs.id.uuidString < rhs.id.uuidString
                : lhs.state.windowStart < rhs.state.windowStart
        }
        let chosen = Dictionary(uniqueKeysWithValues: plans.prefix(4).map { ($0.id, $0) })
        var records = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        let knownStopIDs = Set(plans.map { $0.id.uuidString })
        records = records.filter { knownStopIDs.contains($0.key) }
        var managed: Set<UUID> = []

        for activity in Activity<TripCountdownAttributes>.activities {
            let id = activity.attributes.stopID
            guard isEnabled, let wanted = chosen[id] else {
                await activity.end(nil, dismissalPolicy: .immediate)
                records.removeValue(forKey: id.uuidString)
                continue
            }

            let previous = activity.content.state
            if previous.windowStart == wanted.state.windowStart && previous.eventTime == wanted.state.eventTime {
                if previous != wanted.state { await activity.update(wanted.content) }
                managed.insert(id)
                records[id.uuidString] = wanted.signature
            } else {
                await activity.end(nil, dismissalPolicy: .immediate)
                records.removeValue(forKey: id.uuidString)
            }
        }

        failedStopIDs = []
        if isEnabled && frontmost {
            for plan in plans.prefix(4) where !managed.contains(plan.id) && records[plan.id.uuidString] != plan.signature {
                guard plan.state.eventTime > .now else { continue }
                do {
                    let attributes = TripCountdownAttributes(stopID: plan.id)
                    if plan.state.windowStart > Date.now.addingTimeInterval(1) {
                        _ = try Activity.request(attributes: attributes, content: plan.content, pushType: nil,
                                                 style: .standard, alertConfiguration: AlertConfiguration(
                                                    title: "Vouser 行程提醒",
                                                    body: "下一项安排即将开始。",
                                                    sound: .default
                                                 ), start: plan.state.windowStart)
                    } else {
                        _ = try Activity.request(attributes: attributes, content: plan.content, pushType: nil)
                    }
                    managed.insert(plan.id)
                    records[plan.id.uuidString] = plan.signature
                } catch {
                    failedStopIDs.insert(plan.id)
                }
            }
        }
        UserDefaults.standard.set(records, forKey: key)
        activeStopIDs = managed
    }

    private struct CountdownPlan {
        let id: UUID
        let state: TripCountdownAttributes.ContentState

        var content: ActivityContent<TripCountdownAttributes.ContentState> {
            ActivityContent(state: state, staleDate: state.eventTime, relevanceScore: state.isTransport ? 85 : 70)
        }

        var signature: String {
            "\(state.windowStart.timeIntervalSince1970)|\(state.eventTime.timeIntervalSince1970)"
        }
    }
}

