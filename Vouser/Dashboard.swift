import CoreLocation
import ImageIO
import Observation
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct Dashboard: View {
    @Environment(\.dynamicTypeSize) private var cardTextSize
    @Environment(TripStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let trip: Trip
    var addStop: (TravelDay) -> Void
    var openStop: (UUID) -> Void
    @State private var selectedDay: TravelDay?
    @State private var daySlideOffset: CGFloat = 0
    @State private var dayContentOpacity: Double = 1
    @State private var daySwitchToken = 0
    @State private var dateScroll = ScrollPosition(idType: TravelDay.self)
    @State private var itineraryHeight: CGFloat = 0
    @State private var remainingScroll: CGFloat = .greatestFiniteMagnitude
    @State private var minimumItineraryHeight: CGFloat = 0
    @State private var legModes: [UUID: TransitMode] = [:]
    @State private var previewStopID: UUID?
    @State private var dropTargetStopID: UUID?
    @State private var hideCompleted = false
    @State private var activeSheet: DashboardSheet?
    @State private var showingAlbum = false
    @State private var showingLedger = false
    @State private var activeLedgerID: UUID?
    @State private var showingCollabSheet = false
    @State private var ledgerAlert: String?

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
        case ideas(TravelDay, recommended: Bool)
        case quickSchedule(QuickScheduleTarget)
        case tickets(TicketCollection)
        case gapPicker(GapPickerTarget)

        var id: String {
            switch self {
            case .ideas(let day, let recommended): "ideas-\(day)-\(recommended)"
            case .quickSchedule(let target): "schedule-\(target.id)"
            case .tickets(let collection): "tickets-\(collection.id)"
            case .gapPicker(let target): "gap-\(target.id)"
            }
        }
    }

    var body: some View {
        let _ = LanguageManager.shared.current
        TimelineView(.everyMinute) { clock in
            let now = clock.date
            let today = trip.today(at: now)
            let current = selectedDay.flatMap { trip.contains($0) ? $0 : nil } ?? trip.initialDay(at: now)
            let todayStops = trip.stops(on: today, timed: true).sorted { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }
            let next = todayStops.first { !$0.isCompleted(at: now) && ($0.start ?? .distantPast) >= now }
                ?? todayStops.first { !$0.isCompleted(at: now) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    TripCover(trip: trip, progress: trip.progress(at: now),
                              routeTitle: L("旅行相册", "Trip Album"),
                              routeIcon: "photo.on.rectangle.angled",
                              openRoute: { showingAlbum = true },
                              secondaryRouteTitle: L("旅行账本", "Trip Ledger"),
                              secondaryRouteIcon: "book.closed.fill",
                              openSecondaryRoute: {
                                  if let existing = TravelLedgerStore.shared.book(linkedTo: trip.id) {
                                      activeLedgerID = existing.id
                                      showingLedger = true
                                  } else if trip.canEdit {
                                      let book = TravelLedgerStore.shared.createLinkedBook(for: trip)
                                      activeLedgerID = book.id
                                      showingLedger = true
                                  } else {
                                      ledgerAlert = L("该旅行暂未创建共享账本。", "No ledger has been created for this trip yet.")
                                  }
                              },
                              onManageCollaboration: { showingCollabSheet = true })
                    if current == today, let next, !todayStops.isEmpty {
                        nextCardPager(stops: todayStops, next: next, now: now)
                    }
                    sectionHeader(current: current, today: today)
                    Section {
                        itinerary(for: current, nextID: next?.id, now: now)
                            .offset(x: daySlideOffset)
                            .opacity(dayContentOpacity)
                            .clipped()
                            .frame(minHeight: minimumItineraryHeight, alignment: .top)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                                itineraryHeight = height
                            }
                    } header: {
                        HStack(spacing: 8) {
                            dayPicker(current: current, today: today)
                            if trip.canEdit {
                                Menu {
                                    Button("新建行程", systemImage: "plus") { addStop(current) }
                                    Button("从待安排挑选", systemImage: "calendar.badge.plus") {
                                        activeSheet = .ideas(current, recommended: false)
                                    }
                                    Button("参考推荐路线", systemImage: "map") {
                                        activeSheet = .ideas(current, recommended: true)
                                    }
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.system(size: 16, weight: .semibold))
                                        .frame(width: 44, height: 44)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Palette.ink)
                                .glassEffect(.regular.interactive(), in: .circle)
                                .accessibilityLabel("添加行程")
                            }
                        }
                        .padding(.vertical, 6)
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
        .navigationDestination(isPresented: $showingLedger) {
            if let bookID = activeLedgerID {
                LedgerBookDetailPage(bookID: bookID)
            }
        }
        .sheet(isPresented: $showingCollabSheet) {
            TripCollaborationManageSheet(trip: trip)
        }
        .alert(L("旅行账本", "Trip Ledger"), isPresented: Binding(
            get: { ledgerAlert != nil },
            set: { if !$0 { ledgerAlert = nil } }
        )) {
            Button(L("好", "OK"), role: .cancel) {}
        } message: {
            Text(ledgerAlert ?? "")
        }
        .navigationDestination(isPresented: $showingAlbum) {
            TripAlbumPage(trip: trip)
        }
        .sheet(item: $activeSheet) { item in
            switch item {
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

    private func nextCardPager(stops: [Stop], next: Stop, now: Date) -> some View {
        let nextIndex = stops.firstIndex(where: { $0.id == next.id }) ?? 0
        let activeID = previewStopID.flatMap { id in stops.contains(where: { $0.id == id }) ? id : nil } ?? next.id
        let activeIndex = stops.firstIndex(where: { $0.id == activeID }) ?? nextIndex
        return VStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(stops) { stop in
                        let index = stops.firstIndex(where: { $0.id == stop.id }) ?? 0
                        let previous = index > 0 ? stops[index - 1] : nil
                        nextCard(
                            stop,
                            index: index,
                            total: stops.count,
                            nextIndex: nextIndex,
                            previous: previous,
                            now: now,
                            onStep: { delta in
                                let target = index + delta
                                guard stops.indices.contains(target) else { return }
                                withAnimation(reduceMotion ? .easeInOut(duration: 0.18) : .snappy(duration: 0.32)) {
                                    previewStopID = stops[target].id
                                }
                            }
                        )
                        .frame(maxHeight: .infinity, alignment: .top)
                        .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $previewStopID)
            .onAppear {
                if previewStopID == nil || !stops.contains(where: { $0.id == previewStopID }) {
                    previewStopID = next.id
                }
            }
            .onChange(of: next.id) { _, newID in
                previewStopID = newID
            }
            .onChange(of: trip.id) { _, _ in
                previewStopID = next.id
            }

            if stops.count > 1 {
                HStack(spacing: 5) {
                    ForEach(stops.indices, id: \.self) { index in
                        Capsule()
                            .fill(index == activeIndex ? Palette.accent : Palette.edge)
                            .frame(width: index == activeIndex ? 16 : 6, height: 5)
                            .animation(.snappy(duration: 0.25), value: activeIndex)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            }
        }
    }

    private func nextCard(_ stop: Stop, index: Int, total: Int, nextIndex: Int,
                          previous: Stop?, now: Date, onStep: @escaping (Int) -> Void) -> some View {
        let origin = previous?.journey?.destination ?? previous?.navigablePlace ?? trip.overview?.origin
        let distance = origin?.approximateDistance(to: stop.navigablePlace)
        let activeMode = legModes[stop.id] ?? (distance.map { $0 < 1_500 ? .foot : .car } ?? .foot)
        let url = stop.navigablePlace.directionsURL(mode: activeMode.mapsMode)
        let badgeTitle: String = {
            if index == nextIndex { return L("下一站", "Next Stop") }
            if index == nextIndex - 1 { return L("上一站", "Previous Stop") }
            return index < nextIndex ? L("较早行程", "Earlier Stop") : L("后续行程", "Later Stop")
        }()
        let badgeIcon: String = {
            if index == nextIndex { return "location.north.circle.fill" }
            return index < nextIndex ? "arrow.uturn.left.circle.fill" : "arrow.right.circle.fill"
        }()
        let headerLayout = cardTextSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return VStack(alignment: .leading, spacing: 13) {
            headerLayout {
                Label(badgeTitle, systemImage: badgeIcon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.accent)
                if total > 1 {
                    HStack(spacing: 4) {
                        Button {
                            onStep(-1)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(index > 0 ? Palette.accent : Palette.muted.opacity(0.4))
                        .disabled(index == 0)
                        .accessibilityLabel("上一站")

                        Text("\(index + 1)/\(total)")
                            .font(.system(.caption2, design: .monospaced, weight: .semibold))
                            .foregroundStyle(Palette.muted)

                        Button {
                            onStep(1)
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(index < total - 1 ? Palette.accent : Palette.muted.opacity(0.4))
                        .disabled(index >= total - 1)
                        .accessibilityLabel("下一站")
                    }
                    .padding(.horizontal, 4)
                    .background(Palette.surface.opacity(0.55), in: .capsule)
                }
                if !cardTextSize.isAccessibilitySize { Spacer() }
                if let when = stop.start {
                    let pillText: String = {
                        if when > now { return countdownText(to: when, now: now) }
                        return stop.isCompleted(at: now)
                            ? L("\(stop.timeLabel) · 已结束", "\(stop.timeLabel) · Done")
                            : L("\(stop.timeLabel) · 待完成", "\(stop.timeLabel) · Pending")
                    }()
                    Text(pillText)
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
                        Text(stop.title).font(.system(.title3, design: .rounded, weight: .semibold)).foregroundStyle(Palette.ink)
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
            if stop.isTransport {
                TicketRule()
                JourneyTicketDetails(stop: stop)
            }
            if url != nil || stop.nextDepartureReminder(after: now) != nil {
                HStack(spacing: 8) {
                    Menu {
                        ForEach(TransitMode.allCases) { option in
                            Button {
                                legModes[stop.id] = option
                            } label: {
                                if option == activeMode {
                                    Label(option.actionLabel, systemImage: "checkmark")
                                } else {
                                    Label(option.actionLabel, systemImage: option.icon)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: activeMode.icon)
                            Text(activeMode.actionLabel)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Palette.accent.opacity(0.12), in: .capsule)
                    }
                    .accessibilityLabel(L("出行方式，\(activeMode.actionLabel)", "Transport, \(activeMode.actionLabel)"))
                    .accessibilityHint("点击切换步行、公共交通或驾车")

                    if let departure = stop.nextDepartureReminder(after: now) {
                        Label(L("\(departure.travelText("HH:mm", in: stop.zone)) 出发",
                                "Depart \(departure.travelText("HH:mm", in: stop.zone))"), systemImage: "bell")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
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
        .padding(.horizontal, 19).padding(.vertical, 17)
        .ticketPanel()
        .padding(.horizontal, 3).padding(.vertical, 7)
    }

    private func sectionHeader(current: TravelDay, today: TravelDay) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(LocalizedStringKey(current == today ? "今日安排" : "每日行程"))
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
                        let direction: CGFloat = day > current ? 1 : -1
                        minimumItineraryHeight = max(0, itineraryHeight - remainingScroll)
                        daySwitchToken += 1
                        let token = daySwitchToken
                        var instant = Transaction()
                        instant.disablesAnimations = true
                        withTransaction(instant) {
                            selectedDay = day
                            daySlideOffset = reduceMotion ? 0 : direction * 20
                            dayContentOpacity = 0.01
                        }
                        DispatchQueue.main.async {
                            guard daySwitchToken == token else { return }
                            withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .snappy(duration: 0.24, extraBounce: 0)) {
                                daySlideOffset = 0
                                dayContentOpacity = 1
                            }
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Text(day == today ? L("今天", "Today") : day.display("EEE"))
                                .font(.caption2.weight(.semibold))
                            Text(day.display("M/d"))
                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                                .monospacedDigit()
                            Text(count == 0 ? L("空", "Free") : L("\(count)项", "\(count)"))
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
                EmptyTravelState(icon: "calendar.badge.plus",
                                 message: "这一天还没有行程",
                                 actionTitle: trip.canEdit ? "添加行程" : nil,
                                 actionIcon: "plus") {
                    if trip.canEdit { addStop(day) }
                }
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
                                Label(hideCompleted
                                      ? L("展开已结束 (\(completed.count))", "Show Completed (\(completed.count))")
                                      : L("收起已结束 (\(completed.count))", "Hide Completed (\(completed.count))"),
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
                    .offset(x: 61)
            }
        }
    }

    private func timelineRow(_ stop: Stop, isNext: Bool, now: Date) -> some View {
        let completed = isCompleted(stop, now: now)
        let showsReminder = !completed && !stop.reminders.isEmpty && (stop.start ?? .distantPast) > now
        let isDropTargeted = dropTargetStopID == stop.id
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing, spacing: 4) {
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
                    ticketButton(stop, size: 38)
                        .padding(.top, 2)
                }
            }
            .frame(width: 48, alignment: .trailing)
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
            .contentShape(.contextMenuPreview, .rect(cornerRadius: 16))
            .contentShape(.dragPreview, .rect(cornerRadius: 16))
            .contextMenu {
                if trip.canEdit {
                    stopActions(stop, now: now)
                }
            }
            .accessibilityActions {
                if trip.canEdit {
                    stopActions(stop, now: now)
                }
            }
            .dropDestination(for: TimedStopTransfer.self) { items, _ in
                dropTargetStopID = nil
                guard trip.canEdit, let dragged = items.first, dragged.id != stop.id else { return false }
                return reorderTimed(dragged.id, onto: stop)
            } isTargeted: { targeted in
                if !trip.canEdit {
                    dropTargetStopID = nil
                } else if targeted {
                    dropTargetStopID = stop.id
                } else if dropTargetStopID == stop.id {
                    dropTargetStopID = nil
                }
            }
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isDropTargeted {
                    Text(L("松手调换至 \(stop.timeLabel)", "Drop to swap to \(stop.timeLabel)"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.background)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Palette.accent, in: .capsule)
                        .offset(x: -8, y: -10)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func scheduleCard(_ stop: Stop, isNext: Bool, completed: Bool, showsReminder: Bool, now: Date) -> some View {
        let memoEntries = stop.allMemoEntries
        return VStack(alignment: .leading, spacing: 8) {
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
                        Text(L("到达 \(arrival) · \(stop.arrivalZoneID.zoneLabel)", "Arrives \(arrival) · \(stop.arrivalZoneID.zoneLabel)"))
                            .font(.caption2)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let start = stop.start, isNext {
                    Text(countdownText(to: start, now: now))
                        .font(.caption2.weight(.semibold))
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

            if !memoEntries.isEmpty {
                memoEntriesBox(memoEntries)
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 14)
        .travelPanel(radius: 24, tint: isNext ? Palette.apricot : nil, highlighted: isNext)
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

    private func memoEntriesBox(_ entries: [StopMemoEntry]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                if index > 0 {
                    Divider().opacity(0.45)
                }
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: entry.kind.icon)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(entry.kind == .booking ? Palette.accent : Palette.muted)
                        .padding(.top, 2)
                    Text(entry.displayText)
                        .font(.caption2)
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.ice.opacity(0.65), in: .rect(cornerRadius: 8))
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
            },
            dropTimedBetween: { draggedID in
                reorderTimed(draggedID, between: current, and: next)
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
        let memoEntries = stop.allMemoEntries
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                DragHandle()
                    .frame(width: 12, height: 24)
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
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            if let place = placeLine(stop) {
                                Text(place)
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
                    ticketButton(stop, size: 34)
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
            if !memoEntries.isEmpty {
                memoEntriesBox(memoEntries)
                    .padding(.leading, 21)
            }
        }
        .padding(12)
        .travelPanel(radius: 18)
        .contentShape(.dragPreview, .rect(cornerRadius: 14))
        .draggable(DragPayload.unscheduled(stop.id))
    }

    private func ticketButton(_ stop: Stop, size: CGFloat = 38) -> some View {
        Button {
            activeSheet = .tickets(TicketCollection(title: stop.title, tickets: stop.tickets))
        } label: {
            Image(systemName: "ticket.fill")
                .font(.system(size: size >= 36 ? 15 : 13, weight: .semibold))
                .frame(width: size, height: size)
                .foregroundStyle(Palette.accent)
                .contentShape(.circle)
                .glassEffect(.regular.interactive(), in: .circle)
                .overlay(alignment: .topTrailing) {
                    if stop.tickets.count > 1 {
                        Text("\(stop.tickets.count)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Palette.background)
                            .frame(minWidth: 16, minHeight: 16)
                            .padding(.horizontal, 2)
                            .background(Palette.accent, in: .capsule)
                            .offset(x: 3, y: -3)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("查看 \(stop.tickets.count) 张票据", "View \(stop.tickets.count) passes"))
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

    private func reorderTimed(_ draggedID: UUID, onto target: Stop) -> Bool {
        guard var latest = store.trip(trip.id) else { return false }
        let timed = latest.stops(on: target.day, timed: true).sorted {
            ($0.start ?? .distantPast) < ($1.start ?? .distantPast)
        }
        guard let from = timed.firstIndex(where: { $0.id == draggedID }),
              let to = timed.firstIndex(where: { $0.id == target.id }),
              from != to else { return false }
        latest.reorderTimedStop(draggedID, to: to)
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.38)) { _ = store.save(latest) }
        return true
    }

    private func reorderTimed(_ draggedID: UUID, between current: Stop, and next: Stop) -> Bool {
        guard current.day == next.day, var latest = store.trip(trip.id) else { return false }
        let timed = latest.stops(on: current.day, timed: true).sorted {
            ($0.start ?? .distantPast) < ($1.start ?? .distantPast)
        }
        guard let from = timed.firstIndex(where: { $0.id == draggedID }),
              let left = timed.firstIndex(where: { $0.id == current.id }),
              let right = timed.firstIndex(where: { $0.id == next.id }),
              from != left, from != right else { return false }
        let targetIndex = from < right ? left : right
        latest.reorderTimedStop(draggedID, to: targetIndex)
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.38)) { _ = store.save(latest) }
        return true
    }

    private func isCompleted(_ stop: Stop, now: Date) -> Bool {
        stop.isCompleted(at: now)
    }

    private func compactDuration(_ minutes: Int?) -> String? {
        guard let minutes, minutes > 0 else { return nil }
        if minutes % 60 == 0 { return "\(minutes / 60)h" }
        return String(format: "%.1fh", Double(minutes) / 60)
    }

    private func durationText(_ minutes: Int) -> String {
        if minutes % 60 == 0 { return L("约 \(minutes / 60)h", "~\(minutes / 60)h") }
        let hoursText = String(format: "%.1f", Double(minutes) / 60)
        return L("约 \(hoursText)h", "~\(hoursText)h")
    }

    private func placeLine(_ stop: Stop) -> String? {
        var parts: [String] = []
        let place = stop.place.trimmed.isEmpty ? stop.address.trimmed : stop.place.trimmed
        if !place.isEmpty { parts.append(place) }
        if let minutes = stop.durationMinutes, minutes > 0 { parts.append(durationText(minutes)) }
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
        if minutes <= 0 { return L("即将开始", "Starting now") }
        if minutes < 60 { return L("\(minutes)分钟后", "In \(minutes)m") }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest > 0 ? L("\(hours)小时\(rest)分后", "In \(hours)h \(rest)m") : L("\(hours)小时后", "In \(hours)h")
    }

    private func unscheduledIcon(_ stop: Stop) -> String {
        let title = stop.title.lowercased()
        if title.contains("书店") || title.contains("書店") || title.contains("book") { return "book.closed.fill" }
        if title.contains("购物") || title.contains("商场") || title.contains("shop") { return "bag.fill" }
        return stop.displayIcon
    }

    @ViewBuilder
    private func stopActions(_ stop: Stop, now: Date) -> some View {
        let completed = stop.isCompleted(at: now)
        Button(LocalizedStringKey(completed ? "标记为未完成" : "标记为已完成"),
               systemImage: completed ? "arrow.uturn.backward.circle" : "checkmark.circle") {
            setCompleted(stop.id, completed: !completed)
        }
        Button("改时间", systemImage: "clock") {
            activeSheet = .quickSchedule(QuickScheduleTarget(id: stop.id, day: stop.day, zoneID: stop.zoneID, title: stop.title))
        }
        Button("移回待安排", systemImage: "tray.and.arrow.down") {
            if var latest = store.trip(trip.id) {
                latest.reschedule(stop.id, at: nil)
                store.save(latest)
            }
        }
        if !stop.combinedNotesText.isEmpty {
            Button("同步备忘到行前清单", systemImage: "checklist") {
                if var latest = store.trip(trip.id) {
                    latest.syncMemo(for: stop)
                    store.save(latest)
                }
            }
        }
        let timed = trip.stops(on: stop.day, timed: true).sorted { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }
        if timed.first?.id != stop.id { Button("上移", systemImage: "arrow.up") { move(stop.id, by: -1) } }
        if timed.last?.id != stop.id { Button("下移", systemImage: "arrow.down") { move(stop.id, by: 1) } }
    }

    private func setCompleted(_ id: UUID, completed: Bool) {
        guard var latest = store.trip(trip.id),
              let existing = latest.stops.first(where: { $0.id == id }) else { return }
        var stop = existing
        stop.completedAt = completed ? .now : nil
        stop.manuallyIncomplete = completed ? nil : true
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

private struct TimedStopTransfer: Codable, Transferable {
    let id: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .propertyList)
    }
}

private enum DragPayload {
    static let unscheduledPrefix = "unscheduled:"

    static func unscheduled(_ id: UUID) -> String { unscheduledPrefix + id.uuidString }

    static func unscheduledID(from raw: String) -> UUID? {
        if raw.hasPrefix(unscheduledPrefix) {
            return UUID(uuidString: String(raw.dropFirst(unscheduledPrefix.count)))
        }
        return UUID(uuidString: raw)
    }
}

extension Stop {
    var navigationURL: URL? { navigablePlace.directionsURL() }
}

@MainActor
@Observable
private final class InterStopTransitStore {
    struct Request: Hashable {
        let source: TravelPlace
        let destination: TravelPlace
        let mode: RouteMode
        let configuration: RouteConfiguration
        let departureMinuteOfDay: Int?
        let zoneID: String
    }

    struct Estimate {
        let distance: Double
        let duration: Double
    }

    static let shared = InterStopTransitStore()
    private(set) var estimates: [Request: Estimate] = [:]
    private(set) var unavailable: Set<Request> = []

    private init() {}

    func load(_ request: Request, scheduledDeparture: Date?) async {
        guard estimates[request] == nil, !unavailable.contains(request) else { return }
        let departure = ItineraryRouting.effectiveDepartureDate(
            for: scheduledDeparture, zone: request.zoneID.travelZone
        )
        let route = await ItineraryRouting.find(from: request.source, to: request.destination,
                                                mode: request.mode, configuration: request.configuration,
                                                departureDate: departure)
        guard !Task.isCancelled else { return }
        if let route {
            if estimates.count >= 96 { estimates.removeAll(keepingCapacity: true) }
            estimates[request] = Estimate(distance: route.distance, duration: route.expectedTravelTime)
            unavailable.remove(request)
        } else {
            if unavailable.count >= 96 { unavailable.removeAll(keepingCapacity: true) }
            unavailable.insert(request)
        }
    }
}

private enum TransitMode: String, CaseIterable, Identifiable {
    case foot, transit, car

    var id: Self { self }

    var icon: String {
        switch self {
        case .foot: "figure.walk"
        case .transit: "tram.fill"
        case .car: "car.fill"
        }
    }

    var label: String {
        switch self {
        case .foot: L("步行", "Walk")
        case .transit: L("公共交通", "Transit")
        case .car: L("驾车", "Drive")
        }
    }

    var actionLabel: String {
        switch self {
        case .foot: L("步行前往", "Walk")
        case .transit: L("公共交通", "Transit")
        case .car: L("驾车前往", "Drive")
        }
    }

    var routeMode: RouteMode {
        switch self {
        case .foot: .walking
        case .transit: .transit
        case .car: .driving
        }
    }

    var mapsMode: String { routeMode.rawValue }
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
    let dropTimedBetween: (UUID) -> Bool

    @AppStorage("travelDistance") private var distanceStyle = TravelDistance.metric
    @State private var transit = InterStopTransitStore.shared
    @State private var loadingRequest: InterStopTransitStore.Request?
    @State private var isDropTargeted = false
    @Environment(\.openURL) private var openURL

    private var source: TravelPlace { current.journey?.destination ?? current.navigablePlace }
    private var destination: TravelPlace { next.navigablePlace }
    private var scheduledDeparture: Date? { current.scheduledEnd ?? current.start ?? next.start }
    private var mode: TransitMode {
        if let selectedMode { return selectedMode }
        return (source.approximateDistance(to: destination) ?? 0) < 1_500 ? .foot : .car
    }
    private var request: InterStopTransitStore.Request? {
        guard source.coordinates != nil, destination.coordinates != nil,
              source.mapsDestination != destination.mapsDestination else { return nil }
        let minuteOfDay: Int? = scheduledDeparture.map { date in
            let parts = TravelDay.calendar(current.zone).dateComponents([.hour, .minute], from: date)
            return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
        return .init(source: source, destination: destination, mode: mode.routeMode,
                     configuration: .current, departureMinuteOfDay: minuteOfDay, zoneID: current.zoneID)
    }

    var body: some View {
        let request = request
        HStack(alignment: .top, spacing: 8) {
            Color.clear.frame(width: 48, height: 1)
            Color.clear
                .frame(width: 1)
                .frame(maxHeight: .infinity)
                .frame(width: 10)
            VStack(alignment: .leading, spacing: 5) {
                transitPill(request)
                if let gap, gap > 120, let gapInterval {
                    if unscheduled.isEmpty {
                        gapPill(L("空档期约 \(gapText(gap))", "Open gap ~\(gapText(gap))"))
                    } else {
                        Button {
                            chooseGap(gapInterval, unscheduled)
                        } label: {
                            gapPill(L("空档 \(gapText(gap)) · 排入", "Gap \(gapText(gap)) · Fill"))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 6)
        }
        .task(id: request) {
            loadingRequest = nil
            guard let request, transit.estimates[request] == nil, !transit.unavailable.contains(request) else { return }
            loadingRequest = request
            await transit.load(request, scheduledDeparture: scheduledDeparture)
            if !Task.isCancelled { loadingRequest = nil }
        }
        .dropDestination(for: String.self) { items, _ in
            guard gapInterval != nil,
                  let raw = items.first,
                  let id = DragPayload.unscheduledID(from: raw),
                  unscheduled.contains(where: { $0.id == id }) else { return false }
            dropGap(id)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted && gapInterval != nil && !unscheduled.isEmpty
        }
        .dropDestination(for: TimedStopTransfer.self) { items, _ in
            guard let dragged = items.first else { return false }
            return dropTimedBetween(dragged.id)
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

    private func transitSummary(_ request: InterStopTransitStore.Request?) -> String? {
        if let request, let estimate = transit.estimates[request] {
            if estimate.distance > 0 {
                return "\(distanceText(estimate.distance)) · \(L("约", "~")) \(minutesText(estimate.duration))"
            }
            return "\(L("约", "~")) \(minutesText(estimate.duration))"
        }
        if let request, loadingRequest == request { return L("正在计算路线…", "Calculating route…") }
        if let request, mode == .transit, transit.unavailable.contains(request) {
            return L("暂无公共交通方案", "No transit route available")
        }
        if let straight = source.approximateDistance(to: destination) {
            return L("直线约 \(distanceText(straight))", "~\(distanceText(straight)) straight line")
        }
        return nil
    }

    @ViewBuilder
    private func transitPill(_ request: InterStopTransitStore.Request?) -> some View {
        if let summary = transitSummary(request) {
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
            .font(.caption2.weight(.medium))
            .foregroundStyle(Palette.ink.opacity(0.88))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Palette.surface.opacity(0.78), in: Capsule())
            .overlay { Capsule().strokeBorder(Palette.edge) }
    }

    private var modeButton: some View {
        Menu {
            ForEach(TransitMode.allCases) { option in
                Button {
                    selectedMode = option
                } label: {
                    if option == mode {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Label(option.label, systemImage: option.icon)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: mode.icon)
                Text(mode.label)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .frame(minHeight: 32)
        }
        .buttonStyle(.glass)
        .tint(Palette.accent)
        .accessibilityLabel(L("出行方式，\(mode.label)", "Transport, \(mode.label)"))
        .accessibilityHint("选择步行、公共交通或驾车并重新计算路线")
    }

    @ViewBuilder
    private var mapButton: some View {
        if let url = destination.directionsURL(from: source, mode: mode.mapsMode) ?? next.navigationURL {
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
        distanceStyle.text(meters: meters)
    }

    private func minutesText(_ seconds: Double) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes < 60 { return L("\(minutes) 分钟", "\(minutes) min") }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest > 0 ? L("\(hours) 小时 \(rest) 分钟", "\(hours)h \(rest)m") : L("\(hours) 小时", "\(hours)h")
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
                        Text(L("只能选择空档期 \(interval.start.travelText("HH:mm", in: selected.zone))–\(range.upperBound.travelText("HH:mm", in: selected.zone))",
                               "Available gap: \(interval.start.travelText("HH:mm", in: selected.zone))–\(range.upperBound.travelText("HH:mm", in: selected.zone))"))
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    } header: {
                        Text(L("排入「\(selected.title)」", "Schedule \"\(selected.title)\""))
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
                        Text(LocalizedStringKey(recommended ? "建议游览顺序" : "旅行中的待安排事项"))
                    }
                }
            }
            .navigationTitle(LocalizedStringKey(recommended ? "参考推荐路线" : "从待安排挑选"))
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

// MARK: - 旅行相册 · Trip Album

@MainActor
@Observable
final class TripAlbumStore {
    static let shared = TripAlbumStore()

    private(set) var photos: [TripPhotoItem] = []
    var storageError: String?

    private let indexURL: URL
    private let photosDirectory: URL
    @ObservationIgnored private let thumbnails: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 60 * 1024 * 1024
        return cache
    }()

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL.temporaryDirectory
        let root = base.appending(path: "Vouser", directoryHint: .isDirectory)
        indexURL = root.appending(path: "albums.json")
        photosDirectory = root.appending(path: "AlbumPhotos", directoryHint: .isDirectory)
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([TripPhotoItem].self, from: data) else {
            return
        }
        photos = decoded.sorted { $0.capturedAt > $1.capturedAt }
    }

    private func persist() {
        photos.sort { $0.capturedAt > $1.capturedAt }
        do {
            try FileManager.default.createDirectory(at: indexURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(photos)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            storageError = L("未能保存旅行相册记录。", "Couldn't save trip album index.")
            DeveloperLog.shared.failure("相册", "保存相册索引失败", error)
        }
    }

    func fileURL(for item: TripPhotoItem) -> URL {
        photosDirectory.appending(path: item.fileName)
    }

    func photos(for tripID: UUID) -> [TripPhotoItem] {
        photos.filter { $0.tripID == tripID }
    }

    func groups(for trip: Trip) -> [TripAlbumGroup] {
        let tripPhotos = photos(for: trip.id)
        guard !tripPhotos.isEmpty else { return [] }

        var byStop: [UUID: [TripPhotoItem]] = [:]
        var byPlace: [String: [TripPhotoItem]] = [:]
        var unlocated: [TripPhotoItem] = []

        for photo in tripPhotos {
            if let stopID = photo.matchedStopID,
               trip.stops.contains(where: { $0.id == stopID }) {
                byStop[stopID, default: []].append(photo)
            } else if let place = photo.placeName?.trimmed, !place.isEmpty {
                byPlace[place, default: []].append(photo)
            } else {
                unlocated.append(photo)
            }
        }

        var result: [TripAlbumGroup] = []
        let orderedStops = trip.stops.sorted { lhs, rhs in
            if lhs.day != rhs.day { return lhs.day < rhs.day }
            return (lhs.start ?? .distantFuture) < (rhs.start ?? .distantFuture)
        }
        for stop in orderedStops {
            guard let items = byStop[stop.id], !items.isEmpty else { continue }
            let cleanTitle = stop.title.trimmed.isEmpty ? stop.place : stop.title
            let cleanPlace = stop.place.trimmed
            let subtitle: String? = (!cleanPlace.isEmpty && cleanPlace != cleanTitle) ? cleanPlace : nil
            result.append(TripAlbumGroup(
                id: "stop-\(stop.id.uuidString)",
                title: cleanTitle,
                subtitle: subtitle,
                icon: stop.displayIcon,
                tint: Palette.kind(stop.kind),
                stopID: stop.id,
                customPlaceName: nil,
                photos: items
            ))
        }

        let sortedPlaces = byPlace.keys.sorted { lhs, rhs in
            let lCount = byPlace[lhs]?.count ?? 0
            let rCount = byPlace[rhs]?.count ?? 0
            if lCount != rCount { return lCount > rCount }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        for place in sortedPlaces {
            guard let items = byPlace[place], !items.isEmpty else { continue }
            result.append(TripAlbumGroup(
                id: "place-\(place)",
                title: place,
                subtitle: L("位置识别相册", "Location Album"),
                icon: "mappin.and.ellipse",
                tint: Palette.aqua,
                stopID: nil,
                customPlaceName: place,
                photos: items
            ))
        }

        if !unlocated.isEmpty {
            result.append(TripAlbumGroup(
                id: "other",
                title: L("未识别地点", "Other Moments"),
                subtitle: L("无位置信息的照片", "Photos without location"),
                icon: "photo.stack",
                tint: Palette.muted,
                stopID: nil,
                customPlaceName: nil,
                photos: unlocated
            ))
        }
        return result
    }

    func thumbnail(for item: TripPhotoItem, maxPixel: Int = 420) -> UIImage? {
        let key = "\(item.id.uuidString)-\(maxPixel)" as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        let url = fileURL(for: item)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(maxPixel, 120)
              ] as CFDictionary) else {
            return UIImage(contentsOfFile: url.path)
        }
        let image = UIImage(cgImage: cgImage)
        let cost = Int(image.size.width * image.size.height * 4)
        thumbnails.setObject(image, forKey: key, cost: cost)
        return image
    }

    func fullImage(for item: TripPhotoItem) -> UIImage? {
        UIImage(contentsOfFile: fileURL(for: item).path)
    }

    @discardableResult
    func addPhoto(rawData: Data,
                  trip: Trip,
                  fallbackCoordinate: CLLocationCoordinate2D? = nil,
                  explicitStop: Stop? = nil,
                  explicitPlaceName: String? = nil) async -> TripPhotoItem? {
        let meta = Self.extractMetadata(from: rawData)
        guard let encoded = ImportedPhoto.optimizedData(rawData, maximumSize: 2048, preserveDetail: false) else {
            return nil
        }
        let coord = meta.coordinate ?? fallbackCoordinate
        return await saveEncoded(
            encoded,
            capturedAt: meta.date ?? .now,
            coordinate: coord,
            trip: trip,
            explicitStop: explicitStop,
            explicitPlaceName: explicitPlaceName
        )
    }

    @discardableResult
    func addCapturedPhoto(_ image: UIImage,
                          trip: Trip,
                          coordinate: CLLocationCoordinate2D? = nil,
                          explicitStop: Stop? = nil,
                          explicitPlaceName: String? = nil) async -> TripPhotoItem? {
        guard let encoded = ImportedPhoto.optimizedData(image, maximumSize: 2048, preserveDetail: false) else {
            return nil
        }
        return await saveEncoded(
            encoded,
            capturedAt: .now,
            coordinate: coordinate,
            trip: trip,
            explicitStop: explicitStop,
            explicitPlaceName: explicitPlaceName
        )
    }

    private func saveEncoded(_ data: Data,
                             capturedAt: Date,
                             coordinate: CLLocationCoordinate2D?,
                             trip: Trip,
                             explicitStop: Stop?,
                             explicitPlaceName: String?) async -> TripPhotoItem? {
        var matchedStopID: UUID? = explicitStop?.id
        var placeName: String? = explicitPlaceName?.trimmed.isEmpty == false ? explicitPlaceName?.trimmed : nil

        if matchedStopID == nil, placeName == nil, let coordinate {
            if let nearest = Self.nearestStop(to: coordinate, in: trip.stops) {
                matchedStopID = nearest.id
                placeName = nearest.title.trimmed.isEmpty ? nearest.place : nearest.title
            } else if let reused = existingPlaceName(near: coordinate, in: trip.id) {
                placeName = reused
            } else {
                placeName = await Self.reverseGeocode(coordinate)
            }
        } else if let explicitStop, placeName == nil {
            placeName = explicitStop.title.trimmed.isEmpty ? explicitStop.place : explicitStop.title
        }

        let itemID = UUID()
        let fileName = "\(itemID.uuidString).jpg"
        do {
            try FileManager.default.createDirectory(at: photosDirectory, withIntermediateDirectories: true)
            try data.write(to: photosDirectory.appending(path: fileName), options: .atomic)
        } catch {
            storageError = L("无法将照片保存到本机存储。", "Couldn't write photo to local storage.")
            DeveloperLog.shared.failure("相册", "写入相册图片失败", error)
            return nil
        }

        let item = TripPhotoItem(
            id: itemID,
            tripID: trip.id,
            fileName: fileName,
            capturedAt: capturedAt,
            latitude: coordinate?.latitude,
            longitude: coordinate?.longitude,
            placeName: placeName,
            matchedStopID: matchedStopID
        )
        photos.insert(item, at: 0)
        persist()
        return item
    }

    func reassign(_ ids: Set<UUID>, toStop stop: Stop?, customPlace: String?) {
        guard !ids.isEmpty else { return }
        var changed = false
        for index in photos.indices where ids.contains(photos[index].id) {
            if let stop {
                photos[index].matchedStopID = stop.id
                photos[index].placeName = stop.title.trimmed.isEmpty ? stop.place : stop.title
            } else if let custom = customPlace?.trimmed, !custom.isEmpty {
                photos[index].matchedStopID = nil
                photos[index].placeName = custom
            } else {
                photos[index].matchedStopID = nil
                photos[index].placeName = nil
            }
            changed = true
        }
        if changed { persist() }
    }

    func delete(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        for item in photos where ids.contains(item.id) {
            try? FileManager.default.removeItem(at: fileURL(for: item))
        }
        photos.removeAll { ids.contains($0.id) }
        persist()
    }

    func exportToSystemPhotos(_ items: [TripPhotoItem]) async -> (saved: Int, failed: Int, denied: Bool) {
        guard !items.isEmpty else { return (0, 0, false) }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            return (0, items.count, true)
        }
        let urls = items.map { fileURL(for: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return (0, items.count, false) }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for url in urls {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                }
            }
            return (urls.count, items.count - urls.count, false)
        } catch {
            DeveloperLog.shared.failure("相册", "导出到系统相册失败", error)
            return (0, items.count, false)
        }
    }

    private func existingPlaceName(near coordinate: CLLocationCoordinate2D, in tripID: UUID) -> String? {
        let target = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        for item in photos where item.tripID == tripID && item.matchedStopID == nil {
            guard let lat = item.latitude, let lon = item.longitude,
                  let place = item.placeName?.trimmed, !place.isEmpty else { continue }
            if CLLocation(latitude: lat, longitude: lon).distance(from: target) <= 220 {
                return place
            }
        }
        return nil
    }

    private static func nearestStop(to coordinate: CLLocationCoordinate2D, in stops: [Stop]) -> Stop? {
        let target = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        var best: Stop?
        var bestDistance: CLLocationDistance = 1_500
        for stop in stops {
            let point = stop.mappedPlace?.coordinates ?? stop.journey?.origin.coordinates
            guard let point else { continue }
            let distance = CLLocation(latitude: point.latitude, longitude: point.longitude).distance(from: target)
            if distance <= bestDistance {
                bestDistance = distance
                best = stop
            }
        }
        return best
    }

    private static func reverseGeocode(_ coordinate: CLLocationCoordinate2D) async -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first else { return nil }
        let candidates = [
            placemark.areasOfInterest?.first,
            placemark.name,
            placemark.thoroughfare,
            placemark.subLocality,
            placemark.locality,
            placemark.administrativeArea
        ]
        for candidate in candidates {
            if let trimmed = candidate?.trimmed, !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    private static func extractMetadata(from data: Data) -> (date: Date?, coordinate: CLLocationCoordinate2D?) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return (nil, nil)
        }
        var date: Date?
        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
           let rawDate = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
            date = formatter.date(from: rawDate)
        }
        var coordinate: CLLocationCoordinate2D?
        if let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
           let latValue = gps[kCGImagePropertyGPSLatitude] as? Double,
           let lonValue = gps[kCGImagePropertyGPSLongitude] as? Double {
            let latRef = (gps[kCGImagePropertyGPSLatitudeRef] as? String) ?? "N"
            let lonRef = (gps[kCGImagePropertyGPSLongitudeRef] as? String) ?? "E"
            let lat = latRef == "S" ? -abs(latValue) : latValue
            let lon = lonRef == "W" ? -abs(lonValue) : lonValue
            if CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: lat, longitude: lon)) {
                coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            }
        }
        return (date, coordinate)
    }
}

struct TripAlbumGroup: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String?
    let icon: String
    let tint: Color
    let stopID: UUID?
    let customPlaceName: String?
    let photos: [TripPhotoItem]
}

private enum TripAlbumViewMode: String, CaseIterable, Identifiable {
    case albums, timeline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .albums: L("地点相册集", "By Place")
        case .timeline: L("全部照片", "All Photos")
        }
    }

    var icon: String {
        switch self {
        case .albums: "rectangle.stack"
        case .timeline: "square.grid.3x3"
        }
    }
}

private struct TripAlbumPage: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let trip: Trip

    @State private var albumStore = TripAlbumStore.shared
    @StateObject private var locationAccess = MapLocationAccess()
    @State private var viewMode: TripAlbumViewMode = .albums
    @State private var pickedItems: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var exporting = false
    @State private var isSelecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var selectedGroupID: String?
    @State private var previewSelection: TripPhotoItem?
    @State private var confirmingDelete = false
    @State private var showingCamera = false
    @State private var cameraIssue: CameraPermission.Issue?
    @State private var statusMessage: String?

    private var isDark: Bool { colorScheme == .dark }
    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.32) }

    var body: some View {
        let _ = LanguageManager.shared.current
        let tripPhotos = albumStore.photos(for: trip.id)
        let groups = albumStore.groups(for: trip)

        Group {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summaryBanner(photoCount: tripPhotos.count, groupCount: groups.count, allPhotos: tripPhotos)

                    if !tripPhotos.isEmpty {
                        modeBar(allPhotos: tripPhotos)
                    }

                    if tripPhotos.isEmpty {
                        emptyAlbumState
                    } else if viewMode == .albums {
                        albumsGrid(groups)
                    } else {
                        photosGrid(tripPhotos)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, isSelecting ? 96 : 28)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .alert("删除所选照片？", isPresented: $confirmingDelete) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    withAnimation(motion) {
                        albumStore.delete(selectedIDs)
                        selectedIDs.removeAll()
                        isSelecting = false
                    }
                }
            } message: {
                Text(L("将从本地旅行相册移除选中的 \(selectedIDs.count) 张照片。",
                       "This removes \(selectedIDs.count) selected photo(s) from this trip album."))
            }
        }
        .background { TravelBackground() }
        .navigationTitle(LocalizedStringKey(L("旅行相册", "Trip Album")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !tripPhotos.isEmpty {
                    Button(LocalizedStringKey(isSelecting ? "完成" : "选择")) {
                        withAnimation(motion) {
                            isSelecting.toggle()
                            selectedIDs.removeAll()
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                batchActionBar(allPhotos: tripPhotos)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationDestination(item: $selectedGroupID) { groupID in
            if let group = groups.first(where: { $0.id == groupID }) {
                TripAlbumGroupDetailPage(trip: trip, initialGroup: group)
            }
        }
        .sheet(item: $previewSelection) { item in
            let scope = tripPhotos
            TripPhotoDetailSheet(trip: trip, photos: scope, initialPhoto: item)
        }
        .onChange(of: pickedItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await importPicked(items) }
        }
        .onAppear {
            locationAccess.locate()
        }
        .nativeCameraCapture(isPresented: $showingCamera, issue: $cameraIssue) { image in
            Task { await handleCaptured(image) }
        }
        .alert("旅行相册", isPresented: Binding(
            get: { statusMessage != nil || albumStore.storageError != nil },
            set: { if !$0 { statusMessage = nil; albumStore.storageError = nil } }
        )) {
            Button("好", role: .cancel) {
                statusMessage = nil
                albumStore.storageError = nil
            }
        } message: {
            Text(statusMessage ?? albumStore.storageError ?? "")
        }
    }

    private func summaryBanner(photoCount: Int, groupCount: Int, allPhotos: [TripPhotoItem]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(trip.title.trimmed.isEmpty ? L("你的旅行", "Your Trip") : trip.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Palette.ink)
                    Text(photoCount == 0
                         ? L("导入或拍摄照片，按行程地点自动整理相册", "Import or shoot photos to auto-organize by trip stops")
                         : L("共 \(photoCount) 张照片 · \(groupCount) 个地点相册集", "\(photoCount) photos · \(groupCount) place albums"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 8)
                if importing || exporting {
                    ProgressView()
                }
            }

            HStack(spacing: 10) {
                Button {
                    locationAccess.locate()
                    CameraPermission.requestAndPresent(
                        onReady: { showingCamera = true },
                        onIssue: { cameraIssue = $0 }
                    )
                } label: {
                    Label("拍摄", systemImage: "camera")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.accent)
                .glassEffect(.regular.tint(Palette.accent.opacity(isDark ? 0.34 : 0.16)).interactive(), in: .capsule)

                PhotosPicker(selection: $pickedItems, maxSelectionCount: 30, matching: .images) {
                    Label("导入照片", systemImage: "photo.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.ink)
                .glassEffect(.regular.interactive(), in: .capsule)
                .disabled(importing)

                if !allPhotos.isEmpty {
                    let urls = allPhotos.map { albumStore.fileURL(for: $0) }
                    ShareLink(items: urls) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 42, height: 38)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.ink)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("分享旅行相册")
                }
            }
        }
        .padding(16)
        .travelPanel(radius: 24)
    }

    private func modeBar(allPhotos: [TripPhotoItem]) -> some View {
        HStack(spacing: 10) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(TripAlbumViewMode.allCases) { mode in
                        let active = viewMode == mode
                        Button {
                            withAnimation(motion) { viewMode = mode }
                        } label: {
                            Label(mode.title, systemImage: mode.icon)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(active ? Palette.accent : Palette.ink)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(
                            active
                                ? .regular.tint(Palette.accent.opacity(isDark ? 0.42 : 0.22)).interactive()
                                : .regular.interactive(),
                            in: .capsule
                        )
                    }
                }
            }
            Spacer()
            if viewMode == .timeline {
                Button {
                    Task { await exportPhotos(allPhotos) }
                } label: {
                    Label("导出全部", systemImage: "square.and.arrow.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .disabled(exporting)
            }
        }
    }

    private func albumsGrid(_ groups: [TripAlbumGroup]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(groups) { group in
                Button {
                    selectedGroupID = group.id
                } label: {
                    albumCard(group)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func albumCard(_ group: TripAlbumGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                if let lead = group.photos.first {
                    TripAlbumThumb(item: lead, maxPixel: 520, square: false)
                        .frame(height: 136)
                        .frame(maxWidth: .infinity)
                } else {
                    group.tint.opacity(0.18)
                        .frame(height: 136)
                        .frame(maxWidth: .infinity)
                }

                LinearGradient(colors: [.clear, Color.black.opacity(0.55)], startPoint: .top, endPoint: .bottom)

                HStack(spacing: 6) {
                    Image(systemName: group.icon)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(group.tint.opacity(0.85), in: .circle)
                    Spacer()
                    Text("\(group.photos.count)")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: .capsule)
                }
                .padding(10)
            }
            .frame(height: 136)
            .clipShape(.rect(cornerRadius: 16))

            VStack(alignment: .leading, spacing: 2) {
                Text(group.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Text(group.subtitle ?? L("\(group.photos.count) 张照片", "\(group.photos.count) photos"))
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
        }
        .padding(8)
        .travelPanel(radius: 22)
    }

    private func photosGrid(_ items: [TripPhotoItem]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(items) { item in
                let selected = selectedIDs.contains(item.id)
                Button {
                    if isSelecting {
                        if selected { selectedIDs.remove(item.id) } else { _ = selectedIDs.insert(item.id) }
                    } else {
                        previewSelection = item
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        TripAlbumThumb(item: item, maxPixel: 360, square: true)
                            .clipShape(.rect(cornerRadius: 12, style: .continuous))
                        if isSelecting {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(selected ? Palette.accent : .white)
                                .shadow(radius: 2)
                                .padding(6)
                        } else if let place = item.placeName, !place.isEmpty {
                            Image(systemName: "mappin.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.92))
                                .shadow(radius: 2)
                                .padding(6)
                        }
                    }
                    .overlay {
                        if isSelecting && selected {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.accent, lineWidth: 2.5)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func batchActionBar(allPhotos: [TripPhotoItem]) -> some View {
        let chosen = allPhotos.filter { selectedIDs.contains($0.id) }
        let urls = chosen.map { albumStore.fileURL(for: $0) }
        return HStack(spacing: 10) {
            Text(L("已选 \(chosen.count) 张", "\(chosen.count) selected"))
                .font(.caption.weight(.bold))
                .foregroundStyle(Palette.ink)
            Spacer(minLength: 4)

            Menu {
                ForEach(trip.stops) { stop in
                    Button(stop.title.trimmed.isEmpty ? stop.place : stop.title) {
                        albumStore.reassign(selectedIDs, toStop: stop, customPlace: nil)
                    }
                }
                Divider()
                Button("移至未识别地点") {
                    albumStore.reassign(selectedIDs, toStop: nil, customPlace: nil)
                }
            } label: {
                Image(systemName: "folder")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 34)
            }
            .disabled(chosen.isEmpty)
            .accessibilityLabel("归类地点")

            Button {
                Task { await exportPhotos(chosen) }
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 34)
            }
            .disabled(chosen.isEmpty || exporting)
            .accessibilityLabel("导出到系统相册")

            if !urls.isEmpty {
                ShareLink(items: urls) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                }
                .accessibilityLabel("分享所选照片")
            }

            Button(role: .destructive) {
                confirmingDelete = true
            } label: {
                Image(systemName: "trash")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 34)
            }
            .disabled(chosen.isEmpty)
            .accessibilityLabel("删除所选照片")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private var emptyAlbumState: some View {
        EmptyTravelState(icon: "photo.on.rectangle.angled",
                         message: "还没有旅行照片",
                         actionTitle: "拍摄照片",
                         actionIcon: "camera") {
            CameraPermission.requestAndPresent(
                onReady: { showingCamera = true },
                onIssue: { cameraIssue = $0 }
            )
        }
    }

    @MainActor
    private func importPicked(_ items: [PhotosPickerItem]) async {
        importing = true
        defer { importing = false; pickedItems = [] }
        var added = 0
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self),
               await albumStore.addPhoto(rawData: data, trip: trip) != nil {
                added += 1
            }
        }
        if added > 0 {
            statusMessage = L("已导入 \(added) 张照片，并按地点完成自动分类。",
                              "Imported \(added) photo(s) and organized by location.")
        } else {
            statusMessage = L("未能读取所选照片，请重试。", "Couldn't read the selected photos.")
        }
    }

    @MainActor
    private func handleCaptured(_ image: UIImage) async {
        importing = true
        defer { importing = false }
        let coord = locationAccess.fix?.coordinate
        _ = await albumStore.addCapturedPhoto(image, trip: trip, coordinate: coord)
    }

    @MainActor
    private func exportPhotos(_ items: [TripPhotoItem]) async {
        exporting = true
        defer { exporting = false }
        let result = await albumStore.exportToSystemPhotos(items)
        if result.denied {
            statusMessage = L("请在系统设置开启「添加照片」权限以导出到系统相册。",
                              "Allow Photos Add permission in Settings to export photos.")
        } else if result.saved > 0 {
            statusMessage = L("已保存 \(result.saved) 张照片到系统相册。",
                              "Saved \(result.saved) photo(s) to Photos.")
        } else {
            statusMessage = L("未能导出照片，请重试。", "Couldn't export photos. Please try again.")
        }
    }
}

private struct TripAlbumGroupDetailPage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let trip: Trip
    let initialGroup: TripAlbumGroup

    @State private var albumStore = TripAlbumStore.shared
    @StateObject private var locationAccess = MapLocationAccess()
    @State private var pickedItems: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var exporting = false
    @State private var isSelecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var previewSelection: TripPhotoItem?
    @State private var showingCamera = false
    @State private var cameraIssue: CameraPermission.Issue?
    @State private var confirmingDelete = false
    @State private var statusMessage: String?

    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.30) }

    private var currentGroup: TripAlbumGroup? {
        albumStore.groups(for: trip).first { $0.id == initialGroup.id }
    }

    private var targetStop: Stop? {
        guard let stopID = initialGroup.stopID else { return nil }
        return trip.stops.first { $0.id == stopID }
    }

    var body: some View {
        let _ = LanguageManager.shared.current
        let photos = currentGroup?.photos ?? []
        let urls = photos.map { albumStore.fileURL(for: $0) }

        Group {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Button {
                            CameraPermission.requestAndPresent(
                                onReady: { showingCamera = true },
                                onIssue: { cameraIssue = $0 }
                            )
                        } label: {
                            Label("拍照加入", systemImage: "camera")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                        }
                        .buttonStyle(.glass)

                        PhotosPicker(selection: $pickedItems, maxSelectionCount: 30, matching: .images) {
                            Label("导入到此集", systemImage: "photo.badge.plus")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                        }
                        .buttonStyle(.glass)
                        .disabled(importing)
                    }

                    if photos.isEmpty {
                        EmptyTravelState(icon: "photo",
                                         message: "该相册集还没有照片",
                                         actionTitle: "拍摄照片",
                                         actionIcon: "camera") {
                            CameraPermission.requestAndPresent(
                                onReady: { showingCamera = true },
                                onIssue: { cameraIssue = $0 }
                            )
                        }
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                            ForEach(photos) { item in
                                let selected = selectedIDs.contains(item.id)
                                Button {
                                    if isSelecting {
                                        if selected { selectedIDs.remove(item.id) } else { _ = selectedIDs.insert(item.id) }
                                    } else {
                                        previewSelection = item
                                    }
                                } label: {
                                    ZStack(alignment: .topTrailing) {
                                        TripAlbumThumb(item: item, maxPixel: 360, square: true)
                                            .clipShape(.rect(cornerRadius: 12, style: .continuous))
                                        if isSelecting {
                                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                                .font(.title3.weight(.semibold))
                                                .foregroundStyle(selected ? Palette.accent : .white)
                                                .shadow(radius: 2)
                                                .padding(6)
                                        }
                                    }
                                    .overlay {
                                        if isSelecting && selected {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(Palette.accent, lineWidth: 2.5)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 28)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .alert("删除所选照片？", isPresented: $confirmingDelete) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    albumStore.delete(selectedIDs)
                    selectedIDs.removeAll()
                    isSelecting = false
                }
            }
        }
        .background { TravelBackground() }
        .navigationTitle(initialGroup.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !photos.isEmpty {
                    if !isSelecting {
                        ShareLink(items: urls) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        Button {
                            Task { await exportList(photos) }
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                        }
                        .disabled(exporting)
                    } else {
                        Button(role: .destructive) {
                            confirmingDelete = true
                        } label: {
                            Image(systemName: "trash")
                        }
                        .disabled(selectedIDs.isEmpty)
                    }
                    Button(LocalizedStringKey(isSelecting ? "完成" : "选择")) {
                        withAnimation(motion) {
                            isSelecting.toggle()
                            selectedIDs.removeAll()
                        }
                    }
                }
            }
        }
        .sheet(item: $previewSelection) { item in
            TripPhotoDetailSheet(trip: trip, photos: photos, initialPhoto: item)
        }
        .onChange(of: pickedItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await importIntoGroup(items) }
        }
        .nativeCameraCapture(isPresented: $showingCamera, issue: $cameraIssue) { image in
            Task {
                _ = await albumStore.addCapturedPhoto(
                    image,
                    trip: trip,
                    coordinate: locationAccess.fix?.coordinate,
                    explicitStop: targetStop,
                    explicitPlaceName: initialGroup.customPlaceName
                )
            }
        }
        .alert("旅行相册", isPresented: Binding(
            get: { statusMessage != nil },
            set: { if !$0 { statusMessage = nil } }
        )) {
            Button("好", role: .cancel) { statusMessage = nil }
        } message: {
            Text(statusMessage ?? "")
        }
    }

    @MainActor
    private func importIntoGroup(_ items: [PhotosPickerItem]) async {
        importing = true
        defer { importing = false; pickedItems = [] }
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) {
                _ = await albumStore.addPhoto(
                    rawData: data,
                    trip: trip,
                    explicitStop: targetStop,
                    explicitPlaceName: initialGroup.customPlaceName
                )
            }
        }
    }

    @MainActor
    private func exportList(_ items: [TripPhotoItem]) async {
        exporting = true
        defer { exporting = false }
        let res = await albumStore.exportToSystemPhotos(items)
        if res.denied {
            statusMessage = L("请在系统设置开启「添加照片」权限以导出到系统相册。",
                              "Allow Photos Add permission in Settings to export photos.")
        } else if res.saved > 0 {
            statusMessage = L("已保存 \(res.saved) 张照片到系统相册。", "Saved \(res.saved) photo(s) to Photos.")
        }
    }
}

private struct TripAlbumThumb: View {
    let item: TripPhotoItem
    var maxPixel: Int = 360
    var square: Bool = true
    @State private var albumStore = TripAlbumStore.shared
    @State private var image: UIImage?

    var body: some View {
        Group {
            if square {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity)
        .overlay {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .allowsHitTesting(false)
            } else {
                Palette.muted.opacity(0.12)
            }
        }
        .clipped()
        .contentShape(.rect)
        .task(id: item.id) {
            image = albumStore.thumbnail(for: item, maxPixel: maxPixel)
        }
    }
}

private struct TripPhotoDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let trip: Trip
    let photos: [TripPhotoItem]

    @State private var albumStore = TripAlbumStore.shared
    @State private var selectionID: UUID
    @State private var confirmingDelete = false
    @State private var statusMessage: String?

    init(trip: Trip, photos: [TripPhotoItem], initialPhoto: TripPhotoItem) {
        self.trip = trip
        self.photos = photos
        _selectionID = State(initialValue: initialPhoto.id)
    }

    private var activePhoto: TripPhotoItem? {
        albumStore.photos.first(where: { $0.id == selectionID })
            ?? photos.first(where: { $0.id == selectionID })
    }

    var body: some View {
        let _ = LanguageManager.shared.current
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $selectionID) {
                    ForEach(photos) { item in
                        TripAlbumFullPhoto(item: item)
                            .tag(item.id)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .automatic : .never))

                if let active = activePhoto {
                    HStack(spacing: 10) {
                        Label(active.capturedAt.travelText("M月d日 HH:mm", in: .current), systemImage: "clock")
                        if let place = active.placeName, !place.isEmpty {
                            Label(place, systemImage: "mappin.and.ellipse")
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
            }
            .alert("删除这张照片？", isPresented: $confirmingDelete) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    if let active = activePhoto {
                        albumStore.delete([active.id])
                    }
                    dismiss()
                }
            }
            .background { TravelBackground() }
            .navigationTitle(Text(verbatim: indexLabel))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if let active = activePhoto {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Menu {
                            ForEach(trip.stops) { stop in
                                Button(stop.title.trimmed.isEmpty ? stop.place : stop.title) {
                                    albumStore.reassign([active.id], toStop: stop, customPlace: nil)
                                }
                            }
                            Divider()
                            Button("移至未识别地点") {
                                albumStore.reassign([active.id], toStop: nil, customPlace: nil)
                            }
                        } label: {
                            Image(systemName: "folder")
                        }
                        .accessibilityLabel("归类地点")

                        Button {
                            Task {
                                let res = await albumStore.exportToSystemPhotos([active])
                                if res.denied {
                                    statusMessage = L("请在系统设置开启「添加照片」权限以导出。", "Enable Photos Add access in Settings.")
                                } else if res.saved > 0 {
                                    statusMessage = L("已保存到系统相册。", "Saved to Photos.")
                                }
                            }
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                        }

                        ShareLink(items: [albumStore.fileURL(for: active)]) {
                            Image(systemName: "square.and.arrow.up")
                        }

                        Button(role: .destructive) { confirmingDelete = true } label: {
                            Image(systemName: "trash")
                        }
                    }
                }
            }
            .alert("旅行相册", isPresented: Binding(
                get: { statusMessage != nil },
                set: { if !$0 { statusMessage = nil } }
            )) {
                Button("好", role: .cancel) { statusMessage = nil }
            } message: {
                Text(statusMessage ?? "")
            }
        }
    }

    private var indexLabel: String {
        guard let idx = photos.firstIndex(where: { $0.id == selectionID }) else { return "" }
        return "\(idx + 1) / \(photos.count)"
    }
}

private struct TripAlbumFullPhoto: View {
    let item: TripPhotoItem
    @State private var albumStore = TripAlbumStore.shared
    @State private var image: UIImage?
    @State private var zoom: CGFloat = 1
    @GestureState private var magnification: CGFloat = 1

    var body: some View {
        GeometryReader { proxy in
            let scale = min(max(zoom * magnification, 1), 4)
            ScrollView(scale > 1.01 ? [.horizontal, .vertical] : []) {
                Group {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: max(proxy.size.width - 24, 1) * scale,
                       height: max(proxy.size.height - 24, 1) * scale)
                .padding(12)
                .contentShape(.rect)
                .onTapGesture(count: 2) {
                    withAnimation(.smooth(duration: 0.25)) { zoom = zoom > 1 ? 1 : 2 }
                }
            }
            .scrollIndicators(.hidden)
            .simultaneousGesture(MagnifyGesture()
                .updating($magnification) { value, state, _ in state = value.magnification }
                .onEnded { value in zoom = min(max(zoom * value.magnification, 1), 4) })
        }
        .task(id: item.id) {
            image = albumStore.fullImage(for: item)
        }
    }
}
