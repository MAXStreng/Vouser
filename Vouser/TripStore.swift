import Foundation
import Observation
import UserNotifications

@MainActor
@Observable
final class TripStore {
    private(set) var trips: [Trip] = []
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    private(set) var pendingReminderIDs: Set<String> = []
    private(set) var reminderSyncFailed = false
    var storageError: String?
    let live = LiveCountdowns()

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private var canWrite = true
    @ObservationIgnored private var notificationTask: Task<Void, Never>?
    @ObservationIgnored private var needsSync = false
    @ObservationIgnored private var shouldRequestPermission = false

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        fileURL = support.appendingPathComponent("Vouser/trips.json")
        do {
            trips = try JSONDecoder().decode([Trip].self, from: Data(contentsOf: fileURL))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            trips = [Trip.tokyoExample()]
            persist(trips)
        } catch {
            canWrite = false
            DeveloperLog.shared.failure("本机存储", "读取旅行失败", error)
            storageError = "无法读取本机行程，原文件已保留。"
        }
        Task { @MainActor [weak self] in
            if let self { CompanionStore.shared.attachTripStore(self) }
        }
    }

    func trip(_ id: UUID) -> Trip? { trips.first { $0.id == id } }

    func trip(containing stopID: UUID) -> Trip? {
        trips.first { $0.stops.contains { $0.id == stopID } }
    }

    @discardableResult
    func save(_ trip: Trip, requestPermission: Bool = false, placeFirstInList: Bool = false, fromRemoteSync: Bool = false) -> Bool {
        var updated = trips
        if let index = updated.firstIndex(where: { $0.id == trip.id }) {
            updated[index] = trip
        } else {
            updated.append(trip)
        }
        if placeFirstInList {
            let siblings = updated.filter { $0.listGroup == trip.listGroup && $0.id != trip.id }
                .sorted(by: Trip.comesBeforeInList).map(\.id)
            applyListPositions([trip.id] + siblings, to: &updated)
        }
        guard persist(updated) else { return false }
        syncNotifications(requestPermission: requestPermission && trip.schedulesAlerts)
        live.update(trips)
        if !fromRemoteSync, let collab = trip.collaboration, collab.isActive {
            if collab.role == .owner && trip.isHistorical {
                CompanionStore.shared.revokeSharedTrip(trip, reason: "archived")
            } else if collab.role != .view {
                CompanionStore.shared.syncTripIfShared(trip)
            }
        }
        return true
    }

    func reorderTrips(_ order: [UUID], in group: Trip.ListGroup) -> Bool {
        let groupIDs = trips.filter { $0.listGroup == group }.map(\.id)
        guard order.count == groupIDs.count, Set(order) == Set(groupIDs) else { return false }
        var updated = trips
        applyListPositions(order, to: &updated)
        return persist(updated)
    }

    private func applyListPositions(_ order: [UUID], to trips: inout [Trip]) {
        let positions = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        for index in trips.indices {
            if let position = positions[trips[index].id] {
                trips[index].listPosition = position
            }
        }
    }

    @discardableResult
    func delete(_ id: UUID, fromRemoteSync: Bool = false) -> Bool {
        let removed = trips.first { $0.id == id }
        guard persist(trips.filter { $0.id != id }) else { return false }
        syncNotifications()
        live.update(trips)
        if !fromRemoteSync, let removed, let collab = removed.collaboration, collab.isActive {
            if collab.role == .owner {
                CompanionStore.shared.revokeSharedTrip(removed, reason: "deleted")
            } else {
                CompanionStore.shared.leaveSharedTrip(removed)
            }
        }
        return true
    }

    @discardableResult
    private func persist(_ value: [Trip]) -> Bool {
        guard canWrite else {
            storageError = "本机行程暂时无法写入，原文件已保留。"
            return false
        }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: fileURL, options: .atomic)
            trips = value
            return true
        } catch {
            DeveloperLog.shared.failure("本机存储", "写入旅行失败", error)
            storageError = "保存失败，请检查设备是否有可用空间后重试。"
            return false
        }
    }

    private var draftURL: URL { fileURL.deletingLastPathComponent().appendingPathComponent("draft.json") }

    func wizardDraft() -> TripWizardDraft? {
        guard let data = try? Data(contentsOf: draftURL) else { return nil }
        return try? JSONDecoder().decode(TripWizardDraft.self, from: data)
    }

    @discardableResult
    func saveWizardDraft(_ draft: TripWizardDraft) -> Bool {
        do {
            try FileManager.default.createDirectory(at: draftURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(draft).write(to: draftURL, options: .atomic)
            return true
        } catch {
            storageError = L("无法保存旅行草稿，请检查设备空间。", "Couldn't save trip draft. Check available storage.")
            return false
        }
    }

    func clearWizardDraft() {
        if FileManager.default.fileExists(atPath: draftURL.path) {
            do { try FileManager.default.removeItem(at: draftURL) }
            catch { storageError = L("无法移除旅行草稿。", "Couldn't remove trip draft.") }
        }
    }

    func setForeground(_ active: Bool) {
        guard canWrite else { return }
        live.update(trips, frontmost: active)
        if active { syncNotifications() }
    }

    func syncNotifications(requestPermission: Bool = false) {
        // A failed read leaves the operating system's existing reminders intact.
        guard canWrite else { return }
        needsSync = true
        shouldRequestPermission = shouldRequestPermission || requestPermission
        guard notificationTask == nil else { return }
        notificationTask = Task {
            while needsSync {
                needsSync = false
                let ask = shouldRequestPermission
                shouldRequestPermission = false
                await reconcileNotifications(requestPermission: ask)
            }
            notificationTask = nil
        }
    }

    private func reconcileNotifications(requestPermission: Bool) async {
        let center = UNUserNotificationCenter.current()
        var settings = await center.notificationSettings()
        reminderSyncFailed = false
        if requestPermission && settings.authorizationStatus == .notDetermined {
            do {
                _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            } catch {
                reminderSyncFailed = true
                DeveloperLog.shared.failure("通知", "申请通知授权失败", error)
            }
            settings = await center.notificationSettings()
        }
        authorization = settings.authorizationStatus
        let registered = await center.pendingNotificationRequests().filter {
            $0.identifier.hasPrefix("vouser.reminder.")
        }
        guard authorization == .authorized || authorization == .provisional || authorization == .ephemeral else {
            center.removePendingNotificationRequests(withIdentifiers: registered.map(\.identifier))
            pendingReminderIDs = []
            DeveloperLog.shared.record("通知", "系统授权状态 \(authorization.rawValue)，已清理待送达提醒")
            return
        }

        // iOS keeps a limited queue. Leave room and schedule the soonest reminders first.
        let requested = Array(ReminderRequest.upcoming(in: trips, after: .now).prefix(60))
        let tone = ReminderTone.current
        let keep = Set(requested.map(\.id))
        let expired = registered.map(\.identifier).filter { !keep.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: expired)
        let previous = Dictionary(uniqueKeysWithValues: registered.map { ($0.identifier, $0) })

        var pending: Set<String> = []
        let utc = TravelDay.calendar(.gmt)
        for reminder in requested {
            if let request = previous[reminder.id],
               let trigger = request.trigger as? UNCalendarNotificationTrigger,
               let date = trigger.nextTriggerDate(),
               abs(date.timeIntervalSince(reminder.fireDate)) < 1,
               request.content.userInfo["stopID"] as? String == reminder.stopID.uuidString,
               request.content.title == reminder.title,
               request.content.subtitle == reminder.subtitle,
               (request.content.userInfo["tone"] as? String ?? ReminderTone.system.rawValue) == tone.rawValue {
                pending.insert(reminder.id)
                continue
            }

            var parts = utc.dateComponents([.year, .month, .day, .hour, .minute, .second],
                                           from: reminder.fireDate)
            parts.timeZone = .gmt
            parts.calendar = utc
            let calendarTrigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            let trigger: UNNotificationTrigger
            if let next = calendarTrigger.nextTriggerDate(), abs(next.timeIntervalSince(reminder.fireDate)) < 1 {
                trigger = calendarTrigger
            } else {
                let seconds = reminder.fireDate.timeIntervalSinceNow
                guard seconds > 0 else {
                    center.removePendingNotificationRequests(withIdentifiers: [reminder.id])
                    continue
                }
                trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false)
                DeveloperLog.shared.record("通知", "日历触发时间不一致，已改用相对倒计时")
            }

            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.subtitle = reminder.subtitle
            content.body = "打开 Vouser 查看行程详情。"
            content.sound = tone.sound
            content.userInfo = ["stopID": reminder.stopID.uuidString, "tone": tone.rawValue]
            do {
                try await center.add(UNNotificationRequest(identifier: reminder.id,
                                                           content: content, trigger: trigger))
                pending.insert(reminder.id)
            } catch {
                center.removePendingNotificationRequests(withIdentifiers: [reminder.id])
                reminderSyncFailed = true
                DeveloperLog.shared.failure("通知", "登记行程提醒失败", error)
            }
        }
        let confirmed = Set(await center.pendingNotificationRequests().map(\.identifier))
        pendingReminderIDs = pending.intersection(confirmed)
        if requested.contains(where: { $0.fireDate > .now && !confirmed.contains($0.id) }) {
            reminderSyncFailed = true
            DeveloperLog.shared.record("通知", "部分提醒未出现在系统队列中，请重新安排提醒")
        }
        DeveloperLog.shared.record("通知", "同步完成，系统已登记 \(pendingReminderIDs.count) 条提醒")
    }

    func reminderStatus(_ reminder: TripReminder, for stop: Stop, example: Bool) -> String {
        if example { return L("示例", "Example") }
        guard let date = reminder.fireDate(for: stop) else { return L("等待安排时间", "Unscheduled") }
        if date <= .now { return L("已过提醒时间", "Past Due") }
        if authorization == .notDetermined { return L("尚未授权", "Permission needed") }
        if authorization == .denied { return L("系统通知已关闭", "Notifications Off") }
        let id = ReminderRequest.identifier(for: reminder.id)
        return pendingReminderIDs.contains(id) ? L("已安排", "Scheduled") : L("尚未安排", "Pending")
    }
}

