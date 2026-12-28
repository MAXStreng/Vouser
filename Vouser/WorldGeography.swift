import Foundation

struct MapCommercialSource: Hashable, Sendable {
    let provider: GeographicMapProvider
    let usesVouserKeys: Bool
}

struct MapSourceOptions: Codable, Hashable, Sendable {
    // 底图：默认所有用户使用 Apple 地图；Vouser 配置仅会员解锁。
    var mainlandAppleMap = true
    var mainlandAmapMap = false
    var globalTomTomMap = false
    var globalAmapMap = false
    var globalAppleMap = true
    var vouserMainlandMap = false
    var vouserGlobalMap = false

    // 路线测算与地点搜索：默认所有用户使用 Apple 地图；Vouser 配置仅会员解锁。
    var mainlandAppleRoute = true
    var mainlandAmapRoute = false
    var globalTomTomRoute = false
    var globalAmapRoute = false
    var globalAppleRoute = true
    var vouserMainlandRoute = false
    var vouserGlobalRoute = false

    static var appleOnly: MapSourceOptions { MapSourceOptions() }

    /// Default map configuration when a user activates Vouser Pro:
    /// switches all mainland & global base map and route sources to Vouser Config.
    static var vouserProAll: MapSourceOptions {
        var opts = MapSourceOptions()
        opts.mainlandAppleMap = false
        opts.mainlandAmapMap = false
        opts.globalTomTomMap = false
        opts.globalAmapMap = false
        opts.globalAppleMap = false
        opts.vouserMainlandMap = true
        opts.vouserGlobalMap = true

        opts.mainlandAppleRoute = false
        opts.mainlandAmapRoute = false
        opts.globalTomTomRoute = false
        opts.globalAmapRoute = false
        opts.globalAppleRoute = false
        opts.vouserMainlandRoute = true
        opts.vouserGlobalRoute = true
        return opts
    }

    /// Strips ONLY Vouser Config flags for non-members while preserving custom TomTom / Amap API configurations.
    func strippingVouserOnly() -> MapSourceOptions {
        var opts = self
        opts.vouserMainlandMap = false
        opts.vouserGlobalMap = false
        opts.vouserMainlandRoute = false
        opts.vouserGlobalRoute = false
        if !opts.mainlandAppleMap && !opts.mainlandAmapMap { opts.mainlandAppleMap = true }
        if !opts.globalAppleMap && !opts.globalTomTomMap && !opts.globalAmapMap { opts.globalAppleMap = true }
        if !opts.mainlandAppleRoute && !opts.mainlandAmapRoute { opts.mainlandAppleRoute = true }
        if !opts.globalAppleRoute && !opts.globalTomTomRoute && !opts.globalAmapRoute { opts.globalAppleRoute = true }
        return opts
    }

    func routeSources(mainland: Bool) -> [MapCommercialSource] {
        if mainland {
            var sources: [MapCommercialSource] = []
            if vouserMainlandRoute { sources.append(MapCommercialSource(provider: .amap, usesVouserKeys: true)) }
            if mainlandAmapRoute { sources.append(MapCommercialSource(provider: .amap, usesVouserKeys: false)) }
            return sources
        }
        var sources: [MapCommercialSource] = []
        if globalAmapRoute { sources.append(MapCommercialSource(provider: .amapGlobal, usesVouserKeys: false)) }
        if vouserGlobalRoute { sources.append(MapCommercialSource(provider: .tomTom, usesVouserKeys: true)) }
        if globalTomTomRoute { sources.append(MapCommercialSource(provider: .tomTom, usesVouserKeys: false)) }
        return sources
    }

    private enum CodingKeys: String, CodingKey {
        case mainlandAppleMap, mainlandAmapMap, globalTomTomMap, globalAmapMap, globalAppleMap
        case vouserMainlandMap, vouserGlobalMap
        case mainlandAppleRoute, mainlandAmapRoute, globalTomTomRoute, globalAmapRoute, globalAppleRoute
        case vouserMainlandRoute, vouserGlobalRoute
        // 旧版本的合并开关，仅用于读取迁移。
        case mainlandApple, mainlandAmap, globalTomTom, globalAmap
    }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let legacyMainlandAmap = try values.decodeIfPresent(Bool.self, forKey: .mainlandAmap) ?? false
        let legacyGlobalTomTom = try values.decodeIfPresent(Bool.self, forKey: .globalTomTom) ?? true
        let legacyGlobalAmap = try values.decodeIfPresent(Bool.self, forKey: .globalAmap) ?? false
        mainlandAppleMap = try values.decodeIfPresent(Bool.self, forKey: .mainlandAppleMap)
            ?? values.decodeIfPresent(Bool.self, forKey: .mainlandApple) ?? true
        mainlandAmapMap = try values.decodeIfPresent(Bool.self, forKey: .mainlandAmapMap) ?? legacyMainlandAmap
        globalTomTomMap = try values.decodeIfPresent(Bool.self, forKey: .globalTomTomMap) ?? legacyGlobalTomTom
        globalAmapMap = try values.decodeIfPresent(Bool.self, forKey: .globalAmapMap) ?? legacyGlobalAmap
        globalAppleMap = try values.decodeIfPresent(Bool.self, forKey: .globalAppleMap) ?? false
        vouserMainlandMap = try values.decodeIfPresent(Bool.self, forKey: .vouserMainlandMap) ?? false
        vouserGlobalMap = try values.decodeIfPresent(Bool.self, forKey: .vouserGlobalMap) ?? false
        mainlandAppleRoute = try values.decodeIfPresent(Bool.self, forKey: .mainlandAppleRoute) ?? true
        mainlandAmapRoute = try values.decodeIfPresent(Bool.self, forKey: .mainlandAmapRoute) ?? legacyMainlandAmap
        globalTomTomRoute = try values.decodeIfPresent(Bool.self, forKey: .globalTomTomRoute) ?? legacyGlobalTomTom
        globalAmapRoute = try values.decodeIfPresent(Bool.self, forKey: .globalAmapRoute) ?? legacyGlobalAmap
        globalAppleRoute = try values.decodeIfPresent(Bool.self, forKey: .globalAppleRoute) ?? false
        vouserMainlandRoute = try values.decodeIfPresent(Bool.self, forKey: .vouserMainlandRoute) ?? false
        vouserGlobalRoute = try values.decodeIfPresent(Bool.self, forKey: .vouserGlobalRoute) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(mainlandAppleMap, forKey: .mainlandAppleMap)
        try values.encode(mainlandAmapMap, forKey: .mainlandAmapMap)
        try values.encode(globalTomTomMap, forKey: .globalTomTomMap)
        try values.encode(globalAmapMap, forKey: .globalAmapMap)
        try values.encode(globalAppleMap, forKey: .globalAppleMap)
        try values.encode(vouserMainlandMap, forKey: .vouserMainlandMap)
        try values.encode(vouserGlobalMap, forKey: .vouserGlobalMap)
        try values.encode(mainlandAppleRoute, forKey: .mainlandAppleRoute)
        try values.encode(mainlandAmapRoute, forKey: .mainlandAmapRoute)
        try values.encode(globalTomTomRoute, forKey: .globalTomTomRoute)
        try values.encode(globalAmapRoute, forKey: .globalAmapRoute)
        try values.encode(globalAppleRoute, forKey: .globalAppleRoute)
        try values.encode(vouserMainlandRoute, forKey: .vouserMainlandRoute)
        try values.encode(vouserGlobalRoute, forKey: .vouserGlobalRoute)
    }
}

enum GeographicMapProvider: String, Sendable {
    case amap, amapGlobal, tomTom

    static func country(_ code: String) -> Self? {
        let normalized = code.trimmed.uppercased()
        guard !normalized.isEmpty else { return nil }
        return ["CN", "CHN"].contains(normalized) ? .amap : .tomTom
    }

    static func place(_ place: TravelPlace?) -> Self? {
        guard let place else { return nil }
        if let code = place.countryCode, let provider = country(code) { return provider }
        if place.source == .amap { return .amap }
        if place.source == .amapGlobal { return .tomTom }
        let point = place.coordinates
        let zone = place.zoneID ?? point.flatMap {
            WorldTimeZoneIndex.bundled?.identifier(latitude: $0.latitude, longitude: $0.longitude)
        }
        guard let zone else { return nil }
        return ["Asia/Shanghai", "Asia/Chongqing", "Asia/Chungking", "Asia/Harbin", "Asia/Urumqi",
                "PRC", "Asia/Kashgar"].contains(zone) ? .amap : .tomTom
    }

    static func route(from: TravelPlace, to: TravelPlace) -> Self {
        place(from) == .amap && place(to) == .amap ? .amap : .tomTom
    }
}

enum MainlandMapCoordinates {
    struct Point: Equatable, Sendable {
        let latitude: Double
        let longitude: Double

        var valid: Bool { (-90...90).contains(latitude) && (-180...180).contains(longitude) }
        var amapText: String {
            String(format: "%.6f,%.6f", locale: Locale(identifier: "en_US_POSIX"), longitude, latitude)
        }
        var tomTomText: String {
            String(format: "%.6f,%.6f", locale: Locale(identifier: "en_US_POSIX"), latitude, longitude)
        }

        init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }

        init?(amapText: String) {
            let parts = amapText.split(separator: ",")
            guard parts.count == 2, let longitude = Double(parts[0]), let latitude = Double(parts[1]) else { return nil }
            self.init(latitude: latitude, longitude: longitude)
            if !valid { return nil }
        }
    }

    static func toGCJ(_ point: Point) -> Point {
        let lat = point.latitude
        let lon = point.longitude
        guard (0.82...55.83).contains(lat), (72.0...137.84).contains(lon) else { return point }
        let x = lon - 105
        let y = lat - 35
        var dLat = -100 + 2 * x + 3 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        var dLon = 300 + x + 2 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        let wave = (20 * sin(6 * x * .pi) + 20 * sin(2 * x * .pi)) * 2 / 3
        dLat += wave + (20 * sin(y * .pi) + 40 * sin(y / 3 * .pi)) * 2 / 3
        dLat += (160 * sin(y / 12 * .pi) + 320 * sin(y * .pi / 30)) * 2 / 3
        dLon += wave + (20 * sin(x * .pi) + 40 * sin(x / 3 * .pi)) * 2 / 3
        dLon += (150 * sin(x / 12 * .pi) + 300 * sin(x / 30 * .pi)) * 2 / 3

        let rad = lat * .pi / 180
        let eccentricity = 0.006693421622965943
        let equator = 6_378_245.0
        let magic = 1 - eccentricity * pow(sin(rad), 2)
        let root = sqrt(magic)
        return Point(latitude: lat + (dLat * 180) / ((equator * (1 - eccentricity)) / (magic * root) * .pi),
                     longitude: lon + (dLon * 180) / (equator / root * cos(rad) * .pi))
    }

    static func toWGS(_ point: Point) -> Point {
        var result = point
        for _ in 0..<4 {
            let projected = toGCJ(result)
            result = Point(latitude: result.latitude - (projected.latitude - point.latitude),
                           longitude: result.longitude - (projected.longitude - point.longitude))
        }
        return result
    }
}

struct WorldCityCatalog {
    struct City: Decodable {
        let name: String
        let country: String
        let region: String
        let latitude: Double
        let longitude: Double
        let zoneID: String
        let population: Int
        let names: [String]
        let searchKeys: [String]

        init(from decoder: Decoder) throws {
            var fields = try decoder.unkeyedContainer()
            name = try fields.decode(String.self)
            country = try fields.decode(String.self)
            region = try fields.decode(String.self)
            latitude = try fields.decode(Double.self)
            longitude = try fields.decode(Double.self)
            zoneID = try fields.decode(String.self)
            population = try fields.decode(Int.self)
            names = [name] + (try fields.decode([String].self))
            searchKeys = names.map(WorldCityCatalog.searchKey)
        }

        func place(matchedIndex: Int?) -> TravelPlace {
            let name = matchedIndex.map { names[$0] } ?? self.name
            let countryName = Locale.current.localizedString(forRegionCode: country)
                ?? WorldCityCatalog.enLocale.localizedString(forRegionCode: country)
                ?? country
            let parts = [name == self.name ? "" : self.name, region, countryName]
            return TravelPlace(name: name, address: parts.filter { !$0.isEmpty }.joined(separator: ", "),
                               latitude: latitude, longitude: longitude,
                               zoneID: TimeZone(identifier: zoneID)?.identifier, source: .geoNames,
                               countryCode: country)
        }

        func preferredChinesePlace() -> TravelPlace {
            let cjkIndices = names.indices.filter { index in
                let candidate = names[index]
                return candidate.count >= 2 && candidate.unicodeScalars.allSatisfy {
                    (0x4E00...0x9FFF).contains($0.value)
                }
            }
            let simplifiedIndices = cjkIndices.filter { index in
                let candidate = names[index]
                let simplified = candidate.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? candidate
                return simplified == candidate
            }
            let pool = simplifiedIndices.isEmpty ? cjkIndices : simplifiedIndices
            let clean = pool.filter { index in
                let candidate = names[index]
                return !candidate.hasSuffix("市") && !candidate.hasSuffix("区") && !candidate.hasSuffix("區")
                    && !candidate.hasSuffix("县") && !candidate.hasSuffix("縣") && !candidate.hasSuffix("都")
            }
            let chosen = (clean.isEmpty ? pool : clean).min { names[$0].count < names[$1].count }
            return place(matchedIndex: chosen)
        }
    }

    struct CountryBounds: Equatable, Sendable {
        let centerLatitude: Double
        let centerLongitude: Double
        let anchorLatitude: Double
        let anchorLongitude: Double
        let latitudeDelta: Double
        let longitudeDelta: Double
        let minLatitude: Double
        let maxLatitude: Double
        let minLongitude: Double
        let maxLongitude: Double
    }

    struct Matches {
        let places: [TravelPlace]
        let hasExactMatch: Bool
        let canonicalName: String?
    }

    private let cities: [City]
    private let citiesByCountry: [String: [City]]
    private let countryBoundsMap: [String: CountryBounds]
    private static let matchLocale = Locale(identifier: "en_US_POSIX")
    private static let enLocale = Locale(identifier: "en")
    private static let zhLocale = Locale(identifier: "zh_Hans")

    static let bundled: WorldCityCatalog? = {
        guard let url = Bundle.main.url(forResource: "WorldCities", withExtension: "json", subdirectory: "GeoData"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return try? WorldCityCatalog(data: data)
    }()

    init(data: Data) throws {
        let decoded = try JSONDecoder().decode([City].self, from: data)
        cities = decoded
        var grouped: [String: [City]] = [:]
        for city in decoded {
            grouped[city.country.uppercased(), default: []].append(city)
        }
        var sortedGrouped: [String: [City]] = [:]
        sortedGrouped.reserveCapacity(grouped.count)
        var bounds: [String: CountryBounds] = [:]
        bounds.reserveCapacity(grouped.count)
        for (code, list) in grouped {
            let sorted = list.sorted { lhs, rhs in
                if lhs.population != rhs.population { return lhs.population > rhs.population }
                return lhs.name < rhs.name
            }
            sortedGrouped[code] = sorted
            if let entry = Self.computeCountryBounds(for: sorted) {
                bounds[code] = entry
            }
        }
        citiesByCountry = sortedGrouped
        countryBoundsMap = bounds
    }

    func find(_ query: String, country: String) -> Matches {
        let terms = query.replacingOccurrences(of: "，", with: ",").split(separator: ",")
        let original = terms.first.map { String($0).trimmed } ?? query.trimmed
        let qualifier = terms.dropFirst().last.map { Self.searchKey(String($0)) } ?? ""
        let simplified = original.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? original
        let keys = [Self.searchKey(original), Self.searchKey(simplified)].filter { !$0.isEmpty }
        let meaningfulKeys = keys.count == 2 && keys[0] == keys[1] ? Array(keys.prefix(1)) : keys
        guard !meaningfulKeys.isEmpty else { return Matches(places: [], hasExactMatch: false, canonicalName: nil) }
        let country = country.trimmed.uppercased()
        let pool = country.isEmpty ? cities : (citiesByCountry[country] ?? [])

        var candidates: [(city: City, index: Int, rank: Int)] = []
        for city in pool {
            let exact = city.searchKeys.firstIndex { meaningfulKeys.contains($0) }
            let fuzzy = exact ?? city.searchKeys.firstIndex { name in
                meaningfulKeys.contains { $0.count >= 2 && name.hasPrefix($0) }
            }
            guard let index = fuzzy else { continue }

            if !qualifier.isEmpty {
                let names = [city.country, city.region,
                             Self.enLocale.localizedString(forRegionCode: city.country) ?? "",
                             Self.zhLocale.localizedString(forRegionCode: city.country) ?? "",
                             Locale.current.localizedString(forRegionCode: city.country) ?? ""]
                guard names.contains(where: { Self.searchKey($0) == qualifier }) else { continue }
            }
            candidates.append((city, index, exact == nil ? 1 : 0))
        }

        candidates.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.city.population != rhs.city.population { return lhs.city.population > rhs.city.population }
            return lhs.city.name < rhs.city.name
        }
        return Matches(places: candidates.prefix(8).map { candidate in
            candidate.city.place(matchedIndex: candidate.rank == 0 ? candidate.index : nil)
        }, hasExactMatch: candidates.first?.rank == 0,
           canonicalName: candidates.first?.rank == 0 ? candidates.first?.city.name : nil)
    }

    private static func searchKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: matchLocale)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func topCities(in country: String, limit: Int = 6) -> [TravelPlace] {
        let code = country.trimmed.uppercased()
        guard !code.isEmpty, limit > 0, let sorted = citiesByCountry[code] else { return [] }
        return sorted.prefix(limit).map { $0.preferredChinesePlace() }
    }

    func countryBounds(for country: String) -> CountryBounds? {
        let code = country.trimmed.uppercased()
        guard !code.isEmpty else { return nil }
        return countryBoundsMap[code]
    }

    private static func computeCountryBounds(for sortedCities: [City]) -> CountryBounds? {
        guard let anchor = sortedCities.first else { return nil }
        let cluster = Array(sortedCities.filter {
            abs($0.latitude - anchor.latitude) <= 28 && abs($0.longitude - anchor.longitude) <= 45
        }.prefix(40))
        let points = cluster.isEmpty ? [anchor] : cluster

        var minLat = points[0].latitude
        var maxLat = points[0].latitude
        var minLon = points[0].longitude
        var maxLon = points[0].longitude
        for city in points.dropFirst() {
            minLat = min(minLat, city.latitude)
            maxLat = max(maxLat, city.latitude)
            minLon = min(minLon, city.longitude)
            maxLon = max(maxLon, city.longitude)
        }

        let latPad = max(0.4, (maxLat - minLat) * 0.15)
        let lonPad = max(0.4, (maxLon - minLon) * 0.15)
        let paddedMinLat = max(-85.0, minLat - latPad)
        let paddedMaxLat = min(85.0, maxLat + latPad)
        let paddedMinLon = max(-180.0, minLon - lonPad)
        let paddedMaxLon = min(180.0, maxLon + lonPad)
        let latDelta = max(1.2, (paddedMaxLat - paddedMinLat) * 1.15)
        let lonDelta = max(1.2, (paddedMaxLon - paddedMinLon) * 1.15)

        return CountryBounds(
            centerLatitude: (paddedMinLat + paddedMaxLat) / 2,
            centerLongitude: (paddedMinLon + paddedMaxLon) / 2,
            anchorLatitude: anchor.latitude,
            anchorLongitude: anchor.longitude,
            latitudeDelta: latDelta,
            longitudeDelta: lonDelta,
            minLatitude: paddedMinLat,
            maxLatitude: paddedMaxLat,
            minLongitude: paddedMinLon,
            maxLongitude: paddedMaxLon
        )
    }
}

struct WorldTimeZoneIndex {
    private struct Polygon {
        let zone: Int
        let minX: Int32
        let minY: Int32
        let maxX: Int32
        let maxY: Int32
        let rings: [Range<Int>]
    }

    private struct Reader {
        let data: Data
        var offset = 0

        mutating func integer<T: FixedWidthInteger>(_ type: T.Type) -> T? {
            guard let span = take(MemoryLayout<T>.size) else { return nil }
            return data.withUnsafeBytes {
                $0.loadUnaligned(fromByteOffset: span.lowerBound, as: T.self).littleEndian
            }
        }

        mutating func take(_ count: Int) -> Range<Int>? {
            guard count >= 0, count <= data.count - offset else { return nil }
            let span = offset..<(offset + count)
            offset += count
            return span
        }
    }

    private let data: Data
    private let zones: [String]
    private let polygons: [Polygon]
    private static let scale = 10_000.0

    static let bundled: WorldTimeZoneIndex? = {
        guard let url = Bundle.main.url(forResource: "WorldTimeZones", withExtension: "bin", subdirectory: "GeoData"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return WorldTimeZoneIndex(data: data)
    }()

    init?(data: Data) {
        var cursor = Reader(data: data)
        guard let prefix = cursor.take(4), String(data: data.subdata(in: prefix), encoding: .utf8) == "VTZ1",
              let zoneCount = cursor.integer(UInt16.self), zoneCount > 0 else { return nil }

        var zones: [String] = []
        for _ in 0..<Int(zoneCount) {
            guard let count = cursor.integer(UInt16.self), let span = cursor.take(Int(count)),
                  let zone = String(data: data.subdata(in: span), encoding: .utf8) else { return nil }
            zones.append(zone)
        }

        guard let polygonCount = cursor.integer(UInt32.self), Int(polygonCount) <= data.count / 20 else { return nil }
        var polygons: [Polygon] = []
        for _ in 0..<Int(polygonCount) {
            guard let zone = cursor.integer(UInt16.self), Int(zone) < zones.count,
                  let ringCount = cursor.integer(UInt16.self), ringCount > 0,
                  let minX = cursor.integer(Int32.self), let minY = cursor.integer(Int32.self),
                  let maxX = cursor.integer(Int32.self), let maxY = cursor.integer(Int32.self) else { return nil }
            var rings: [Range<Int>] = []
            for _ in 0..<Int(ringCount) {
                guard let points = cursor.integer(UInt32.self), points >= 3,
                      let span = cursor.take(Int(points) * 8) else { return nil }
                rings.append(span)
            }
            polygons.append(Polygon(zone: Int(zone), minX: minX, minY: minY, maxX: maxX, maxY: maxY, rings: rings))
        }
        self.data = data
        self.polygons = polygons
        self.zones = zones
    }

    func identifier(latitude: Double, longitude: Double) -> String? {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        let x = Int32((longitude * Self.scale).rounded())
        let y = Int32((latitude * Self.scale).rounded())
        return data.withUnsafeBytes { bytes in
            for polygon in polygons where x >= polygon.minX && x <= polygon.maxX
                && y >= polygon.minY && y <= polygon.maxY {
                guard let outer = polygon.rings.first, Self.contains(bytes, ring: outer, x: x, y: y) else { continue }
                let inHole = polygon.rings.dropFirst().contains { Self.contains(bytes, ring: $0, x: x, y: y) }
                if !inHole, let zone = TimeZone(identifier: zones[polygon.zone]) { return zone.identifier }
            }
            return nil
        }
    }

    private static func contains(_ bytes: UnsafeRawBufferPointer, ring: Range<Int>, x: Int32, y: Int32) -> Bool {
        func point(at offset: Int) -> (x: Int32, y: Int32) {
            let x = bytes.loadUnaligned(fromByteOffset: offset, as: Int32.self).littleEndian
            let y = bytes.loadUnaligned(fromByteOffset: offset + 4, as: Int32.self).littleEndian
            return (x, y)
        }
        var inside = false
        var prior = point(at: ring.upperBound - 8)
        for offset in stride(from: ring.lowerBound, to: ring.upperBound, by: 8) {
            let next = point(at: offset)
            if (next.y > y) != (prior.y > y) {
                let crossX = Double(prior.x) + Double(next.x - prior.x) * Double(y - prior.y) / Double(next.y - prior.y)
                if Double(x) < crossX { inside.toggle() }
            }
            prior = next
        }
        return inside
    }
}

struct WorldRouteResponse: Decodable {
    let code: String
    let routes: [Route]?

    struct Route: Decodable {
        let duration: Double
        let distance: Double
        let geometry: Geometry
    }

    struct Geometry: Decodable {
        let type: String
        let coordinates: [[Double]]
    }
}

enum QuickSearchCategoryKind: String, CaseIterable, Hashable, Sendable {
    case sight, dining, hotel, transit, airport

    var englishKeyword: String {
        switch self {
        case .sight: "tourist attraction"
        case .dining: "restaurant"
        case .hotel: "hotel"
        case .transit: "train station"
        case .airport: "airport"
        }
    }
}

struct QuickSearchKeywords: Equatable, Sendable {
    let local: String
    let english: String
    let languageCode: String

    var searchTerms: [String] {
        if local.caseInsensitiveCompare(english) == .orderedSame {
            return [english]
        }
        return [local, english]
    }
}

enum QuickSearchLocalization {
    private struct LanguagePack {
        let languageCode: String
        let sight: String
        let dining: String
        let hotel: String
        let transit: String
        let airport: String

        func keyword(for kind: QuickSearchCategoryKind) -> String {
            switch kind {
            case .sight: sight
            case .dining: dining
            case .hotel: hotel
            case .transit: transit
            case .airport: airport
            }
        }
    }

    private static let zhHans = LanguagePack(languageCode: "zh-Hans", sight: "景点", dining: "餐厅", hotel: "酒店", transit: "火车站 地铁站", airport: "机场")
    private static let zhHantHK = LanguagePack(languageCode: "zh-Hant", sight: "景點", dining: "餐廳", hotel: "酒店", transit: "車站", airport: "機場")
    private static let zhHantTW = LanguagePack(languageCode: "zh-Hant", sight: "景點", dining: "餐廳", hotel: "飯店", transit: "車站", airport: "機場")
    private static let ja = LanguagePack(languageCode: "ja", sight: "観光スポット", dining: "レストラン", hotel: "ホテル", transit: "駅", airport: "空港")
    private static let ko = LanguagePack(languageCode: "ko", sight: "관광명소", dining: "음식점", hotel: "호텔", transit: "기차역 지하철역", airport: "공항")
    private static let th = LanguagePack(languageCode: "th", sight: "สถานที่ท่องเที่ยว", dining: "ร้านอาหาร", hotel: "โรงแรม", transit: "สถานีรถไฟ", airport: "สนามบิน")
    private static let vi = LanguagePack(languageCode: "vi", sight: "điểm tham quan", dining: "nhà hàng", hotel: "khách sạn", transit: "nhà ga", airport: "sân bay")
    private static let id = LanguagePack(languageCode: "id", sight: "tempat wisata", dining: "restoran", hotel: "hotel", transit: "stasiun kereta", airport: "bandara")
    private static let ms = LanguagePack(languageCode: "ms", sight: "tarikan pelancong", dining: "restoran", hotel: "hotel", transit: "stesen kereta api", airport: "lapangan terbang")
    private static let fr = LanguagePack(languageCode: "fr", sight: "attraction touristique", dining: "restaurant", hotel: "hôtel", transit: "gare", airport: "aéroport")
    private static let de = LanguagePack(languageCode: "de", sight: "Sehenswürdigkeit", dining: "Restaurant", hotel: "Hotel", transit: "Bahnhof", airport: "Flughafen")
    private static let it = LanguagePack(languageCode: "it", sight: "attrazione turistica", dining: "ristorante", hotel: "hotel", transit: "stazione", airport: "aeroporto")
    private static let es = LanguagePack(languageCode: "es", sight: "atracción turística", dining: "restaurante", hotel: "hotel", transit: "estación de tren", airport: "aeropuerto")
    private static let ptPT = LanguagePack(languageCode: "pt", sight: "atração turística", dining: "restaurante", hotel: "hotel", transit: "estação de comboios", airport: "aeroporto")
    private static let ptBR = LanguagePack(languageCode: "pt", sight: "atração turística", dining: "restaurante", hotel: "hotel", transit: "estação de trem", airport: "aeroporto")
    private static let nl = LanguagePack(languageCode: "nl", sight: "bezienswaardigheid", dining: "restaurant", hotel: "hotel", transit: "treinstation", airport: "luchthaven")
    private static let ru = LanguagePack(languageCode: "ru", sight: "достопримечательность", dining: "ресторан", hotel: "отель", transit: "вокзал", airport: "аэропорт")
    private static let tr = LanguagePack(languageCode: "tr", sight: "turistik yer", dining: "restoran", hotel: "otel", transit: "tren istasyonu", airport: "havalimanı")
    private static let ar = LanguagePack(languageCode: "ar", sight: "معلم سياحي", dining: "مطعم", hotel: "فندق", transit: "محطة قطار", airport: "مطار")
    private static let el = LanguagePack(languageCode: "el", sight: "αξιοθέατο", dining: "εστιατόριο", hotel: "ξενοδοχείο", transit: "σιδηροδρομικός σταθμός", airport: "αεροδρόμιο")
    private static let sv = LanguagePack(languageCode: "sv", sight: "sevärdhet", dining: "restaurang", hotel: "hotell", transit: "tågstation", airport: "flygplats")
    private static let nb = LanguagePack(languageCode: "nb", sight: "severdighet", dining: "restaurant", hotel: "hotell", transit: "togstasjon", airport: "flyplass")
    private static let da = LanguagePack(languageCode: "da", sight: "seværdighed", dining: "restaurant", hotel: "hotel", transit: "togstation", airport: "lufthavn")
    private static let fi = LanguagePack(languageCode: "fi", sight: "nähtävyys", dining: "ravintola", hotel: "hotelli", transit: "rautatieasema", airport: "lentoasema")
    private static let isl = LanguagePack(languageCode: "is", sight: "ferðamannastaður", dining: "veitingastaður", hotel: "hótel", transit: "rútustöð", airport: "flugvöllur")
    private static let pl = LanguagePack(languageCode: "pl", sight: "atrakcja turystyczna", dining: "restauracja", hotel: "hotel", transit: "dworzec kolejowy", airport: "lotnisko")
    private static let cs = LanguagePack(languageCode: "cs", sight: "turistická atrakce", dining: "restaurace", hotel: "hotel", transit: "nádraží", airport: "letiště")
    private static let hu = LanguagePack(languageCode: "hu", sight: "látnivaló", dining: "étterem", hotel: "szálloda", transit: "vasútállomás", airport: "repülőtér")
    private static let ro = LanguagePack(languageCode: "ro", sight: "atracție turistică", dining: "restaurant", hotel: "hotel", transit: "gară", airport: "aeroport")
    private static let hr = LanguagePack(languageCode: "hr", sight: "turistička atrakcija", dining: "restoran", hotel: "hotel", transit: "željeznički kolodvor", airport: "zračna luka")
    private static let uk = LanguagePack(languageCode: "uk", sight: "визначна пам'ятка", dining: "ресторан", hotel: "готель", transit: "вокзал", airport: "аеропорт")
    private static let en = LanguagePack(languageCode: "en", sight: "tourist attraction", dining: "restaurant", hotel: "hotel", transit: "train station", airport: "airport")

    private static func pack(for countryCode: String) -> LanguagePack {
        switch countryCode.trimmed.uppercased() {
        case "CN": zhHans
        case "HK", "MO": zhHantHK
        case "TW": zhHantTW
        case "JP": ja
        case "KR": ko
        case "TH": th
        case "VN": vi
        case "ID": id
        case "MY", "BN": ms
        case "FR", "MC", "BE", "LU", "MA", "TN", "SN", "CI": fr
        case "DE", "AT", "CH", "LI": de
        case "IT", "SM", "VA": it
        case "ES", "MX", "AR", "CL", "CO", "PE", "UY", "EC", "CR", "PA", "CU", "DO", "GT", "BO", "PY", "VE": es
        case "PT": ptPT
        case "BR": ptBR
        case "NL": nl
        case "RU", "BY", "KZ", "KG": ru
        case "TR": tr
        case "AE", "SA", "QA", "EG", "JO", "OM", "BH", "KW": ar
        case "GR", "CY": el
        case "SE": sv
        case "NO": nb
        case "DK": da
        case "FI": fi
        case "IS": isl
        case "PL": pl
        case "CZ", "SK": cs
        case "HU": hu
        case "RO": ro
        case "HR": hr
        case "UA": uk
        default: en
        }
    }

    static func languageCode(for countryCode: String) -> String {
        pack(for: countryCode).languageCode
    }

    static func keywords(for kind: QuickSearchCategoryKind, countryCode: String) -> QuickSearchKeywords {
        let pack = pack(for: countryCode)
        return QuickSearchKeywords(
            local: pack.keyword(for: kind),
            english: kind.englishKeyword,
            languageCode: pack.languageCode
        )
    }
}

