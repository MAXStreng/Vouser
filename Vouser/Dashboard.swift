import SwiftUI
import UIKit
import Observation

struct Dashboard: View {
    @Environment(TripStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let trip: Trip
    var addStop: (TravelDay) -> Void
    var openStop: (UUID) -> Void
    @State private var selectedDay: TravelDay?
    @State private var dayDirection: CGFloat = 1
    @State private var dateScroll = ScrollPosition(idType: TravelDay.self)
    @State private var itineraryHeight: CGFloat = 0
    @State private var remainingScroll: CGFloat = .greatestFiniteMagnitude
    @State private var minimumItineraryHeight: CGFloat = 0
    @State private var legModes: [UUID: TransitMode] = [:]
    @State private var actionStop: Stop?
    @State private var hideCompleted = false
    @State private var activeSheet: DashboardSheet?

    private struct QuickScheduleTarget: Identifiable {
        let id: UUID
        let day: TravelDay
        let zoneID: String
        let title: String
    }

    private struct TicketCollection: Identifiable {
        let id = UUID()
        let title: String
        let tickets: [Ticket]
    }

    private struct GapPickerTarget: Identifiable {
        let id = UUID()
        let candidates: [Stop]
        let interval: DateInterval
    }

    private enum DashboardSheet: Identifiable {
        case route(TravelDay)
        case ideas(TravelDay, recommended: Bool)
        case quickSchedule(QuickScheduleTarget)
        case tickets(TicketCollection)
        case gapPicker(GapPickerTarget)

        var id: String {
            switch self {
            case .route(let day): "route-\(day)"
            case .ideas(let day, let recommended): "ideas-\(day)-\(recommended)"
            case .quickSchedule(let target): "schedule-\(target.id)"
            case .tickets(let collection): "tickets-\(collection.id)"
            case .gapPicker(let target): "gap-\(target.id)"
            }
        }
    }

    var body: some View {
        TimelineView(.everyMinute) { clock in
            let now = clock.date
            let today = trip.today(at: now)
            let current = selectedDay.flatMap { trip.contains($0) ? $0 : nil } ?? trip.initialDay(at: now)
            let todayStops = trip.stops(on: today, timed: true).sorted { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }
            let next = todayStops.first { $0.completedAt == nil && ($0.start ?? .distantPast) >= now }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12, pinnedViews: [.sectionHeaders]) {
                    TripCover(trip: trip, progress: trip.progress(at: now),
                              routeTitle: current == today ? "今日路线" : "当日路线",
                              openRoute: { activeSheet = .route(current) })
                    if current == today, let next {
                        nextCard(next, previous: todayStops.last { ($0.start ?? .distantFuture) < (next.start ?? .distantPast) }, now: now)
                    }
                    sectionHeader(current: current, today: today)
                    Section {
                        ZStack(alignment: .top) {
                            itinerary(for: current, nextID: next?.id, now: now)
                                .id(current)
                                .transition(.asymmetric(
                                    insertion: reduceMotion ? .opacity : .offset(x: dayDirection * 24).combined(with: .opacity),
                                    removal: .identity
                                ))
                        }
                        .clipped()
                        .frame(minHeight: minimumItineraryHeight, alignment: .top)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                            itineraryHeight = height
                        }
                    } header: {
                        HStack(spacing: 8) {
                            dayPicker(current: current, today: today)
                            GlassIconButton(icon: "plus", title: "添加行程") { addStop(current) }
                        }
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: .rect(cornerRadius: 16))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 9)
                .padding(.bottom, 25)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .contentMargins(.bottom, 28, for: .scrollContent)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(0, geometry.contentSize.height + geometry.contentInsets.bottom
                    - geometry.containerSize.height - geometry.contentOffset.y)
            } action: { _, remaining in
                remainingScroll = remaining
                if minimumItineraryHeight > 0 && remaining >= minimumItineraryHeight + 8 {
                    minimumItineraryHeight = 0
                }
            }
            .scrollIndicators(.hidden)
        }
        .confirmationDialog("行程操作", isPresented: Binding(
            get: { actionStop != nil }, set: { if !$0 { actionStop = nil } }
        ), presenting: actionStop) { stop in
            stopActions(stop)
        }
        .sheet(item: $activeSheet) { item in
            switch item {
            case .route(let day):
                DailyRouteSheet(trip: trip, day: day)
            case .ideas(let day, let recommended):
                DayIdeasSheet(trip: trip, day: day, recommended: recommended)
            case .quickSchedule(let target):
                QuickScheduleSheet(day: target.day, zoneID: target.zoneID, title: target.title, initialTime: trip.stops.first { $0.id == target.id }?.start) { date in
                    schedule(target.id, at: date)
                }
            case .tickets(let collection):
                StopTicketsSheet(title: collection.title, tickets: collection.tickets)
            case .gapPicker(let target):
                GapPickerSheet(candidates: target.candidates, interval: target.interval) { stop, date in
                    schedule(stop.id, at: date)
                }
            }
        }
    }

    private func nextCard(_ stop: Stop, previous: Stop?, now: Date) -> some View {
        let origin = previous?.journey?.destination ?? previous?.navigablePlace ?? trip.overview?.origin
        let distance = origin?.approximateDistance(to: stop.navigablePlace)
        let walking = legModes[stop.id].map { $0 == .foot } ?? distance.map { $0 < 2500 }
        let url = stop.navigablePlace.directionsURL(mode: walking.map { $0 ? "walking" : "driving" })
        return VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label("下一站", systemImage: "location.north.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.accent)
                Spacer()
                if let when = stop.start {
                    Text(countdownText(to: when, now: now))
                        .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Palette.accent.opacity(0.12), in: Capsule())
                }
            }
            Button {
                openStop(stop.id)
            } label: {
                HStack(spacing: 12) {
                    KindIcon(kind: stop.kind, size: 42, icon: stop.displayIcon)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(stop.title).font(.title3.bold()).foregroundStyle(Palette.ink)
                        if let place = stop.routeText ?? (stop.mapQuery.isEmpty ? nil : stop.mapQuery) {
                            Text(place)
                                .font(.caption).foregroundStyle(Palette.muted)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.muted)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("查看行程详情")
            if url != nil || stop.nextDepartureReminder(after: now) != nil {
                HStack(spacing: 8) {
                    if let walking {
                        Label(walking ? "步行前往" : "驾车前往", systemImage: walking ? "figure.walk" : "car.fill")
                            .font(.caption)
                    }
                    if let departure = stop.nextDepartureReminder(after: now) {
                        Label("\(departure.travelText("HH:mm", in: stop.zone)) 出发", systemImage: "bell")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Palette.muted)
                    }
                    Spacer(minLength: 0)
                    if let url {
                        Button("导航", systemImage: "location.fill") { openURL(url) }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.glass)
                    }
                }
            }
        }
        .padding(15)
        .background(Palette.lilac.opacity(0.42), in: .rect(cornerRadius: 23))
        .background(.thinMaterial, in: .rect(cornerRadius: 23))
    }

    private func sectionHeader(current: TravelDay, today: TravelDay) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(current == today ? "今日安排" : "每日行程")
                    .font(.title2.bold()).foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(current.display("M月d日 EEEE"))
                    .font(.footnote).foregroundStyle(Palette.muted)
            }
            Spacer()
        }
    }

    private func dayPicker(current: TravelDay, today: TravelDay) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(trip.days) { day in
                    let selected = day == current
                    let count = trip.stops(on: day, timed: true).count + trip.stops(on: day, timed: false).count
                    Button {
                        guard day != current else { return }
                        dayDirection = day > current ? 1 : -1
                        minimumItineraryHeight = max(0, itineraryHeight - remainingScroll)
                        withAnimation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(duration: 0.43, bounce: 0.08)) {
                            selectedDay = day
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Text(day == today ? "今天" : day.display("EEE"))
                                .font(.caption2.weight(.semibold))
                            Text(day.display("M/d"))
                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                                .monospacedDigit()
                            Text(count == 0 ? "空" : "\(count)项")
                                .font(.system(size: 9, weight: .medium))
                                .opacity(selected ? 0.82 : 0.7)
                        }
                        .padding(.horizontal, 10)
                        .frame(minWidth: 62, minHeight: 58)
                        .foregroundStyle(selected ? Palette.background : Palette.ink)
                        .background(selected ? Palette.accent : Palette.panel, in: .rect(cornerRadius: 13))
                        .overlay {
                            RoundedRectangle(cornerRadius: 13).strokeBorder(Palette.edge)
                                .allowsHitTesting(false)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(day.display("M月d日 EEEE"))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .id(day)
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollPosition($dateScroll)
        .onChange(of: trip.id, initial: true) { _, _ in
            dateScroll.scrollTo(id: current, anchor: .center)
        }
    }


    private func itinerary(for day: TravelDay, nextID: UUID?, now: Date) -> some View {
        let allTimed = trip.stops(on: day, timed: true)
        let unscheduled = trip.stops(on: day, timed: false) + trip.stops.filter { $0.start == nil && $0.day != day }
        let completed = allTimed.filter { isCompleted($0, now: now) }
        let timed = hideCompleted ? allTimed.filter { !isCompleted($0, now: now) } : allTimed
        return VStack(alignment: .leading, spacing: 14) {
            if allTimed.isEmpty {
                EmptyTravelState(icon: "calendar.badge.plus", title: "这一天还没有行程",
                                 message: "挑一个想去的地点，安排当天的第一站。")
                ViewThatFits(in: .horizontal) {
                    HStack { emptyActions(day) }
                    VStack { emptyActions(day) }
                }
                .buttonStyle(.glass)
                if !unscheduled.isEmpty { unscheduledSection(unscheduled, day: day) }
            } else {
                if !allTimed.isEmpty {
                    if !completed.isEmpty {
                        HStack {
                            Spacer()
                            Button {
                                withAnimation(reduceMotion ? .easeOut(duration: 0.18) : .snappy(duration: 0.32)) {
                                    hideCompleted.toggle()
                                }
                            } label: {
                                Label(hideCompleted ? "展开已结束 (\(completed.count))" : "收起已结束 (\(completed.count))",
                                      systemImage: hideCompleted ? "chevron.down" : "chevron.up")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.glass)
                        }
                    }
                    if timed.isEmpty {
                        Text("已结束行程已收起")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                            .padding(.vertical, 8)
                    } else {
                        timelineGroup(timed, unscheduled: unscheduled, nextID: nextID, now: now)
                    }
                }
                if !unscheduled.isEmpty {
                    unscheduledSection(unscheduled, day: day)
                }
            }
        }
    }

    @ViewBuilder
    private func emptyActions(_ day: TravelDay) -> some View {
        Button("从待安排挑选") { activeSheet = .ideas(day, recommended: false) }
        Button("参考推荐路线") { activeSheet = .ideas(day, recommended: true) }
    }

    private func timelineGroup(_ stops: [Stop], unscheduled: [Stop], nextID: UUID?, now: Date) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                timelineRow(stop, isNext: stop.id == nextID, now: now)
                if index < stops.count - 1 {
                    let fullDay = trip.stops(on: stop.day, timed: true)
                    if let position = fullDay.firstIndex(where: { $0.id == stop.id }),
                       fullDay.indices.contains(position + 1), fullDay[position + 1].id == stops[index + 1].id {
                        connector(from: stop, to: stops[index + 1], now: now, unscheduled: unscheduled)
                    }
                }
            }
        }
        .background(alignment: .topLeading) {
            GeometryReader { proxy in
                DashedTimelineLine()
                    .stroke(Palette.edge, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(width: 1, height: proxy.size.height)
                    .offset(x: 59)
            }
        }
    }

    private func timelineRow(_ stop: Stop, isNext: Bool, now: Date) -> some View {
        let completed = isCompleted(stop, now: now)
        let showsReminder = !completed && !stop.reminders.isEmpty && (stop.start ?? .distantPast) > now
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing, spacing: 3) {
                Text(stop.timeLabel)
                    .font(.system(.caption, design: .monospaced, weight: .semibold))
                    .foregroundStyle(isNext ? Palette.accent : Palette.muted)
                    .monospacedDigit()
                if let duration = compactDuration(stop.durationMinutes) {
                    Text(duration)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Palette.muted)
                }
                if !stop.tickets.isEmpty {
                    ticketButton(stop)
                        .padding(.top, 2)
                }
            }
            .frame(width: 46, alignment: .trailing)
            .padding(.top, 4)

            VStack(spacing: 0) {
                Circle()
                    .fill(isNext ? Palette.accent : Palette.edge)
                    .frame(width: 8, height: 8)
                    .padding(.top, 8)
                Color.clear
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 10)

            Button {
                openStop(stop.id)
            } label: {
                scheduleCard(stop, isNext: isNext, completed: completed, showsReminder: showsReminder, now: now)
            }
            .buttonStyle(.plain)
            .opacity(completed ? 0.5 : 1)
            .contextMenu { stopActions(stop) }
            .gesture(HorizontalCardPan { pan in
                if pan.state == .ended, pan.translation(in: pan.view).x < -38 { actionStop = stop }
            })
            .accessibilityActions { stopActions(stop) }
        }
    }

    private func scheduleCard(_ stop: Stop, isNext: Bool, completed: Bool, showsReminder: Bool, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                KindIcon(kind: stop.kind, size: 34, icon: stop.displayIcon)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(stop.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                        if showsReminder {
                            Image(systemName: "bell.fill")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(Palette.violet)
                                .accessibilityLabel("已开启提醒")
                        }
                    }
                    if let arrival = stop.arrivalLabel {
                        Text("到达 \(arrival) · \(stop.arrivalZoneID.zoneLabel)")
                            .font(.caption2)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let start = stop.start, isNext {
                    Text(countdownText(to: start, now: now))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Palette.accent.opacity(0.12), in: .capsule)
                        .fixedSize()
                } else if completed {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Palette.muted)
                        .accessibilityLabel("已完成")
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
            }

            if let line = placeLine(stop) {
                HStack(spacing: 4) {
                    Image(systemName: "mappin.and.ellipse")
                        .font(.system(size: 9, weight: .semibold))
                    Text(line)
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(Palette.muted)
                .padding(.leading, 2)
            }

            if let memo = memoText(stop) {
                HStack(spacing: 5) {
                    Image(systemName: "note.text")
                        .font(.system(size: 9, weight: .semibold))
                    Text(memo)
                        .lineLimit(1)
                }
                .font(.caption2)
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.ice.opacity(0.45), in: .rect(cornerRadius: 8))
            }
        }
        .padding(12)
        .background { RoundedRectangle(cornerRadius: 16).fill(Palette.surface.opacity(0.95)).shadow(color: .black.opacity(0.06), radius: 3, y: 2) }
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(isNext ? Palette.accent : Palette.edge, lineWidth: isNext ? 1.5 : 1)
        }
        .overlay(alignment: .leading) {
            if isNext {
                Capsule()
                    .fill(Palette.accent)
                    .frame(width: 3)
                    .padding(.vertical, 11)
                    .offset(x: -0.5)
            }
        }
    }

    private func connector(from current: Stop, to next: Stop, now: Date, unscheduled: [Stop]) -> some View {
        let interval = gapInterval(from: current, to: next)
        return InterStopConnectorView(
            current: current,
            next: next,
            selectedMode: Binding(get: { legModes[next.id] }, set: { legModes[next.id] = $0 }),
            gap: gapMinutes(from: current, to: next),
            gapInterval: interval,
            unscheduled: unscheduled.filter { stop in interval.flatMap { stop.availableStarts(in: $0) } != nil },
            chooseGap: { interval, candidates in
                activeSheet = .gapPicker(GapPickerTarget(candidates: candidates, interval: interval))
            },
            dropGap: { id in
                if let interval {
                    scheduleIntoGap(id, interval: interval)
                }
            }
        )
    }

    private func unscheduledSection(_ stops: [Stop], day: TravelDay) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("待安排")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                    .accessibilityAddTraits(.isHeader)
                Text("\(stops.count)")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Palette.surface.opacity(0.75), in: .capsule)
                    .foregroundStyle(Palette.muted)
                Spacer()
                Text("可一键排期")
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
            }
            VStack(spacing: 8) {
                ForEach(stops) { stop in
                    unscheduledRow(stop, day: day)
                }
            }
        }
        .padding(.top, 5)
    }

    private func unscheduledRow(_ stop: Stop, day: TravelDay) -> some View {
        HStack(spacing: 9) {
            DragHandle()
                .frame(width: 12, height: 24)
                .contentShape(.rect)
                .draggable(stop.id.uuidString)
                .accessibilityHidden(true)
            Button {
                openStop(stop.id)
            } label: {
                HStack(spacing: 9) {
                    KindIcon(kind: stop.kind, size: 34, icon: unscheduledIcon(stop))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(stop.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                        if let memo = memoText(stop) {
                            Text(memo)
                                .font(.caption2)
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if !stop.tickets.isEmpty {
                ticketButton(stop)
            }
            Button {
                activeSheet = .quickSchedule(QuickScheduleTarget(id: stop.id, day: day,
                                                                 zoneID: stop.zoneID, title: stop.title))
            } label: {
                Label("排入", systemImage: "plus")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.glass)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
        }
        .padding(12)
        .background(Palette.surface.opacity(0.68), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.edge) }
    }

    private func ticketButton(_ stop: Stop) -> some View {
        Button {
            activeSheet = .tickets(TicketCollection(title: stop.title, tickets: stop.tickets))
        } label: {
            Image(systemName: "ticket")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 24, height: 24)
                .foregroundStyle(Palette.accent)
                .glassEffect(.regular.interactive(), in: .circle)
                .overlay(alignment: .topTrailing) {
                    if stop.tickets.count > 1 {
                        Text("\(stop.tickets.count)")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(Palette.background)
                            .padding(2)
                            .background(Palette.accent, in: .circle)
                            .offset(x: 4, y: -4)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看 \(stop.tickets.count) 张票据")
    }

    private func schedule(_ id: UUID, at date: Date) {
        guard var latest = store.trip(trip.id) else { return }
        latest.reschedule(id, at: date)
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { _ = store.save(latest) }
    }

    private func scheduleIntoGap(_ id: UUID, interval: DateInterval) {
        guard let stop = trip.stops.first(where: { $0.id == id }), stop.start == nil,
              stop.availableStarts(in: interval) != nil,
              trip.contains(TravelDay(interval.start, in: stop.zone)) else { return }
        schedule(id, at: interval.start)
    }

    private func isCompleted(_ stop: Stop, now: Date) -> Bool {
        if stop.completedAt != nil { return true }
        guard let start = stop.start else { return false }
        return (stop.scheduledEnd ?? start) < now
    }

    private func compactDuration(_ minutes: Int?) -> String? {
        guard let minutes, minutes > 0 else { return nil }
        if minutes % 60 == 0 { return "\(minutes / 60)h" }
        return String(format: "%.1fh", Double(minutes) / 60)
    }

    private func durationText(_ minutes: Int) -> String {
        if minutes % 60 == 0 { return "约 \(minutes / 60)h" }
        return String(format: "约 %.1fh", Double(minutes) / 60)
    }

    private func placeLine(_ stop: Stop) -> String? {
        var parts: [String] = []
        let place = stop.place.trimmed.isEmpty ? stop.address.trimmed : stop.place.trimmed
        if !place.isEmpty { parts.append(place) }
        if let minutes = stop.durationMinutes, minutes > 0 { parts.append(durationText(minutes)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func memoText(_ stop: Stop) -> String? {
        var parts: [String] = []
        if !stop.bookingCode.trimmed.isEmpty { parts.append("预约号 \(stop.bookingCode.trimmed)") }
        if let first = stop.notes.split(whereSeparator: { $0.isNewline }).first {
            let line = String(first).trimmed
            if !line.isEmpty { parts.append(line) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func gapMinutes(from current: Stop, to next: Stop) -> Int? {
        guard let start = current.start, let nextStart = next.start else { return nil }
        let end = current.scheduledEnd ?? start
        let gap = Int(nextStart.timeIntervalSince(end) / 60)
        return gap > 0 ? gap : nil
    }

    private func gapInterval(from current: Stop, to next: Stop) -> DateInterval? {
        guard let start = current.start, let nextStart = next.start else { return nil }
        let end = current.scheduledEnd ?? start
        return nextStart > end ? DateInterval(start: end, end: nextStart) : nil
    }

    private func countdownText(to date: Date, now: Date) -> String {
        let minutes = Int(date.timeIntervalSince(now) / 60)
        if minutes <= 0 { return "即将开始" }
        if minutes < 60 { return "\(minutes)分钟后" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest > 0 ? "\(hours)小时\(rest)分后" : "\(hours)小时后"
    }

    private func unscheduledIcon(_ stop: Stop) -> String {
        let title = stop.title.lowercased()
        if title.contains("书店") || title.contains("書店") || title.contains("book") { return "book.closed.fill" }
        if title.contains("购物") || title.contains("商场") || title.contains("shop") { return "bag.fill" }
        return stop.displayIcon
    }

    @ViewBuilder
    private func stopActions(_ stop: Stop) -> some View {
        Button(stop.completedAt == nil ? "标记已完成" : "取消完成") { setCompleted(stop.id, completed: stop.completedAt == nil) }
        Button("改时间") {
            activeSheet = .quickSchedule(QuickScheduleTarget(id: stop.id, day: stop.day, zoneID: stop.zoneID, title: stop.title))
        }
        Button("移回待安排") {
            if var latest = store.trip(trip.id) {
                latest.reschedule(stop.id, at: nil)
                store.save(latest)
            }
        }
        if !stop.notes.trimmed.isEmpty {
            Button("同步备忘到行前清单") {
                if var latest = store.trip(trip.id) {
                    latest.syncMemo(for: stop)
                    store.save(latest)
                }
            }
        }
        let timed = trip.stops(on: stop.day, timed: true)
        if timed.first?.id != stop.id { Button("上移") { move(stop.id, by: -1) } }
        if timed.last?.id != stop.id { Button("下移") { move(stop.id, by: 1) } }
    }

    private func setCompleted(_ id: UUID, completed: Bool) {
        guard var latest = store.trip(trip.id),
              let existing = latest.stops.first(where: { $0.id == id }) else { return }
        var stop = existing
        stop.completedAt = completed ? .now : nil
        latest.save(stop)
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) {
            _ = store.save(latest)
        }
    }

    private func move(_ id: UUID, by step: Int) {
        guard var latest = store.trip(trip.id) else { return }
        latest.moveStop(id, by: step)
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.38)) { _ = store.save(latest) }
    }
}

extension Stop {
    var navigationURL: URL? { navigablePlace.directionsURL() }
}

@MainActor
@Observable
final class InterStopTransitStore {
    struct Estimate: Equatable {
        let profile: String
        let distance: Double
        let duration: Double
    }

    static let shared = InterStopTransitStore()

    private(set) var estimates: [String: Estimate] = [:]
    private(set) var loading: Set<String> = []
    private(set) var failed: Set<String> = []

    private init() {}

    static func key(from source: TravelPlace, to destination: TravelPlace, profile: String) -> String {
        guard let a = source.coordinates, let b = destination.coordinates else { return "" }
        return String(format: "%@:%.5f,%.5f>%.5f,%.5f", profile, a.latitude, a.longitude, b.latitude, b.longitude)
    }

    func load(from source: TravelPlace, to destination: TravelPlace, profile: String) async {
        guard source.approximateDistance(to: destination) != nil else { return }
        let key = Self.key(from: source, to: destination, profile: profile)
        guard !key.isEmpty, estimates[key] == nil, !loading.contains(key) else { return }
        loading.insert(key)
        failed.remove(key)
        defer { loading.remove(key) }

        let mainland = GeographicMapProvider.route(from: source, to: destination) == .amap
        let provider: GeographicMapProvider = mainland ? .amap : .tomTom
        var keys = MapServiceKeys()
        if mainland {
            keys.amapWeb = VouserBuiltInKeys.amapWeb
        } else {
            keys.tomTom = VouserBuiltInKeys.tomTom
        }
        if let commercial = try? await CommercialMapServices.shared.route(
            from: source, to: destination, walking: profile == "foot", provider: provider, keys: keys
        ) {
            estimates[key] = Estimate(profile: profile, distance: commercial.distance, duration: commercial.duration)
            return
        }

        if let route = try? await OpenStreetRoutes.shared.route(profile: profile, from: source, to: destination) {
            estimates[key] = Estimate(profile: profile, distance: route.distance, duration: route.duration)
            return
        }
        failed.insert(key)
    }
}

private enum TransitMode: String {
    case foot, car

    var icon: String { self == .foot ? "figure.walk" : "car.fill" }
    var label: String { self == .foot ? "步行" : "驾车" }
    var toggled: TransitMode { self == .foot ? .car : .foot }
}

private struct InterStopConnectorView: View {
    let current: Stop
    let next: Stop
    @Binding var selectedMode: TransitMode?
    let gap: Int?
    let gapInterval: DateInterval?
    let unscheduled: [Stop]
    let chooseGap: (DateInterval, [Stop]) -> Void
    let dropGap: (UUID) -> Void

    @State private var transit = InterStopTransitStore.shared
    @State private var isDropTargeted = false
    @Environment(\.openURL) private var openURL

    private var source: TravelPlace { current.journey?.destination ?? current.navigablePlace }
    private var destination: TravelPlace { next.navigablePlace }
    private var mode: TransitMode {
        if let selectedMode { return selectedMode }
        return (source.approximateDistance(to: destination) ?? 0) < 2_500 ? .foot : .car
    }
    private var key: String {
        InterStopTransitStore.key(from: source, to: destination, profile: mode.rawValue)
    }
    private var estimate: InterStopTransitStore.Estimate? { transit.estimates[key] }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Color.clear.frame(width: 46, height: 1)
            Color.clear
                .frame(width: 1)
                .frame(maxHeight: .infinity)
                .frame(width: 10)
            VStack(alignment: .leading, spacing: 5) {
                transitPill
                if let gap, gap > 120, let gapInterval {
                    if unscheduled.isEmpty {
                        gapPill("空档期约 \(gapText(gap))")
                    } else {
                        Button {
                            chooseGap(gapInterval, unscheduled)
                        } label: {
                            gapPill("空档期约 \(gapText(gap)) · 点击排入")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 6)
        }
        .task(id: key) {
            guard !key.isEmpty else { return }
            await transit.load(from: source, to: destination, profile: mode.rawValue)
        }
        .dropDestination(for: String.self) { items, _ in
            guard gapInterval != nil,
                  let raw = items.first,
                  let id = UUID(uuidString: raw), unscheduled.contains(where: { $0.id == id }) else { return false }
            dropGap(id)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted && gapInterval != nil
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .padding(2)
                    .allowsHitTesting(false)
            }
        }
    }

    private var transitSummary: String? {
        if let estimate {
            return "\(distanceText(estimate.distance)) · 约 \(minutesText(estimate.duration))"
        }
        if transit.loading.contains(key) { return "正在计算路线…" }
        if let straight = source.approximateDistance(to: destination) {
            return "直线约 \(distanceText(straight))"
        }
        return nil
    }

    @ViewBuilder
    private var transitPill: some View {
        if let summary = transitSummary {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    modeButton
                    summaryBadge(summary)
                    mapButton
                }
                .fixedSize(horizontal: true, vertical: false)

                VStack(alignment: .leading, spacing: 4) {
                    summaryBadge(summary)
                    HStack(spacing: 8) {
                        modeButton
                        mapButton
                    }
                }
            }
        }
    }

    private func summaryBadge(_ summary: String) -> some View {
        Text(summary)
            .font(.caption2)
            .foregroundStyle(Palette.muted)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Palette.surface.opacity(0.5), in: Capsule())
            .overlay { Capsule().strokeBorder(Palette.edge) }
    }

    private var modeButton: some View {
        Button {
            selectedMode = mode.toggled
        } label: {
            HStack(spacing: 4) {
                Image(systemName: mode.icon)
                Text(mode.label)
                Image(systemName: "arrow.left.arrow.right")
                    .imageScale(.small)
            }
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .frame(minHeight: 32)
        }
        .buttonStyle(.glass)
        .tint(Palette.accent)
        .accessibilityLabel("出行方式，\(mode.label)")
        .accessibilityHint("切换为\(mode.toggled.label)并重新计算路线")
    }

    @ViewBuilder
    private var mapButton: some View {
        if let url = next.navigationURL {
            Button("地图", systemImage: "map") { openURL(url) }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
        }
    }

    private func gapPill(_ text: String) -> some View {
        Label(text, systemImage: "hourglass")
            .font(.caption2)
            .foregroundStyle(Palette.amber)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Palette.peach.opacity(0.45), in: .rect(cornerRadius: 10))
    }

    private func distanceText(_ meters: Double) -> String {
        meters >= 1_000 ? String(format: "%.1f km", meters / 1_000) : "\(Int(meters.rounded())) m"
    }

    private func minutesText(_ seconds: Double) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        return "\(minutes) 分钟"
    }

    private func gapText(_ minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        if hours > 0 && rest > 0 { return "\(hours)h \(rest)m" }
        return hours > 0 ? "\(hours)h" : "\(minutes)m"
    }
}

private struct GapPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let candidates: [Stop]
    let interval: DateInterval
    var save: (Stop, Date) -> Void

    @State private var selected: Stop?
    @State private var time: Date

    init(candidates: [Stop], interval: DateInterval, save: @escaping (Stop, Date) -> Void) {
        self.candidates = candidates
        self.interval = interval
        self.save = save
        _time = State(initialValue: interval.start)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(candidates) { stop in
                        Button {
                            guard let range = stop.availableStarts(in: interval) else { return }
                            selected = stop
                            let now = Date()
                            time = min(max(now, range.lowerBound), range.upperBound)
                        } label: {
                            HStack(spacing: 10) {
                                KindIcon(kind: stop.kind, size: 34, icon: stop.displayIcon)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(stop.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Palette.ink)
                                    if !stop.place.trimmed.isEmpty {
                                        Text(stop.place)
                                            .font(.caption2)
                                            .foregroundStyle(Palette.muted)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                if selected?.id == stop.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Palette.accent)
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("选择待安排事项")
                }

                if let selected, let range = selected.availableStarts(in: interval) {
                    Section {
                        DatePicker("开始时间", selection: $time,
                                   in: range,
                                   displayedComponents: .hourAndMinute)
                            .environment(\.timeZone, selected.zone)
                        Text("只能选择空档期 \(interval.start.travelText("HH:mm", in: selected.zone))–\(range.upperBound.travelText("HH:mm", in: selected.zone))")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    } header: {
                        Text("排入「\(selected.title)」")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle("填补空档")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("排入") {
                        guard let selected else { return }
                        save(selected, time)
                        dismiss()
                    }
                    .disabled(selected == nil)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct StopTicketsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let tickets: [Ticket]
    @State private var preview: Ticket?

    private let columns = [GridItem(.adaptive(minimum: 140), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(Palette.ink)
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(tickets) { ticket in
                            Button {
                                preview = ticket
                            } label: {
                                VStack(alignment: .leading, spacing: 7) {
                                    if let image = UIImage(data: ticket.image) {
                                        Image(uiImage: image)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 112)
                                            .clipped()
                                            .clipShape(.rect(cornerRadius: 11))
                                    } else {
                                        ContentUnavailableView("无法读取", systemImage: "ticket")
                                            .frame(height: 112)
                                    }
                                    Text(ticket.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Palette.ink)
                                        .lineLimit(1)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Palette.surface.opacity(0.72), in: .rect(cornerRadius: 14))
                                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.edge) }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .background { TravelBackground() }
            .navigationTitle("票据与附件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .sheet(item: $preview) { TicketPreview(ticket: $0) }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct DragHandle: View {
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(spacing: 2) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle()
                            .fill(Palette.muted.opacity(0.28))
                            .frame(width: 2, height: 2)
                    }
                }
            }
        }
    }
}

private struct DashedTimelineLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: 0))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.height))
        return path
    }
}

struct QuickScheduleSheet: View {
    @Environment(\.dismiss) private var dismiss
    let day: TravelDay
    let zoneID: String
    let title: String
    var save: (Date) -> Void
    @State private var time: Date

    init(day: TravelDay, zoneID: String, title: String, initialTime: Date? = nil, save: @escaping (Date) -> Void) {
        self.day = day
        self.zoneID = zoneID
        self.title = title
        self.save = save
        _time = State(initialValue: initialTime ?? day.date(in: zoneID.travelZone, hour: 15))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("开始时间", selection: $time, displayedComponents: .hourAndMinute)
                        .environment(\.timeZone, zoneID.travelZone)
                } header: {
                    Text("\(day.display("M月d日")) · \(title)")
                }
            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle("快速排期")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("排入") {
                        save(time)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}


private struct DayIdeasSheet: View {
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let trip: Trip
    let day: TravelDay
    let recommended: Bool
    @State private var selection: Stop?
    @State private var draft: Stop?

    private var candidates: [Stop] {
        let available = trip.stops.filter { $0.start == nil }
        let local = available.filter { $0.day == day } + available.filter { $0.day != day }
        guard recommended else { return local }
        var preview = trip
        preview.stops = local.map { original in
            var copy = original
            copy.day = day
            return copy
        }
        let byID = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
        return preview.suggestedUntimedOrder(on: day).compactMap { byID[$0] }
    }

    var body: some View {
        NavigationStack {
            List {
                if candidates.isEmpty && recommended {
                    Section {
                        template("街区散步", hour: 10, kind: .sight)
                        template("附近午餐", hour: 12, kind: .dining)
                        template("参观当地展馆", hour: 14, kind: .sight)
                    } header: {
                        Text("半日步行路线模板")
                    } footer: {
                        Text("选择一站，填写具体地点后排入当天。")
                    }
                } else if candidates.isEmpty {
                    ContentUnavailableView("还没有待安排事项", systemImage: "calendar")
                    Button("添加第一站") { draft = Stop(day: day, zoneID: trip.zoneID) }
                } else {
                    Section {
                        ForEach(Array(candidates.enumerated()), id: \.element.id) { index, stop in
                            Button {
                                selection = stop
                            } label: {
                                HStack {
                                    if recommended { Text("\(index + 1)").foregroundStyle(.secondary) }
                                    Text(stop.title)
                                    Spacer()
                                    Text(stop.day.display("M/d")).font(.caption)
                                    Image(systemName: "calendar.badge.plus")
                                }
                            }
                        }
                    } header: {
                        Text(recommended ? "建议游览顺序" : "旅行中的待安排事项")
                    } footer: {
                        if recommended { Text("优先按地点间的直线距离就近排列。点选一站可设置时间。") }
                    }
                }
            }
            .navigationTitle(recommended ? "参考推荐路线" : "从待安排挑选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .sheet(item: $selection) { stop in
                QuickScheduleSheet(day: day, zoneID: stop.zoneID, title: stop.title) { time in
                    guard var latest = store.trip(trip.id),
                          latest.stops.contains(where: { $0.id == stop.id && $0.start == nil }) else { return }
                    latest.reschedule(stop.id, at: time)
                    store.save(latest)
                }
            }
            .sheet(item: $draft) { seed in StopEditor(trip: trip, day: day, seed: seed) }
        }
    }

    private func template(_ title: String, hour: Int, kind: StopKind) -> some View {
        Button {
            var seed = Stop(day: day, zoneID: trip.zoneID)
            seed.title = title
            seed.kind = kind
            seed.start = day.at(hour: hour, in: trip.zone)
            draft = seed
        } label: {
            HStack {
                Text("\(hour):00").monospacedDigit()
                Text(title)
                Spacer()
                Image(systemName: "plus")
            }
        }
    }
}
