import SwiftUI
import UIKit

struct Dashboard: View {
    @Environment(TripStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let trip: Trip
    var addTrip: () -> Void
    var showMap: (TravelDay) -> Void
    var addStop: (TravelDay) -> Void
    var openStop: (UUID) -> Void
    @State private var selectedDay: TravelDay?
    @State private var browsedStopID: UUID?
    @State private var stationDirection: CGFloat = 1
    @State private var stationWidth: CGFloat = 0
    @State private var dayDirection: CGFloat = 1
    @State private var dateScroll = ScrollPosition(idType: TravelDay.self)
    @State private var itineraryHeight: CGFloat = 0
    @State private var remainingScroll: CGFloat = .greatestFiniteMagnitude
    @State private var minimumItineraryHeight: CGFloat = 0
    @State private var stopMenu: StopMenu?

    private struct StopMenu {
        let id: UUID
        let canMoveUp: Bool
        let canMoveDown: Bool
    }

    private struct StopMenuAnchors: PreferenceKey {
        static let defaultValue: [UUID: Anchor<CGRect>] = [:]
        static func reduce(value: inout [UUID: Anchor<CGRect>], nextValue: () -> [UUID: Anchor<CGRect>]) {
            value.merge(nextValue(), uniquingKeysWith: { _, next in next })
        }
    }

    var body: some View {
        TimelineView(.everyMinute) { clock in
            let now = clock.date
            let today = trip.today(at: now)
            let current = selectedDay.flatMap { trip.contains($0) ? $0 : nil } ?? trip.initialDay(at: now)
            let next = trip.nextStop(after: now)
            let stations = trip.stops.filter { $0.start != nil }.sorted {
                ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 21) {
                    HStack(spacing: 11) {
                        BrandMark()
                        Text("Vouser")
                            .font(.system(.title, design: .rounded, weight: .bold))
                            .tracking(-0.8)
                            .foregroundStyle(Palette.ink)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        GlassIconButton(icon: "plus", title: "新建旅行", action: addTrip)
                    }

                    TripCover(trip: trip, progress: trip.progress(at: now))
                    if let plan = trip.overview, !plan.origin.label.isEmpty, !plan.destination.label.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                                .foregroundStyle(Palette.accent).accessibilityHidden(true)
                            Text("\(plan.origin.label) → \(plan.destination.label)")
                                .font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink)
                            Spacer()
                            Button("地图", systemImage: "map") { showMap(current) }.buttonStyle(.glass)
                        }
                        .padding(.horizontal, 4)
                    }

                    if !stations.isEmpty {
                        stationBrowser(stations, next: next, now: now, today: today)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        sectionHeader(current: current, today: today)
                        dayPicker(current: current, today: today)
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
        .overlayPreferenceValue(StopMenuAnchors.self) { anchors in
            if let stopMenu, let anchor = anchors[stopMenu.id] {
                GeometryReader { viewport in
                    let row = viewport[anchor]
                    let width = min(248, max(1, viewport.size.width - 32))
                    let height: CGFloat = 102
                    let centerX = min(max(row.midX, width / 2 + 16), viewport.size.width - width / 2 - 16)
                    let above = row.minY - height / 2 - 7
                    let below = row.maxY + height / 2 + 7
                    let centerY = min(max(above >= height / 2 + 10 ? above : below, height / 2 + 10),
                                      viewport.size.height - height / 2 - 10)
                    ZStack(alignment: .topLeading) {
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { self.stopMenu = nil }
                            .accessibilityHidden(true)
                        VStack(spacing: 0) {
                            moveButton("上移", icon: "arrow.up", by: -1, menu: stopMenu, enabled: stopMenu.canMoveUp)
                            moveButton("下移", icon: "arrow.down", by: 1, menu: stopMenu, enabled: stopMenu.canMoveDown)
                        }
                        .padding(7)
                        .frame(width: width, height: height)
                        .glassEffect(.regular, in: .rect(cornerRadius: 24))
                        .position(x: centerX, y: centerY)
                        .accessibilityAction(.escape) { self.stopMenu = nil }
                    }
                }
            }
        }
    }

    private func stationBrowser(_ stops: [Stop], next: Stop?, now: Date, today: TravelDay) -> some View {
        let anchor = next.flatMap { next in stops.firstIndex { $0.id == next.id } } ?? stops.count
        let selected = stops.firstIndex { $0.id == browsedStopID } ?? min(anchor, stops.count - 1)
        let stop = stops[selected]
        let label = selected == anchor ? "下一站" : selected < anchor ? "上一站" : "后续行程"
        let slide = AnyTransition.asymmetric(
            insertion: .offset(x: stationDirection * stationWidth),
            removal: .offset(x: -stationDirection * stationWidth)
        )

        return ZStack(alignment: .topLeading) {
            nextCard(stop, label: label, now: now, today: today)
                .id(stop.id)
                .transition(reduceMotion ? .identity : slide)
        }
        .frame(maxWidth: .infinity)
        .clipped()
        .background {
            RoundedRectangle(cornerRadius: 23)
                .fill(LinearGradient(colors: [Palette.ice.opacity(0.78), Palette.panel],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 23).strokeBorder(Palette.accent.opacity(0.22))
                .allowsHitTesting(false)
        }
        .contentShape(.rect(cornerRadius: 23))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stationWidth = $0 }
        .gesture(HorizontalCardPan(enabled: stops.count > 1) { pan in
            guard pan.state == .ended else { return }
            let travel = pan.translation(in: pan.view).x
            guard abs(travel) > 32 else { return }
            browse(stops, from: selected, by: travel < 0 ? 1 : -1)
        })
        .accessibilityElement(children: .contain)
        .accessibilityValue("\(selected + 1) / \(stops.count)")
        .accessibilityActions {
            if selected > 0 {
                Button("查看上一站") { browse(stops, from: selected, by: -1) }
            }
            if selected + 1 < stops.count {
                Button("查看下一站") { browse(stops, from: selected, by: 1) }
            }
        }
    }

    private func browse(_ stops: [Stop], from index: Int, by step: Int) {
        let destination = index + step
        guard stops.indices.contains(destination) else { return }
        stationDirection = CGFloat(step)
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) {
            browsedStopID = stops[destination].id
        }
    }

    private func nextCard(_ stop: Stop, label: String, now: Date, today: TravelDay) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label(label, systemImage: "location.north.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.accent)
                Spacer()
                if let when = stop.start {
                    Text(when.travelText(stop.day == today ? "HH:mm" : "M月d日 HH:mm", in: stop.zone))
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
            if stop.navigationURL != nil || stop.nextDepartureReminder(after: now) != nil {
                HStack(spacing: 8) {
                    if let departure = stop.nextDepartureReminder(after: now) {
                        Label("\(departure.travelText("HH:mm", in: stop.zone)) 出发", systemImage: "bell")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Palette.muted)
                    }
                    Spacer(minLength: 0)
                    if let url = stop.navigationURL {
                        Button("导航", systemImage: "location.fill") { openURL(url) }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.glass)
                    }
                }
            }
        }
        .padding(15)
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
            if trip.overview == nil {
                GlassIconButton(icon: "map", title: "打开当天地图") { showMap(current) }
            }
            GlassIconButton(icon: "plus", title: "添加行程") { addStop(current) }
        }
    }

    private func dayPicker(current: TravelDay, today: TravelDay) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(trip.days) { day in
                    let selected = day == current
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
                        }
                        .padding(.horizontal, 10)
                        .frame(minWidth: 62, minHeight: 50)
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
        let timed = trip.stops(on: day, timed: true)
        let unscheduled = trip.stops(on: day, timed: false)
        return VStack(alignment: .leading, spacing: 12) {
            if timed.isEmpty && unscheduled.isEmpty {
                EmptyTravelState(icon: "calendar.badge.plus", title: "这一天还没有行程",
                                 message: "点按上方的加号，添加一个地点或预约。")
            } else {
                if !timed.isEmpty { stopGroup(timed, nextID: nextID, now: now) }
                if !unscheduled.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("待安排")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.muted)
                            .accessibilityAddTraits(.isHeader)
                        stopGroup(unscheduled, nextID: nil, now: now)
                    }
                    .padding(.top, timed.isEmpty ? 0 : 5)
                }
            }
        }
    }

    private func stopGroup(_ stops: [Stop], nextID: UUID?, now: Date) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                let hasPassed = stop.start.map { $0 < now } ?? false
                Button {
                    guard stopMenu == nil else { return }
                    openStop(stop.id)
                } label: {
                    HStack(spacing: 10) {
                        Text(stop.start == nil ? "–" : stop.timeLabel)
                            .font(.system(.caption, design: .monospaced, weight: .semibold))
                            .foregroundStyle(stop.id == nextID ? Palette.accent : Palette.muted)
                            .fixedSize(horizontal: true, vertical: false)
                            .overlay {
                                if hasPassed {
                                    Capsule()
                                        .fill(Palette.muted)
                                        .frame(height: 1.5)
                                        .padding(.horizontal, -1.5)
                                        .allowsHitTesting(false)
                                        .accessibilityHidden(true)
                                }
                            }
                            .frame(minWidth: 41, alignment: .leading)
                            .accessibilityLabel(stop.timeLabel)
                            .accessibilityValue(hasPassed ? "开始时间已过" : "")
                        KindIcon(kind: stop.kind, size: 34, icon: stop.displayIcon)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(stop.title).font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.ink)
                            if let arrival = stop.arrivalLabel {
                                Text("到达 \(arrival) · \(stop.arrivalZoneID.zoneLabel)")
                                    .font(.caption2).foregroundStyle(Palette.muted)
                            } else if !stop.place.isEmpty {
                                Text(stop.place).font(.caption2).foregroundStyle(Palette.muted)
                            }
                        }
                        Spacer(minLength: 3)
                        if !stop.reminders.isEmpty {
                            Image(systemName: "bell").font(.caption2).foregroundStyle(Palette.muted)
                                .accessibilityLabel("有提醒")
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold)).foregroundStyle(Palette.muted)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 54)
                    .padding(.horizontal, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .anchorPreference(key: StopMenuAnchors.self, value: .bounds) { [stop.id: $0] }
                .simultaneousGesture(LongPressGesture().onEnded { _ in
                    guard stops.count > 1 else { return }
                    stopMenu = StopMenu(id: stop.id, canMoveUp: index > 0, canMoveDown: index + 1 < stops.count)
                })
                .accessibilityActions {
                    if index > 0 { Button("上移") { move(stop.id, by: -1) } }
                    if index + 1 < stops.count { Button("下移") { move(stop.id, by: 1) } }
                }
                if index < stops.count - 1 {
                    Divider().overlay(Palette.edge).padding(.leading, 53)
                }
            }
        }
        .travelPanel(radius: 18)
    }

    private func moveButton(_ title: String, icon: String, by step: Int, menu: StopMenu, enabled: Bool) -> some View {
        Button {
            stopMenu = nil
            move(menu.id, by: step)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(Palette.accent)
                    .frame(width: 24)
                Text(title).foregroundStyle(Palette.ink)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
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
