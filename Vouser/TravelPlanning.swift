import Foundation

enum TravelMode: String, Codable, CaseIterable, Identifiable {
    case driving, rail, flight, coach, ferry, walking

    var id: Self { self }

    var label: String {
        switch self {
        case .driving: L("驾车", "Drive")
        case .rail: L("铁路", "Rail")
        case .flight: L("飞机", "Flight")
        case .coach: L("巴士", "Bus")
        case .ferry: L("轮渡", "Ferry")
        case .walking: L("步行", "Walk")
        }
    }

    var icon: String {
        switch self {
        case .driving: "car.fill"
        case .rail: "tram.fill"
        case .flight: "airplane"
        case .coach: "bus.fill"
        case .ferry: "ferry.fill"
        case .walking: "figure.walk"
        }
    }

    var serviceLabel: String? {
        switch self {
        case .rail: L("车次", "Train No.")
        case .flight: L("航班号", "Flight No.")
        case .coach, .ferry: L("班次", "Service No.")
        case .driving, .walking: nil
        }
    }

    var suggestedLead: Int {
        switch self {
        case .flight: 120
        case .rail: 45
        case .coach, .ferry: 30
        case .driving, .walking: 15
        }
    }

    var stopKind: StopKind { self == .flight ? .flight : .transit }
}

struct TravelPlace: Codable, Equatable, Hashable {
    enum Source: String, Codable, Hashable {
        case openStreetMap, geoNames, amap, tomTom, amapGlobal
    }

    var name = ""
    var address = ""
    var latitude: Double?
    var longitude: Double?
    var zoneID: String?
    var source: Source?
    var countryCode: String?
    var searchName: String? = nil

    var label: String { name.trimmed.isEmpty ? address.trimmed : name.trimmed }
    var query: String { address.trimmed.isEmpty ? name.trimmed : address.trimmed }
    var coordinates: (latitude: Double, longitude: Double)? {
        guard let latitude, let longitude, (-90...90).contains(latitude), (-180...180).contains(longitude) else {
            return nil
        }
        return (latitude, longitude)
    }
    var mapsDestination: String {
        if let point = coordinates {
            return "\(point.latitude),\(point.longitude)"
        }
        return query
    }

    func amapDirectionsURL(from origin: Self? = nil, mode: String? = nil) -> URL? {
        guard let destination = coordinates else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "uri.amap.com"
        url.path = "/navigation"
        var options = [
            URLQueryItem(name: "to", value: "\(destination.longitude),\(destination.latitude)"),
            URLQueryItem(name: "src", value: "Vouser"),
            URLQueryItem(name: "coordinate", value: "wgs84"),
            URLQueryItem(name: "callnative", value: "1"),
        ]
        if let source = origin?.coordinates {
            options.append(URLQueryItem(name: "from", value: "\(source.longitude),\(source.latitude)"))
        }
        if let mode {
            let value = mode == "transit" ? "bus" : (mode == "walking" ? "walk" : "car")
            options.append(URLQueryItem(name: "mode", value: value))
        }
        url.queryItems = options
        return url.url
    }

    func googleDirectionsURL(from origin: Self? = nil, mode: String? = nil) -> URL? {
        guard !mapsDestination.isEmpty else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "www.google.com"
        url.path = "/maps/dir/"
        var options = [URLQueryItem(name: "api", value: "1"),
                       URLQueryItem(name: "destination", value: mapsDestination)]
        if let origin, !origin.mapsDestination.isEmpty {
            options.append(URLQueryItem(name: "origin", value: origin.mapsDestination))
        }
        if let mode { options.append(URLQueryItem(name: "travelmode", value: mode)) }
        url.queryItems = options
        return url.url
    }

    func approximateDistance(to place: Self) -> Double? {
        guard let from = coordinates, let to = place.coordinates else { return nil }
        let radians = Double.pi / 180
        let dy = (to.latitude - from.latitude) * radians
        let dx = (to.longitude - from.longitude) * radians
        let a = pow(sin(dy / 2), 2)
            + cos(from.latitude * radians) * cos(to.latitude * radians) * pow(sin(dx / 2), 2)
        return 12_742_000 * asin(sqrt(min(1, max(0, a))))
    }
}


enum PlaceCoordinateInput {
    case text, outOfRange, point(TravelPlace)

    static func parse(_ text: String, name: String = "") -> Self {
        let pieces = text.replacingOccurrences(of: "，", with: ",")
            .split(separator: ",", omittingEmptySubsequences: false)
        guard pieces.count == 2,
              let latitude = Double(String(pieces[0]).trimmed),
              let longitude = Double(String(pieces[1]).trimmed) else { return .text }
        let label = "\(latitude), \(longitude)"
        let place = TravelPlace(name: name.trimmed.isEmpty ? "坐标地点" : name,
                                address: label, latitude: latitude, longitude: longitude)
        return place.coordinates == nil ? .outOfRange : .point(place)
    }
}

enum WorldwideCityAliases {
    struct City {
        let name: String
        let country: String
    }

    private static let cities: [String: City] = [
        "纽约": City(name: "New York", country: "US"),
        "旧金山": City(name: "San Francisco", country: "US"),
        "洛杉矶": City(name: "Los Angeles", country: "US"),
        "伦敦": City(name: "London", country: "GB"),
        "巴黎": City(name: "Paris", country: "FR"),
        "悉尼": City(name: "Sydney", country: "AU"),
        "奥克兰": City(name: "Auckland", country: "NZ"),
        "罗马": City(name: "Rome", country: "IT"),
        "慕尼黑": City(name: "Munich", country: "DE"),
        "维也纳": City(name: "Vienna", country: "AT"),
        "布拉格": City(name: "Prague", country: "CZ"),
        "东京": City(name: "Tokyo", country: "JP"),
        "大阪": City(name: "Osaka", country: "JP"),
        "首尔": City(name: "Seoul", country: "KR"),
        "曼谷": City(name: "Bangkok", country: "TH"),
        "温哥华": City(name: "Vancouver", country: "CA"),
        "多伦多": City(name: "Toronto", country: "CA")
    ]

    static func city(for keyword: String, country: String) -> City? {
        let simplified = keyword.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? keyword
        let key = simplified.trimmed
        let city = cities[String(key.hasSuffix("市") ? key.dropLast() : key[...])]
        guard let city, country.isEmpty || city.country == country else { return nil }
        return city
    }
}

struct PhotonPlaceResults: Decodable {
    let features: [Feature]

    var places: [TravelPlace] {
        features.compactMap(\.place)
    }

    struct Feature: Decodable {
        let geometry: Geometry?
        let properties: Properties?

        private enum CodingKeys: String, CodingKey { case geometry, properties }

        init(from decoder: Decoder) throws {
            let data = try decoder.container(keyedBy: CodingKeys.self)
            geometry = try? data.decode(Geometry.self, forKey: .geometry)
            properties = try? data.decode(Properties.self, forKey: .properties)
        }

        var place: TravelPlace? {
            guard let geometry, geometry.type == "Point", geometry.coordinates.count == 2,
                  let properties else { return nil }

            let street = [properties.housenumber, properties.street].compactMap { $0?.trimmed }
                .filter { !$0.isEmpty }.joined(separator: " ")
            let variants = [properties.name, street, properties.district, properties.city, properties.locality,
                            properties.county, properties.state, properties.country]
            guard let name = variants.compactMap({ $0?.trimmed }).first(where: { !$0.isEmpty }) else { return nil }
            var seen = Set([name.lowercased()])
            let address = Array(variants.dropFirst()) + [properties.postcode]
            let components = address.compactMap { $0?.trimmed }.filter {
                !$0.isEmpty && seen.insert($0.lowercased()).inserted
            }
            let place = TravelPlace(name: name, address: components.joined(separator: ", "),
                                    latitude: geometry.coordinates[1], longitude: geometry.coordinates[0],
                                    source: .openStreetMap, countryCode: properties.countrycode?.uppercased())
            return place.coordinates == nil ? nil : place
        }
    }

    struct Geometry: Decodable {
        let type: String
        let coordinates: [Double]
    }

    struct Properties: Decodable {
        let name: String?
        let housenumber: String?
        let street: String?
        let district: String?
        let city: String?
        let locality: String?
        let county: String?
        let state: String?
        let country: String?
        let countrycode: String?
        let postcode: String?
    }
}

enum CoverTheme: String, Codable, CaseIterable, Identifiable {
    case coast, sunset, forest

    var id: Self { self }
    var label: String {
        switch self {
        case .coast: L("海岸", "Coast")
        case .sunset: L("日落", "Sunset")
        case .forest: L("山林", "Forest")
        }
    }
}

struct TripOverview: Codable {
    var origin = TravelPlace()
    var destination = TravelPlace()
    var originZoneID: String
    var notes = ""
}

struct JourneySegment: Codable {
    var mode: TravelMode
    var origin = TravelPlace()
    var destination = TravelPlace()
    var service = ""
    var boarding = ""
}

extension Stop {
    var isTransport: Bool { journey != nil || kind == .flight }
    var displayIcon: String { journey?.mode.icon ?? kind.icon }
    var displayKind: String { journey?.mode.label ?? kind.label }
    var scheduledEnd: Date? {
        if let arrival, isTransport { return arrival }
        guard let start, let durationMinutes else { return nil }
        return start.addingTimeInterval(TimeInterval(durationMinutes) * 60)
    }

    var navigablePlace: TravelPlace {
        if let journey, !journey.origin.query.isEmpty { return journey.origin }
        return mappedPlace ?? TravelPlace(name: place, address: address, zoneID: zoneID)
    }

    var routeText: String? {
        guard let journey, !journey.origin.label.isEmpty, !journey.destination.label.isEmpty else { return nil }
        return "\(journey.origin.label) → \(journey.destination.label)"
    }

    func conflicts(with other: Stop) -> Bool {
        guard id != other.id, let start, let otherStart = other.start else { return false }
        if start == otherStart { return true }
        if start < otherStart { return (scheduledEnd ?? start) > otherStart }
        return (other.scheduledEnd ?? otherStart) > start
    }

    func availableStarts(in gap: DateInterval) -> ClosedRange<Date>? {
        let duration = max(60, unscheduledTravelTime ?? Double(durationMinutes ?? 0) * 60)
        let latest = gap.end.addingTimeInterval(-duration)
        return latest >= gap.start ? gap.start...latest : nil
    }

    static func countdownPriority(window: Date, event: Date, retry: Bool, now: Date) -> (Int, Int, Date, Date) {
        (window <= now ? 0 : 1, retry ? 0 : 1, max(window, now), event)
    }

    var liveActivationDate: Date? {
        guard completedAt == nil, let start, let liveLeadMinutes, liveLeadMinutes > 0 else { return nil }
        return start.addingTimeInterval(-TimeInterval(liveLeadMinutes) * 60)
    }
}

extension Trip {
    func conflicts(with stop: Stop) -> [Stop] { stops.filter { $0.conflicts(with: stop) } }

    func gaps(in window: DateInterval) -> [DateInterval] {
        let occupied = stops.compactMap { stop -> DateInterval? in
            guard let start = stop.start, start < window.end else { return nil }
            let end = max(stop.scheduledEnd ?? start, start.addingTimeInterval(60))
            guard end > window.start else { return nil }
            return DateInterval(start: max(start, window.start), end: min(end, window.end))
        }.sorted { $0.start < $1.start }

        var gaps: [DateInterval] = []
        var cursor = window.start
        for interval in occupied {
            if cursor < interval.start {
                gaps.append(DateInterval(start: cursor, end: interval.start))
            }
            cursor = max(cursor, interval.end)
        }
        if cursor < window.end {
            gaps.append(DateInterval(start: cursor, end: window.end))
        }
        return gaps
    }

    func suggestedUntimedOrder(on day: TravelDay) -> [UUID] {
        let timed = stops(on: day, timed: true).filter { $0.navigablePlace.coordinates != nil }
        let untimed = stops(on: day, timed: false)
        var remaining = untimed.filter { $0.navigablePlace.coordinates != nil }
        guard remaining.count > 1 else { return untimed.map(\.id) }
        let start = timed.last?.navigablePlace ?? overview?.destination
        var anchor: TravelPlace
        var ordered: [UUID] = []
        if let start, start.coordinates != nil {
            anchor = start
        } else {
            let first = remaining.removeFirst()
            anchor = first.navigablePlace
            ordered.append(first.id)
        }
        while !remaining.isEmpty {
            let best = remaining.indices.min { left, right in
                let a = anchor.approximateDistance(to: remaining[left].navigablePlace) ?? .infinity
                let b = anchor.approximateDistance(to: remaining[right].navigablePlace) ?? .infinity
                return a == b ? left < right : a < b
            }!
            let stop = remaining.remove(at: best)
            ordered.append(stop.id)
            anchor = stop.navigablePlace
        }
        var result = ordered.makeIterator()
        return untimed.map { stop in
            stop.navigablePlace.coordinates == nil ? stop.id : (result.next() ?? stop.id)
        }
    }

    mutating func applyUntimedOrder(_ ids: [UUID], on day: TravelDay) {
        let indices = stops.indices.filter { stops[$0].day == day && stops[$0].start == nil }
        let existing = Dictionary(uniqueKeysWithValues: indices.map { (stops[$0].id, stops[$0]) })
        guard ids.count == indices.count, Set(ids) == Set(existing.keys) else { return }
        for (index, id) in zip(indices, ids) {
            if let stop = existing[id] { stops[index] = stop }
        }
    }
}

struct TripWizardDraft: Codable {
    var trip: Trip
    var step = 0
    var flowStep: String?
    var selectedMode: TravelMode?
    var segmentID = UUID()
    var service = ""
    var boarding = ""
    var boardingOrigin: TravelPlace?
    var boardingDestination: TravelPlace?
    var departure: Date
    var arrival: Date?
    var planTransportTime = true
    var transportReminderOn = true
    var transportReminderMinutes = 45
    var transportCustomReminder: Bool?
    var transportReminderID = UUID()
    var enableLive = false
    var transportLiveMinutes = 30
    var includeChecklist = false

    init(now: Date = .now, zone: TimeZone = .current) {
        let firstDay = TravelDay(now, in: zone).adding(1)
        trip = Trip(start: firstDay, end: firstDay.adding(2), zoneID: zone.identifier)
        trip.overview = TripOverview(originZoneID: zone.identifier)
        departure = firstDay.at(hour: 9, in: zone)
    }

    var origin: TravelPlace { trip.overview?.origin ?? TravelPlace() }
    var destination: TravelPlace { trip.overview?.destination ?? TravelPlace(name: trip.destination) }
    var originZone: TimeZone { (boardingOrigin?.zoneID ?? trip.overview?.originZoneID ?? trip.zoneID).travelZone }
    var destinationZone: TimeZone { boardingDestination?.zoneID?.travelZone ?? trip.zone }
    var transportStop: Stop? {
        guard let mode = selectedMode else { return nil }
        let from = boardingOrigin ?? origin
        let to = boardingDestination ?? destination
        let day = planTransportTime ? TravelDay(departure, in: originZone) : trip.start
        var stop = Stop(day: day, zoneID: originZone.identifier)
        stop.id = segmentID
        stop.kind = mode.stopKind
        stop.title = service.trimmed.isEmpty ? "\(mode.label)前往\(destination.label)" : "\(mode.label) \(service.trimmed)"
        stop.start = planTransportTime ? departure : nil
        stop.arrival = planTransportTime ? arrival : nil
        stop.arrivalZoneID = destinationZone.identifier
        stop.journey = JourneySegment(mode: mode, origin: from, destination: to, service: service.trimmed,
                                      boarding: boarding.trimmed)
        stop.place = from.label
        stop.address = from.address
        if planTransportTime, transportReminderOn {
            stop.reminders = [TripReminder(id: transportReminderID, label: "交通出发提醒", minutesBefore: transportReminderMinutes,
                                           customLeadTime: transportCustomReminder)]
        }
        if planTransportTime, enableLive { stop.liveLeadMinutes = transportLiveMinutes }
        return stop
    }

    func finishedTrip() -> Trip {
        var result = trip
        result.title = trip.title.trimmed
        result.destination = destination.label
        if let transportStop { result.save(transportStop) }
        if includeChecklist { result.addPreparationTemplate() }
        return result
    }
}

