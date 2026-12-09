import Foundation

struct TravelDay: Codable, Hashable, Comparable, Identifiable {
    let year: Int
    let month: Int
    let day: Int

    var id: Self { self }

    init(_ date: Date, in zone: TimeZone) {
        let parts = Self.calendar(zone).dateComponents([.year, .month, .day], from: date)
        year = parts.year!
        month = parts.month!
        day = parts.day!
    }

    static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    func date(in zone: TimeZone, hour: Int = 12) -> Date {
        Self.calendar(zone).date(from: DateComponents(
            year: year, month: month, day: day, hour: hour
        ))!
    }

    func at(hour: Int, minute: Int = 0, in zone: TimeZone) -> Date {
        var parts = Self.calendar(zone).dateComponents([.year, .month, .day], from: date(in: zone))
        parts.hour = hour
        parts.minute = minute
        return Self.calendar(zone).date(from: parts)!
    }

    func adding(_ days: Int) -> Self {
        let zone = TimeZone.gmt
        return Self(Self.calendar(zone).date(byAdding: .day, value: days, to: date(in: zone))!, in: zone)
    }

    func display(_ format: String) -> String {
        date(in: .gmt).travelText(format, in: .gmt)
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}

enum TravelFormatLanguage: String, CaseIterable {
    case system, chinese, english

    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: "travelFormatLanguage") ?? "") ?? .chinese
    }

    var locale: Locale {
        switch self {
        case .system: .autoupdatingCurrent
        case .chinese: Locale(identifier: "zh_Hans_CN")
        case .english: Locale(identifier: "en_US")
        }
    }
}

enum TravelClock: String, CaseIterable {
    case system, twelveHour, twentyFourHour

    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: "travelClock") ?? "") ?? .twentyFourHour
    }

    var hourCycle: String {
        switch self {
        case .system:
            let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .autoupdatingCurrent) ?? "H"
            return format.contains("h") || format.contains("K") ? "h12" : "h23"
        case .twelveHour: return "h12"
        case .twentyFourHour: return "h23"
        }
    }

    func locale(for language: TravelFormatLanguage) -> Locale {
        let identifier = language.locale.identifier
        let separator = identifier.contains("@") ? ";" : "@"
        return Locale(identifier: identifier + separator + "hc=" + hourCycle)
    }
}

enum TravelDistance: String, CaseIterable {
    case metric, imperial

    func text(meters: Double, locale: Locale = TravelFormatLanguage.current.locale) -> String {
        let unit: String
        let value: Double
        let digits: Int
        switch self {
        case .metric where meters < 1_000: (value, unit, digits) = (meters, "m", 0)
        case .metric: (value, unit, digits) = (meters / 1_000, "km", 1)
        case .imperial where meters < 160.9344: (value, unit, digits) = (meters / 0.3048, "ft", 0)
        case .imperial: (value, unit, digits) = (meters / 1_609.344, "mi", 1)
        }
        return "\(value.formatted(.number.precision(.fractionLength(digits)).locale(locale))) \(unit)"
    }
}

extension Date {
    func travelText(_ format: String, in zone: TimeZone, language: TravelFormatLanguage = .current,
                    clock: TravelClock = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = clock.locale(for: language)
        formatter.calendar = TravelDay.calendar(zone)
        formatter.timeZone = zone
        switch format {
        case "HH:mm":
            formatter.dateFormat = clock.hourCycle == "h12" ? (language.locale.language.languageCode?.identifier == "zh" ? "ah:mm" : "h:mm a") : "HH:mm"
        case "M月d日 HH:mm":
            let date = travelText("M月d日", in: zone, language: language, clock: clock)
            return "\(date) \(travelText("HH:mm", in: zone, language: language, clock: clock))"
        case "M月d日": formatter.setLocalizedDateFormatFromTemplate("MMM d")
        case "M月d日 EEE": formatter.setLocalizedDateFormatFromTemplate("MMM d EEE")
        case "M月d日 EEEE": formatter.setLocalizedDateFormatFromTemplate("MMM d EEEE")
        case "yyyy年M月": formatter.setLocalizedDateFormatFromTemplate("y MMM")
        default: formatter.dateFormat = format
        }
        return formatter.string(from: self)
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    var travelZone: TimeZone { TimeZone(identifier: self) ?? .gmt }
    var zoneLabel: String { split(separator: "/").last?.replacingOccurrences(of: "_", with: " ") ?? self }
}

extension TimeZone {
    func utcOffsetLabel(at date: Date) -> String {
        let offset = secondsFromGMT(for: date)
        let minutes = abs(offset) / 60
        return String(format: "UTC%@%02d:%02d", offset < 0 ? "−" : "+", minutes / 60, minutes % 60)
    }
}

enum StopKind: String, Codable, CaseIterable, Identifiable {
    case flight, hotel, transit, sight, dining, event, custom

    var id: Self { self }

    var label: String {
        switch self {
        case .flight: "航班"
        case .hotel: "酒店"
        case .transit: "交通"
        case .sight: "景点"
        case .dining: "餐厅"
        case .event: "活动 / 事件"
        case .custom: "自定义"
        }
    }

    var icon: String {
        switch self {
        case .flight: "airplane"
        case .hotel: "bed.double.fill"
        case .transit: "tram.fill"
        case .sight: "camera.fill"
        case .dining: "fork.knife"
        case .event: "calendar.badge.clock"
        case .custom: "flag.fill"
        }
    }
}

enum ReminderKind: String, Codable, CaseIterable, Identifiable {
    case before, fixed
    var id: Self { self }
    var label: String { self == .before ? "开始前" : "固定时间" }
}

struct TripReminder: Codable, Identifiable {
    var id = UUID()
    var label = "出发"
    var kind: ReminderKind = .before
    var minutesBefore = 45
    var fixedDate = Date()
    var customLeadTime: Bool?

    func fireDate(for stop: Stop) -> Date? {
        switch kind {
        case .before: stop.start?.addingTimeInterval(-Double(minutesBefore) * 60)
        case .fixed: fixedDate
        }
    }
}

struct Ticket: Codable, Identifiable {
    var id = UUID()
    var title: String
    var image: Data
}

struct StopMemoEntry: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case booking, note

        var id: Self { self }

        var label: String {
            switch self {
            case .booking: "订单 / 预订编号"
            case .note: "备注"
            }
        }

        var shortLabel: String {
            switch self {
            case .booking: "订单号"
            case .note: "备注"
            }
        }

        var icon: String {
            switch self {
            case .booking: "number"
            case .note: "note.text"
            }
        }

        var placeholder: String {
            switch self {
            case .booking: "输入预订编号或订单信息"
            case .note: "输入备注内容"
            }
        }
    }

    var id = UUID()
    var kind: Kind = .note
    var content = ""

    var displayText: String {
        let text = content.trimmed
        return kind == .booking ? "预约号 \(text)" : text
    }
}

struct Stop: Codable, Identifiable {
    private static let legacyBookingID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private static let legacyNoteID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

    var id = UUID()
    var title = ""
    var kind: StopKind = .sight
    var day: TravelDay
    var start: Date?
    var zoneID: String
    var arrival: Date?
    var arrivalZoneID: String
    var place = ""
    var address = ""
    var bookingCode = ""
    var notes = ""
    var memoEntries: [StopMemoEntry]?
    var tickets: [Ticket] = []
    var reminders: [TripReminder] = []
    var mappedPlace: TravelPlace?
    var journey: JourneySegment?
    var durationMinutes: Int?
    var liveLeadMinutes: Int?
    var completedAt: Date?
    var manuallyIncomplete: Bool?
    var unscheduledTravelTime: TimeInterval?

    init(day: TravelDay, zoneID: String) {
        self.day = day
        self.zoneID = zoneID
        arrivalZoneID = zoneID
    }

    var zone: TimeZone { zoneID.travelZone }
    var arrivalZone: TimeZone { arrivalZoneID.travelZone }
    var mapQuery: String { navigablePlace.query }
    var timeLabel: String { start?.travelText("HH:mm", in: zone) ?? "待安排" }

    var arrivalLabel: String? {
        guard isTransport, let arrival else { return nil }
        let format = TravelDay(arrival, in: arrivalZone) == day ? "HH:mm" : "M月d日 HH:mm"
        return arrival.travelText(format, in: arrivalZone)
    }

    var allMemoEntries: [StopMemoEntry] {
        if let memoEntries {
            return memoEntries.filter { !$0.content.trimmed.isEmpty }
        }
        var items: [StopMemoEntry] = []
        if !bookingCode.trimmed.isEmpty {
            items.append(StopMemoEntry(id: Self.legacyBookingID, kind: .booking, content: bookingCode.trimmed))
        }
        if !notes.trimmed.isEmpty {
            items.append(StopMemoEntry(id: Self.legacyNoteID, kind: .note, content: notes.trimmed))
        }
        return items
    }

    var bookingEntries: [StopMemoEntry] {
        allMemoEntries.filter { $0.kind == .booking }
    }

    var noteEntries: [StopMemoEntry] {
        allMemoEntries.filter { $0.kind == .note }
    }

    var combinedNotesText: String {
        noteEntries.map { $0.content.trimmed }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    mutating func applyMemoEntries(_ entries: [StopMemoEntry]) {
        let cleaned = entries.compactMap { entry -> StopMemoEntry? in
            let text = entry.content.trimmed
            guard !text.isEmpty else { return nil }
            return StopMemoEntry(id: entry.id, kind: entry.kind, content: text)
        }
        memoEntries = cleaned
        bookingCode = cleaned.first(where: { $0.kind == .booking })?.content ?? ""
        notes = cleaned.filter { $0.kind == .note }.map(\.content).joined(separator: "\n")
    }

    func isCompleted(at now: Date) -> Bool {
        if completedAt != nil { return true }
        if manuallyIncomplete == true { return false }
        guard let start else { return false }
        return (scheduledEnd ?? start) < now
    }

    func nextDepartureReminder(after now: Date) -> Date? {
        reminders.filter { $0.label.contains("出发") }
            .compactMap { $0.fireDate(for: self) }
            .filter { $0 >= now && $0 <= (start ?? .distantFuture) }
            .min()
    }
}

enum ChecklistGroup: String, Codable, CaseIterable, Identifiable {
    case preparation, documents, packing, custom

    var id: Self { self }

    var label: String {
        switch self {
        case .preparation: "行前准备"
        case .documents: "证件与资料"
        case .packing: "打包行李"
        case .custom: "自定义"
        }
    }

    var icon: String {
        switch self {
        case .preparation: "list.bullet.rectangle"
        case .documents: "doc.text"
        case .packing: "suitcase.rolling"
        case .custom: "tag"
        }
    }
}

enum ChecklistPhase: String, Codable, Hashable, CaseIterable, Identifiable {
    case beforeDeparture, duringTrip

    var id: Self { self }

    var label: String {
        self == .beforeDeparture ? "行前清单" : "途中清单"
    }
}

enum ChecklistScope: Hashable, CaseIterable, Identifiable {
    case beforeDeparture, duringTrip, all

    var id: Self { self }

    var phase: ChecklistPhase? {
        switch self {
        case .beforeDeparture: .beforeDeparture
        case .duringTrip: .duringTrip
        case .all: nil
        }
    }

    var label: String { phase?.label ?? "总清单" }
}

struct ChecklistProgress: Equatable {
    let completed: Int
    let total: Int
    let beforeCompleted: Int
    let beforeTotal: Int
    let duringTotal: Int

    init(_ items: [ChecklistItem]) {
        let before = items.filter { $0.phase == .beforeDeparture }
        completed = items.filter(\.done).count
        total = items.count
        beforeCompleted = before.filter(\.done).count
        beforeTotal = before.count
        duringTotal = items.count - before.count
    }

    var allDone: Bool { total > 0 && completed == total }
    var beforeDone: Bool { beforeTotal > 0 && beforeCompleted == beforeTotal }
    var fraction: Double { total == 0 ? 0 : Double(completed) / Double(total) }

    var suggestedScope: ChecklistScope {
        if allDone { return .all }
        if beforeDone || (beforeTotal == 0 && duringTotal > 0) { return .duringTrip }
        return .beforeDeparture
    }
}

struct ChecklistItem: Codable, Identifiable {
    var id = UUID()
    var title: String
    var group: ChecklistGroup
    var done = false
    var savedPhase: ChecklistPhase?
    var customGroupTitle: String?
    var sourceStopID: UUID?

    var phase: ChecklistPhase {
        get { savedPhase ?? .beforeDeparture }
        set { savedPhase = newValue }
    }

    var groupTitle: String {
        guard group == .custom, let customGroupTitle, !customGroupTitle.trimmed.isEmpty else {
            return group.label
        }
        return customGroupTitle.trimmed
    }

    static let templateGroups: [ChecklistGroup] = [.preparation, .documents, .packing]

    static let titles: [ChecklistGroup: [String]] = [
        .preparation: ["确认交通和住宿", "准备境外网络", "准备当地付款方式", "保存离线地图"],
        .documents: ["护照及签证", "机票与住宿确认单", "旅行保险"],
        .packing: ["充电器与转换插头", "换洗衣物", "常用药品"]
    ]
}

struct Trip: Codable, Identifiable {
    var id = UUID()
    var title = ""
    var destination = ""
    var start: TravelDay
    var end: TravelDay
    var zoneID: String
    var cover: String?
    var coverImage: Data?
    var coverTheme: CoverTheme?
    var overview: TripOverview?
    var isExample = false
    var stops: [Stop] = []
    var checklist: [ChecklistItem] = []
    var pinnedAt: Date?
    var returnedAt: Date?
    var listPosition: Int?

    enum ListGroup: Int {
        case pinned, current, history
    }

    var listGroup: ListGroup {
        if isHistorical { return .history }
        return pinnedAt == nil ? .current : .pinned
    }

    var isHistorical: Bool { returnedAt != nil }
    var schedulesAlerts: Bool { !isExample && !isHistorical }
    var zone: TimeZone { zoneID.travelZone }

    mutating func addPreparationTemplate(_ group: ChecklistGroup? = nil) {
        let groups = group.map { [$0] } ?? ChecklistItem.templateGroups
        for group in groups {
            var existing = Set(checklist.filter {
                $0.phase == .beforeDeparture && $0.group == group
            }.map { $0.title.trimmed.lowercased() })
            for title in ChecklistItem.titles[group] ?? [] where existing.insert(title.lowercased()).inserted {
                checklist.append(ChecklistItem(title: title, group: group, savedPhase: .beforeDeparture))
            }
        }
    }

    static func comesBeforeInList(_ first: Trip, _ second: Trip) -> Bool {
        if first.listGroup != second.listGroup { return first.listGroup.rawValue < second.listGroup.rawValue }

        switch (first.listPosition, second.listPosition) {
        case (let a?, let b?) where a != b: return a < b
        case (_?, nil): return true
        case (nil, _?): return false
        default: break
        }

        let dateFirst = first.isHistorical ? first.returnedAt : first.pinnedAt
        let dateSecond = second.isHistorical ? second.returnedAt : second.pinnedAt
        if let dateFirst, let dateSecond, dateFirst != dateSecond { return dateFirst > dateSecond }

        if first.isExample != second.isExample { return !first.isExample }
        if first.start != second.start { return first.start < second.start }
        return first.id.uuidString < second.id.uuidString
    }

    var days: [TravelDay] {
        var values: [TravelDay] = []
        var current = start
        while current <= end {
            values.append(current)
            current = current.adding(1)
        }
        return values
    }

    var dateRange: String {
        start == end ? start.display("M月d日") : "\(start.display("M月d日")) – \(end.display("M月d日"))"
    }

    func progress(at now: Date) -> Double {
        let calendar = TravelDay.calendar(zone)
        let departure = calendar.startOfDay(for: start.date(in: zone))
        let finish = calendar.startOfDay(for: end.adding(1).date(in: zone))
        let duration = finish.timeIntervalSince(departure)
        guard duration > 0 else { return now < departure ? 0 : 1 }
        return min(1, max(0, now.timeIntervalSince(departure) / duration))
    }

    func contains(_ day: TravelDay) -> Bool { day >= start && day <= end }

    func today(at now: Date = .now) -> TravelDay { TravelDay(now, in: zone) }

    func initialDay(at now: Date = .now) -> TravelDay {
        let today = today(at: now)
        return contains(today) ? today : start
    }

    func stops(on day: TravelDay, timed: Bool) -> [Stop] {
        stops.filter { $0.day == day && ($0.start != nil) == timed }
    }

    func nextStop(after now: Date) -> Stop? {
        stops.filter { $0.completedAt == nil && ($0.start ?? .distantPast) >= now }
            .min { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }
    }

    mutating func syncMemo(for stop: Stop) {
        let text = stop.combinedNotesText
        guard !text.isEmpty else { return }
        let title = "\(stop.title) · \(text)"
        if let index = checklist.firstIndex(where: { $0.sourceStopID == stop.id }) {
            checklist[index].title = title
        } else {
            checklist.append(ChecklistItem(title: title, group: .preparation, sourceStopID: stop.id))
        }
    }

    mutating func reschedule(_ id: UUID, at time: Date?) {
        guard var stop = stops.first(where: { $0.id == id }) else { return }
        if let time {
            stop.day = TravelDay(time, in: stop.zone)
            if let old = stop.start, let arrival = stop.arrival {
                stop.arrival = time.addingTimeInterval(arrival.timeIntervalSince(old))
            } else if stop.isTransport, let elapsed = stop.unscheduledTravelTime {
                stop.arrival = time.addingTimeInterval(elapsed)
            }
            stop.unscheduledTravelTime = nil
        } else {
            if let arrival = stop.arrival, let departure = stop.start, arrival > departure {
                stop.unscheduledTravelTime = arrival.timeIntervalSince(departure)
            }
            stop.arrival = nil
            stop.completedAt = nil
            stop.manuallyIncomplete = nil
        }
        stop.start = time
        save(stop)
    }

    mutating func save(_ stop: Stop) {
        if checklist.contains(where: { $0.sourceStopID == stop.id }) {
            syncMemo(for: stop)
        }
        if let index = stops.firstIndex(where: { $0.id == stop.id }) {
            if stops[index].day == stop.day && stops[index].start == stop.start {
                stops[index] = stop
                return
            }
            stops.remove(at: index)
        }
        if let next = stops.firstIndex(where: {
            $0.day == stop.day && ($0.start ?? .distantFuture) > (stop.start ?? .distantFuture)
        }) {
            stops.insert(stop, at: next)
        } else {
            stops.append(stop)
        }
    }

    mutating func reorderTimedStop(_ id: UUID, to targetIndex: Int) {
        guard let sourceStop = stops.first(where: { $0.id == id }), sourceStop.start != nil else { return }
        let day = sourceStop.day
        let rawIndices = stops.indices.filter { stops[$0].day == day && stops[$0].start != nil }
        let chronological = rawIndices.sorted { lhs, rhs in
            let a = stops[lhs].start ?? .distantPast
            let b = stops[rhs].start ?? .distantPast
            return a == b ? lhs < rhs : a < b
        }
        var timed = chronological.map { stops[$0] }
        guard let from = timed.firstIndex(where: { $0.id == id }),
              timed.indices.contains(targetIndex), from != targetIndex else { return }

        let originalStarts = timed.map(\.start)
        let moved = timed.remove(at: from)
        timed.insert(moved, at: targetIndex)

        let low = min(from, targetIndex)
        let high = max(from, targetIndex)
        for k in low...high {
            guard let newStart = originalStarts[k] else { continue }
            if let oldStart = timed[k].start, let oldArrival = timed[k].arrival {
                timed[k].arrival = newStart.addingTimeInterval(oldArrival.timeIntervalSince(oldStart))
            }
            timed[k].start = newStart
        }

        let sortedPositions = rawIndices.sorted()
        for (offset, position) in sortedPositions.enumerated() {
            stops[position] = timed[offset]
        }
    }

    mutating func moveStop(_ id: UUID, by step: Int) {
        guard let index = stops.firstIndex(where: { $0.id == id }) else { return }
        let stop = stops[index]
        if stop.start != nil {
            let timed = stops(on: stop.day, timed: true).sorted {
                ($0.start ?? .distantPast) < ($1.start ?? .distantPast)
            }
            guard let current = timed.firstIndex(where: { $0.id == id }) else { return }
            reorderTimedStop(id, to: current + step)
            return
        }
        let group = stops.indices.filter {
            stops[$0].day == stop.day && stops[$0].start == nil
        }
        guard let position = group.firstIndex(of: index), group.indices.contains(position + step) else { return }
        stops.swapAt(index, group[position + step])
    }
}

struct ReminderRequest: Equatable {
    let id: String
    let stopID: UUID
    let title: String
    let subtitle: String
    let fireDate: Date

    static func identifier(for reminder: UUID) -> String { "vouser.reminder.\(reminder.uuidString)" }

    static func upcoming(in trips: [Trip], after now: Date) -> [Self] {
        var result: [Self] = []
        for trip in trips where trip.schedulesAlerts {
            for stop in trip.stops where stop.completedAt == nil {
                for reminder in stop.reminders {
                    guard let date = reminder.fireDate(for: stop), date > now else { continue }
                    result.append(Self(
                        id: identifier(for: reminder.id), stopID: stop.id,
                        title: String((reminder.label.trimmed.isEmpty ? "行程提醒" : reminder.label.trimmed).prefix(60)),
                        subtitle: String(stop.title.trimmed.prefix(60)), fireDate: date
                    ))
                }
            }
        }
        return result.sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }
    }
}

