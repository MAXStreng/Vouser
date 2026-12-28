import MapKit
import SwiftUI

enum RouteMode: String, CaseIterable, Identifiable {
    case walking, driving, transit
    var id: Self { self }
    var title: String {
        switch self {
        case .walking: L("步行", "Walk")
        case .driving: L("驾车", "Drive")
        case .transit: L("公共交通", "Transit")
        }
    }
    var openStreetProfile: String? {
        switch self {
        case .walking: "foot"
        case .driving: "car"
        case .transit: nil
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

struct RouteStep: Identifiable, Hashable {
    enum Kind: Hashable { case walk, subway, bus, rail, transfer, drive }
    let id = UUID()
    let kind: Kind
    let title: String
    let detail: String?
    let lineName: String?
    let lineShortName: String?
    let headsign: String?
    let departureStop: String?
    let arrivalStop: String?
    let departureTime: String?
    let arrivalTime: String?
    let stopCount: Int?
    let distance: CLLocationDistance
    let duration: TimeInterval

    init(kind: Kind,
         title: String,
         detail: String?,
         lineName: String?,
         lineShortName: String? = nil,
         headsign: String? = nil,
         departureStop: String? = nil,
         arrivalStop: String? = nil,
         departureTime: String? = nil,
         arrivalTime: String? = nil,
         stopCount: Int? = nil,
         distance: CLLocationDistance,
         duration: TimeInterval) {
        self.kind = kind
        self.title = title
        self.detail = detail
        self.lineName = lineName
        self.lineShortName = lineShortName
        self.headsign = headsign
        self.departureStop = departureStop
        self.arrivalStop = arrivalStop
        self.departureTime = departureTime
        self.arrivalTime = arrivalTime
        self.stopCount = stopCount
        self.distance = distance
        self.duration = duration
    }
}

struct ItineraryRoute {
    enum Source: Equatable { case apple, openStreetMap, amap, tomTom, here, estimatedTransit }
    let polyline: MKPolyline
    let expectedTravelTime: TimeInterval
    let distance: CLLocationDistance
    let source: Source
    let steps: [RouteStep]
    let summary: String?
    let fareText: String?

    init(polyline: MKPolyline,
         expectedTravelTime: TimeInterval,
         distance: CLLocationDistance,
         source: Source,
         steps: [RouteStep] = [],
         summary: String? = nil,
         fareText: String? = nil) {
        self.polyline = polyline
        self.expectedTravelTime = expectedTravelTime
        self.distance = distance
        self.source = source
        self.steps = steps
        self.summary = summary
        self.fareText = fareText
    }
}

struct RouteConfiguration: Hashable {
    let sources: MapSourceOptions
    let keys: MapServiceKeys
    let failedProviders: Set<String>

    @MainActor static var current: Self {
        let settings = MapProviderSettings.shared
        let availability = MapAvailabilityStore.shared
        let effective = settings.effectiveSources
        let keys = VouserAccountStore.shared.isMember ? settings.keys : MapServiceKeys()
        return Self(sources: effective, keys: keys, failedProviders: Set(
            MapCredentialProvider.all.filter { availability.hasFailed($0, .route) }.map(\.rawValue)
        ))
    }
}

@MainActor
enum ItineraryRouting {
    static func effectiveDepartureDate(for scheduled: Date?, zone: TimeZone, now: Date = .now) -> Date? {
        guard let scheduled else { return nil }
        let horizon = now.addingTimeInterval(7 * 24 * 3600)
        if scheduled >= now && scheduled <= horizon { return scheduled }
        let calendar = TravelDay.calendar(zone)
        let parts = calendar.dateComponents([.hour, .minute], from: scheduled)
        let today = TravelDay(now, in: zone)
        let candidate = today.at(hour: parts.hour ?? 9, minute: parts.minute ?? 0, in: zone)
        return candidate > now ? candidate : today.adding(1).at(hour: parts.hour ?? 9, minute: parts.minute ?? 0, in: zone)
    }

    static func find(from: TravelPlace, to: TravelPlace, mode: RouteMode,
                     configuration: RouteConfiguration, departureDate: Date? = nil) async -> ItineraryRoute? {
        let mainland = GeographicMapProvider.route(from: from, to: to) == .amap
        if mode == .transit {
            guard !Task.isCancelled else { return nil }
            return await transitRoute(from: from, to: to, mainland: mainland,
                                      configuration: configuration, departureDate: departureDate)
        }

        let allowsApple = mainland
            ? (configuration.sources.mainlandAppleRoute || configuration.sources.vouserMainlandRoute)
            : (configuration.sources.globalAppleRoute || configuration.sources.vouserGlobalRoute)

        if allowsApple {
            guard !Task.isCancelled else { return nil }
            if let result = await appleRoute(from: from, to: to, mode: mode, departureDate: departureDate) {
                return result
            }
        }

        for source in configuration.sources.routeSources(mainland: mainland) {
            if !source.usesVouserKeys && configuration.failedProviders.contains(source.provider.credentialProvider.rawValue) {
                continue
            }
            guard !Task.isCancelled else { return nil }
            guard let commercial = try? await CommercialMapServices.shared.route(
                from: from, to: to, walking: mode == .walking, provider: source.provider,
                keys: configuration.keys.applying(source)
            ) else { continue }
            let points = commercial.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            let calibrated = calibratedRoadDuration(rawDuration: commercial.duration, distance: commercial.distance, mode: mode, isOSRM: false)
            return ItineraryRoute(polyline: MKPolyline(coordinates: points, count: points.count),
                                  expectedTravelTime: calibrated, distance: commercial.distance,
                                  source: source.provider == .tomTom ? .tomTom : .amap)
        }

        guard !Task.isCancelled else { return nil }
        if !allowsApple {
            if let result = await openStreetRoute(from: from, to: to, mode: mode) { return result }
            guard !Task.isCancelled else { return nil }
            return await appleRoute(from: from, to: to, mode: mode, departureDate: departureDate)
        }
        return await openStreetRoute(from: from, to: to, mode: mode)
    }

    private static func transitRoute(from: TravelPlace, to: TravelPlace, mainland: Bool,
                                     configuration: RouteConfiguration, departureDate: Date?) async -> ItineraryRoute? {
        if mainland {
            var keys = configuration.keys
            if let amapSource = configuration.sources.routeSources(mainland: true).first(where: { $0.provider == .amap }) {
                keys = configuration.keys.applying(amapSource)
            }
            if !keys.amapWeb.isEmpty,
               let amap = try? await CommercialMapServices.shared.transitRoute(from: from, to: to, keys: keys) {
                let coords = amap.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                let steps = mapSegmentsToSteps(amap.segments)
                let lines = steps.compactMap(\.lineName).filter { !$0.isEmpty }
                let summary = lines.isEmpty ? nil : lines.joined(separator: " → ")
                return ItineraryRoute(polyline: MKPolyline(coordinates: coords, count: coords.count),
                                      expectedTravelTime: amap.duration,
                                      distance: amap.distance,
                                      source: .amap,
                                      steps: steps,
                                      summary: summary,
                                      fareText: amap.fareText)
            }
        }

        let hereKey = configuration.keys.resolvedHereTransit(useVouserConfig: configuration.sources.vouserGlobalRoute)
        if !mainland && !hereKey.isEmpty {
            let isEnglish = TravelFormatLanguage.current.isEnglish
            if let here = try? await CommercialMapServices.shared.hereTransitRoute(
                from: from, to: to, key: hereKey,
                departureDate: departureDate, isEnglish: isEnglish
            ) {
                let coords = here.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                let steps = mapSegmentsToSteps(here.segments)
                let lines = steps.compactMap(\.lineName).filter { !$0.isEmpty }
                let summary = lines.isEmpty ? nil : lines.joined(separator: " → ")
                return ItineraryRoute(polyline: MKPolyline(coordinates: coords, count: coords.count),
                                      expectedTravelTime: here.duration,
                                      distance: here.distance,
                                      source: .here,
                                      steps: steps,
                                      summary: summary,
                                      fareText: here.fareText)
            }
        }

        guard let fromCoord = from.coordinate, let toCoord = to.coordinate else { return nil }

        if let directApple = await appleTransitDirections(from: from, to: to, departureDate: departureDate) {
            return directApple
        }
        if departureDate != nil, !Task.isCancelled,
           let directAny = await appleTransitDirections(from: from, to: to, departureDate: nil) {
            return directAny
        }

        async let appleETA = appleTransitETA(from: from, to: to, departureDate: departureDate)
        async let corridor = corridorRoute(from: from, to: to, mainland: mainland, configuration: configuration)
        async let originStation = nearbyStation(near: fromCoord)
        async let destStation = nearbyStation(near: toCoord)

        let (etaResult, corridorResult, oStation, dStation) = await (appleETA, corridor, originStation, destStation)
        guard !Task.isCancelled else { return nil }

        let straight = CLLocation(latitude: fromCoord.latitude, longitude: fromCoord.longitude)
            .distance(from: CLLocation(latitude: toCoord.latitude, longitude: toCoord.longitude))
        let distance = corridorResult?.distance ?? (etaResult?.distance ?? 0 > 0 ? etaResult!.distance : max(100, straight * 1.26))
        let polyline = corridorResult?.polyline ?? MKPolyline(coordinates: [fromCoord, toCoord], count: 2)

        if distance < 650 && (oStation == nil || dStation == nil) {
            let walkDur = etaResult?.duration ?? max(120, distance / 1.17 + 45)
            let walkStep = RouteStep(
                kind: .walk,
                title: L("步行直达 \(to.label)", "Walk directly to \(to.label)"),
                detail: L("距离较近，步行约 \(max(1, Int((walkDur / 60).rounded()))) 分钟",
                          "Short distance, ~\(max(1, Int((walkDur / 60).rounded()))) min walk"),
                lineName: nil,
                distance: distance,
                duration: walkDur
            )
            return ItineraryRoute(polyline: polyline, expectedTravelTime: walkDur, distance: distance,
                                  source: etaResult != nil ? .apple : .estimatedTransit, steps: [walkStep], summary: nil)
        }

        let walkInDist = oStation.map { min(max(120, $0.distance * 1.2), 950) } ?? min(distance * 0.18, 420)
        let walkOutDist = dStation.map { min(max(120, $0.distance * 1.2), 950) } ?? min(distance * 0.18, 420)
        let rideDist = max(350, distance - walkInDist - walkOutDist)

        let rawWalkIn = max(180, walkInDist / 1.17)
        let rawWalkOut = max(180, walkOutDist / 1.17)
        let waitAndTransfer: TimeInterval = distance > 8_500 ? 480 : 240
        let rideSpeed: Double = distance < 3_500 ? 5.2 : 7.6
        let rawRide = max(240, rideDist / rideSpeed) + waitAndTransfer
        let rawTotal = rawWalkIn + rawRide + rawWalkOut

        let totalDuration = etaResult?.duration ?? rawTotal
        let factor = rawTotal > 0 ? totalDuration / rawTotal : 1
        let walkInSec = rawWalkIn * factor
        let rideSec = rawRide * factor
        let walkOutSec = rawWalkOut * factor

        let rideKind: RouteStep.Kind = distance < 2_800 ? .bus : .subway
        let walkInTitle = oStation.map { L("步行前往 \($0.name)", "Walk to \($0.name)") }
            ?? L("步行前往附近公共交通站点", "Walk to nearby transit stop")
        let walkOutTitle = dStation.map { L("在 \($0.name) 下车后步行至目的地", "Exit at \($0.name) and walk to destination") }
            ?? L("下车后步行前往 \(to.label)", "Walk from stop to \(to.label)")

        let rideTitle: String
        if let o = oStation, let d = dStation, o.name != d.name {
            rideTitle = rideKind == .subway
                ? L("乘坐地铁 / 城铁（\(o.name) → \(d.name)）", "Take Metro / Rail (\(o.name) → \(d.name))")
                : L("乘坐公交车（\(o.name) → \(d.name)）", "Take Bus (\(o.name) → \(d.name))")
        } else {
            rideTitle = rideKind == .subway
                ? L("乘坐地铁或城铁前往目的地周边", "Take Metro / Rail toward Destination")
                : L("乘坐公交前往目的地周边", "Take Bus toward Destination")
        }

        let rideMins = max(1, Int((rideSec / 60).rounded()))
        let rideDetail = distance > 8_500
            ? L("含候车与换乘约 \(rideMins) 分钟", "~\(rideMins) min incl. waiting & transfer")
            : L("含候车约 \(rideMins) 分钟", "~\(rideMins) min incl. waiting")

        let steps = [
            RouteStep(kind: .walk, title: walkInTitle,
                      detail: L("约 \(max(1, Int((walkInSec / 60).rounded()))) 分钟",
                                "~\(max(1, Int((walkInSec / 60).rounded()))) min"),
                      lineName: nil, distance: walkInDist, duration: walkInSec),
            RouteStep(kind: rideKind, title: rideTitle,
                      detail: rideDetail,
                      lineName: (oStation != nil && dStation != nil) ? "\(oStation!.name) → \(dStation!.name)" : nil,
                      departureStop: oStation?.name,
                      arrivalStop: dStation?.name,
                      distance: rideDist, duration: rideSec),
            RouteStep(kind: .walk, title: walkOutTitle,
                      detail: L("约 \(max(1, Int((walkOutSec / 60).rounded()))) 分钟",
                                "~\(max(1, Int((walkOutSec / 60).rounded()))) min"),
                      lineName: nil, distance: walkOutDist, duration: walkOutSec)
        ]

        let summary = (oStation != nil && dStation != nil && oStation!.name != dStation!.name)
            ? "\(oStation!.name) → \(dStation!.name)" : nil
        return ItineraryRoute(polyline: polyline,
                              expectedTravelTime: totalDuration,
                              distance: distance,
                              source: etaResult != nil ? .apple : .estimatedTransit,
                              steps: steps,
                              summary: summary)
    }

    private static func mapSegmentsToSteps(_ segments: [CommercialMapServices.TransitSegment]) -> [RouteStep] {
        segments.map { seg in
            let kind: RouteStep.Kind
            switch seg.kind {
            case .walk: kind = .walk
            case .subway: kind = .subway
            case .bus: kind = .bus
            case .rail: kind = .rail
            }
            return RouteStep(
                kind: kind,
                title: seg.title,
                detail: seg.detail,
                lineName: seg.lineName,
                lineShortName: seg.lineShortName,
                headsign: seg.headsign,
                departureStop: seg.departureStop,
                arrivalStop: seg.arrivalStop,
                departureTime: seg.departureTime,
                arrivalTime: seg.arrivalTime,
                stopCount: seg.stopCount,
                distance: seg.distance,
                duration: seg.duration
            )
        }
    }

    private static func appleTransitDirections(from: TravelPlace, to: TravelPlace,
                                               departureDate: Date?) async -> ItineraryRoute? {
        guard let source = from.mapItem, let destination = to.mapItem, !Task.isCancelled else { return nil }
        let request = MKDirections.Request()
        request.source = source
        request.destination = destination
        request.transportType = .transit
        if let departureDate { request.departureDate = departureDate }
        let directions = MKDirections(request: request)
        guard let response = try? await directions.calculate(),
              let route = response.routes.first,
              route.expectedTravelTime.isFinite, route.expectedTravelTime > 0 else { return nil }

        let totalDist = max(route.distance, 1)
        let steps: [RouteStep] = route.steps.compactMap { step in
            let text = step.instructions.trimmed
            guard !text.isEmpty || step.distance > 0 else { return nil }
            let kind: RouteStep.Kind = step.transportType == .walking ? .walk : .subway
            let estDur = max(60, route.expectedTravelTime * (step.distance / totalDist))
            return RouteStep(kind: kind,
                             title: text.isEmpty ? L("换乘前往下一程", "Continue transit leg") : text,
                             detail: L("约 \(max(1, Int((estDur / 60).rounded()))) 分钟", "~\(max(1, Int((estDur / 60).rounded()))) min"),
                             lineName: nil, distance: step.distance, duration: estDur)
        }
        return ItineraryRoute(polyline: route.polyline,
                              expectedTravelTime: route.expectedTravelTime,
                              distance: route.distance,
                              source: .apple,
                              steps: steps,
                              summary: nil)
    }

    private static func appleTransitETA(from: TravelPlace, to: TravelPlace,
                                        departureDate: Date?) async -> (duration: TimeInterval, distance: CLLocationDistance)? {
        guard let source = from.mapItem, let destination = to.mapItem, !Task.isCancelled else { return nil }
        let request = MKDirections.Request()
        request.source = source
        request.destination = destination
        request.transportType = .transit
        if let departureDate { request.departureDate = departureDate }
        let directions = MKDirections(request: request)
        if let eta = try? await directions.calculateETA(),
           eta.expectedTravelTime.isFinite, eta.expectedTravelTime > 0 {
            return (eta.expectedTravelTime, max(0, eta.distance))
        }
        if departureDate != nil, !Task.isCancelled {
            let fallback = MKDirections.Request()
            fallback.source = source
            fallback.destination = destination
            fallback.transportType = .transit
            if let eta = try? await MKDirections(request: fallback).calculateETA(),
               eta.expectedTravelTime.isFinite, eta.expectedTravelTime > 0 {
                return (eta.expectedTravelTime, max(0, eta.distance))
            }
        }
        return nil
    }

    private static func corridorRoute(from: TravelPlace, to: TravelPlace, mainland: Bool,
                                      configuration: RouteConfiguration) async -> ItineraryRoute? {
        let allowsApple = mainland
            ? (configuration.sources.mainlandAppleRoute || configuration.sources.vouserMainlandRoute)
            : (configuration.sources.globalAppleRoute || configuration.sources.vouserGlobalRoute)
        if allowsApple, let apple = await appleRoute(from: from, to: to, mode: .driving, departureDate: nil) {
            return apple
        }
        if let osrm = await openStreetRoute(from: from, to: to, mode: .driving) {
            return osrm
        }
        return await appleRoute(from: from, to: to, mode: .driving, departureDate: nil)
    }

    private static func nearbyStation(near coordinate: CLLocationCoordinate2D) async -> (name: String, distance: CLLocationDistance)? {
        let request = MKLocalPointsOfInterestRequest(center: coordinate, radius: 1_400)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.publicTransport])
        guard let response = try? await MKLocalSearch(request: request).start(), !response.mapItems.isEmpty else {
            return nil
        }
        let origin = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let sorted = response.mapItems.sorted { lhs, rhs in
            lhs.location.distance(from: origin) < rhs.location.distance(from: origin)
        }
        guard let best = sorted.first, let name = best.name?.trimmed, !name.isEmpty else { return nil }
        return (name, best.location.distance(from: origin))
    }

    private static func appleRoute(from: TravelPlace, to: TravelPlace, mode: RouteMode,
                                   departureDate: Date?) async -> ItineraryRoute? {
        guard let source = from.mapItem, let destination = to.mapItem, !Task.isCancelled else { return nil }
        let request = MKDirections.Request()
        request.source = source
        request.destination = destination
        request.transportType = mode.transport
        if let departureDate {
            request.departureDate = departureDate
        }
        let directions = MKDirections(request: request)
        if let response = try? await directions.calculate(), let route = response.routes.first,
           route.expectedTravelTime.isFinite, route.expectedTravelTime > 0 {
            let calibrated = calibratedRoadDuration(rawDuration: route.expectedTravelTime, distance: route.distance, mode: mode, isOSRM: false)
            let totalDist = max(route.distance, 1)
            let steps: [RouteStep] = route.steps.compactMap { step in
                let text = step.instructions.trimmed
                guard !text.isEmpty, step.distance > 0 else { return nil }
                let dur = max(30, calibrated * (step.distance / totalDist))
                return RouteStep(kind: mode == .walking ? .walk : .drive,
                                 title: text,
                                 detail: L("约 \(max(1, Int((dur / 60).rounded()))) 分钟", "~\(max(1, Int((dur / 60).rounded()))) min"),
                                 lineName: nil, distance: step.distance, duration: dur)
            }
            return ItineraryRoute(polyline: route.polyline, expectedTravelTime: calibrated,
                                  distance: route.distance, source: .apple, steps: steps, summary: nil)
        }
        return nil
    }

    private static func openStreetRoute(from: TravelPlace, to: TravelPlace, mode: RouteMode) async -> ItineraryRoute? {
        guard let profile = mode.openStreetProfile,
              let route = try? await OpenStreetRoutes.shared.route(profile: profile, from: from, to: to),
              route.geometry.type == "LineString", route.distance.isFinite, route.duration.isFinite,
              route.distance > 0, route.duration > 0, route.duration < 31_536_000 else { return nil }
        let points = route.geometry.coordinates.compactMap { pair -> CLLocationCoordinate2D? in
            guard pair.count >= 2, (-180...180).contains(pair[0]), (-90...90).contains(pair[1]) else { return nil }
            return CLLocationCoordinate2D(latitude: pair[1], longitude: pair[0])
        }
        guard points.count >= 2, points.count == route.geometry.coordinates.count else { return nil }
        let polyline = MKPolyline(coordinates: points, count: points.count)
        let calibrated = calibratedRoadDuration(rawDuration: route.duration, distance: route.distance, mode: mode, isOSRM: true)
        return ItineraryRoute(polyline: polyline, expectedTravelTime: calibrated,
                              distance: route.distance, source: .openStreetMap)
    }

    private static func calibratedRoadDuration(rawDuration: TimeInterval, distance: CLLocationDistance,
                                               mode: RouteMode, isOSRM: Bool) -> TimeInterval {
        switch mode {
        case .driving:
            if isOSRM {
                if distance <= 35_000 {
                    // Urban car speed (~20 km/h) plus intersection/parking overhead.
                    return max(rawDuration * 1.9, distance / 5.55 + 240)
                } else {
                    let urbanLeg = 18_000 / 5.55 + 240
                    let highwayRatio = max(0, distance - 18_000) / max(distance, 1)
                    return max(rawDuration * 1.18, urbanLeg + rawDuration * highwayRatio * 1.15)
                }
            } else {
                // Guard against optimistic free-flow speed in dense urban centers.
                if distance <= 25_000 {
                    return max(rawDuration, distance / 7.5 + 180)
                }
                return rawDuration
            }
        case .walking:
            if isOSRM {
                return max(rawDuration * 1.18, distance / 1.17 + 60)
            }
            return max(rawDuration, distance / 1.32)
        case .transit:
            return rawDuration
        }
    }
}

private struct RouteOrigin: Identifiable {
    let id: String
    let title: String
    let place: TravelPlace
}

actor OpenStreetRoutes {
    static let shared = OpenStreetRoutes()

    private var nextRequest = Date.distantPast
    private var cache: [URL: (retrieved: Date, route: WorldRouteResponse.Route)] = [:]
    private let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.timeoutIntervalForResource = 18
        return URLSession(configuration: settings)
    }()

    func route(profile: String, from: TravelPlace, to: TravelPlace) async throws -> WorldRouteResponse.Route? {
        guard ["car", "foot"].contains(profile), let source = from.coordinates, let destination = to.coordinates else {
            return nil
        }

        let key = profile == "car" ? "VouserDrivingRouteURL" : "VouserWalkingRouteURL"
        let configured = Bundle.main.object(forInfoDictionaryKey: key) as? String
        let root = configured ?? "https://routing.openstreetmap.de/routed-\(profile)"
        guard var parts = URLComponents(string: root), parts.scheme == "https", parts.host != nil,
              parts.user == nil, parts.password == nil else { return nil }
        let coordinates = "\(source.longitude),\(source.latitude);\(destination.longitude),\(destination.latitude)"
        parts.path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        parts.path = (parts.path.isEmpty ? "" : "/" + parts.path) + "/route/v1/driving/" + coordinates
        let radius = profile == "car" ? "500;500" : "200;200"
        parts.queryItems = [
            URLQueryItem(name: "overview", value: "simplified"),
            URLQueryItem(name: "geometries", value: "geojson"),
            URLQueryItem(name: "steps", value: "false"),
            URLQueryItem(name: "radiuses", value: radius),
        ]
        guard let url = parts.url else { return nil }

        let now = Date.now
        cache = cache.filter { now.timeIntervalSince($0.value.retrieved) < 600 }
        if let entry = cache[url] { return entry.route }
        try Task.checkCancellation()
        let reserved = max(now, nextRequest)
        nextRequest = reserved.addingTimeInterval(1.1)
        if reserved > now { try await Task.sleep(for: .seconds(reserved.timeIntervalSince(now))) }
        try Task.checkCancellation()

        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Vouser iOS (+https://github.com/MAXStreng/Vouser)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, application/geo+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        let result = try JSONDecoder().decode(WorldRouteResponse.self, from: data)
        guard result.code == "Ok", let route = result.routes?.first else { return nil }
        if cache.count >= 24, let oldest = cache.min(by: { $0.value.retrieved < $1.value.retrieved })?.key {
            cache.removeValue(forKey: oldest)
        }
        cache[url] = (Date.now, route)
        return route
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
    @AppStorage("travelDistance") private var distanceStyle = TravelDistance.metric
    @Environment(TripStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settings = MapProviderSettings.shared
    @State private var showingMapSettings = false
    let trip: Trip
    @Binding var requestedDay: TravelDay?
    var openStop: (UUID) -> Void

    @StateObject private var locator = MapLocationAccess()
    @State private var position: MapCameraPosition = .automatic
    @State private var selection: String?
    @State private var mode: RouteMode = .walking
    @State private var route: ItineraryRoute?
    @State private var routing = false
    @State private var routeOriginID: String?
    @State private var customOrigin: TravelPlace?
    @State private var pickingRouteOrigin = false
    @State private var routeError: String?
    @State private var routeTask: Task<Void, Never>?
    @State private var suggested: [UUID]?
    @State private var scheduling: Stop?
    @State private var choosingPlace: Stop?
    @State private var routeReminder: RouteReminderDraft?
    @State private var showRoadSteps = false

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
                                title: L("\(destination.label) · 到达", "\(destination.label) · Arrival"), place: destination, arrival: true)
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

    private var originChoices: [RouteOrigin] {
        guard let selectedPin else { return [] }
        var choices = pins.filter {
            $0.id != selectedPin.id && $0.place.mapsDestination != selectedPin.place.mapsDestination
        }.map { RouteOrigin(id: $0.id, title: $0.title, place: $0.place) }
        if let customOrigin, customOrigin.mapsDestination != selectedPin.place.mapsDestination {
            choices.insert(RouteOrigin(id: "custom", title: customOrigin.label, place: customOrigin), at: 0)
        }
        return choices
    }

    private var routeOrigin: TravelPlace? {
        if let routeOriginID, let selected = originChoices.first(where: { $0.id == routeOriginID }) {
            return selected.place
        }
        guard let prior = previousPin?.place, prior.mapsDestination != selectedPin?.place.mapsDestination else { return nil }
        return prior
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                dayControls
                map
                if let selectedPin { routePanel(selectedPin) }
                stopsPanel
                mapFooter
            }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 25)
            .frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .onChange(of: pins, initial: true) { _, values in
            resetRoute()
            if !values.contains(where: { $0.id == selection }) { selection = nil }
            fitMap()
        }
        .onChange(of: locator.fix) { _, fix in
            guard let fix else { return }
            position = .region(MKCoordinateRegion(center: fix.coordinate, latitudinalMeters: 1800, longitudinalMeters: 1800))
        }
        .alert("当前位置", isPresented: Binding(get: { locator.message != nil }, set: { if !$0 { locator.message = nil } })) {
            if locator.status == .denied { Link("打开系统设置", destination: URL(string: UIApplication.openSettingsURLString)!) }
            Button("好", role: .cancel) {}
        } message: { Text(locator.message ?? "") }
        .onChange(of: selection) { _, _ in refreshRouteIfSelected() }
        .onChange(of: mode) { _, _ in refreshRouteIfSelected() }
        .onChange(of: RouteConfiguration.current) { _, _ in refreshRouteIfSelected() }
        .onChange(of: routeOriginID) { _, _ in refreshRouteIfSelected() }
        .onChange(of: day) { _, _ in
            routeOriginID = nil
            customOrigin = nil
            resetRoute()
        }
        .onDisappear { resetRoute() }
        .sheet(isPresented: $showingMapSettings) {
            NavigationStack { MapProviderSettingsPage(showsCancel: true) }
        }
        .fullScreenCover(isPresented: $pickingRouteOrigin) {
            PlaceSearchSheet(initialQuery: "", context: trip.destination) { place in
                customOrigin = place
                routeOriginID = "custom"
                refreshRouteIfSelected()
            }
        }
        .sheet(item: $scheduling) { stop in
            ScheduleStopSheet(trip: trip, stop: stop, initialDay: day) { requestedDay = $0 }
        }
        .fullScreenCover(item: $choosingPlace) { stop in
            PlaceSearchSheet(initialQuery: stop.mapQuery,
                             initialName: stop.navigablePlace.name,
                             context: trip.destination,
                             initialPlace: stop.navigablePlace.coordinates != nil ? stop.navigablePlace : nil) { place in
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

    private var dayControls: some View {
        HStack {
            Text(trip.title)
                .font(.subheadline)
                .foregroundStyle(Palette.muted)
            Spacer()
            Button("地图数据来源", systemImage: "gearshape") { showingMapSettings = true }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
            Picker("选择日期", selection: Binding(
                get: { day },
                set: { requestedDay = $0; selection = nil }
            )) {
                ForEach(trip.days) { Text($0.display("M月d日 EEE")).tag($0) }
            }
            .pickerStyle(.menu)
        }
    }

    private var map: some View {
        displayedMap
            .frame(height: 295)
            .clipShape(.rect(cornerRadius: 22))
            .overlay(alignment: .topTrailing) {
                GlassIconButton(icon: "location", title: "显示我的位置") { locator.locate() }
                    .disabled(locator.locating)
                    .padding(10)
            }
            .overlay(alignment: .bottomTrailing) {
                if !pins.isEmpty {
                    GlassIconButton(icon: "scope", title: "显示当天地点", action: fitMap)
                        .padding(10)
                }
            }
    }

    @ViewBuilder private var displayedMap: some View {
        let focus = selectedPin?.place ?? pins.first?.place ?? trip.overview?.destination
        if let backend = MapDisplayBackend.configured(for: focus, settings: settings) {
            let markers = pins.compactMap { pin in
                pin.place.coordinate.map {
                    MapSurfacePin(id: pin.id, title: pin.title, coordinate: $0)
                }
            }
            ConfiguredMapSurface(backend: backend,
                                 region: ConfiguredMapSurface.region(for: position, fallback: focus?.coordinate),
                                 pins: markers, route: route?.polyline, selected: selection,
                                 select: { selection = $0 })
        } else if MapDisplayBackend.allowsApple(for: focus, settings: settings) {
            Map(position: $position, selection: $selection) {
                if let route { MapPolyline(route.polyline).stroke(Palette.aqua, lineWidth: 6) }
                UserAnnotation()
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
        } else {
            ContentUnavailableView("地图不可用", systemImage: "map")
        }
    }

    private func routePanel(_ pin: ItineraryPin) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(pin.title).font(.headline).foregroundStyle(Palette.ink)
            if !pin.place.address.isEmpty {
                Text(pin.place.address).font(.caption).foregroundStyle(Palette.muted)
            }
            if let stop = dayStops.first(where: { $0.id == pin.stopID }), stop.start == nil {
                scheduleButton(stop)
            }
            Picker("路线方式", selection: $mode) {
                ForEach(RouteMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if !originChoices.isEmpty {
                Picker("路线起点", selection: $routeOriginID) {
                    Text(previousPin.map { L("上一站 · \($0.place.label)", "Previous · \($0.place.label)") } ?? L("选择起点", "Choose Origin")).tag(nil as String?)
                    ForEach(originChoices) { origin in Text(origin.title).tag(Optional(origin.id)) }
                }
                .pickerStyle(.menu)
            }
            Button("搜索其他起点", systemImage: "mappin.and.ellipse") { pickingRouteOrigin = true }
                .buttonStyle(.glass)
            if let routeOrigin {
                if routing {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("正在计算路线")
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                    }
                    .padding(.vertical, 4)
                } else if let route {
                    let estimate = max(1, Int((route.expectedTravelTime / 60).rounded(.up)))
                    HStack(spacing: 8) {
                        Text(L("约 \(estimate) 分钟 · \(distanceStyle.text(meters: route.distance))",
                               "~\(estimate) min · \(distanceStyle.text(meters: route.distance))"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                        if let fare = route.fareText, !fare.isEmpty {
                            Text(fare)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Palette.success)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Palette.success.opacity(0.12), in: .capsule)
                        }
                        if let summary = route.summary, !summary.isEmpty {
                            Text(summary)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Palette.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Palette.accent.opacity(0.12), in: .capsule)
                                .lineLimit(1)
                        }
                    }

                    if !route.steps.isEmpty {
                        routeStepsSection(route: route)
                    }

                    if !trip.isExample, !pin.arrival,
                       let stop = trip.stops.first(where: { $0.id == pin.stopID }),
                       let start = stop.start, start > .now {
                        Button("按路程设置出发提醒", systemImage: "bell.badge") {
                            routeReminder = RouteReminderDraft(stopID: stop.id, title: stop.title,
                                                               start: start, zone: stop.zone, travelMinutes: estimate)
                        }.buttonStyle(.glass)
                    }
                } else {
                    Button("预览路线", systemImage: "map") { loadRoute(from: routeOrigin, to: pin.place) }
                        .buttonStyle(.glass)
                }
            } else {
                Text("选定起点后可预览路线。").font(.caption).foregroundStyle(Palette.muted)
            }
            if let routeError { Text(routeError).font(.caption).foregroundStyle(Palette.amber) }
            ViewThatFits(in: .horizontal) {
                HStack { routeLinks(pin) }
                VStack(alignment: .leading) { routeLinks(pin) }
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading).travelPanel()
    }

    @ViewBuilder
    private func routeStepsSection(route: ItineraryRoute) -> some View {
        let isTransit = mode == .transit
        VStack(alignment: .leading, spacing: 8) {
            if !isTransit {
                Button {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
                        showRoadSteps.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showRoadSteps ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.bold))
                        Text(L("路线步骤（\(route.steps.count) 步）", "Route Steps (\(route.steps.count))"))
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Palette.accent)
                }
                .buttonStyle(.plain)
            }

            if isTransit || showRoadSteps {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(route.steps.enumerated()), id: \.element.id) { index, step in
                        routeStepRow(step, isLast: index + 1 == route.steps.count)
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .background(Palette.background.opacity(0.45), in: .rect(cornerRadius: 14))
                .overlay {
                    RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.edge)
                }
            }
        }
    }

    private func routeStepRow(_ step: RouteStep, isLast: Bool) -> some View {
        let (icon, color) = stepAppearance(step.kind)
        let isTransitLeg = [.subway, .bus, .rail].contains(step.kind)
        return HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                if isTransitLeg, let short = step.lineShortName, !short.isEmpty, short.count <= 4 {
                    Text(short)
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 24, minHeight: 24)
                        .background(color, in: .capsule)
                } else {
                    Image(systemName: icon)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(color, in: .circle)
                }
                if !isLast {
                    Rectangle()
                        .fill(Palette.edge)
                        .frame(width: 2)
                        .frame(minHeight: 18)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(step.title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)

                if let headsign = step.headsign, !headsign.isEmpty {
                    Text(L("开往 \(headsign)", "Toward \(headsign)"))
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                }

                if isTransitLeg, let dep = step.departureStop, let arr = step.arrivalStop,
                   !dep.isEmpty, !arr.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Circle()
                                .strokeBorder(color, lineWidth: 2)
                                .frame(width: 8, height: 8)
                            Text(dep)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Palette.ink)
                            Spacer()
                            if let t = step.departureTime, !t.isEmpty {
                                Text(t)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Palette.muted)
                            }
                        }

                        if let detail = step.detail, !detail.isEmpty {
                            HStack(spacing: 6) {
                                Rectangle()
                                    .fill(color.opacity(0.45))
                                    .frame(width: 2, height: 14)
                                    .padding(.leading, 3)
                                Text(detail)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Palette.accent)
                            }
                        }

                        HStack(spacing: 6) {
                            Circle()
                                .fill(color)
                                .frame(width: 8, height: 8)
                            Text(arr)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Palette.ink)
                            Spacer()
                            if let t = step.arrivalTime, !t.isEmpty {
                                Text(t)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Palette.muted)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                } else if let detail = step.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                } else if step.distance > 0 {
                    Text(distanceStyle.text(meters: step.distance))
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                }
            }
            .padding(.bottom, isLast ? 2 : 10)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private func stepAppearance(_ kind: RouteStep.Kind) -> (String, Color) {
        switch kind {
        case .walk: return ("figure.walk", Palette.success)
        case .subway: return ("tram.fill", Palette.accent)
        case .bus: return ("bus.fill", Palette.aqua)
        case .rail: return ("train.side.front.car", Palette.violet)
        case .transfer: return ("arrow.triangle.swap", Palette.amber)
        case .drive: return ("car.fill", Palette.muted)
        }
    }

    @ViewBuilder private func routeLinks(_ pin: ItineraryPin) -> some View {
        Menu("打开地图", systemImage: "location.fill") {
            if GeographicMapProvider.place(pin.place) == .amap,
               let url = pin.place.amapDirectionsURL(from: routeOrigin, mode: mode.rawValue) {
                Button("高德地图") { openURL(url) }
            }
            if let url = pin.place.directionsURL(from: routeOrigin, mode: mode.rawValue) {
                Button("Apple 地图") { openURL(url) }
            }
            if let url = pin.place.googleDirectionsURL(from: routeOrigin, mode: mode.rawValue) {
                Button("Google 地图") { openURL(url) }
            }
        }
        .buttonStyle(.glassProminent)
        Button("行程详情", systemImage: "calendar") { openStop(pin.stopID) }
            .buttonStyle(.glass)
    }

    private func scheduleButton(_ stop: Stop) -> some View {
        Button("排定日期", systemImage: "calendar.badge.plus") {
            scheduling = stop
        }
        .font(.caption).buttonStyle(.glass)
    }

    private func cardPlace(_ place: TravelPlace, fallback: String = "", role: String? = nil) -> some View {
        let address = place.address.trimmed.isEmpty ? fallback.trimmed : place.address.trimmed
        let label = place.name.trimmed.isEmpty ? address : place.name.trimmed
        let title = label.isEmpty ? L("地点待补充", "No Place Set") : label
        return VStack(alignment: .leading, spacing: 2) {
            Text(role.map { "\($0) · \(title)" } ?? title)
                .font(.caption.weight(.medium))
            if !address.isEmpty && address != label {
                Text(address).font(.caption).lineSpacing(2)
            }
        }
        .foregroundStyle(Palette.muted)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }

    private var stopsPanel: some View {
        let order = trip.suggestedUntimedOrder(on: day)
        let current = trip.stops(on: day, timed: false).map(\.id)
        return VStack(alignment: .leading, spacing: 12) {
            Text("当天地点").font(.headline).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            if order != current {
                Button("建议待安排路线", systemImage: "arrow.triangle.branch") { suggested = order }
                    .buttonStyle(.glass)
            }
            if dayStops.isEmpty {
                Text("当天还没有安排。添加地点后可在这里查看。").font(.subheadline).foregroundStyle(Palette.muted)
            }
            ForEach(dayStops) { stop in
                VStack(alignment: .leading, spacing: 11) {
                    HStack(alignment: .top, spacing: 11) {
                        KindIcon(kind: stop.kind, size: 38, icon: stop.displayIcon)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(stop.title).font(.system(.body, design: .rounded, weight: .semibold)).foregroundStyle(Palette.ink)
                                    .lineLimit(2)
                                Spacer(minLength: 0)
                                Text(stop.timeLabel)
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(stop.start == nil ? Palette.muted : Palette.accent)
                                    .fixedSize()
                            }
                            if let destination = stop.journey?.destination, !destination.label.isEmpty {
                                cardPlace(stop.navigablePlace, fallback: stop.address, role: L("出发", "From"))
                                cardPlace(destination, role: L("到达", "To"))
                            } else {
                                cardPlace(stop.navigablePlace, fallback: stop.address)
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        if stop.start == nil { scheduleButton(stop) }
                        Spacer(minLength: 0)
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
                .padding(17)
                .frame(maxWidth: .infinity, alignment: .leading)
                .travelPanel(radius: 26, tint: stop.isTransport ? Palette.apricot : nil)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : .smooth(duration: 0.34), value: dayStops.map(\.id))
    }

    @ViewBuilder
    private var mapFooter: some View {
        let hasOsmPins = pins.contains { $0.place.source == .openStreetMap }
        if route != nil || hasOsmPins {
            HStack(spacing: 6) {
                if route?.source == .openStreetMap || hasOsmPins {
                    OpenStreetMapCredit()
                    if let fix = URL(string: "https://www.openstreetmap.org/fixthemap") {
                        Text("·")
                        Link("纠正地图", destination: fix)
                    }
                    if route != nil {
                        Text("·")
                        Text("路线仅供参考")
                    }
                } else if let route {
                    Text(routeFooterText(route.source))
                }
            }
            .font(.caption2)
            .foregroundStyle(Palette.muted)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 4)
        }
    }

    private func routeFooterText(_ source: ItineraryRoute.Source) -> String {
        switch source {
        case .apple: L("Apple 地图 · 路线仅供参考", "Apple Maps · For reference only")
        case .openStreetMap: L("OpenStreetMap · 路线仅供参考", "OpenStreetMap · For reference only")
        case .amap: L("高德地图 · 路线仅供参考", "AMap · For reference only")
        case .tomTom: L("TomTom · 路线仅供参考", "TomTom · For reference only")
        case .here: L("HERE Transit · 路线仅供参考", "HERE Transit · For reference only")
        case .estimatedTransit: L("估算耗时 · 仅供参考", "Estimated duration · For reference only")
        }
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

    private func refreshRouteIfSelected() {
        resetRoute()
        guard let pin = selectedPin, let origin = routeOrigin else { return }
        loadRoute(from: origin, to: pin.place)
    }

    private func resetRoute() {
        routeTask?.cancel()
        route = nil
        routeError = nil
        routing = false
        showRoadSteps = false
    }

    private func loadRoute(from: TravelPlace, to: TravelPlace) {
        guard from.coordinate != nil, to.coordinate != nil, from.mapsDestination != to.mapsDestination else { return }
        resetRoute()
        routing = true
        let requestedMode = mode
        let configuration = RouteConfiguration.current
        let scheduled = selectedPin.flatMap { pin in trip.stops.first { $0.id == pin.stopID }?.start }
        let departure = selectedPin.flatMap { pin in
            let zone = trip.stops.first { $0.id == pin.stopID }?.zone ?? .current
            return ItineraryRouting.effectiveDepartureDate(for: scheduled, zone: zone)
        }
        routeTask = Task {
            let result = await ItineraryRouting.find(from: from, to: to, mode: requestedMode,
                                                     configuration: configuration, departureDate: departure)
            guard !Task.isCancelled else { return }
            routing = false

            if let result {
                route = result
                position = .rect(result.polyline.boundingMapRect.insetBy(dx: -5000, dy: -5000))
            } else if requestedMode == .transit {
                routeError = "这里暂时无法在 App 内预览公共交通。可以在「打开地图」里查看。"
            } else {
                routeError = "暂时没有可预览的路线。请核对两个地点，或在「打开地图」里查看。"
            }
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
                    LabeledContent("预计路程", value: L("\(plan.travelMinutes) 分钟", "\(plan.travelMinutes) min"))
                    LeadTimePicker(title: L("额外预留", "Extra Buffer"), minutes: $buffer, presets: [0, 5, 10, 15, 20, 30, 45, 60],
                                   isDuration: true, customTitle: L("自定义提前通知时间", "Custom Lead Time"))
                    LabeledContent("出发提醒", value: fireDate.travelText("M月d日 HH:mm", in: plan.zone))
                    if fireDate <= .now { Text("按此设定，预计出发时间已过。").foregroundStyle(Palette.amber) }
                } header: {
                    Text(plan.title)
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


struct DailyRouteSheet: View {
    @Environment(\.dismiss) private var dismiss
    let trip: Trip
    let day: TravelDay

    var body: some View {
        let stops = trip.stops(on: day, timed: true)
        let coordinates = stops.compactMap { $0.navigablePlace.coordinate }
        NavigationStack {
            List {
                if !coordinates.isEmpty {
                    Map {
                        if coordinates.count > 1 {
                            MapPolyline(coordinates: coordinates)
                                .stroke(Palette.accent, style: StrokeStyle(lineWidth: 3, dash: [6, 4]))
                        }
                        ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                            if let point = stop.navigablePlace.coordinate {
                                Annotation(stop.title, coordinate: point) {
                                    Text("\(index + 1)").font(.caption.bold())
                                        .foregroundStyle(Palette.background)
                                        .padding(7).background(Palette.accent, in: Circle())
                                }
                            }
                        }
                    }
                    .frame(height: 300)
                    .listRowInsets(EdgeInsets())
                }
                Section(L("行程顺序 · \(day.display("M月d日"))", "Stops · \(day.display("M月d日"))")) {
                    if stops.isEmpty {
                        Text("这一天还没有定时行程。")
                    }
                    ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                        HStack {
                            Text("\(index + 1)").foregroundStyle(Palette.accent)
                            Text(stop.title)
                            Spacer()
                            Text(stop.navigablePlace.coordinate == nil ? L("\(stop.timeLabel) · 未定位", "\(stop.timeLabel) · No Pin") : stop.timeLabel)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if coordinates.count > 1 {
                    Text("虚线按行程顺序连接已定位的站点。").font(.footnote)
                }
            }
            .navigationTitle(LocalizedStringKey(day == trip.today() ? "今日路线" : "当日路线"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}

private struct ScheduleStopSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(TripStore.self) private var store
    let trip: Trip
    let stop: Stop
    var didSchedule: (TravelDay) -> Void

    @State private var selectedDay: TravelDay
    @State private var selectedTime: Date
    @State private var selectedSuggestionID: Date?
    @State private var issue: String?

    private struct Suggestion: Identifiable {
        let day: TravelDay
        let start: Date
        let end: Date
        var id: Date { start }
    }

    init(trip: Trip, stop: Stop, initialDay: TravelDay, didSchedule: @escaping (TravelDay) -> Void) {
        self.trip = trip
        self.stop = stop
        self.didSchedule = didSchedule
        let zone = stop.zone
        let day = trip.contains(initialDay) ? initialDay : trip.initialDay()
        let suggestion = Self.suggestions(for: trip, stop: stop).first { $0.day == day }
        _selectedDay = State(initialValue: day)
        _selectedTime = State(initialValue: suggestion?.start ?? day.date(in: zone, hour: 15))
        _selectedSuggestionID = State(initialValue: suggestion?.id)
    }

    private var suggestions: [Suggestion] {
        Self.suggestions(for: store.trip(trip.id) ?? trip, stop: stop)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("日期", selection: Binding(
                        get: { selectedDay },
                        set: { day in
                            selectedDay = day
                            selectedTime = day.date(in: stop.zone, hour: 15)
                            selectedSuggestionID = nil
                        }
                    )) {
                        ForEach(trip.days) { Text($0.display("M月d日 EEE")).tag($0) }
                    }
                } header: {
                    Text(stop.title)
                }

                Section {
                    if suggestions.isEmpty {
                        Text("当前没有足够空档，请使用自定义时间。")
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                    } else {
                        ForEach(suggestions) { suggestion in
                            Button {
                                selectedSuggestionID = suggestion.id
                                selectedDay = suggestion.day
                                selectedTime = suggestion.start
                            } label: {
                                HStack(spacing: 11) {
                                    Image(systemName: selectedSuggestionID == suggestion.id
                                          ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selectedSuggestionID == suggestion.id
                                                         ? Palette.accent : Palette.muted)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(L("\(suggestion.day.display("M月d日")) · \(suggestion.start.travelText("HH:mm", in: stop.zone)) 起",
                                               "\(suggestion.day.display("M月d日")) · From \(suggestion.start.travelText("HH:mm", in: stop.zone))"))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(Palette.ink)
                                        Text(L("可开始至 \(suggestion.end.travelText("HH:mm", in: stop.zone))",
                                               "Start before \(suggestion.end.travelText("HH:mm", in: stop.zone))"))
                                            .font(.caption)
                                            .foregroundStyle(Palette.muted)
                                    }
                                    Spacer(minLength: 4)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("空档建议")
                }

                Section("自定义时间") {
                    DatePicker("开始时间", selection: Binding(
                        get: { selectedTime },
                        set: { value in
                            selectedTime = value
                            selectedSuggestionID = nil
                        }
                    ), displayedComponents: [.hourAndMinute])
                        .environment(\.timeZone, stop.zone)
                }
            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle("排定日期")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("排定", action: schedule)
                }
            }
        }
        .alert("无法排定行程", isPresented: Binding(
            get: { issue != nil }, set: { if !$0 { issue = nil } }
        )) {
            Button("好", role: .cancel) { issue = nil }
        } message: { Text(issue ?? "") }
        .presentationDetents([.medium, .large])
    }

    private func schedule() {
        guard var latest = store.trip(trip.id),
              let pending = latest.stops.first(where: { $0.id == stop.id && $0.start == nil }) else {
            issue = "这个事项已被更改，请返回地图后重试。"
            return
        }
        let day = TravelDay(selectedTime, in: pending.zone)
        guard latest.contains(day) else {
            issue = "请选择旅行日期范围内的时间。"
            return
        }
        if selectedSuggestionID != nil {
            guard let window = Self.schedulingWindow(for: day, in: pending.zone, now: .now),
                  latest.gaps(in: window).contains(where: { pending.availableStarts(in: $0)?.contains(selectedTime) == true }) else {
                issue = "这个空档已变更，请重新选择时间。"
                return
            }
        }
        latest.reschedule(stop.id, at: selectedTime)
        guard store.save(latest) else {
            issue = "保存失败，请重试。"
            return
        }
        didSchedule(day)
        dismiss()
    }

    private static func suggestions(for trip: Trip, stop: Stop, now: Date = .now) -> [Suggestion] {
        trip.days.flatMap { day -> [Suggestion] in
            guard let window = schedulingWindow(for: day, in: stop.zone, now: now) else { return [] }
            return trip.gaps(in: window).compactMap { gap in
                guard let available = stop.availableStarts(in: gap) else { return nil }
                let rounded = Date(timeIntervalSince1970: ceil(available.lowerBound.timeIntervalSince1970 / 300) * 300)
                guard rounded <= available.upperBound else { return nil }
                return Suggestion(day: day, start: rounded, end: available.upperBound)
            }
        }
    }

    private static func schedulingWindow(for day: TravelDay, in zone: TimeZone, now: Date) -> DateInterval? {
        let ending = day.adding(1).date(in: zone, hour: 0)
        let start = max(day.at(hour: 8, in: zone), now)
        return start < ending ? DateInterval(start: start, end: ending) : nil
    }
}
