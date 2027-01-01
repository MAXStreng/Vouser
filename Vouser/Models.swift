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

    var isEnglish: Bool {
        switch self {
        case .english:
            return true
        case .chinese:
            return false
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? ""
            if !preferred.isEmpty {
                return !preferred.hasPrefix("zh")
            }
            return Locale.autoupdatingCurrent.language.languageCode?.identifier != "zh"
        }
    }

    var locale: Locale {
        switch self {
        case .system: .autoupdatingCurrent
        case .chinese: Locale(identifier: "zh_Hans_CN")
        case .english: Locale(identifier: "en_US")
        }
    }

    var defaultClock: TravelClock {
        switch self {
        case .system:
            let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .autoupdatingCurrent) ?? "H"
            return (format.contains("h") || format.contains("K")) ? .twelveHour : .twentyFourHour
        case .chinese:
            return .twentyFourHour
        case .english:
            return .twelveHour
        }
    }

    var defaultDistance: TravelDistance {
        switch self {
        case .system:
            return Locale.autoupdatingCurrent.measurementSystem == .metric ? .metric : .imperial
        case .chinese:
            return .metric
        case .english:
            return .imperial
        }
    }
}

func L(_ zh: String, _ en: String, language: TravelFormatLanguage = .current) -> String {
    language.isEnglish ? en : zh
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

    static var current: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: "travelDistance") ?? "") ?? .metric
    }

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
            formatter.dateFormat = clock.hourCycle == "h12" ? (language.isEnglish ? "h:mm a" : "ah:mm") : "HH:mm"
        case "M月d日 HH:mm":
            let date = travelText("M月d日", in: zone, language: language, clock: clock)
            return "\(date) \(travelText("HH:mm", in: zone, language: language, clock: clock))"
        case "yyyy年M月d日 HH:mm":
            let date = travelText("yyyy年M月d日", in: zone, language: language, clock: clock)
            return "\(date) \(travelText("HH:mm", in: zone, language: language, clock: clock))"
        case "M月d日": formatter.setLocalizedDateFormatFromTemplate("MMM d")
        case "M月d日 EEE": formatter.setLocalizedDateFormatFromTemplate("MMM d EEE")
        case "M月d日 EEEE": formatter.setLocalizedDateFormatFromTemplate("MMM d EEEE")
        case "yyyy年M月": formatter.setLocalizedDateFormatFromTemplate("y MMM")
        case "yyyy年M月d日": formatter.setLocalizedDateFormatFromTemplate("y MMM d")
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
        case .flight: L("航班", "Flight")
        case .hotel: L("酒店", "Hotel")
        case .transit: L("交通", "Transit")
        case .sight: L("景点", "Sight")
        case .dining: L("餐厅", "Dining")
        case .event: L("活动 / 事件", "Event")
        case .custom: L("自定义", "Custom")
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
    var label: String { self == .before ? L("开始前", "Before Start") : L("固定时间", "Fixed Time") }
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
    var walletCategoryID: String? = nil
    var walletSortOrder: Int? = nil
    var walletPinnedAt: Date? = nil
    var walletCode: String? = nil
    var walletNote: String? = nil
    var walletToneRaw: String? = nil
}

struct StopMemoEntry: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case booking, note

        var id: Self { self }

        var label: String {
            switch self {
            case .booking: L("订单 / 预订编号", "Booking Reference")
            case .note: L("备注", "Note")
            }
        }

        var shortLabel: String {
            switch self {
            case .booking: L("订单号", "Booking #")
            case .note: L("备注", "Note")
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
            case .booking: L("输入预订编号或订单信息", "Enter booking code or reference")
            case .note: L("输入备注内容", "Enter note details")
            }
        }
    }

    var id = UUID()
    var kind: Kind = .note
    var content = ""

    var displayText: String {
        let text = content.trimmed
        return kind == .booking ? L("预约号 \(text)", "Ref \(text)") : text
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
    var timeLabel: String { start?.travelText("HH:mm", in: zone) ?? L("待安排", "Unscheduled") }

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
        case .preparation: L("行前准备", "Preparation")
        case .documents: L("证件与资料", "Documents")
        case .packing: L("打包行李", "Packing")
        case .custom: L("自定义", "Custom")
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
        self == .beforeDeparture ? L("行前清单", "Pre-Trip") : L("途中清单", "During Trip")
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

    var label: String { phase?.label ?? L("总清单", "All Items") }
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

    static func localizedTitles(for language: TravelFormatLanguage = .current) -> [ChecklistGroup: [String]] {
        guard language.isEnglish else { return titles }
        return [
            .preparation: ["Confirm transport & lodging", "Set up mobile data / eSIM", "Prepare local payment methods", "Save offline maps"],
            .documents: ["Passport & visa", "Flight & hotel confirmations", "Travel insurance"],
            .packing: ["Chargers & power adapters", "Spare clothes", "Essential medication"]
        ]
    }
}

struct TripCollaborationMeta: Codable, Equatable, Hashable {
    enum Role: String, Codable, Hashable {
        case owner, edit, view

        var label: String {
            switch self {
            case .owner: L("创建者", "Owner")
            case .edit: L("协作", "Edit")
            case .view: L("查看", "View")
            }
        }
    }

    struct Collaborator: Codable, Identifiable, Equatable, Hashable {
        let uid: String
        var username: String
        var role: String // "pending" | "edit" | "view"
        var updatedAt: Int? = nil

        var id: String { uid }

        enum CodingKeys: String, CodingKey {
            case uid, username, role
            case updatedAt = "updated_at"
        }

        var roleLabel: String {
            switch role {
            case "edit": L("协作编辑", "Can Edit")
            case "view": L("仅查看", "View Only")
            default: L("待同意", "Pending")
            }
        }
    }

    var shareID: String
    var ownerUID: String
    var ownerUsername: String
    var role: Role
    var isActive: Bool
    var collaborators: [Collaborator] = []
    var version: Int = 1

    var activeCollaborators: [Collaborator] {
        collaborators.filter { $0.role == "edit" || $0.role == "view" }
    }

    var pendingCollaborators: [Collaborator] {
        collaborators.filter { $0.role == "pending" }
    }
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
    var collaboration: TripCollaborationMeta? = nil

    enum ListGroup: Int {
        case pinned, current, history
    }

    var listGroup: ListGroup {
        if isHistorical { return .history }
        return pinnedAt == nil ? .current : .pinned
    }

    var isHistorical: Bool { returnedAt != nil }
    var canEdit: Bool { collaboration?.role != .view }
    var isSharedCollaborator: Bool { collaboration != nil && collaboration?.role != .owner }
    var schedulesAlerts: Bool { !isExample && !isHistorical }
    var zone: TimeZone { zoneID.travelZone }

    mutating func addPreparationTemplate(_ group: ChecklistGroup? = nil) {
        let groups = group.map { [$0] } ?? ChecklistItem.templateGroups
        let templateTitles = ChecklistItem.localizedTitles()
        for group in groups {
            var existing = Set(checklist.filter {
                $0.phase == .beforeDeparture && $0.group == group
            }.map { $0.title.trimmed.lowercased() })
            for title in templateTitles[group] ?? [] where existing.insert(title.lowercased()).inserted {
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
                        title: String((reminder.label.trimmed.isEmpty ? L("行程提醒", "Trip Reminder") : reminder.label.trimmed).prefix(60)),
                        subtitle: String(stop.title.trimmed.prefix(60)), fireDate: date
                    ))
                }
            }
        }
        return result.sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }
    }
}

enum WalletCardTone: String, Codable, CaseIterable, Identifiable, Hashable {
    case accent, aqua, violet, amber, success, muted

    var id: Self { self }

    var label: String {
        switch self {
        case .accent: L("主题色", "Accent")
        case .aqua: L("海天蓝", "Ocean")
        case .violet: L("星辰紫", "Violet")
        case .amber: L("暖阳橙", "Amber")
        case .success: L("森屿绿", "Forest")
        case .muted: L("雅致灰", "Slate")
        }
    }
}

enum WalletGroupingMode: String, Codable, CaseIterable, Identifiable {
    case content, trip

    var id: Self { self }

    var label: String {
        switch self {
        case .content: L("按内容", "By Category")
        case .trip: L("按旅行", "By Trip")
        }
    }

    var icon: String {
        switch self {
        case .content: "square.grid.2x2"
        case .trip: "suitcase.rolling"
        }
    }
}

struct WalletCardSortKey: Equatable {
    var id: String
    var title: String
    var added: Date
    var sortOrder: Int?
    var pinnedAt: Date?
}

enum WalletSortMode: String, Codable, CaseIterable, Identifiable {
    case manual, newest, oldest, name

    var id: Self { self }

    var label: String {
        switch self {
        case .manual: L("手动排序", "Manual")
        case .newest: L("最近添加", "Newest")
        case .oldest: L("最早添加", "Oldest")
        case .name: L("名称排序", "Name")
        }
    }

    var icon: String {
        switch self {
        case .manual: "arrow.up.arrow.down"
        case .newest: "clock.arrow.circlepath"
        case .oldest: "clock"
        case .name: "textformat.abc"
        }
    }

    func comesBefore(_ lhs: WalletCardSortKey, _ rhs: WalletCardSortKey) -> Bool {
        if (lhs.pinnedAt != nil) != (rhs.pinnedAt != nil) {
            return lhs.pinnedAt != nil
        }
        if let leftPin = lhs.pinnedAt, let rightPin = rhs.pinnedAt, leftPin != rightPin {
            return leftPin > rightPin
        }

        switch self {
        case .manual:
            switch (lhs.sortOrder, rhs.sortOrder) {
            case let (a?, b?) where a != b: return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
            if lhs.added != rhs.added { return lhs.added > rhs.added }
        case .newest:
            if lhs.added != rhs.added { return lhs.added > rhs.added }
        case .oldest:
            if lhs.added != rhs.added { return lhs.added < rhs.added }
        case .name:
            let ordered = lhs.title.localizedStandardCompare(rhs.title)
            if ordered != .orderedSame { return ordered == .orderedAscending }
            if lhs.added != rhs.added { return lhs.added > rhs.added }
            return lhs.id < rhs.id
        }

        let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
        if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
        return lhs.id < rhs.id
    }
}

struct WalletCategory: Codable, Identifiable, Hashable {
    static let identityID = "identity"
    static let transportID = "transport"
    static let hotelID = "hotel"
    static let admissionID = "admission"
    static let insuranceID = "insurance"
    static let otherID = "other"

    var id: String
    var name: String
    var icon: String
    var tone: WalletCardTone
    var isBuiltIn: Bool
    var sortOrder: Int

    var canDelete: Bool { id != Self.otherID }

    func displayName(language: TravelFormatLanguage = .current) -> String {
        switch id {
        case Self.identityID where name == "证件签证": L("证件签证", "IDs & Visas", language: language)
        case Self.transportID where name == "交通票务": L("交通票务", "Transit & Flights", language: language)
        case Self.hotelID where name == "住宿凭证": L("住宿凭证", "Stays & Hotels", language: language)
        case Self.admissionID where name == "门票预约": L("门票预约", "Tickets & Passes", language: language)
        case Self.insuranceID where name == "保险与财务": L("保险与财务", "Insurance & Finance", language: language)
        case Self.otherID where name == "其他票券": L("其他票券", "Other", language: language)
        default: name
        }
    }

    static let defaultCategories: [WalletCategory] = [
        WalletCategory(id: identityID, name: "证件签证", icon: "person.text.rectangle.fill",
                       tone: .accent, isBuiltIn: true, sortOrder: 0),
        WalletCategory(id: transportID, name: "交通票务", icon: "airplane",
                       tone: .aqua, isBuiltIn: true, sortOrder: 1),
        WalletCategory(id: hotelID, name: "住宿凭证", icon: "bed.double.fill",
                       tone: .violet, isBuiltIn: true, sortOrder: 2),
        WalletCategory(id: admissionID, name: "门票预约", icon: "ticket.fill",
                       tone: .amber, isBuiltIn: true, sortOrder: 3),
        WalletCategory(id: insuranceID, name: "保险与财务", icon: "shield.lefthalf.filled",
                       tone: .success, isBuiltIn: true, sortOrder: 4),
        WalletCategory(id: otherID, name: "其他票券", icon: "folder.fill",
                       tone: .muted, isBuiltIn: true, sortOrder: 5)
    ]

    static let availableIcons: [String] = [
        "ticket.fill", "person.text.rectangle.fill", "airplane", "tram.fill",
        "bed.double.fill", "fork.knife", "bag.fill", "creditcard.fill",
        "shield.lefthalf.filled", "doc.text.fill", "qrcode", "building.columns.fill",
        "car.fill", "key.fill", "cross.case.fill", "star.fill",
        "bookmark.fill", "folder.fill"
    ]

    static func defaultCategoryID(for stopKind: StopKind) -> String {
        switch stopKind {
        case .flight, .transit: transportID
        case .hotel: hotelID
        case .sight, .event: admissionID
        case .dining, .custom: otherID
        }
    }
}

struct WalletCategoryCatalog: Codable, Equatable {
    var categories: [WalletCategory]

    init(categories: [WalletCategory] = WalletCategory.defaultCategories) {
        var cleaned = categories.sorted { $0.sortOrder < $1.sortOrder }
        if !cleaned.contains(where: { $0.id == WalletCategory.otherID }),
           let otherDefault = WalletCategory.defaultCategories.first(where: { $0.id == WalletCategory.otherID }) {
            cleaned.append(otherDefault)
        }
        for index in cleaned.indices {
            cleaned[index].sortOrder = index
        }
        self.categories = cleaned
    }

    func resolvedCategoryID(_ rawID: String?) -> String {
        guard let rawID, categories.contains(where: { $0.id == rawID }) else {
            return WalletCategory.otherID
        }
        return rawID
    }

    func category(for rawID: String?) -> WalletCategory {
        let resolved = resolvedCategoryID(rawID)
        return categories.first(where: { $0.id == resolved })
            ?? WalletCategory.defaultCategories.last!
    }

    @discardableResult
    mutating func addCustom(name: String, icon: String, tone: WalletCardTone) -> WalletCategory? {
        let trimmed = name.trimmed
        guard !trimmed.isEmpty else { return nil }
        let created = WalletCategory(id: "custom-\(UUID().uuidString)", name: trimmed,
                                     icon: icon, tone: tone, isBuiltIn: false, sortOrder: categories.count)
        if let otherIndex = categories.firstIndex(where: { $0.id == WalletCategory.otherID }) {
            categories.insert(created, at: otherIndex)
        } else {
            categories.append(created)
        }
        normalizeOrder()
        return categories.first(where: { $0.id == created.id })
    }

    @discardableResult
    mutating func update(id: String, name: String, icon: String, tone: WalletCardTone) -> Bool {
        let trimmed = name.trimmed
        guard !trimmed.isEmpty, let index = categories.firstIndex(where: { $0.id == id }) else { return false }
        categories[index].name = trimmed
        categories[index].icon = icon
        categories[index].tone = tone
        return true
    }

    @discardableResult
    mutating func delete(id: String) -> Bool {
        guard id != WalletCategory.otherID,
              let index = categories.firstIndex(where: { $0.id == id }) else { return false }
        categories.remove(at: index)
        normalizeOrder()
        return true
    }

    mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let valid = source.filter { categories.indices.contains($0) }.sorted()
        guard !valid.isEmpty else { return }
        let clampedDestination = min(max(destination, 0), categories.count)
        let moved = valid.map { categories[$0] }
        for index in valid.reversed() {
            categories.remove(at: index)
        }
        let removedBeforeDestination = valid.filter { $0 < clampedDestination }.count
        let insertIndex = min(max(clampedDestination - removedBeforeDestination, 0), categories.count)
        categories.insert(contentsOf: moved, at: insertIndex)
        normalizeOrder()
    }

    mutating func restoreDefaults() {
        let existingIDs = Set(categories.map(\.id))
        let missing = WalletCategory.defaultCategories.filter { !existingIDs.contains($0.id) }
        guard !missing.isEmpty else { return }
        if let otherIndex = categories.firstIndex(where: { $0.id == WalletCategory.otherID }) {
            categories.insert(contentsOf: missing, at: otherIndex)
        } else {
            categories.append(contentsOf: missing)
        }
        normalizeOrder()
    }

    var hasMissingBuiltInDefaults: Bool {
        let existingIDs = Set(categories.map(\.id))
        return WalletCategory.defaultCategories.contains { !existingIDs.contains($0.id) }
    }

    private mutating func normalizeOrder() {
        if !categories.contains(where: { $0.id == WalletCategory.otherID }),
           let otherDefault = WalletCategory.defaultCategories.first(where: { $0.id == WalletCategory.otherID }) {
            categories.append(otherDefault)
        }
        for index in categories.indices {
            categories[index].sortOrder = index
        }
    }
}

enum OnboardingStep: Int, CaseIterable, Identifiable, Hashable {
    case welcome = 0
    case itinerary = 1
    case mapLocation = 2
    case notifications = 3
    case liveActivity = 4
    case walletAndTools = 5
    case ready = 6

    var id: Int { rawValue }

    static let guidedSteps: [OnboardingStep] = [
        .welcome, .itinerary, .mapLocation, .notifications, .liveActivity, .walletAndTools
    ]
}

struct OnboardingPermissionGate: Equatable {
    var termsAccepted: Bool = false
    var amapConsentGranted: Bool = false
    var calendarFullAccessGranted: Bool = false
    var locationAlwaysGranted: Bool = false
    var notificationsGranted: Bool = false
    var liveActivitiesEnabled: Bool = false
    var bluetoothGranted: Bool = false

    var allGranted: Bool {
        termsAccepted
            && amapConsentGranted
            && calendarFullAccessGranted
            && locationAlwaysGranted
            && notificationsGranted
            && liveActivitiesEnabled
            && bluetoothGranted
    }

    var missingCount: Int {
        [
            termsAccepted,
            amapConsentGranted,
            calendarFullAccessGranted,
            locationAlwaysGranted,
            notificationsGranted,
            liveActivitiesEnabled,
            bluetoothGranted
        ].filter { !$0 }.count
    }

    var missingLabels: [String] {
        var labels: [String] = []
        if !termsAccepted { labels.append(L("Vouser 隐私与条款", "Vouser Privacy & Terms")) }
        if !amapConsentGranted { labels.append(L("高德底图授权", "Amap Map Consent")) }
        if !calendarFullAccessGranted { labels.append(L("日历完全访问", "Full Calendar Access")) }
        if !locationAlwaysGranted { labels.append(L("地图定位始终允许", "Always Location Access")) }
        if !notificationsGranted { labels.append(L("通知提醒", "Notifications")) }
        if !liveActivitiesEnabled { labels.append(L("实时活动", "Live Activities")) }
        if !bluetoothGranted { labels.append(L("蓝牙", "Bluetooth")) }
        return labels
    }

    func canAdvance(from step: OnboardingStep) -> Bool {
        switch step {
        case .welcome: termsAccepted && amapConsentGranted
        case .itinerary: calendarFullAccessGranted
        case .mapLocation: locationAlwaysGranted && amapConsentGranted
        case .notifications: notificationsGranted
        case .liveActivity: liveActivitiesEnabled
        case .walletAndTools: bluetoothGranted
        case .ready: true
        }
    }

    var canSkip: Bool { allGranted }
}

// MARK: - Home Currency, Regional Formatting & Multi-Book Travel Ledger

enum TravelHomeCurrency {
    static let storageKey = "travelHomeCurrency"
    static let defaultCode = "CNY"
    static let supportedCodes: [String] = [
        "CNY", "USD", "JPY", "EUR", "GBP", "HKD", "TWD", "KRW", "SGD", "AUD", "CAD", "THB", "CHF", "MYR", "NZD"
    ]

    static var current: String {
        let saved = UserDefaults.standard.string(forKey: storageKey)?.uppercased() ?? defaultCode
        return supportedCodes.contains(saved) ? saved : defaultCode
    }

    static func displayName(for code: String, language: TravelFormatLanguage = .current) -> String {
        let upper = code.uppercased()
        switch upper {
        case "CNY": return L("人民币 (CNY)", "Chinese Yuan (CNY)", language: language)
        case "USD": return L("美元 (USD)", "US Dollar (USD)", language: language)
        case "JPY": return L("日元 (JPY)", "Japanese Yen (JPY)", language: language)
        case "EUR": return L("欧元 (EUR)", "Euro (EUR)", language: language)
        case "GBP": return L("英镑 (GBP)", "British Pound (GBP)", language: language)
        case "HKD": return L("港元 (HKD)", "Hong Kong Dollar (HKD)", language: language)
        case "TWD": return L("新台币 (TWD)", "New Taiwan Dollar (TWD)", language: language)
        case "KRW": return L("韩元 (KRW)", "South Korean Won (KRW)", language: language)
        case "SGD": return L("新加坡元 (SGD)", "Singapore Dollar (SGD)", language: language)
        case "AUD": return L("澳元 (AUD)", "Australian Dollar (AUD)", language: language)
        case "CAD": return L("加元 (CAD)", "Canadian Dollar (CAD)", language: language)
        case "THB": return L("泰铢 (THB)", "Thai Baht (THB)", language: language)
        case "CHF": return L("瑞士法郎 (CHF)", "Swiss Franc (CHF)", language: language)
        case "MYR": return L("马来西亚林吉特 (MYR)", "Malaysian Ringgit (MYR)", language: language)
        case "NZD": return L("新西兰元 (NZD)", "New Zealand Dollar (NZD)", language: language)
        default:
            if let localized = language.locale.localizedString(forCurrencyCode: upper) {
                return "\(localized) (\(upper))"
            }
            return upper
        }
    }
}

enum TravelCurrencyFormat {
    private static let zeroDecimalCurrencies: Set<String> = ["JPY", "KRW"]

    static func maximumFractionDigits(for code: String) -> Int {
        zeroDecimalCurrencies.contains(code.uppercased()) ? 0 : 2
    }

    static func format(_ amount: Double, currency code: String,
                       language: TravelFormatLanguage = .current,
                       trimZeroDecimals: Bool = false) -> String {
        let upper = code.uppercased()
        let formatter = NumberFormatter()
        formatter.locale = language.locale
        formatter.numberStyle = .currency
        formatter.currencyCode = upper
        let maxDigits = maximumFractionDigits(for: upper)
        formatter.maximumFractionDigits = maxDigits
        if trimZeroDecimals || maxDigits == 0 {
            formatter.minimumFractionDigits = 0
        } else {
            formatter.minimumFractionDigits = maxDigits
        }
        return formatter.string(from: NSNumber(value: amount)) ?? "\(upper) \(number(amount, maxDigits: maxDigits, language: language))"
    }

    static func formatDecimal(_ amount: Decimal, currency code: String,
                              language: TravelFormatLanguage = .current,
                              trimZeroDecimals: Bool = false) -> String {
        let doubleValue = NSDecimalNumber(decimal: amount).doubleValue
        return format(doubleValue, currency: code, language: language, trimZeroDecimals: trimZeroDecimals)
    }

    static func number(_ value: Double, minDigits: Int = 0, maxDigits: Int = 2,
                       language: TravelFormatLanguage = .current) -> String {
        value.formatted(.number.precision(.fractionLength(minDigits...maxDigits)).locale(language.locale))
    }
}

enum TravelExchangeRates {
    /// Approximate baseline units per 1 USD used as offline fallback when live quotes are unavailable.
    static let unitsPerUSD: [String: Double] = [
        "USD": 1.0,
        "CNY": 7.24,
        "JPY": 152.5,
        "EUR": 0.92,
        "GBP": 0.785,
        "HKD": 7.78,
        "TWD": 32.3,
        "KRW": 1395.0,
        "SGD": 1.34,
        "AUD": 1.54,
        "CAD": 1.40,
        "THB": 34.4,
        "CHF": 0.88,
        "MYR": 4.44,
        "NZD": 1.69
    ]

    static func convert(_ amount: Double, from source: String, to target: String,
                        customRatesToUSD: [String: Double]? = nil,
                        cachedPairs: [String: Double]? = nil) -> Double {
        let fromCode = source.uppercased()
        let toCode = target.uppercased()
        if fromCode == toCode { return amount }
        if let direct = cachedPairs?["\(fromCode)_\(toCode)"], direct > 0 {
            return amount * direct
        }
        if let reverse = cachedPairs?["\(toCode)_\(fromCode)"], reverse > 0 {
            return amount / reverse
        }
        let sourcePerUSD = customRatesToUSD?[fromCode] ?? unitsPerUSD[fromCode]
        let targetPerUSD = customRatesToUSD?[toCode] ?? unitsPerUSD[toCode]
        guard let sourcePerUSD, let targetPerUSD, sourcePerUSD > 0 else { return amount }
        return (amount / sourcePerUSD) * targetPerUSD
    }

    static func rate(from source: String, to target: String,
                     customRatesToUSD: [String: Double]? = nil,
                     cachedPairs: [String: Double]? = nil) -> Double {
        convert(1.0, from: source, to: target, customRatesToUSD: customRatesToUSD, cachedPairs: cachedPairs)
    }
}

enum ExpenseCategory: String, Codable, CaseIterable, Identifiable, Hashable {
    case dining, transport, lodging, tickets, shopping, other

    var id: Self { self }

    var label: String {
        switch self {
        case .dining: L("餐饮", "Dining")
        case .transport: L("交通", "Transit")
        case .lodging: L("住宿", "Lodging")
        case .tickets: L("门票玩乐", "Tickets")
        case .shopping: L("购物", "Shopping")
        case .other: L("其他", "Other")
        }
    }

    var icon: String {
        switch self {
        case .dining: "fork.knife"
        case .transport: "tram.fill"
        case .lodging: "bed.double.fill"
        case .tickets: "ticket.fill"
        case .shopping: "bag.fill"
        case .other: "square.grid.2x2.fill"
        }
    }

    var tone: WalletCardTone {
        switch self {
        case .dining: .amber
        case .transport: .aqua
        case .lodging: .violet
        case .tickets: .accent
        case .shopping: .success
        case .other: .muted
        }
    }
}

enum ExpenseSplitMode: String, Codable, CaseIterable, Identifiable, Hashable {
    case equal, custom, payerOnly

    var id: Self { self }

    var label: String {
        switch self {
        case .equal: L("平均分摊 (AA)", "Split Equally")
        case .custom: L("自定义分摊", "Custom Split")
        case .payerOnly: L("仅付款人承担", "Payer Only")
        }
    }

    var icon: String {
        switch self {
        case .equal: "person.2.fill"
        case .custom: "slider.horizontal.3"
        case .payerOnly: "person.fill"
        }
    }
}

struct LedgerMember: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var isSelf: Bool = false
    var colorTone: WalletCardTone = .accent

    static func selfDisplayName(language: TravelFormatLanguage = .current) -> String {
        let profile = (UserDefaults.standard.string(forKey: "profileName") ?? "").trimmed
        if profile.isEmpty {
            return L("我", "Me", language: language)
        }
        return L("\(profile)（我）", "\(profile) (Me)", language: language)
    }

    func displayName(language: TravelFormatLanguage = .current) -> String {
        isSelf ? Self.selfDisplayName(language: language) : name
    }
}

struct LedgerEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var amount: Double
    var taxAmount: Double? = nil
    var currency: String
    var category: ExpenseCategory = .other
    var date: Date = Date()
    var paidByMemberID: UUID?
    var participantMemberIDs: [UUID] = []
    var customShares: [UUID: Double]? = nil
    var splitMode: ExpenseSplitMode = .equal
    var note: String = ""
    var receiptImages: [Data]? = nil
    var linkedStopID: UUID? = nil
    var createdAt: Date = Date()

    var totalAmount: Double {
        amount + max(0, taxAmount ?? 0)
    }

    func resolvedPayerID(in members: [LedgerMember]) -> UUID? {
        if let paidByMemberID, members.contains(where: { $0.id == paidByMemberID }) {
            return paidByMemberID
        }
        return members.first(where: \.isSelf)?.id ?? members.first?.id
    }

    func resolvedParticipants(in members: [LedgerMember]) -> [UUID] {
        let valid = Set(members.map(\.id))
        let filtered = participantMemberIDs.filter { valid.contains($0) }
        if !filtered.isEmpty { return filtered }
        return members.map(\.id)
    }

    func shares(in convertedAmount: Double, members: [LedgerMember]) -> [UUID: Double] {
        guard !members.isEmpty, convertedAmount > 0 else { return [:] }
        switch splitMode {
        case .payerOnly:
            guard let payer = resolvedPayerID(in: members) else { return [:] }
            return [payer: convertedAmount]
        case .custom:
            if let customShares, !customShares.isEmpty {
                let validIDs = Set(members.map(\.id))
                let raw = customShares.filter { validIDs.contains($0.key) && $0.value > 0 }
                let sum = raw.values.reduce(0, +)
                if sum > 0 {
                    return raw.mapValues { convertedAmount * ($0 / sum) }
                }
            }
            fallthrough
        case .equal:
            let targets = resolvedParticipants(in: members)
            guard !targets.isEmpty else { return [:] }
            let each = convertedAmount / Double(targets.count)
            return Dictionary(uniqueKeysWithValues: targets.map { ($0, each) })
        }
    }
}

enum LedgerCoverStyle: String, Codable, CaseIterable, Identifiable, Hashable {
    case sunset, ocean, aurora, forest, midnight, terracotta

    var id: Self { self }

    var label: String {
        switch self {
        case .sunset: L("暮光橙", "Sunset")
        case .ocean: L("海天蓝", "Ocean")
        case .aurora: L("极光紫", "Aurora")
        case .forest: L("森屿绿", "Forest")
        case .midnight: L("星夜靛", "Midnight")
        case .terracotta: L("赤陶棕", "Terracotta")
        }
    }
}

struct LedgerMemberBalance: Identifiable, Equatable {
    var id: UUID { member.id }
    let member: LedgerMember
    let paid: Double
    let owed: Double
    var net: Double { paid - owed }
}

struct LedgerSettlementTransfer: Identifiable, Equatable {
    let id = UUID()
    let fromMember: LedgerMember
    let toMember: LedgerMember
    let amount: Double
    let currency: String
}

struct TravelLedgerBook: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var subtitle: String = ""
    var defaultCurrency: String = TravelHomeCurrency.defaultCode
    var budget: Double? = nil
    var linkedTripID: UUID? = nil
    var coverStyle: LedgerCoverStyle = .sunset
    var coverImage: Data? = nil
    var icon: String = "book.closed.fill"
    var members: [LedgerMember] = [
        LedgerMember(name: L("我", "Me"), isSelf: true, colorTone: .accent)
    ]
    var entries: [LedgerEntry] = []
    var isPinned: Bool = false
    var pinnedAt: Date? = nil
    var archivedAt: Date? = nil
    var listPosition: Int? = nil
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    enum ListGroup: Hashable {
        case active, archived
    }

    var isArchived: Bool { archivedAt != nil }
    var listGroup: ListGroup { isArchived ? .archived : .active }

    static let availableIcons: [String] = [
        "book.closed.fill", "creditcard.fill", "banknote.fill", "airplane",
        "fork.knife", "bag.fill", "car.fill", "bed.double.fill",
        "ticket.fill", "globe.asia.australia.fill", "sparkles", "star.fill"
    ]

    func total(in currency: String,
               customRatesToUSD: [String: Double]? = nil,
               cachedPairs: [String: Double]? = nil) -> Double {
        entries.reduce(0) { sum, entry in
            sum + TravelExchangeRates.convert(entry.totalAmount, from: entry.currency, to: currency,
                                              customRatesToUSD: customRatesToUSD, cachedPairs: cachedPairs)
        }
    }

    func categoryTotals(in currency: String,
                        customRatesToUSD: [String: Double]? = nil,
                        cachedPairs: [String: Double]? = nil) -> [(category: ExpenseCategory, amount: Double)] {
        var bucket: [ExpenseCategory: Double] = [:]
        for entry in entries {
            let value = TravelExchangeRates.convert(entry.totalAmount, from: entry.currency, to: currency,
                                                    customRatesToUSD: customRatesToUSD, cachedPairs: cachedPairs)
            bucket[entry.category, default: 0] += value
        }
        return bucket.map { ($0.key, $0.value) }.sorted { $0.1 > $1.1 }
    }

    func dailyTotals(in currency: String,
                     zone: TimeZone = .current,
                     customRatesToUSD: [String: Double]? = nil,
                     cachedPairs: [String: Double]? = nil) -> [(day: TravelDay, amount: Double)] {
        var bucket: [TravelDay: Double] = [:]
        for entry in entries {
            let day = TravelDay(entry.date, in: zone)
            let value = TravelExchangeRates.convert(entry.totalAmount, from: entry.currency, to: currency,
                                                    customRatesToUSD: customRatesToUSD, cachedPairs: cachedPairs)
            bucket[day, default: 0] += value
        }
        return bucket.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 }
    }

    func memberBalances(in currency: String,
                        customRatesToUSD: [String: Double]? = nil,
                        cachedPairs: [String: Double]? = nil) -> [LedgerMemberBalance] {
        guard !members.isEmpty else { return [] }
        var paidByID: [UUID: Double] = [:]
        var owedByID: [UUID: Double] = [:]

        for entry in entries {
            let converted = TravelExchangeRates.convert(entry.totalAmount, from: entry.currency, to: currency,
                                                        customRatesToUSD: customRatesToUSD, cachedPairs: cachedPairs)
            if let payerID = entry.resolvedPayerID(in: members) {
                paidByID[payerID, default: 0] += converted
            }
            for (memberID, share) in entry.shares(in: converted, members: members) {
                owedByID[memberID, default: 0] += share
            }
        }

        return members.map { member in
            LedgerMemberBalance(
                member: member,
                paid: paidByID[member.id, default: 0],
                owed: owedByID[member.id, default: 0]
            )
        }
    }

    func settlements(in currency: String,
                     customRatesToUSD: [String: Double]? = nil,
                     cachedPairs: [String: Double]? = nil) -> [LedgerSettlementTransfer] {
        let balances = memberBalances(in: currency, customRatesToUSD: customRatesToUSD, cachedPairs: cachedPairs)
        let threshold = 0.01
        var debtors = balances.filter { $0.net < -threshold }.map { ($0.member, -$0.net) }.sorted { $0.1 > $1.1 }
        var creditors = balances.filter { $0.net > threshold }.map { ($0.member, $0.net) }.sorted { $0.1 > $1.1 }
        var result: [LedgerSettlementTransfer] = []

        var i = 0
        var j = 0
        while i < debtors.count && j < creditors.count {
            let transferAmount = min(debtors[i].1, creditors[j].1)
            if transferAmount >= threshold {
                result.append(LedgerSettlementTransfer(
                    fromMember: debtors[i].0,
                    toMember: creditors[j].0,
                    amount: transferAmount,
                    currency: currency
                ))
            }
            debtors[i].1 -= transferAmount
            creditors[j].1 -= transferAmount
            if debtors[i].1 < threshold { i += 1 }
            if creditors[j].1 < threshold { j += 1 }
        }
        return result
    }
}

struct TripPhotoItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var tripID: UUID
    var fileName: String
    var capturedAt: Date = Date()
    var latitude: Double? = nil
    var longitude: Double? = nil
    var placeName: String? = nil
    var matchedStopID: UUID? = nil
    var caption: String = ""
    var addedAt: Date = Date()

    var hasLocation: Bool {
        latitude != nil && longitude != nil
    }
}



