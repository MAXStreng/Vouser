import SwiftUI
import UIKit
import UserNotifications

struct StopDetail: View {
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let tripID: UUID
    let stopID: UUID
    @State private var isEditing = false
    @State private var remindersFirst = false
    @State private var confirmDelete = false
    @State private var ticket: Ticket?
    @State private var copiedEntryID: UUID?
    @State private var calendarStatusText: String?
    @State private var syncingCalendar = false

    var body: some View {
        NavigationStack {
            if let trip = store.trip(tripID), let stop = trip.stops.first(where: { $0.id == stopID }) {
                ZStack {
                    TravelBackground()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            header(stop)
                            location(stop)
                            if !trip.isHistorical { reminders(stop, tripTitle: trip.title, example: trip.isExample) }
                            if !trip.isHistorical || !stop.bookingEntries.isEmpty || !stop.tickets.isEmpty {
                                booking(stop, allowsEditing: !trip.isHistorical && trip.canEdit)
                            }
                            if !stop.noteEntries.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    sectionTitle("备注", icon: "text.alignleft")
                                    ForEach(Array(stop.noteEntries.enumerated()), id: \.element.id) { index, entry in
                                        if index > 0 { Divider() }
                                        Text(entry.content)
                                            .foregroundStyle(Palette.ink)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .textSelection(.enabled)
                                    }
                                }
                                .padding(15).frame(maxWidth: .infinity, alignment: .leading).travelPanel()
                            }
                        }
                        .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 28)
                        .frame(maxWidth: 640).frame(maxWidth: .infinity)
                    }
                }
                .navigationTitle("行程详情")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("关闭", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                    }
                    if !trip.isHistorical && trip.canEdit {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu {
                                Button("编辑行程", systemImage: "pencil") { edit() }
                                let order = trip.stops(on: stop.day, timed: stop.start != nil)
                                if let index = order.firstIndex(where: { $0.id == stop.id }) {
                                    Button("上移", systemImage: "arrow.up") { move(by: -1) }.disabled(index == 0)
                                    Button("下移", systemImage: "arrow.down") { move(by: 1) }
                                        .disabled(index == order.count - 1)
                                }
                                Button("删除行程", systemImage: "trash", role: .destructive) { confirmDelete = true }
                            } label: {
                                Label("行程选项", systemImage: "ellipsis").labelStyle(.iconOnly)
                            }
                        }
                    }
                }
                .sheet(isPresented: $isEditing) {
                    StopEditor(trip: trip, day: stop.day, existing: stop, remindersFirst: remindersFirst)
                }
                .sheet(item: $ticket) { TicketPreview(ticket: $0) }
                .alert("删除这项行程？", isPresented: $confirmDelete) {
                    Button("取消", role: .cancel) {}
                    Button("删除", role: .destructive) {
                        guard var latest = store.trip(tripID) else { return }
                        latest.stops.removeAll { $0.id == stop.id }
                        if store.save(latest) { dismiss() }
                    }
                } message: {
                    Text("已保存的票券和提醒会一起移除。")
                }
                .onChange(of: stop.bookingEntries) { _, _ in copiedEntryID = nil }
            } else {
                ContentUnavailableView("此行程已移除", systemImage: "calendar.badge.exclamationmark")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                    }
            }
        }
    }

    private func header(_ stop: Stop) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                KindIcon(kind: stop.kind, size: 44, icon: stop.displayIcon)
                VStack(alignment: .leading, spacing: 3) {
                    Text(stop.displayKind).font(.caption.weight(.semibold)).foregroundStyle(Palette.kind(stop.kind))
                    Text(stop.title).font(.title.bold()).foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            Divider()
            if stop.isTransport && stop.start != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        departure(stop)
                        if let arrival = stop.arrivalLabel {
                            Spacer(minLength: 6)
                            Image(systemName: stop.displayIcon).foregroundStyle(Palette.muted).accessibilityHidden(true)
                            Spacer(minLength: 6)
                            clock("到达", time: arrival, zone: stop.arrivalZoneID)
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        departure(stop)
                        if let arrival = stop.arrivalLabel {
                            clock("到达", time: arrival, zone: stop.arrivalZoneID)
                        }
                    }
                }
            } else {
                Label(stop.day.display("M月d日 EEEE"), systemImage: "calendar")
                    .foregroundStyle(Palette.muted)
                if stop.start != nil {
                    Label("\(stop.timeLabel) · \(stop.zoneID.zoneLabel)", systemImage: "clock")
                        .foregroundStyle(Palette.accent)
                    if let end = stop.scheduledEnd {
                        Text(L("预计结束 \(end.travelText("M月d日 HH:mm", in: stop.zone))",
                               "Ends around \(end.travelText("M月d日 HH:mm", in: stop.zone))"))
                            .font(.caption).foregroundStyle(Palette.muted)
                    }
                } else {
                    Label("待安排", systemImage: "clock").foregroundStyle(Palette.muted)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).travelPanel()
    }

    private func departure(_ stop: Stop) -> some View {
        clock("出发", time: "\(stop.day.display("M月d日")) \(stop.timeLabel)", zone: stop.zoneID)
    }

    private func clock(_ title: String, time: String, zone: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Palette.muted)
            Text(time).font(.system(.headline, design: .rounded)).foregroundStyle(Palette.ink)
            Text(zone.zoneLabel).font(.caption).foregroundStyle(Palette.accent)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder private func location(_ stop: Stop) -> some View {
        if let journey = stop.journey {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle("交通路线", icon: journey.mode.icon)
                if !journey.service.isEmpty {
                    LabeledContent(journey.mode.serviceLabel ?? "班次", value: journey.service)
                }
                if !journey.boarding.isEmpty { LabeledContent("登乘信息", value: journey.boarding) }
                endpoint("出发地点", place: journey.origin)
                endpoint("到达地点", place: journey.destination)
                if journey.origin.source == .openStreetMap || journey.destination.source == .openStreetMap {
                    OpenStreetMapCredit()
                }
            }
            .padding(15).frame(maxWidth: .infinity, alignment: .leading).travelPanel()
        } else if let url = stop.navigationURL {
            VStack(alignment: .leading, spacing: 9) {
                sectionTitle("地点", icon: "mappin")
                if !stop.place.trimmed.isEmpty {
                    Text(stop.place).font(.body.weight(.medium)).foregroundStyle(Palette.ink)
                }
                if !stop.address.trimmed.isEmpty {
                    Text(stop.address).font(.subheadline).foregroundStyle(Palette.muted).textSelection(.enabled)
                }
                Button("在 Apple 地图中导航", systemImage: "location.fill") { openURL(url) }
                    .buttonStyle(.glassProminent)
                    .padding(.top, 4)
                if stop.navigablePlace.source == .openStreetMap { OpenStreetMapCredit() }
            }
            .padding(15).frame(maxWidth: .infinity, alignment: .leading).travelPanel()
        }
    }

    @ViewBuilder private func endpoint(_ label: String, place: TravelPlace) -> some View {
        if !place.label.isEmpty {
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(label).font(.caption).foregroundStyle(Palette.muted)
                    Text(place.label).font(.subheadline.weight(.semibold))
                    if !place.address.isEmpty && place.address != place.label {
                        Text(place.address).font(.caption).foregroundStyle(Palette.muted).textSelection(.enabled)
                    }
                }
                Spacer(minLength: 4)
                if let url = place.directionsURL() {
                    Button(L("导航到\(label)", "Navigate to \(label)"), systemImage: "location") { openURL(url) }
                        .labelStyle(.iconOnly).buttonStyle(.glass)
                }
            }
        }
    }

    private func booking(_ stop: Stop, allowsEditing: Bool) -> some View {
        let bookings = stop.bookingEntries
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("订单与票券", icon: "ticket")
            ForEach(Array(bookings.enumerated()), id: \.element.id) { index, entry in
                if index > 0 { Divider() }
                let isCopied = copiedEntryID == entry.id
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(bookings.count > 1 ? L("预订编号 \(index + 1)", "Booking Ref \(index + 1)") : L("预订编号", "Booking Ref"))
                            .font(.caption).foregroundStyle(Palette.muted)
                        Text(entry.content)
                            .font(.system(.body, design: .monospaced, weight: .medium))
                            .foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button {
                        UIPasteboard.general.string = entry.content
                        copiedEntryID = entry.id
                    } label: {
                        Label {
                            Text(LocalizedStringKey(isCopied ? "已复制" : "复制"))
                        } icon: {
                            Image(systemName: isCopied ? "checkmark" : "document.on.document")
                                .foregroundStyle(isCopied ? Palette.success : Palette.accent)
                        }
                    }
                    .buttonStyle(.glass)
                }
            }
            ForEach(stop.tickets) { current in
                Button {
                    ticket = current
                } label: {
                    HStack(spacing: 12) {
                        TicketThumbnail(data: current.image, size: 42)
                        Text(current.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.caption)
                    }
                    .foregroundStyle(Palette.ink)
                    .padding(10).background(Palette.accent.opacity(0.09), in: .rect(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityHint("离线打开票券")
            }
            if allowsEditing && stop.tickets.isEmpty {
                Button("添加票券", systemImage: "photo.badge.plus") { edit() }
                    .buttonStyle(.glass)
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading).travelPanel()
    }

    private func reminders(_ stop: Stop, tripTitle: String, example: Bool) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            sectionTitle("提醒", icon: "bell")
            ForEach(stop.reminders) { reminder in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(reminder.label.trimmed.isEmpty ? L("行程提醒", "Trip Reminder") : reminder.label)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                        if let date = reminder.fireDate(for: stop) {
                            Text("\(reminder.kind.label) · \(date.travelText("M月d日 HH:mm", in: stop.zone))")
                                .font(.caption).foregroundStyle(Palette.muted)
                        }
                    }
                    Spacer()
                    Text(store.reminderStatus(reminder, for: stop, example: example))
                        .font(.caption.weight(.medium)).foregroundStyle(Palette.accent)
                }
            }
            if !example, let lead = stop.liveLeadMinutes, let activation = stop.liveActivationDate {
                Divider()
                HStack {
                    Label("实时活动", systemImage: "timer").font(.subheadline.weight(.semibold))
                    Spacer()
                    TimelineView(.periodic(from: .now, by: 1)) { clock in
                        Text(store.live.status(for: stop, at: clock.date))
                            .font(.caption).foregroundStyle(Palette.accent)
                    }
                }
                Text(L("开始前 \(lead) 分钟 · \(activation.travelText("M月d日 HH:mm", in: stop.zone))",
                       "\(lead) min before · \(activation.travelText("M月d日 HH:mm", in: stop.zone))"))
                    .font(.caption).foregroundStyle(Palette.muted)
                if !store.live.isEnabled {
                    Button("打开 App 设置", systemImage: "gear") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }.buttonStyle(.glass)
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { clock in
                        if !store.live.runningStopIDs.contains(stop.id),
                           (!store.live.scheduledStopIDs.contains(stop.id) || activation <= clock.date),
                           (stop.start ?? .distantPast) > clock.date {
                            Button("重新开启实时活动", systemImage: "arrow.clockwise") {
                                store.live.retry(stop, in: store.trips)
                            }.buttonStyle(.glass)
                        }
                    }
                }
            }
            Button(LocalizedStringKey(stop.reminders.isEmpty ? "添加提醒" : "编辑提醒"), systemImage: "bell.badge") {
                edit(reminders: true)
            }.buttonStyle(.glass)
            if !example && stop.start != nil {
                Button(LocalizedStringKey(syncingCalendar ? "正在写入日历" : "写入系统日历"), systemImage: "calendar.badge.plus") {
                    syncingCalendar = true
                    Task {
                        defer { syncingCalendar = false }
                        do {
                            let outcome = try await TripCalendarWriter.syncStop(stop, tripTitle: tripTitle)
                            switch outcome {
                            case .created: calendarStatusText = L("已写入系统日历", "Added to iOS Calendar")
                            case .updated: calendarStatusText = L("已更新系统日历日程", "Updated iOS Calendar event")
                            case .missingStartTime: calendarStatusText = L("请先为这项行程安排开始时间", "Set a start time first")
                            case .permissionRequired: calendarStatusText = L("请先在「隐私与权限」中开启日历完全访问", "Enable Full Calendar Access in Privacy & Permissions")
                            }
                        } catch {
                            calendarStatusText = L("未能写入系统日历，请稍后重试", "Couldn't add to iOS Calendar. Please try again.")
                        }
                    }
                }
                .buttonStyle(.glass)
                .disabled(syncingCalendar)
                if let calendarStatusText {
                    Text(calendarStatusText)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
            }
            if !example && !stop.reminders.isEmpty && store.authorization == .denied {
                Button("打开通知设置", systemImage: "gear") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.glass)
            } else if !example && (store.reminderSyncFailed || (!stop.reminders.isEmpty && store.authorization == .notDetermined)) {
                Button("重新安排提醒", systemImage: "arrow.clockwise") { store.syncNotifications(requestPermission: true) }
                    .buttonStyle(.glass)
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading).travelPanel()
    }

    private func sectionTitle(_ label: String, icon: String) -> some View {
        Label(LocalizedStringKey(label), systemImage: icon)
            .font(.headline).foregroundStyle(Palette.ink)
            .accessibilityAddTraits(.isHeader)
    }

    private func edit(reminders: Bool = false) {
        remindersFirst = reminders
        isEditing = true
    }

    private func move(by step: Int) {
        guard var latest = store.trip(tripID) else { return }
        latest.moveStop(stopID, by: step)
        store.save(latest)
    }
}

struct TicketThumbnail: View {
    let data: Data
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "ticket")
                    .font(.subheadline)
                    .foregroundStyle(Palette.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.accent.opacity(0.1))
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Palette.edge, lineWidth: 1)
        }
    }
}

struct TicketPreview: View {
    @Environment(\.dismiss) private var dismiss
    let ticket: Ticket
    @State private var zoom: CGFloat = 1
    @GestureState private var magnification: CGFloat = 1

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                if let image = UIImage(data: ticket.image) {
                    let scale = min(max(zoom * magnification, 1), 4)
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: image)
                            .resizable().scaledToFit()
                            .frame(width: max(proxy.size.width - 24, 1) * scale,
                                   height: max(proxy.size.height - 24, 1) * scale)
                            .padding(12)
                            .accessibilityLabel(ticket.title)
                            .onTapGesture(count: 2) { zoom = zoom == 1 ? 2 : 1 }
                    }
                    .simultaneousGesture(MagnifyGesture()
                        .updating($magnification) { value, state, _ in state = value.magnification }
                        .onEnded { value in zoom = min(max(zoom * value.magnification, 1), 4) })
                } else {
                    ContentUnavailableView("无法读取票券", systemImage: "ticket")
                }
            }
            .background(Palette.background)
            .navigationTitle(ticket.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
    }
}

