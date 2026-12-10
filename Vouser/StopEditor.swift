import PhotosUI
import SwiftUI

struct StopEditor: View {
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let trip: Trip
    private let existing: Stop?
    private let onSave: ((Stop) -> Bool)?
    private let remindersFirst: Bool
    @State private var draft: Stop
    @State private var place: TravelPlace
    @State private var segment: JourneySegment
    @State private var timed: Bool
    @State private var start: Date
    @State private var includeArrival: Bool
    @State private var arrival: Date
    @State private var useDuration: Bool
    @State private var duration: Int
    @State private var live: Bool
    @State private var liveMinutes: Int
    @State private var photos: [PhotosPickerItem] = []
    @State private var busy = false
    @State private var issue: EditorIssue?
    @State private var memoEntries: [StopMemoEntry]
    @State private var previewTicket: Ticket?
    @State private var showingCamera = false
    @State private var cameraIssue: CameraPermission.Issue?

    private struct EditorIssue: Identifiable {
        var id: String { message }
        let message: String
        var allowSave = false
    }

    init(trip: Trip, day: TravelDay, existing: Stop? = nil, seed: Stop? = nil,
         remindersFirst: Bool = false, onSave: ((Stop) -> Bool)? = nil) {
        self.trip = trip
        self.existing = existing
        self.onSave = onSave
        self.remindersFirst = remindersFirst
        let stop = existing ?? seed ?? Stop(day: day, zoneID: trip.zoneID)
        let start = stop.start ?? Self.suggestedStart(trip: trip, day: day, zone: stop.zone)
        _draft = State(initialValue: stop)
        _place = State(initialValue: stop.mappedPlace ?? TravelPlace(name: stop.place, address: stop.address))
        _segment = State(initialValue: stop.journey ?? JourneySegment(
            mode: stop.kind == .flight ? .flight : .rail,
            origin: TravelPlace(name: stop.place, address: stop.address)
        ))
        _timed = State(initialValue: existing == nil || stop.start != nil)
        _start = State(initialValue: start)
        _includeArrival = State(initialValue: stop.arrival != nil)
        _arrival = State(initialValue: stop.arrival ?? start.addingTimeInterval(2 * 3600))
        _useDuration = State(initialValue: stop.durationMinutes != nil)
        _duration = State(initialValue: stop.durationMinutes ?? 60)
        _live = State(initialValue: stop.liveLeadMinutes != nil)
        _liveMinutes = State(initialValue: stop.liveLeadMinutes ?? stop.journey?.mode.suggestedLead ?? 30)
        let entries = stop.allMemoEntries
        _memoEntries = State(initialValue: entries.isEmpty
            ? [StopMemoEntry(kind: .booking, content: ""), StopMemoEntry(kind: .note, content: "")]
            : entries)
    }

    private var isTransport: Bool { draft.kind == .flight || draft.kind == .transit }
    private var mode: TravelMode { draft.kind == .flight ? .flight : segment.mode }
    private var travelTitle: String {
        if !draft.title.trimmed.isEmpty { return draft.title.trimmed }
        guard isTransport else { return "" }
        if mode.serviceLabel != nil && !segment.service.trimmed.isEmpty { return "\(mode.label) \(segment.service.trimmed)" }
        if !segment.destination.label.isEmpty { return L("\(mode.label)前往\(segment.destination.label)", "\(mode.label) to \(segment.destination.label)") }
        return ""
    }

    var body: some View {
        let _ = LanguageManager.shared.current
        NavigationStack {
            Form {
                if remindersFirst { reminderSection }
                infoSection
                placeSection
                timeSection
                if !remindersFirst { reminderSection }
                bookingSection
            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle(LocalizedStringKey(existing == nil ? "添加行程" : "编辑行程"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: checkThenSave).disabled(busy || travelTitle.isEmpty)
                }
            }
            .onChange(of: photos) { _, selection in
                guard !selection.isEmpty else { return }
                busy = true
                Task { await importTickets(selection) }
            }
            .sheet(item: $previewTicket) { TicketPreview(ticket: $0) }
            .nativeCameraCapture(isPresented: $showingCamera, issue: $cameraIssue) { image in
                appendCapturedTicket(image)
            }
            .alert(item: $issue) { alert in
                if alert.allowSave {
                    Alert(title: Text("检查行程"),
                          message: Text(alert.message),
                          primaryButton: .default(Text("仍要保存")) { save() },
                          secondaryButton: .cancel(Text("返回修改")))
                } else {
                    Alert(title: Text("请检查填写内容"), message: Text(alert.message),
                          dismissButton: .default(Text("继续编辑")))
                }
            }
        }
    }

    private var infoSection: some View {
        Section("基本信息") {
            Picker("类别", selection: $draft.kind) {
                ForEach(StopKind.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
            }
            TextField(LocalizedStringKey(isTransport ? "名称（可根据班次生成）" : "例如：表参道午餐"), text: $draft.title)
                .accessibilityLabel("行程名称")
            if draft.kind == .transit {
                Picker("交通方式", selection: $segment.mode) {
                    ForEach(TravelMode.allCases.filter { $0 != .flight }) {
                        Label($0.label, systemImage: $0.icon).tag($0)
                    }
                }
            }
            if isTransport, let label = mode.serviceLabel {
                TextField(L("\(label)（选填）", "\(label) (Optional)"), text: $segment.service)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                TextField("航站楼、站台或检票口（选填）", text: $segment.boarding)
            }
        }
        .onChange(of: draft.kind) { _, value in
            if value == .flight { segment.mode = .flight }
            if value == .transit && segment.mode == .flight { segment.mode = .rail }
        }
    }

    @ViewBuilder private var placeSection: some View {
        if isTransport {
            Section("始发地") {
                PlaceEditor(title: "出发地点、车站或机场", place: $segment.origin)
            }
            Section("目的地") {
                PlaceEditor(title: "到达地点、车站或机场", place: $segment.destination)
            }
        } else {
            Section("地点") {
                PlaceEditor(title: "地点名称", place: $place, searchContext: trip.destination)
            }
        }
    }

    private var timeSection: some View {
        Section {
            Toggle("已确定时间", isOn: $timed)
            if timed {
                ZoneLink(title: L(isTransport ? "出发时区" : "当地时区", isTransport ? "Departure Time Zone" : "Local Time Zone"),
                         zoneID: $draft.zoneID, date: start)
                DatePicker(LocalizedStringKey(isTransport ? "出发时间" : "开始时间"), selection: $start,
                           in: trip.start.date(in: draft.zone, hour: 0)...endOfTripDay,
                           displayedComponents: [.date, .hourAndMinute])
                    .environment(\.calendar, TravelDay.calendar(draft.zone))
                    .environment(\.timeZone, draft.zone)
                if isTransport {
                    Toggle("添加到达时间", isOn: $includeArrival)
                    if includeArrival {
                        ZoneLink(title: "到达时区", zoneID: $draft.arrivalZoneID, date: arrival)
                        DatePicker("到达时间", selection: $arrival, displayedComponents: [.date, .hourAndMinute])
                            .environment(\.calendar, TravelDay.calendar(draft.arrivalZone))
                            .environment(\.timeZone, draft.arrivalZone)
                    }
                } else {
                    Toggle("设置预计时长", isOn: $useDuration)
                    if useDuration { LeadTimePicker(title: "预计时长", minutes: $duration, presets: [15, 30, 60, 90, 120, 180, 240], isDuration: true) }
                }
            } else {
                DatePicker("行程日期", selection: unscheduledDay,
                           in: trip.start.date(in: .gmt)...trip.end.date(in: .gmt), displayedComponents: .date)
                    .environment(\.calendar, TravelDay.calendar(.gmt))
                    .environment(\.timeZone, .gmt)
            }
        } header: {
            Text("日期与时间")
        } footer: {
            if !timed { Text("这项行程会显示在当天的「待安排」。") }
            if timed && isTransport { Text("出发和到达分别使用当地的日期与时间。") }
        }
        .onChange(of: segment.origin) { _, origin in
            if isTransport, let zone = origin.zoneID { draft.zoneID = zone }
        }
        .onChange(of: segment.destination) { _, destination in
            if isTransport, let zone = destination.zoneID { draft.arrivalZoneID = zone }
        }
        .onChange(of: place) { _, location in
            if !isTransport, let zone = location.zoneID { draft.zoneID = zone }
        }
        .onChange(of: draft.zoneID) { old, new in
            start = wallTime(of: start, from: old.travelZone, to: new.travelZone)
        }
        .onChange(of: draft.arrivalZoneID) { old, new in
            arrival = wallTime(of: arrival, from: old.travelZone, to: new.travelZone)
        }
        .onChange(of: timed) { _, hasTime in
            if !hasTime { draft.day = TravelDay(start, in: draft.zone) }
            else if TravelDay(start, in: draft.zone) != draft.day {
                start = Self.suggestedStart(trip: trip, day: draft.day, zone: draft.zone)
            }
        }
        .onChange(of: start) { old, new in
            if !includeArrival { arrival = arrival.addingTimeInterval(new.timeIntervalSince(old)) }
        }
        .onChange(of: includeArrival) { _, on in
            if on, arrival <= start { arrival = start.addingTimeInterval(2 * 3600) }
        }
    }

    private var endOfTripDay: Date { trip.end.adding(1).date(in: draft.zone, hour: 0).addingTimeInterval(-1) }

    private var unscheduledDay: Binding<Date> {
        Binding(
            get: { draft.day.date(in: .gmt) },
            set: { draft.day = TravelDay($0, in: .gmt) }
        )
    }

    private var bookingSection: some View {
        Group {
            Section {
                ForEach($memoEntries) { $entry in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Menu {
                                ForEach(StopMemoEntry.Kind.allCases) { kind in
                                    Button {
                                        entry.kind = kind
                                    } label: {
                                        Label(kind.label, systemImage: kind.icon)
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: entry.kind.icon)
                                    Text(entry.kind.shortLabel)
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.system(size: 9, weight: .semibold))
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(entry.kind == .booking ? Palette.accent : Palette.muted)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background((entry.kind == .booking ? Palette.accent : Palette.muted).opacity(0.1), in: .capsule)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                memoEntries.removeAll { $0.id == entry.id }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(L("移除这条\(entry.kind.shortLabel)", "Remove \(entry.kind.shortLabel)"))
                        }
                        if entry.kind == .booking {
                            TextField(entry.kind.placeholder, text: $entry.content, axis: .vertical)
                                .lineLimit(1...4)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                        } else {
                            TextField(entry.kind.placeholder, text: $entry.content, axis: .vertical)
                                .lineLimit(2...6)
                        }
                    }
                    .padding(.vertical, 2)
                }
                Button {
                    memoEntries.append(StopMemoEntry(kind: .booking, content: ""))
                } label: {
                    Label("添加订单 / 预订编号", systemImage: "number.square")
                }
                Button {
                    memoEntries.append(StopMemoEntry(kind: .note, content: ""))
                } label: {
                    Label("添加备注", systemImage: "note.text.badge.plus")
                }
            } header: {
                Text("订单与备注")
            } footer: {
                Text("可添加多条订单号与备注，并在行程卡片中完整展示。")
            }
            Section {
                ForEach($draft.tickets) { $ticket in
                    HStack(spacing: 12) {
                        Button {
                            previewTicket = ticket
                        } label: {
                            TicketThumbnail(data: ticket.image, size: 48)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("预览 \(ticket.title)", "Preview \(ticket.title)"))

                        VStack(alignment: .leading, spacing: 3) {
                            TextField("票券名称", text: $ticket.title)
                                .font(.subheadline.weight(.medium))
                            Text("点击缩略图预览")
                                .font(.caption2)
                                .foregroundStyle(Palette.muted)
                        }

                        Button(role: .destructive) {
                            draft.tickets.removeAll { $0.id == ticket.id }
                        } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L("移除 \(ticket.title)", "Remove \(ticket.title)"))
                    }
                    .padding(.vertical, 2)
                }
                if busy {
                    ProgressView("正在导入票券")
                } else {
                    PhotosPicker(selection: $photos, maxSelectionCount: 8, matching: .images) {
                        Label("从照片添加票券", systemImage: "photo.badge.plus")
                    }
                    Button {
                        CameraPermission.requestAndPresent(
                            onReady: { showingCamera = true },
                            onIssue: { cameraIssue = $0 }
                        )
                    } label: {
                        Label("现场拍摄票券", systemImage: "camera")
                    }
                }
            } header: {
                Text("票券")
            } footer: {
                Text("支持修改票券名称；保存后，即使没有网络也能查看票券。")
            }
        }
    }

    private var reminderSection: some View {
        Group {
            Section {
                ForEach($draft.reminders) { $reminder in
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            TextField("提醒标题", text: $reminder.label)
                            Button(role: .destructive) {
                                draft.reminders.removeAll { $0.id == reminder.id }
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("移除提醒")
                        }
                        Picker("提醒方式", selection: $reminder.kind) {
                            ForEach(ReminderKind.allCases) { Text($0.label).tag($0) }
                        }
                        if reminder.kind == .before {
                            LeadTimePicker(title: "提前时间", minutes: $reminder.minutesBefore,
                                           customMode: Binding(
                                            get: { reminder.customLeadTime ?? !LeadTimePicker.standardPresets.contains(reminder.minutesBefore) },
                                            set: { reminder.customLeadTime = $0 }
                                           ))
                        } else {
                            DatePicker("提醒时间", selection: $reminder.fixedDate, displayedComponents: [.date, .hourAndMinute])
                                .environment(\.calendar, TravelDay.calendar(draft.zone))
                                .environment(\.timeZone, draft.zone)
                        }
                    }
                }
                Menu {
                    if timed {
                        Button(LocalizedStringKey(isTransport ? "出发前通知" : "开始前通知")) { addReminder(kind: .before) }
                        if mode == .flight && isTransport {
                            Button("提前一天提醒值机") { addReminder(kind: .before, label: L("值机提醒", "Check-in Reminder"), minutes: 1440) }
                        }
                    }
                    Button("固定时间通知") { addReminder(kind: .fixed) }
                } label: {
                    Label("添加提醒", systemImage: "bell.badge")
                }
            } header: {
                Text("通知提醒")
            } footer: {
                Text("每项安排可有多条通知。提前提醒会随行程改期，固定提醒保留原时刻。")
            }
            if timed && !trip.isExample {
                Section {
                    Toggle("在锁屏和灵动岛显示", isOn: $live)
                    if live {
                        LeadTimePicker(title: "开始前", minutes: $liveMinutes, presets: [5, 15, 30, 45, 60, 90, 120, 180])
                    }
                } header: {
                    Text("实时活动")
                } footer: {
                    Text("在所选时间前发起倒计时，可独立于通知设置。支持灵动岛的 iPhone 会同时显示在灵动岛上。")
                }
            }
        }
    }

    @AppStorage("activityReminderLead") private var activityLead = 30

    private func addReminder(kind: ReminderKind, label: String? = nil, minutes: Int? = nil) {
        let lead = minutes ?? (isTransport ? mode.suggestedLead : activityLead)
        let defaultTime = max(Date.now.addingTimeInterval(3600), start.addingTimeInterval(-Double(lead) * 60))
        let name = label ?? L(isTransport ? "交通出发提醒" : "活动提醒", isTransport ? "Departure Alert" : "Event Alert")
        draft.reminders.append(TripReminder(label: name, kind: kind, minutesBefore: lead, fixedDate: defaultTime))
    }

    private func wallTime(of date: Date, from old: TimeZone, to new: TimeZone) -> Date {
        let parts = TravelDay.calendar(old).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return TravelDay.calendar(new).date(from: parts) ?? date
    }

    private static func suggestedStart(trip: Trip, day: TravelDay, zone: TimeZone) -> Date {
        let morning = day.at(hour: 9, in: zone)
        let nextSlots = trip.stops(on: day, timed: true).compactMap { stop in
            stop.scheduledEnd?.addingTimeInterval(15 * 60) ?? stop.start?.addingTimeInterval(60 * 60)
        }
        var candidate = max(morning, nextSlots.max() ?? morning)
        let now = Date.now
        if TravelDay(now, in: zone) == day && candidate <= now {
            let halfHour = floor(now.timeIntervalSince1970 / 1_800) + 1
            candidate = Date(timeIntervalSince1970: halfHour * 1_800)
        }
        return min(candidate, day.at(hour: 23, minute: 55, in: zone))
    }

    private func preparedStop() -> Stop {
        var stop = draft
        stop.title = travelTitle
        stop.start = timed ? start : nil
        stop.day = timed ? TravelDay(start, in: draft.zone) : draft.day
        stop.arrival = timed && isTransport && includeArrival ? arrival : nil
        stop.durationMinutes = timed && !isTransport && useDuration ? duration : nil
        stop.liveLeadMinutes = timed && live ? liveMinutes : nil
        stop.applyMemoEntries(memoEntries)
        stop.tickets = stop.tickets.enumerated().map { index, ticket in
            var updated = ticket
            let cleanTitle = ticket.title.trimmed
            updated.title = cleanTitle.isEmpty ? "票券 \(index + 1)" : cleanTitle
            return updated
        }
        if isTransport {
            stop.journey = JourneySegment(mode: mode, origin: segment.origin, destination: segment.destination,
                                          service: mode.serviceLabel == nil ? "" : segment.service.trimmed,
                                          boarding: mode.serviceLabel == nil ? "" : segment.boarding.trimmed)
            stop.mappedPlace = segment.origin.coordinates == nil ? nil : segment.origin
            stop.place = segment.origin.label
            stop.address = segment.origin.address
        } else {
            stop.journey = nil
            stop.mappedPlace = place.coordinates == nil ? nil : place
            stop.place = place.label
            stop.address = place.address
        }
        return stop
    }

    private func checkThenSave() {
        let stop = preparedStop()
        if isTransport {
            guard segment.origin.coordinates != nil else {
                issue = EditorIssue(message: "请在地图上选择出发地点，以便计算路线与时区。")
                return
            }
            guard segment.destination.coordinates != nil else {
                issue = EditorIssue(message: "请在地图上选择到达地点，以便计算路线与时区。")
                return
            }
        } else {
            guard place.coordinates != nil else {
                issue = EditorIssue(message: "请在地图上选择一个地点，以便计算路线、距离与时区。")
                return
            }
        }
        guard trip.contains(stop.day) else {
            issue = EditorIssue(message: "行程日期须在旅行日期范围内。")
            return
        }
        if let arrival = stop.arrival, let start = stop.start, arrival <= start {
            issue = EditorIssue(message: "到达时间须晚于出发时刻。请检查两地的日期和时区。")
            return
        }
        if let minutes = stop.durationMinutes, !(1...1440).contains(minutes) {
            issue = EditorIssue(message: "活动时长请填写 1 至 1440 分钟。")
            return
        }
        if let minutes = stop.liveLeadMinutes, !(1...180).contains(minutes) {
            issue = EditorIssue(message: "实时活动请设置为开始前 1 至 180 分钟。")
            return
        }
        if stop.reminders.contains(where: { $0.kind == .before && !(1...10080).contains($0.minutesBefore) }) {
            issue = EditorIssue(message: "通知提醒请填写开始前 1 至 10080 分钟。")
            return
        }
        let currentTrip = onSave == nil ? (store.trip(trip.id) ?? trip) : trip
        var warnings: [String] = []
        let conflicts = currentTrip.conflicts(with: stop)
        if !conflicts.isEmpty {
            let names = conflicts.prefix(3).map(\.title).joined(separator: L("、", ", "))
            warnings.append(L("与 \(names) 时间重叠。", "Overlaps with \(names)."))
        }
        let now = Date.now
        if stop.reminders.contains(where: { reminder in
            guard let fire = reminder.fireDate(for: stop) else { return true }
            return fire <= now || (reminder.kind == .fixed && fire > (stop.start ?? .distantFuture))
        }) {
            warnings.append(L("部分提醒已过时、晚于行程开始，或在等待开始时间。",
                              "Some reminders are in the past, after start time, or awaiting a start time."))
        }
        if warnings.isEmpty { save() }
        else { issue = EditorIssue(message: warnings.joined(separator: "\n"), allowSave: true) }
    }

    private func save() {
        let stop = preparedStop()
        if let onSave {
            if onSave(stop) { dismiss() }
            return
        }
        guard var latest = store.trip(trip.id) else { return }
        latest.save(stop)
        let oldReminderIDs = Set(existing?.reminders.map(\.id) ?? [])
        let added = stop.reminders.contains { !oldReminderIDs.contains($0.id) }
        if store.save(latest, requestPermission: added) { dismiss() }
    }

    private func importTickets(_ items: [PhotosPickerItem]) async {
        defer { photos = []; busy = false }
        var failures = 0
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let saved = ImportedPhoto.optimizedData(data, maximumSize: 2400, preserveDetail: true) else {
                    failures += 1
                    continue
                }
                var number = draft.tickets.count + 1
                while draft.tickets.contains(where: { $0.title == "票券 \(number)" || $0.title == "Ticket \(number)" }) { number += 1 }
                draft.tickets.append(Ticket(title: L("票券 \(number)", "Ticket \(number)"), image: saved))
            } catch {
                failures += 1
            }
        }
        if failures > 0 {
            issue = EditorIssue(message: L("有 \(failures) 张照片无法读取，请重新选择。",
                                           "\(failures) photo(s) couldn't be read. Please choose again."))
        }
    }

    private func appendCapturedTicket(_ image: UIImage) {
        guard let saved = ImportedPhoto.optimizedData(image, maximumSize: 2400, preserveDetail: true) else {
            issue = EditorIssue(message: L("无法读取拍摄的照片，请重试。", "Couldn't process the captured photo. Please try again."))
            return
        }
        var number = draft.tickets.count + 1
        while draft.tickets.contains(where: { $0.title == "票券 \(number)" || $0.title == "Ticket \(number)" }) { number += 1 }
        draft.tickets.append(Ticket(title: L("票券 \(number)", "Ticket \(number)"), image: saved))
    }
}

