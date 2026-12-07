import MapKit
import SwiftUI

private enum RouteMode: String, CaseIterable, Identifiable {
    case walking, driving, transit
    var id: Self { self }
    var title: String {
        switch self {
        case .walking: "步行"
        case .driving: "驾车"
        case .transit: "公共交通"
        }
    }
    var transport: MKDirectionsTransportType {
        switch self {
        case .walking: .walking
        case .driving: .automobile
        case .transit: .transit
        }
    }
}

private struct ItineraryPin: Identifiable, Hashable {
    let id: String
    let stopID: UUID
    let title: String
    let place: TravelPlace
    let arrival: Bool
}

struct ItineraryMap: View {
    @Environment(TripStore.self) private var store
    @Environment(\.openURL) private var openURL
    let trip: Trip
    @Binding var requestedDay: TravelDay?
    var openStop: (UUID) -> Void

    @State private var position: MapCameraPosition = .automatic
    @State private var selection: String?
    @State private var mode: RouteMode = .walking
    @State private var route: MKRoute?
    @State private var routing = false
    @State private var routeError: String?
    @State private var routeTask: Task<Void, Never>?
    @State private var suggested: [UUID]?
    @State private var choosingPlace: Stop?
    @State private var routeReminder: RouteReminderDraft?

    private var day: TravelDay {
        requestedDay.flatMap { trip.contains($0) ? $0 : nil } ?? trip.initialDay()
    }

    private var dayStops: [Stop] {
        trip.stops(on: day, timed: true) + trip.stops(on: day, timed: false)
    }

    private var pins: [ItineraryPin] {
        let arrivals = trip.stops.compactMap { stop -> ItineraryPin? in
            guard let arrival = stop.arrival, let destination = stop.journey?.destination,
                  TravelDay(arrival, in: stop.arrivalZone) == day, destination.coordinate != nil else { return nil }
            return ItineraryPin(id: "\(stop.id)-arrival", stopID: stop.id,
                                title: "\(destination.label) · 到达", place: destination, arrival: true)
        }
        let departures = dayStops.compactMap { stop -> ItineraryPin? in
            let place = stop.navigablePlace
            guard place.coordinate != nil else { return nil }
            return ItineraryPin(id: "\(stop.id)-stop", stopID: stop.id, title: stop.title, place: place, arrival: false)
        }
        let byTime = Dictionary(uniqueKeysWithValues: trip.stops.map { ($0.id, ($0.start, $0.arrival)) })
        return (arrivals + departures).enumerated().sorted { lhs, rhs in
            let left = byTime[lhs.element.stopID]
            let right = byTime[rhs.element.stopID]
            let a = (lhs.element.arrival ? left?.1 : left?.0) ?? .distantFuture
            let b = (rhs.element.arrival ? right?.1 : right?.0) ?? .distantFuture
            return a == b ? lhs.offset < rhs.offset : a < b
        }.map(\.element)
    }

    private var selectedPin: ItineraryPin? { pins.first { $0.id == selection } }
    private var previousPin: ItineraryPin? {
        guard let index = pins.firstIndex(where: { $0.id == selection }), index > 0 else { return nil }
        let from = pins[index - 1]
        guard let selectedPin, from.stopID != selectedPin.stopID else { return nil }
        return from
    }

    var body: some View {
        ZStack {
            TravelBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    heading
                    map
                    if pins.contains(where: { $0.place.source == .openStreetMap })
                        || (pins.isEmpty && trip.overview?.destination.source == .openStreetMap) {
                        OpenStreetMapCredit()
                    }
                    if let selectedPin { routePanel(selectedPin) }
                    stopsPanel
                }
                .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 25)
                .frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .onChange(of: pins, initial: true) { _, values in
            resetRoute()
            if !values.contains(where: { $0.id == selection }) { selection = nil }
            fitMap()
        }
        .onChange(of: selection) { _, _ in resetRoute() }
        .onChange(of: mode) { _, _ in resetRoute() }
        .onDisappear { resetRoute() }
        .sheet(item: $choosingPlace) { stop in
            PlaceSearchSheet(initialQuery: stop.mapQuery, initialName: stop.navigablePlace.name, context: trip.destination) { place in
                guard var latest = store.trip(trip.id),
                      var item = latest.stops.first(where: { $0.id == stop.id }) else { return }
                if var journey = item.journey {
                    journey.origin = place
                    item.journey = journey
                }
                item.mappedPlace = place
                item.place = place.label
                item.address = place.address
                latest.save(item)
                if store.save(latest) { selection = "\(item.id)-stop" }
            }
        }
        .sheet(item: $routeReminder) { plan in
            RouteReminderSheet(plan: plan) { buffer in
                guard var latest = store.trip(trip.id),
                      var stop = latest.stops.first(where: { $0.id == plan.stopID }),
                      let start = stop.start,
                      start.addingTimeInterval(-Double(plan.travelMinutes + buffer) * 60) > .now else {
                    return false
                }
                let label = "路线出发提醒"
                let reminder = TripReminder(id: stop.reminders.first { $0.label == label && $0.kind == .before }?.id ?? UUID(),
                                            label: label, minutesBefore: plan.travelMinutes + buffer)
                if let index = stop.reminders.firstIndex(where: { $0.id == reminder.id }) {
                    stop.reminders[index] = reminder
                } else {
                    stop.reminders.append(reminder)
                }
                latest.save(stop)
                return store.save(latest, requestPermission: true)
            }
        }
        .confirmationDialog("调整待安排事项的顺序？", isPresented: Binding(
            get: { suggested != nil }, set: { if !$0 { suggested = nil } }
        ), titleVisibility: .visible) {
            Button("应用建议顺序") {
                guard let suggested, var latest = store.trip(trip.id) else { return }
                latest.applyUntimedOrder(suggested, on: day)
                store.save(latest)
                self.suggested = nil
            }
            Button("取消", role: .cancel) { suggested = nil }
        } message: {
            Text("建议按地点间的直线距离排列未定时间的事项。已定时间的预约和班次保持原来的顺序。")
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("行程地图").font(.largeTitle.bold()).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Text(trip.title).font(.subheadline).foregroundStyle(Palette.muted)
                Spacer()
                Picker("选择日期", selection: Binding(
                    get: { day },
                    set: { requestedDay = $0; selection = nil }
                )) {
                    ForEach(trip.days) { Text($0.display("M月d日 EEE")).tag($0) }
                }
                .pickerStyle(.menu)
            }
        }
    }

    private var map: some View {
        Map(position: $position, selection: $selection) {
            if let route { MapPolyline(route.polyline).stroke(Palette.aqua, lineWidth: 6) }
            ForEach(pins) { pin in
                if let coordinate = pin.place.coordinate {
                    Marker(pin.title, systemImage: pin.arrival ? "flag.checkered" : "mappin", coordinate: coordinate)
                        .tint(pin.arrival ? Palette.amber : Palette.aqua)
                        .tag(pin.id)
                }
            }
            if pins.isEmpty, let place = trip.overview?.destination, let coordinate = place.coordinate {
                Marker(place.label, coordinate: coordinate).tint(Palette.aqua)
            }
        }
        .mapStyle(.standard(elevation: .flat))
        .mapControls { MapCompass(); MapScaleView() }
        .frame(height: 295)
        .clipShape(.rect(cornerRadius: 22))
        .overlay(alignment: .bottomTrailing) {
            if !pins.isEmpty {
                GlassIconButton(icon: "scope", title: "显示当天地点", action: fitMap)
                    .padding(10)
            }
        }
    }

    private func routePanel(_ pin: ItineraryPin) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(pin.title).font(.headline).foregroundStyle(Palette.ink)
            if !pin.place.address.isEmpty {
                Text(pin.place.address).font(.caption).foregroundStyle(Palette.muted)
            }
            Picker("路线方式", selection: $mode) {
                ForEach(RouteMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if let previousPin {
                Label("从 \(previousPin.place.label) 出发", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.caption).foregroundStyle(Palette.muted)
                if routing {
                    ProgressView("正在计算路线")
                } else if let route {
                    let estimate = max(1, Int((route.expectedTravelTime / 60).rounded(.up)))
                    Text("约 \(estimate) 分钟 · \(route.distance / 1000, specifier: "%.1f") 公里")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.accent)
                    if !trip.isExample, !pin.arrival,
                       let stop = trip.stops.first(where: { $0.id == pin.stopID }),
                       let start = stop.start, start > .now {
                        Button("按路程设置出发提醒", systemImage: "bell.badge") {
                            routeReminder = RouteReminderDraft(stopID: stop.id, title: stop.title,
                                                               start: start, zone: stop.zone, travelMinutes: estimate)
                        }.buttonStyle(.glass)
                    }
                } else {
                    Button("预览路线", systemImage: "map") { loadRoute(from: previousPin.place, to: pin.place) }
                        .buttonStyle(.glass)
                }
            }
            if let routeError { Text(routeError).font(.caption).foregroundStyle(Palette.amber) }
            ViewThatFits(in: .horizontal) {
                HStack { routeLinks(pin) }
                VStack(alignment: .leading) { routeLinks(pin) }
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading).travelPanel()
    }

    @ViewBuilder private func routeLinks(_ pin: ItineraryPin) -> some View {
        if let url = pin.place.directionsURL(from: previousPin?.place, mode: mode.rawValue) {
            Button("Apple 地图", systemImage: "location.fill") { openURL(url) }
                .buttonStyle(.glassProminent)
        }
        Button("行程详情", systemImage: "calendar") { openStop(pin.stopID) }
            .buttonStyle(.glass)
    }

    private var stopsPanel: some View {
        let order = trip.suggestedUntimedOrder(on: day)
        let current = trip.stops(on: day, timed: false).map(\.id)
        return VStack(alignment: .leading, spacing: 10) {
            Text("当天地点").font(.headline).foregroundStyle(Palette.ink)
            if order != current {
                Button("建议待安排路线", systemImage: "arrow.triangle.branch") { suggested = order }
                    .buttonStyle(.glass)
            }
            if dayStops.isEmpty {
                Text("当天还没有安排。添加地点后可在这里查看。").font(.subheadline).foregroundStyle(Palette.muted)
            }
            ForEach(dayStops) { stop in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(stop.title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                        Text(stop.navigablePlace.label.isEmpty ? stop.timeLabel : stop.navigablePlace.label)
                            .font(.caption).foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    if stop.navigablePlace.coordinates != nil {
                        Button("地图定位", systemImage: "mappin.circle.fill") { focus(stop) }
                            .labelStyle(.iconOnly).buttonStyle(.glass)
                    } else {
                        Button("添加定位", systemImage: "plus.circle") { choosingPlace = stop }
                            .labelStyle(.iconOnly).buttonStyle(.glass)
                    }
                    Button("行程详情", systemImage: "chevron.right") { openStop(stop.id) }
                        .labelStyle(.iconOnly).buttonStyle(.glass)
                }
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading).travelPanel()
    }

    private func focus(_ stop: Stop) {
        selection = "\(stop.id)-stop"
        if let coordinate = stop.navigablePlace.coordinate {
            position = .region(MKCoordinateRegion(center: coordinate,
                                                  latitudinalMeters: 1800, longitudinalMeters: 1800))
        }
    }

    private func fitMap() {
        let points = pins.compactMap { $0.place.coordinate }
        if points.count > 1 {
            let bounds = points.map { point -> MKMapRect in
                let point = MKMapPoint(point)
                return MKMapRect(x: point.x, y: point.y, width: 1, height: 1)
            }.reduce(MKMapRect.null) { $0.union($1) }
            position = .rect(bounds.insetBy(dx: -max(8_000, bounds.width * 0.22),
                                           dy: -max(8_000, bounds.height * 0.22)))
        } else if let point = points.first ?? trip.overview?.destination.coordinate {
            position = .region(MKCoordinateRegion(center: point, latitudinalMeters: 3500,
                                                  longitudinalMeters: 3500))
        } else {
            position = .automatic
        }
    }

    private func resetRoute() {
        routeTask?.cancel()
        route = nil
        routeError = nil
        routing = false
    }

    private func loadRoute(from: TravelPlace, to: TravelPlace) {
        guard let source = from.mapItem, let destination = to.mapItem else { return }
        resetRoute()
        routing = true
        routeTask = Task {
            let request = MKDirections.Request()
            request.source = source
            request.destination = destination
            request.transportType = mode.transport
            do {
                let response = try await MKDirections(request: request).calculate()
                guard !Task.isCancelled else { return }
                if let result = response.routes.first {
                    route = result
                    position = .rect(result.polyline.boundingMapRect.insetBy(dx: -5000, dy: -5000))
                } else {
                    routeError = "暂时没有可预览的路线，可在 Apple 地图中查看。"
                }
            } catch {
                guard !Task.isCancelled else { return }
                routeError = "暂时无法计算路线，可在 Apple 地图中查看。"
            }
            if !Task.isCancelled { routing = false }
        }
    }
}


private struct RouteReminderDraft: Identifiable {
    var id: UUID { stopID }
    let stopID: UUID
    let title: String
    let start: Date
    let zone: TimeZone
    let travelMinutes: Int
}

private struct RouteReminderSheet: View {
    @Environment(\.dismiss) private var dismiss
    let plan: RouteReminderDraft
    let save: (Int) -> Bool
    @State private var buffer = 15
    @State private var saveError = false

    private var fireDate: Date { plan.start.addingTimeInterval(-Double(plan.travelMinutes + buffer) * 60) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("预计路程", value: "\(plan.travelMinutes) 分钟")
                    LeadTimePicker(title: "额外预留", minutes: $buffer, presets: [0, 5, 10, 15, 20, 30, 45, 60],
                                   isDuration: true, customTitle: "自定义提前通知时间")
                    LabeledContent("出发提醒", value: fireDate.travelText("M月d日 HH:mm", in: plan.zone))
                    if fireDate <= .now { Text("按此设定，预计出发时间已过。").foregroundStyle(Palette.amber) }
                } header: {
                    Text(plan.title)
                } footer: {
                    Text("提醒使用当前路线的预计耗时和预留时间。之后行程改期时，提醒会按相同提前量移动。")
                }
            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle("设置出发提醒")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if save(buffer) { dismiss() }
                        else { saveError = true }
                    }
                    .disabled(!(0...1440).contains(buffer) || plan.travelMinutes + buffer > 10080 || fireDate <= .now)
                }
            }
            .alert("暂时无法保存提醒", isPresented: $saveError) {
                Button("好", role: .cancel) {}
            } message: { Text("请检查行程时间或重新计算路线。") }
        }
        .presentationDetents([.medium, .large])
    }
}
