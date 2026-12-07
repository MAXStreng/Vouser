import ImageIO
import PhotosUI
import SwiftUI
import UIKit

struct TripEditor: View {
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Trip
    @State private var template = true
    @State private var validation: String?
    private let isNew: Bool
    var saved: (Trip) -> Void

    init(existing: Trip?, saved: @escaping (Trip) -> Void) {
        let zone = TimeZone.current
        let today = TravelDay(.now, in: zone)
        _draft = State(initialValue: existing ?? Trip(start: today, end: today.adding(2), zoneID: zone.identifier))
        isNew = existing == nil
        self.saved = saved
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("旅行信息") {
                    TextField("旅行名称", text: $draft.title)
                    TextField("目的地", text: $draft.destination)
                    ZoneLink(title: "旅行时区", zoneID: $draft.zoneID)
                }
                Section("旅行日期") {
                    DatePicker("出发日期", selection: dayBinding(\.start), displayedComponents: .date)
                    DatePicker("结束日期", selection: dayBinding(\.end),
                               in: draft.start.date(in: .gmt)..., displayedComponents: .date)
                }
                .environment(\.calendar, TravelDay.calendar(.gmt))
                .environment(\.timeZone, .gmt)

                if isNew {
                    Section("行前清单") { Toggle("添加准备模板", isOn: $template) }
                }
            }
            .navigationTitle(isNew ? "新建旅行" : "编辑旅行")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .disabled(draft.title.trimmed.isEmpty || draft.destination.trimmed.isEmpty)
                }
            }
            .alert("请检查旅行日期", isPresented: Binding(
                get: { validation != nil },
                set: { if !$0 { validation = nil } }
            )) {
                Button("好", role: .cancel) { validation = nil }
            } message: {
                Text(validation ?? "")
            }
        }
    }

    private func dayBinding(_ field: WritableKeyPath<Trip, TravelDay>) -> Binding<Date> {
        Binding {
            draft[keyPath: field].date(in: .gmt)
        } set: { date in
            draft[keyPath: field] = TravelDay(date, in: .gmt)
            if draft.end < draft.start { draft.end = draft.start }
        }
    }

    private func save() {
        guard draft.end < draft.start.adding(366) else {
            validation = "一趟旅行最多安排 366 天。"
            return
        }
        guard draft.stops.allSatisfy({ draft.contains($0.day) }) else {
            validation = "新日期范围外仍有行程。请先移动这些行程，再缩短旅行日期。"
            return
        }
        draft.title = draft.title.trimmed
        draft.destination = draft.destination.trimmed
        if isNew && template {
            draft.checklist = ChecklistGroup.allCases.flatMap { group in
                (ChecklistItem.titles[group] ?? []).map { ChecklistItem(title: $0, group: group) }
            }
        }
        if store.save(draft) {
            saved(draft)
            dismiss()
        }
    }
}

struct ZoneLink: View {
    let title: String
    @Binding var zoneID: String

    var body: some View {
        NavigationLink {
            ZonePicker(selection: $zoneID)
        } label: {
            LabeledContent(title, value: zoneID.zoneLabel)
        }
    }
}

private struct ZonePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: String
    @State private var query = ""
    private static let choices = Array(Set(TimeZone.knownTimeZoneIdentifiers + ["GMT"])).sorted()
    private static let cities: [String: String] = [
        "Asia/Tokyo": "东京", "Asia/Shanghai": "北京 上海 中国", "Asia/Singapore": "新加坡",
        "Asia/Hong_Kong": "香港", "Asia/Taipei": "台北", "Asia/Seoul": "首尔",
        "Asia/Bangkok": "曼谷", "Asia/Kuala_Lumpur": "吉隆坡", "Asia/Dubai": "迪拜",
        "Europe/London": "伦敦", "Europe/Paris": "巴黎", "Europe/Rome": "罗马",
        "America/Los_Angeles": "洛杉矶", "America/New_York": "纽约",
        "America/Vancouver": "温哥华", "America/Toronto": "多伦多",
        "Australia/Sydney": "悉尼", "Pacific/Auckland": "奥克兰", "Pacific/Honolulu": "檀香山"
    ]

    var body: some View {
        let search = query.trimmed
        List {
            ForEach(Self.choices.filter {
                search.isEmpty || $0.localizedCaseInsensitiveContains(search)
                    || $0.zoneLabel.localizedCaseInsensitiveContains(search)
                    || (Self.cities[$0]?.contains(search) ?? false)
            }, id: \.self) { identifier in
                Button {
                    selection = identifier
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(Self.cities[identifier] ?? identifier.zoneLabel)
                                .foregroundStyle(.primary)
                            Text(identifier).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if selection == identifier { Image(systemName: "checkmark").foregroundStyle(Palette.mint) }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "搜索城市或时区")
        .navigationTitle("选择时区")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct StopEditor: View {
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let trip: Trip
    private let existing: Stop?
    @State private var draft: Stop
    @State private var timed: Bool
    @State private var start: Date
    @State private var includeArrival: Bool
    @State private var arrival: Date
    @State private var photos: [PhotosPickerItem] = []
    @State private var busy = false
    @State private var issue: EditorIssue?

    private struct EditorIssue: Identifiable {
        var id: String { message }
        let message: String
        var allowSave = false
    }

    init(trip: Trip, day: TravelDay, existing: Stop? = nil) {
        self.trip = trip
        self.existing = existing
        let stop = existing ?? Stop(day: day, zoneID: trip.zoneID)
        let start = stop.start ?? stop.day.at(hour: 9, in: stop.zone)
        _draft = State(initialValue: stop)
        _timed = State(initialValue: existing == nil || stop.start != nil)
        _start = State(initialValue: start)
        _includeArrival = State(initialValue: existing == nil || stop.arrival != nil)
        _arrival = State(initialValue: stop.arrival ?? start.addingTimeInterval(3 * 3600))
    }

    var body: some View {
        NavigationStack {
            Form {
                infoSection
                timeSection
                placeSection
                ticketSection
                reminderSection
            }
            .navigationTitle(existing == nil ? "添加行程" : "编辑行程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: checkThenSave).disabled(busy || draft.title.trimmed.isEmpty)
                }
            }
            .onChange(of: photos) { _, selection in
                guard !selection.isEmpty else { return }
                busy = true
                Task { await importTickets(selection) }
            }
            .alert(item: $issue) { alert in
                if alert.allowSave {
                    Alert(title: Text("请检查提醒"),
                          message: Text(alert.message),
                          primaryButton: .default(Text("仍要保存")) { save() },
                          secondaryButton: .cancel(Text("返回修改")))
                } else {
                    Alert(title: Text("无法继续"), message: Text(alert.message), dismissButton: .default(Text("好")))
                }
            }
        }
    }

    private var infoSection: some View {
        Section("基本信息") {
            TextField("例如：表参道午餐", text: $draft.title)
                .accessibilityLabel("行程名称")
            Picker("类别", selection: $draft.kind) {
                ForEach(StopKind.allCases) {
                    Label($0.label, systemImage: $0.icon).tag($0)
                }
            }
        }
    }

    private var timeSection: some View {
        Section {
            Toggle("已确定时间", isOn: $timed)
            if timed {
                ZoneLink(title: draft.kind == .flight ? "出发时区" : "当地时区", zoneID: $draft.zoneID)
                DatePicker(draft.kind == .flight ? "起飞时间" : "开始时间", selection: $start,
                           in: trip.start.date(in: draft.zone, hour: 0)...endOfTripDay,
                           displayedComponents: [.date, .hourAndMinute])
                    .environment(\.calendar, TravelDay.calendar(draft.zone))
                    .environment(\.timeZone, draft.zone)
                if draft.kind == .flight {
                    Toggle("添加到达时间", isOn: $includeArrival)
                    if includeArrival {
                        ZoneLink(title: "到达时区", zoneID: $draft.arrivalZoneID)
                        DatePicker("到达时间", selection: $arrival, displayedComponents: [.date, .hourAndMinute])
                            .environment(\.calendar, TravelDay.calendar(draft.arrivalZone))
                            .environment(\.timeZone, draft.arrivalZone)
                    }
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
            if timed && draft.kind == .flight { Text("分别输入出发地与到达地的当地日期和时间。") }
        }
        .onChange(of: draft.zoneID) { old, new in
            start = wallTime(of: start, from: old.travelZone, to: new.travelZone)
        }
        .onChange(of: draft.arrivalZoneID) { old, new in
            arrival = wallTime(of: arrival, from: old.travelZone, to: new.travelZone)
        }
        .onChange(of: timed) { _, hasTime in
            if !hasTime { draft.day = TravelDay(start, in: draft.zone) }
            else { start = draft.day.at(hour: 9, in: draft.zone) }
        }
        .onChange(of: start) { old, new in
            if existing?.arrival == nil { arrival = arrival.addingTimeInterval(new.timeIntervalSince(old)) }
        }
    }

    private var endOfTripDay: Date { trip.end.adding(1).date(in: draft.zone, hour: 0).addingTimeInterval(-1) }

    private var unscheduledDay: Binding<Date> {
        Binding(
            get: { draft.day.date(in: .gmt) },
            set: { draft.day = TravelDay($0, in: .gmt) }
        )
    }

    private var placeSection: some View {
        Section("地点和订单") {
            TextField("地点名称", text: $draft.place)
            TextField("详细地址（用于导航）", text: $draft.address, axis: .vertical)
                .lineLimit(1...3)
            TextField("预订编号", text: $draft.bookingCode)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
            TextField("备注", text: $draft.notes, axis: .vertical).lineLimit(2...6)
        }
    }

    private var ticketSection: some View {
        Section {
            ForEach(draft.tickets) { ticket in
                HStack {
                    Label(ticket.title, systemImage: "ticket")
                    Spacer()
                    Button(role: .destructive) {
                        draft.tickets.removeAll { $0.id == ticket.id }
                    } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("移除 \(ticket.title)")
                }
            }
            if busy {
                ProgressView("正在导入票券")
            } else {
                PhotosPicker(selection: $photos, maxSelectionCount: 8, matching: .images) {
                    Label("从照片添加票券", systemImage: "photo.badge.plus")
                }
            }
        } header: {
            Text("票券")
        } footer: {
            Text("保存后，即使没有网络也能查看票券。")
        }
    }

    private var reminderSection: some View {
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
                        Stepper("提前 \(reminder.minutesBefore) 分钟", value: $reminder.minutesBefore, in: 1...10080)
                        TextField("提前分钟数", value: $reminder.minutesBefore, format: .number)
                            .keyboardType(.numberPad)
                            .accessibilityLabel("提前分钟数")
                    } else {
                        DatePicker("提醒时间", selection: $reminder.fixedDate,
                                   displayedComponents: [.date, .hourAndMinute])
                            .environment(\.calendar, TravelDay.calendar(draft.zone))
                            .environment(\.timeZone, draft.zone)
                    }
                }
            }
            Button("添加提醒", systemImage: "bell.badge") {
                let defaultTime = max(.now.addingTimeInterval(3600), start.addingTimeInterval(-2700))
                draft.reminders.append(TripReminder(kind: timed ? .before : .fixed, fixedDate: defaultTime))
            }
        } header: {
            Text("提醒")
        } footer: {
            Text("提前提醒会随行程改期，固定提醒会保留原来的时刻。")
        }
    }

    private func wallTime(of date: Date, from old: TimeZone, to new: TimeZone) -> Date {
        let parts = TravelDay.calendar(old).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return TravelDay.calendar(new).date(from: parts) ?? date
    }

    private func preparedStop() -> Stop {
        var stop = draft
        stop.title = stop.title.trimmed
        stop.start = timed ? start : nil
        stop.day = timed ? TravelDay(start, in: draft.zone) : draft.day
        stop.arrival = timed && stop.kind == .flight && includeArrival ? arrival : nil
        return stop
    }

    private func checkThenSave() {
        let stop = preparedStop()
        guard trip.contains(stop.day) else {
            issue = EditorIssue(message: "行程日期须在旅行日期范围内。")
            return
        }
        if let arrival = stop.arrival, let start = stop.start, arrival <= start {
            issue = EditorIssue(message: "到达时间须晚于出发时刻。请检查两地的日期和时区。")
            return
        }
        if stop.reminders.contains(where: { $0.kind == .before && !(1...10080).contains($0.minutesBefore) }) {
            issue = EditorIssue(message: "请输入 1 至 10080 分钟的提前时间。")
            return
        }

        let now = Date.now
        let warning = stop.reminders.contains { reminder in
            guard let fire = reminder.fireDate(for: stop) else { return true }
            if fire <= now { return true }
            return reminder.kind == .fixed && fire > (stop.start ?? .distantFuture)
        }
        if warning {
            issue = EditorIssue(message: "部分提醒已过时、晚于行程开始，或在等待开始时间。请确认设定。",
                                allowSave: true)
        } else {
            save()
        }
    }

    private func save() {
        guard var latest = store.trip(trip.id) else { return }
        let stop = preparedStop()
        latest.save(stop)
        let oldReminderIDs = Set(existing?.reminders.map(\.id) ?? [])
        let added = stop.reminders.contains { !oldReminderIDs.contains($0.id) }
        if store.save(latest, requestPermission: added) { dismiss() }
    }

    private func importTickets(_ items: [PhotosPickerItem]) async {
        defer {
            photos = []
            busy = false
        }
        var failures = 0
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 2400
                      ] as CFDictionary),
                      let saved = UIImage(cgImage: image).pngData() else {
                    failures += 1
                    continue
                }
                var number = draft.tickets.count + 1
                while draft.tickets.contains(where: { $0.title == "票券 \(number)" }) { number += 1 }
                draft.tickets.append(Ticket(title: "票券 \(number)", image: saved))
            } catch {
                failures += 1
            }
        }
        if failures > 0 { issue = EditorIssue(message: "有 \(failures) 张照片无法读取，请重新选择。") }
    }
}

