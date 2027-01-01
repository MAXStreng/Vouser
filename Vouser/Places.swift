import AVFoundation
import ImageIO
import MapKit
import NaturalLanguage
import Observation
import PhotosUI
import SwiftUI
import Translation
import UIKit

extension TravelPlace {
    init(mapItem: MKMapItem) {
        let point = mapItem.location.coordinate
        self.init(name: mapItem.name ?? "", address: mapItem.address?.fullAddress ?? "",
                  latitude: point.latitude, longitude: point.longitude,
                  zoneID: mapItem.timeZone?.identifier, countryCode: mapItem.placemark.isoCountryCode?.uppercased())
    }

    var coordinate: CLLocationCoordinate2D? {
        guard let point = coordinates else { return nil }
        return CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
    }

    var mapItem: MKMapItem? {
        guard let point = coordinates else { return nil }
        let item = MKMapItem(location: CLLocation(latitude: point.latitude, longitude: point.longitude), address: nil)
        item.name = label
        return item
    }

    func directionsURL(from origin: TravelPlace? = nil, mode: String? = nil) -> URL? {
        let destination = mapsDestination
        guard !destination.isEmpty else { return nil }
        var url = URLComponents()
        url.scheme = "https"
        url.host = "maps.apple.com"
        url.path = "/directions"
        var parameters = [URLQueryItem(name: "destination", value: destination)]
        if let origin, !origin.mapsDestination.isEmpty {
            parameters.append(URLQueryItem(name: "source", value: origin.mapsDestination))
        }
        if let mode { parameters.append(URLQueryItem(name: "mode", value: mode)) }
        url.queryItems = parameters
        return url.url
    }
}

struct PlaceEditor: View {
    var title: String
    @Binding var place: TravelPlace
    var searchContext = ""
    var supportsAddress = true
    @State private var searching = false

    private var hasCoordinates: Bool { place.coordinates != nil }

    var body: some View {
        Button {
            searching = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: hasCoordinates ? "mappin.circle.fill" : "magnifyingglass.circle.fill")
                    .font(.title3)
                    .foregroundStyle(hasCoordinates ? Palette.success : Palette.accent)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    if hasCoordinates {
                        Text(place.label)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.ink)
                            .multilineTextAlignment(.leading)
                        if supportsAddress, !place.address.trimmed.isEmpty, place.address != place.label {
                            Text(place.address)
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    } else if !place.label.isEmpty {
                        Text(L("「\(place.label)」尚未定位", "\"\(place.label)\" needs coordinates"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.amber)
                        Text(L("请在地图上选定此地点，以便计算路线与时区", "Pick this spot on the map for routing & time zones"))
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    } else {
                        Text(L("在地图上选择地点", "Choose on Map"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                        Text("需在地图上定位，以计算路线、距离和时区")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    }
                }

                Spacer(minLength: 4)

                Text(LocalizedStringKey(hasCoordinates ? "更改" : "选点"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.accent)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fullScreenCover(isPresented: $searching) {
            PlaceSearchSheet(initialQuery: place.query,
                             initialName: place.name,
                             context: searchContext,
                             initialPlace: hasCoordinates ? place : nil) {
                place = $0
            }
        }
    }
}

struct OpenStreetMapCredit: View {
    var body: some View {
        if let attribution = URL(string: "https://www.openstreetmap.org/copyright") {
            Link("© OpenStreetMap contributors", destination: attribution)
                .font(.caption2)
        }
    }
}

private actor WorldwidePlaceSearch {
    static let shared = WorldwidePlaceSearch()

    private struct CachedSearch {
        let date: Date
        let places: [TravelPlace]
    }

    enum SearchError: Error {
        case unavailable, rateLimited
    }

    private var nextRequest = Date.distantPast
    private var cache: [URL: CachedSearch] = [:]
    private let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        return URLSession(configuration: settings)
    }()

    enum AppleRegionScope: Sendable {
        case any, mainland, overseas
    }

    private struct ProviderSearchOutcome: Sendable {
        var hits: [CommercialPlaceHit]
        var anySucceeded: Bool
    }

    private static let overseasCategoryFallbacks: [(String, String)] = [
        ("火车站 地铁站", "train station"),
        ("旅游景点", "tourist attraction"),
        ("景点", "tourist attraction"),
        ("餐厅", "restaurant"),
        ("美食", "restaurant"),
        ("酒店", "hotel"),
        ("住宿", "hotel"),
        ("火车站", "train station"),
        ("地铁站", "subway station"),
        ("车站", "train station"),
        ("机场", "airport"),
        ("博物馆", "museum"),
        ("公园", "park"),
        ("咖啡馆", "cafe"),
        ("咖啡", "cafe"),
        ("海滩", "beach"),
        ("商场", "shopping mall"),
        ("购物", "shopping mall"),
        ("超市", "supermarket"),
        ("医院", "hospital")
    ]

    static func inferredOverseasFallback(for keyword: String, region: String) -> String? {
        let trimmed = keyword.trimmed
        guard !trimmed.isEmpty else { return nil }
        for (zh, en) in overseasCategoryFallbacks {
            if trimmed == zh { return en }
            if trimmed.hasSuffix(" \(zh)") {
                let prefix = String(trimmed.dropLast(zh.count + 1)).trimmed
                guard !prefix.isEmpty else { return en }
                let canonical = WorldCityCatalog.bundled?.find(prefix, country: region).canonicalName ?? prefix
                return "\(canonical) \(en)"
            }
        }
        return nil
    }

    private static func uniqueTerms(_ values: [String?]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for value in values {
            guard let cleaned = value?.trimmed, !cleaned.isEmpty else { continue }
            let key = cleaned.lowercased()
            if seen.insert(key).inserted {
                result.append(cleaned)
            }
        }
        return result
    }

    @MainActor static func appleMapItems(_ keyword: String, fallbackKeyword: String?,
                                         region: String, context: String,
                                         scope: AppleRegionScope,
                                         biasRegion: MKCoordinateRegion?,
                                         poiCategories: [MKPointOfInterestCategory] = [],
                                         localLanguageCode: String? = nil) async -> (items: [MKMapItem], succeeded: Bool) {
        guard !Task.isCancelled else { return ([], false) }
        let targetRegion = region.trimmed.uppercased()
        let countryBounds = targetRegion.isEmpty ? nil : WorldCityCatalog.bundled?.countryBounds(for: targetRegion)
        let effectiveRegion = effectiveMKRegion(biasRegion: biasRegion, bounds: countryBounds)
        let zhCountry = targetRegion.isEmpty ? "" : PlaceRegionSelector.label(targetRegion)
        let enCountry = targetRegion.isEmpty ? "" : (Locale(identifier: "en").localizedString(forRegionCode: targetRegion) ?? "")
        let nativeCountry: String = {
            guard !targetRegion.isEmpty, let code = localLanguageCode, !code.isEmpty else { return "" }
            return Locale(identifier: code).localizedString(forRegionCode: targetRegion) ?? ""
        }()
        let terms = uniqueTerms([keyword, fallbackKeyword])
        var anySucceeded = false
        var collected: [MKMapItem] = []
        var seenKeys: Set<String> = []

        func matchesScope(_ item: MKMapItem) -> Bool {
            let place = TravelPlace(mapItem: item)
            guard !place.label.isEmpty, place.coordinate != nil else { return false }
            let mainland = GeographicMapProvider.place(place) == .amap
            switch scope {
            case .any:
                return matchesRegion(place, region: targetRegion)
            case .mainland:
                return mainland && matchesRegion(place, region: targetRegion)
            case .overseas:
                return !mainland && matchesRegion(place, region: targetRegion)
            }
        }

        func appendUnique(_ items: [MKMapItem]) {
            for item in items where matchesScope(item) {
                let coord = item.location.coordinate
                let key = "\(item.name?.trimmed.lowercased() ?? "")|\(String(format: "%.4f,%.4f", locale: Locale(identifier: "en_US_POSIX"), coord.latitude, coord.longitude))"
                if seenKeys.insert(key).inserted {
                    collected.append(item)
                }
            }
        }

        if !poiCategories.isEmpty {
            let poiCenter: CLLocationCoordinate2D?
            let poiRadius: CLLocationDistance
            if let biasRegion, isInside(biasRegion.center, bounds: countryBounds),
               biasRegion.span.latitudeDelta <= 4.0, biasRegion.span.longitudeDelta <= 4.0 {
                poiCenter = biasRegion.center
                let spanMeters = max(biasRegion.span.latitudeDelta, biasRegion.span.longitudeDelta) * 111_000 * 0.55
                poiRadius = min(max(spanMeters, 3_000), MKLocalPointsOfInterestRequest.maxRadius)
            } else if let countryBounds {
                poiCenter = CLLocationCoordinate2D(latitude: countryBounds.anchorLatitude,
                                                   longitude: countryBounds.anchorLongitude)
                poiRadius = min(20_000, MKLocalPointsOfInterestRequest.maxRadius)
            } else if let effectiveRegion {
                poiCenter = effectiveRegion.center
                let spanMeters = max(effectiveRegion.span.latitudeDelta, effectiveRegion.span.longitudeDelta) * 111_000 * 0.55
                poiRadius = min(max(spanMeters, 3_000), MKLocalPointsOfInterestRequest.maxRadius)
            } else {
                poiCenter = nil
                poiRadius = 10_000
            }

            if let poiCenter {
                let poiRequest = MKLocalPointsOfInterestRequest(center: poiCenter, radius: poiRadius)
                poiRequest.pointOfInterestFilter = MKPointOfInterestFilter(including: poiCategories)
                do {
                    let response = try await MKLocalSearch(request: poiRequest).start()
                    anySucceeded = true
                    appendUnique(response.mapItems)
                } catch {
                    if !Task.isCancelled {
                        DeveloperLog.shared.failure("地点搜索", "Apple 分类 POI 搜索失败", error)
                    }
                }
            }
        }

        let desiredCount = poiCategories.isEmpty ? 1 : (terms.count > 1 ? 20 : 12)
        for term in terms {
            guard !Task.isCancelled, collected.count < desiredCount else { break }
            let local = context.isEmpty || !targetRegion.isEmpty || term.localizedCaseInsensitiveContains(context)
                ? term : "\(term) \(context)"
            let naturalQuery: String
            if targetRegion.isEmpty {
                naturalQuery = local
            } else if (!zhCountry.isEmpty && local.localizedCaseInsensitiveContains(zhCountry))
                || (!enCountry.isEmpty && local.localizedCaseInsensitiveContains(enCountry))
                || (!nativeCountry.isEmpty && local.localizedCaseInsensitiveContains(nativeCountry)) {
                naturalQuery = local
            } else {
                let hasHangul = local.range(of: "\\p{Hangul}", options: .regularExpression) != nil
                let hasKana = local.range(of: "[\\p{Hiragana}\\p{Katakana}]", options: .regularExpression) != nil
                let hasHan = local.range(of: "\\p{Han}", options: .regularExpression) != nil
                let isASCII = local.unicodeScalars.allSatisfy(\.isASCII)
                let suffix: String
                if isASCII && !enCountry.isEmpty {
                    suffix = enCountry
                } else if (hasHangul || hasKana) && !nativeCountry.isEmpty {
                    suffix = nativeCountry
                } else if hasHan && !zhCountry.isEmpty {
                    suffix = zhCountry
                } else if !nativeCountry.isEmpty {
                    suffix = nativeCountry
                } else {
                    suffix = enCountry.isEmpty ? zhCountry : enCountry
                }
                naturalQuery = suffix.isEmpty ? local : "\(local) \(suffix)"
            }
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = naturalQuery
            if !poiCategories.isEmpty {
                request.resultTypes = .pointOfInterest
            }
            if let effectiveRegion {
                request.region = effectiveRegion
            }
            do {
                let response = try await MKLocalSearch(request: request).start()
                anySucceeded = true
                appendUnique(response.mapItems)
            } catch {
                if Task.isCancelled { break }
                DeveloperLog.shared.failure("地点搜索", "Apple 地图搜索失败", error)
            }
        }
        return (collected, anySucceeded)
    }

    func find(_ keyword: String, region: String, context: String, keys: MapServiceKeys,
              sources: MapSourceOptions, failedRouteProviders: Set<String>,
              biasRegion: MKCoordinateRegion? = nil,
              fallbackKeyword: String? = nil,
              tomTomCategorySet: String? = nil,
              tomTomCategoryQuery: String? = nil,
              skipApple: Bool = false,
              priorOnlineSucceeded: Bool = false) async throws -> [CommercialPlaceHit] {
        try Task.checkCancellation()
        let explicitRegion = region.trimmed.uppercased()
        let offline = WorldCityCatalog.bundled?.find(keyword, country: explicitRegion)
        let exactCity = offline?.hasExactMatch == true ? offline?.places.first : nil
        let resolvedRegion = explicitRegion.isEmpty ? (exactCity?.countryCode?.uppercased() ?? "") : explicitRegion
        let mainland = GeographicMapProvider.country(resolvedRegion) == .amap
        let canonicalName = offline?.canonicalName ?? keyword
        let countryBounds = resolvedRegion.isEmpty ? nil : WorldCityCatalog.bundled?.countryBounds(for: resolvedRegion)
        let targetRegion = Self.effectiveMKRegion(biasRegion: biasRegion, bounds: countryBounds)
        let near = Self.effectiveNear(biasRegion: biasRegion, bounds: countryBounds)
        let explicitFallback = fallbackKeyword?.trimmed
        let effectiveFallback: String? = mainland ? nil : (
            (explicitFallback?.isEmpty == false ? explicitFallback : nil)
                ?? Self.inferredOverseasFallback(for: keyword, region: resolvedRegion)
        )
        let resultLimit = (tomTomCategorySet?.trimmed.isEmpty == false) ? 20 : 15

        let allowsMainlandApple = !skipApple && (sources.mainlandAppleRoute || sources.vouserMainlandRoute
            || sources.routeSources(mainland: true).isEmpty)
        let allowsGlobalApple = !skipApple && (sources.globalAppleRoute || sources.vouserGlobalRoute
            || sources.routeSources(mainland: false).isEmpty)

        var anyOnlineSucceeded = priorOnlineSucceeded

        if resolvedRegion.isEmpty {
            async let domestic = mainlandPlaces(keyword, context: context, keys: keys, sources: sources,
                                                failedRouteProviders: failedRouteProviders,
                                                allowsApple: allowsMainlandApple, biasRegion: targetRegion,
                                                near: near, limit: resultLimit)
            async let international = commercialPlaces(keyword, canonicalName: canonicalName,
                                                      fallbackKeyword: effectiveFallback,
                                                      tomTomCategorySet: tomTomCategorySet,
                                                      tomTomCategoryQuery: tomTomCategoryQuery,
                                                      region: "",
                                                      mainland: false, keys: keys, sources: sources,
                                                      failedRouteProviders: failedRouteProviders,
                                                      near: near, limit: resultLimit)
            let (domesticOutcome, internationalOutcome) = await (domestic, international)
            anyOnlineSucceeded = anyOnlineSucceeded || domesticOutcome.anySucceeded || internationalOutcome.anySucceeded
            let hits = internationalOutcome.hits + domesticOutcome.hits
            if !hits.isEmpty { return hits }
        } else if mainland {
            let domestic = await mainlandPlaces(keyword, context: context, keys: keys, sources: sources,
                                                failedRouteProviders: failedRouteProviders,
                                                allowsApple: allowsMainlandApple, biasRegion: targetRegion,
                                                near: near, limit: resultLimit)
            anyOnlineSucceeded = anyOnlineSucceeded || domestic.anySucceeded
            if !domestic.hits.isEmpty { return domestic.hits }
        } else {
            let international = await commercialPlaces(keyword, canonicalName: canonicalName,
                                                       fallbackKeyword: effectiveFallback,
                                                       tomTomCategorySet: tomTomCategorySet,
                                                       tomTomCategoryQuery: tomTomCategoryQuery,
                                                       region: resolvedRegion,
                                                       mainland: false, keys: keys, sources: sources,
                                                       failedRouteProviders: failedRouteProviders,
                                                       near: near, limit: resultLimit)
            anyOnlineSucceeded = anyOnlineSucceeded || international.anySucceeded
            if !international.hits.isEmpty { return international.hits }
        }
        try Task.checkCancellation()
        if let offline, offline.hasExactMatch {
            return offline.places.map { CommercialPlaceHit(place: $0, metadata: nil) }
        }

        if !mainland && allowsGlobalApple {
            let appleOutcome = await Self.applePlaces(keyword, fallbackKeyword: effectiveFallback,
                                                      region: resolvedRegion, context: context,
                                                      scope: resolvedRegion.isEmpty ? .any : .overseas,
                                                      biasRegion: targetRegion)
            anyOnlineSucceeded = anyOnlineSucceeded || appleOutcome.anySucceeded
            if !appleOutcome.hits.isEmpty { return appleOutcome.hits }
        }
        try Task.checkCancellation()

        let alias = WorldwideCityAliases.city(for: keyword, country: explicitRegion)
        let photonRegion = alias?.country ?? resolvedRegion
        let photonTerms = Self.uniqueTerms([alias?.name ?? keyword, effectiveFallback])
        var lastPhotonError: Error?
        for term in photonTerms {
            do {
                let places = try await request(term, region: photonRegion)
                anyOnlineSucceeded = true
                if !places.isEmpty {
                    return places.map { CommercialPlaceHit(place: $0, metadata: nil) }
                }
            } catch {
                try Task.checkCancellation()
                lastPhotonError = error
                await DeveloperLog.shared.failure("地点搜索", "Photon 搜索失败", error)
                break
            }
        }
        if let offline, !offline.places.isEmpty {
            return offline.places.map { CommercialPlaceHit(place: $0, metadata: nil) }
        }
        if anyOnlineSucceeded { return [] }
        if let lastPhotonError { throw lastPhotonError }
        return []
    }

    static func matchesRegion(_ place: TravelPlace, region: String) -> Bool {
        let target = region.trimmed.uppercased()
        guard !target.isEmpty else { return true }
        if let code = place.countryCode?.trimmed.uppercased(), !code.isEmpty {
            return code == target
        }
        if target == "CN" {
            return GeographicMapProvider.place(place) == .amap
        }
        if GeographicMapProvider.place(place) == .amap {
            return false
        }
        if let coord = place.coordinates,
           let bounds = WorldCityCatalog.bundled?.countryBounds(for: target) {
            return ((bounds.minLatitude - 2)...(bounds.maxLatitude + 2)).contains(coord.latitude)
                && ((bounds.minLongitude - 2)...(bounds.maxLongitude + 2)).contains(coord.longitude)
        }
        return false
    }

    private static func isInside(_ center: CLLocationCoordinate2D,
                                 bounds: WorldCityCatalog.CountryBounds?) -> Bool {
        guard let bounds else { return true }
        let latOK = ((bounds.minLatitude - 2)...(bounds.maxLatitude + 2)).contains(center.latitude)
        let lonOK = ((bounds.minLongitude - 2)...(bounds.maxLongitude + 2)).contains(center.longitude)
        return latOK && lonOK
    }

    private static func effectiveMKRegion(biasRegion: MKCoordinateRegion?,
                                          bounds: WorldCityCatalog.CountryBounds?) -> MKCoordinateRegion? {
        guard let bounds else { return biasRegion }
        if let biasRegion, isInside(biasRegion.center, bounds: bounds) {
            return biasRegion
        }
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: bounds.anchorLatitude, longitude: bounds.anchorLongitude),
            span: MKCoordinateSpan(latitudeDelta: min(bounds.latitudeDelta, 2.5),
                                   longitudeDelta: min(bounds.longitudeDelta, 2.5))
        )
    }

    private static func effectiveNear(biasRegion: MKCoordinateRegion?,
                                      bounds: WorldCityCatalog.CountryBounds?) -> (latitude: Double, longitude: Double)? {
        if let biasRegion, isInside(biasRegion.center, bounds: bounds),
           biasRegion.span.latitudeDelta <= 4.0, biasRegion.span.longitudeDelta <= 4.0 {
            return (biasRegion.center.latitude, biasRegion.center.longitude)
        }
        if let bounds {
            return (bounds.anchorLatitude, bounds.anchorLongitude)
        }
        return biasRegion.map { ($0.center.latitude, $0.center.longitude) }
    }

    private func mainlandPlaces(_ keyword: String, context: String, keys: MapServiceKeys,
                                sources: MapSourceOptions,
                                failedRouteProviders: Set<String>,
                                allowsApple: Bool,
                                biasRegion: MKCoordinateRegion?,
                                near: (latitude: Double, longitude: Double)?,
                                limit: Int) async -> ProviderSearchOutcome {
        let commercial = await commercialPlaces(keyword, canonicalName: keyword, fallbackKeyword: nil,
                                                tomTomCategorySet: nil, tomTomCategoryQuery: nil,
                                                region: "CN",
                                                mainland: true, keys: keys, sources: sources,
                                                failedRouteProviders: failedRouteProviders,
                                                near: near, limit: limit)
        guard commercial.hits.isEmpty else { return commercial }
        guard allowsApple else { return commercial }
        let apple = await Self.applePlaces(keyword, fallbackKeyword: nil, region: "CN", context: context,
                                           scope: .mainland, biasRegion: biasRegion)
        return ProviderSearchOutcome(hits: apple.hits, anySucceeded: commercial.anySucceeded || apple.anySucceeded)
    }

    private func commercialPlaces(_ keyword: String, canonicalName: String, fallbackKeyword: String?,
                                  tomTomCategorySet: String?, tomTomCategoryQuery: String?,
                                  region: String, mainland: Bool,
                                  keys: MapServiceKeys, sources: MapSourceOptions,
                                  failedRouteProviders: Set<String>,
                                  near: (latitude: Double, longitude: Double)?,
                                  limit: Int) async -> ProviderSearchOutcome {
        let targetRegion = region.trimmed.uppercased()
        var anySucceeded = false
        for source in sources.routeSources(mainland: mainland) {
            if !source.usesVouserKeys && failedRouteProviders.contains(source.provider.credentialProvider.rawValue) {
                continue
            }
            guard !Task.isCancelled else { break }

            if source.provider == .tomTom,
               let categorySet = tomTomCategorySet?.trimmed, !categorySet.isEmpty,
               let categoryQuery = tomTomCategoryQuery?.trimmed, !categoryQuery.isEmpty {
                do {
                    let hits = try await CommercialMapServices.shared.searchDetailed(
                        categoryQuery,
                        region: targetRegion,
                        provider: .tomTom,
                        keys: keys.applying(source),
                        near: near,
                        categorySet: categorySet,
                        useCategoryEndpoint: true,
                        limit: limit
                    )
                    anySucceeded = true
                    let scoped = hits.filter { Self.matchesRegion($0.place, region: targetRegion) }
                    if !scoped.isEmpty {
                        return ProviderSearchOutcome(hits: scoped, anySucceeded: true)
                    }
                } catch {
                    if Task.isCancelled { break }
                    await DeveloperLog.shared.failure("地点搜索", "TomTom 分类搜索失败", error)
                }
            }

            let terms: [String] = source.provider == .tomTom
                ? Self.uniqueTerms([fallbackKeyword, canonicalName])
                : Self.uniqueTerms([keyword, fallbackKeyword])
            for term in terms {
                guard !Task.isCancelled else { break }
                do {
                    let hits = try await CommercialMapServices.shared.searchDetailed(
                        term,
                        region: targetRegion,
                        provider: source.provider,
                        keys: keys.applying(source),
                        near: near,
                        categorySet: source.provider == .tomTom ? tomTomCategorySet : nil,
                        useCategoryEndpoint: false,
                        limit: limit
                    )
                    anySucceeded = true
                    let scoped = hits.filter { Self.matchesRegion($0.place, region: targetRegion) }
                    if !scoped.isEmpty {
                        return ProviderSearchOutcome(hits: scoped, anySucceeded: true)
                    }
                } catch {
                    if Task.isCancelled { break }
                    let label: String = switch source.provider {
                    case .tomTom: "TomTom"
                    case .amapGlobal: "高德海外"
                    case .amap: "高德"
                    }
                    await DeveloperLog.shared.failure("地点搜索", "\(label)搜索失败", error)
                    break
                }
            }
        }
        return ProviderSearchOutcome(hits: [], anySucceeded: anySucceeded)
    }

    @MainActor private static func applePlaces(_ keyword: String, fallbackKeyword: String?,
                                               region: String, context: String,
                                               scope: AppleRegionScope,
                                               biasRegion: MKCoordinateRegion?) async -> ProviderSearchOutcome {
        let result = await appleMapItems(keyword, fallbackKeyword: fallbackKeyword, region: region,
                                         context: context, scope: scope, biasRegion: biasRegion)
        return ProviderSearchOutcome(hits: result.items.map { CommercialPlaceHit(place: TravelPlace(mapItem: $0), metadata: nil) },
                                     anySucceeded: result.succeeded)
    }

    private func request(_ keyword: String, region: String) async throws -> [TravelPlace] {
        let targetRegion = region.trimmed.uppercased()
        let configured = Bundle.main.object(forInfoDictionaryKey: "VouserPhotonSearchURL") as? String
        let endpoint = configured.flatMap { URLComponents(string: $0) }
            ?? URLComponents(string: "https://photon.komoot.io/api")
        guard var url = endpoint, url.scheme == "https", url.host != nil else { throw SearchError.unavailable }
        var items = [
            URLQueryItem(name: "q", value: keyword),
            URLQueryItem(name: "limit", value: targetRegion.isEmpty ? "8" : "15")
        ]
        if !targetRegion.isEmpty, let bounds = WorldCityCatalog.bundled?.countryBounds(for: targetRegion) {
            let bbox = String(format: "%.4f,%.4f,%.4f,%.4f", locale: Locale(identifier: "en_US_POSIX"),
                              bounds.minLongitude, bounds.minLatitude, bounds.maxLongitude, bounds.maxLatitude)
            items.append(URLQueryItem(name: "bbox", value: bbox))
        }
        url.queryItems = items
        guard let address = url.url else { throw SearchError.unavailable }

        let now = Date.now
        cache = cache.filter { now.timeIntervalSince($0.value.date) < 600 }
        if let cached = cache[address] { return cached.places }
        try Task.checkCancellation()
        let reserved = max(now, nextRequest)
        nextRequest = reserved.addingTimeInterval(1.1)
        if reserved > now { try await Task.sleep(for: .seconds(reserved.timeIntervalSince(now))) }
        try Task.checkCancellation()

        var request = URLRequest(url: address, timeoutInterval: 12)
        request.setValue("Vouser iOS (+https://github.com/MAXStreng/Vouser)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/geo+json, application/json", forHTTPHeaderField: "Accept")
        let languages = Array(Locale.preferredLanguages.prefix(3))
        request.setValue((languages + ["en;q=0.6"]).joined(separator: ", "),
                         forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SearchError.unavailable }
        if http.statusCode == 429 { throw SearchError.rateLimited }
        guard (200..<300).contains(http.statusCode) else { throw SearchError.unavailable }
        let decoded = try JSONDecoder().decode(PhotonPlaceResults.self, from: data).places
        let places = Array(decoded.filter { Self.matchesRegion($0, region: targetRegion) }.prefix(8))
        if cache.count >= 32, let oldest = cache.min(by: { $0.value.date < $1.value.date })?.key {
            cache.removeValue(forKey: oldest)
        }
        cache[address] = CachedSearch(date: .now, places: places)
        return places
    }
}

private enum RecentPlacesStore {
    private static let key = "vouserRecentPlacesV1"
    private static let limit = 8

    static func load() -> [TravelPlace] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let places = try? JSONDecoder().decode([TravelPlace].self, from: data) else { return [] }
        return places.filter { !$0.label.isEmpty && $0.coordinates != nil }
    }

    static func record(_ place: TravelPlace) {
        guard !place.label.isEmpty, place.coordinates != nil else { return }
        var items = load().filter { !samePlace($0, place) }
        items.insert(place, at: 0)
        if items.count > limit { items = Array(items.prefix(limit)) }
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    private static func samePlace(_ lhs: TravelPlace, _ rhs: TravelPlace) -> Bool {
        if lhs.label.caseInsensitiveCompare(rhs.label) != .orderedSame { return false }
        guard let a = lhs.coordinates, let b = rhs.coordinates else { return lhs == rhs }
        return abs(a.latitude - b.latitude) < 0.0005 && abs(a.longitude - b.longitude) < 0.0005
    }
}

private struct PlaceCandidate: Identifiable, Hashable {
    let id: String
    var place: TravelPlace
    var categoryTitle: String?
    var icon: String

    static func make(from place: TravelPlace, categoryTitle: String? = nil, icon: String = "mappin") -> Self {
        let coords = place.coordinates.map {
            String(format: "%.5f,%.5f", locale: Locale(identifier: "en_US_POSIX"), $0.latitude, $0.longitude)
        } ?? "none"
        let key = "\(place.label)|\(coords)"
        return Self(id: key, place: place, categoryTitle: categoryTitle ?? sourceCategory(place.source), icon: icon)
    }

    static func make(from mapItem: MKMapItem) -> Self {
        let place = TravelPlace(mapItem: mapItem)
        let meta = categoryMetadata(for: mapItem.pointOfInterestCategory)
        return make(from: place, categoryTitle: meta.title ?? L("Apple 地图", "Apple Maps"), icon: meta.icon)
    }

    private static func sourceCategory(_ source: TravelPlace.Source?) -> String? {
        switch source {
        case .geoNames: L("城市与地区", "City & Region")
        case .openStreetMap: "OpenStreetMap"
        case .amap, .amapGlobal: L("高德地图", "Amap")
        case .tomTom: "TomTom"
        case nil: nil
        }
    }

    static func categoryMetadata(for category: MKPointOfInterestCategory?) -> (title: String?, icon: String) {
        guard let category else { return (nil, "mappin") }
        switch category {
        case .restaurant, .bakery, .brewery, .winery, .foodMarket:
            return (L("餐厅美食", "Restaurant & Food"), "fork.knife")
        case .cafe:
            return (L("咖啡茶饮", "Cafe & Tea"), "cup.and.saucer.fill")
        case .hotel:
            return (L("住宿酒店", "Hotel & Stay"), "bed.double.fill")
        case .airport:
            return (L("机场", "Airport"), "airplane")
        case .publicTransport:
            return (L("公共交通", "Public Transit"), "tram.fill")
        case .museum:
            return (L("博物馆", "Museum"), "building.columns.fill")
        case .park, .nationalPark, .campground:
            return (L("公园与自然", "Park & Nature"), "leaf.fill")
        case .beach:
            return (L("海滩", "Beach"), "beach.umbrella.fill")
        case .store:
            return (L("购物商店", "Shopping"), "bag.fill")
        case .hospital, .pharmacy:
            return (L("医疗健康", "Healthcare"), "cross.case.fill")
        case .parking:
            return (L("停车场", "Parking"), "parkingsign.circle.fill")
        case .gasStation, .evCharger:
            return (L("加油与充电", "Fuel & EV"), "fuelpump.fill")
        case .nightlife:
            return (L("夜生活", "Nightlife"), "wineglass.fill")
        case .landmark, .castle, .fortress, .nationalMonument:
            return (L("地标景点", "Landmark"), "camera.fill")
        case .theater, .movieTheater, .musicVenue, .stadium, .amusementPark, .aquarium, .zoo:
            return (L("文化娱乐", "Arts & Leisure"), "ticket.fill")
        case .university, .school, .library:
            return (L("学校与图书馆", "Education & Library"), "book.fill")
        default:
            return (L("地点", "Place"), "mappin")
        }
    }
}

@MainActor
@Observable
private final class PlaceSearchCompleter: NSObject, MKLocalSearchCompleterDelegate {
    private(set) var completions: [MKLocalSearchCompletion] = []
    @ObservationIgnored private let completer: MKLocalSearchCompleter
    @ObservationIgnored private var activeCountryCode = ""

    override init() {
        let completer = MKLocalSearchCompleter()
        completer.resultTypes = [.address, .pointOfInterest, .query]
        self.completer = completer
        super.init()
        completer.delegate = self
    }

    func update(query: String, region: MKCoordinateRegion?, countryCode: String) {
        let trimmed = query.trimmed
        guard !trimmed.isEmpty, case .text = PlaceCoordinateInput.parse(trimmed) else {
            cancel()
            return
        }
        activeCountryCode = countryCode.trimmed.uppercased()
        if let region {
            completer.region = region
        }
        completer.queryFragment = trimmed
    }

    func cancel() {
        completer.cancel()
        completions = []
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = Array(completer.results.prefix(12))
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.completions = self.prioritized(results)
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.completions = []
        }
    }

    private func prioritized(_ items: [MKLocalSearchCompletion]) -> [MKLocalSearchCompletion] {
        guard !activeCountryCode.isEmpty else { return Array(items.prefix(8)) }
        let zhName = PlaceRegionSelector.label(activeCountryCode)
        let enName = Locale(identifier: "en").localizedString(forRegionCode: activeCountryCode) ?? ""
        let matching = items.filter { item in
            let text = "\(item.title) \(item.subtitle)"
            return (!zhName.isEmpty && text.localizedCaseInsensitiveContains(zhName))
                || (!enName.isEmpty && text.localizedCaseInsensitiveContains(enName))
        }
        let others = items.filter { item in
            !matching.contains { $0 === item }
        }
        return Array((matching + others).prefix(8))
    }
}

@MainActor
private enum PlaceDetailsEnrichment {
    static func hasRichPlaceDetails(_ item: MKMapItem) -> Bool {
        item.identifier != nil
            || item.pointOfInterestCategory != nil
            || !(item.phoneNumber?.trimmed ?? "").isEmpty
            || item.url != nil
    }

    static func resolveAppleMapItem(for place: TravelPlace) async -> MKMapItem? {
        guard let coord = place.coordinate else { return nil }
        let targetLocation = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        let label = place.label

        if !label.isEmpty, label != "坐标地点" {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = label
            request.region = MKCoordinateRegion(center: coord, latitudinalMeters: 2_000, longitudinalMeters: 2_000)
            if let response = try? await MKLocalSearch(request: request).start() {
                let candidates = response.mapItems
                    .map { item -> (item: MKMapItem, distance: CLLocationDistance, rich: Bool) in
                        let loc = CLLocation(latitude: item.location.coordinate.latitude,
                                             longitude: item.location.coordinate.longitude)
                        return (item, targetLocation.distance(from: loc), hasRichPlaceDetails(item))
                    }
                    .filter { $0.distance <= 1_500 }
                if let bestRich = candidates.filter(\.rich).min(by: { $0.distance < $1.distance }) {
                    return bestRich.item
                }
                if let nearest = candidates.min(by: { $0.distance < $1.distance }) {
                    return nearest.item
                }
            }
        }

        guard !Task.isCancelled else { return nil }
        if let request = MKReverseGeocodingRequest(location: targetLocation),
           let items = try? await request.mapItems,
           let first = items.first,
           !(first.name?.trimmed ?? "").isEmpty || !(first.address?.fullAddress ?? "").isEmpty {
            return first
        }
        return nil
    }

    static func resolveLookAroundScene(for coordinate: CLLocationCoordinate2D,
                                       mapItem: MKMapItem?) async -> MKLookAroundScene? {
        if let mapItem, let scene = try? await MKLookAroundSceneRequest(mapItem: mapItem).scene {
            return scene
        }
        guard !Task.isCancelled else { return nil }
        return try? await MKLookAroundSceneRequest(coordinate: coordinate).scene
    }
}

struct PlaceSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("travelDistance") private var distanceStyle = TravelDistance.metric
    @State private var settings = MapProviderSettings.shared
    @StateObject private var locator = MapLocationAccess()
    @State private var completer = PlaceSearchCompleter()

    let context: String
    let initialName: String
    let initialPlace: TravelPlace?
    let selected: (TravelPlace) -> Void

    @State private var sheetPresented = true
    @State private var sheetDetent: PresentationDetent = .medium
    @State private var showingMapSettings = false
    @State private var satelliteStyle = false
    @State private var query: String
    @State private var region = ""
    @State private var visibleRegion: MKCoordinateRegion?
    @State private var position: MapCameraPosition = .automatic
    @State private var mapSelection: MapSelection<String>?
    @State private var candidates: [PlaceCandidate] = []
    @State private var candidateMapItems: [String: MKMapItem] = [:]
    @State private var candidateMetadata: [String: CommercialPlaceMetadata] = [:]
    @State private var choice: PlaceCandidate?
    @State private var choiceMapItem: MKMapItem?
    @State private var presentedAppleDetail: MKMapItem?
    @State private var loadingDetail = false
    @State private var lookAroundScene: MKLookAroundScene?
    @State private var recents: [TravelPlace] = RecentPlacesStore.load()
    @State private var searching = false
    @State private var error: String?
    @State private var translationNotice: String?
    @State private var translationOffer: PlaceTranslationHelper.Offer?
    @State private var translationConfig: TranslationSession.Configuration?
    @State private var searchTask: Task<Void, Never>?
    @State private var suggestionTask: Task<Void, Never>?
    @State private var detailTask: Task<Void, Never>?
    @State private var selectionTask: Task<Void, Never>?
    @State private var cachedContextPlace: TravelPlace? = nil
    @State private var cachedCountryBounds: WorldCityCatalog.CountryBounds? = nil
    @State private var cachedOfflineSuggestions: [TravelPlace] = []
    @State private var resolvingZone = false
    @State private var unresolvedZone = false
    @State private var hasInitialized = false
    @State private var showingRegionPicker = false
    @State private var showingRegionRequiredAlert = false
    @State private var pendingQuickCategory: QuickCategory?
    @State private var activeQuickCategory: QuickCategory?
    @State private var activeQuickQuery: String?
    @FocusState private var searchFocused: Bool

    private struct QuickCategory: Identifiable {
        let id: String
        let kind: QuickSearchCategoryKind
        let title: String
        let icon: String
        let tint: Color
        let appleCategories: [MKPointOfInterestCategory]
        let tomTomCategorySet: String
        let tomTomCategoryQuery: String
    }

    private static let quickCategories: [QuickCategory] = [
        QuickCategory(id: "sight", kind: .sight, title: "景点", icon: "camera.fill", tint: Palette.accent,
                      appleCategories: [.landmark, .museum, .park, .nationalPark, .castle, .fortress, .nationalMonument, .amusementPark, .aquarium, .zoo, .beach],
                      tomTomCategorySet: "7376,7317,9362,9902",
                      tomTomCategoryQuery: "tourist attraction"),
        QuickCategory(id: "dining", kind: .dining, title: "餐厅", icon: "fork.knife", tint: Palette.amber,
                      appleCategories: [.restaurant, .cafe, .bakery, .foodMarket],
                      tomTomCategorySet: "7315,9376",
                      tomTomCategoryQuery: "restaurant"),
        QuickCategory(id: "hotel", kind: .hotel, title: "酒店", icon: "bed.double.fill", tint: Palette.violet,
                      appleCategories: [.hotel],
                      tomTomCategorySet: "7314",
                      tomTomCategoryQuery: "hotel"),
        QuickCategory(id: "transit", kind: .transit, title: "车站", icon: "tram.fill", tint: Palette.aqua,
                      appleCategories: [.publicTransport],
                      tomTomCategorySet: "7380,9942",
                      tomTomCategoryQuery: "railway station"),
        QuickCategory(id: "airport", kind: .airport, title: "机场", icon: "airplane", tint: Palette.aqua,
                      appleCategories: [.airport],
                      tomTomCategorySet: "7383",
                      tomTomCategoryQuery: "airport")
    ]

    init(initialQuery: String, initialName: String = "", context: String = "",
         initialPlace: TravelPlace? = nil, selected: @escaping (TravelPlace) -> Void) {
        _query = State(initialValue: initialQuery)
        self.initialName = initialName
        self.context = context
        self.initialPlace = initialPlace
        self.selected = selected
    }

    private var displayedPins: [PlaceCandidate] {
        if let choice, !candidates.contains(where: { $0.id == choice.id }) {
            return [choice] + candidates
        }
        return candidates
    }

    private var contextPlace: TravelPlace? { cachedContextPlace }

    private var selectedCountryBounds: WorldCityCatalog.CountryBounds? { cachedCountryBounds }

    private var selectedCountryRegion: MKCoordinateRegion? {
        guard let bounds = selectedCountryBounds else { return nil }
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: bounds.centerLatitude, longitude: bounds.centerLongitude),
            span: MKCoordinateSpan(latitudeDelta: bounds.latitudeDelta, longitudeDelta: bounds.longitudeDelta)
        )
    }

    private var regionFocusPlace: TravelPlace? {
        guard !region.isEmpty else { return nil }
        let bounds = selectedCountryBounds
        return TravelPlace(
            name: PlaceRegionSelector.label(region),
            latitude: bounds?.centerLatitude,
            longitude: bounds?.centerLongitude,
            countryCode: region
        )
    }

    private var focusPlace: TravelPlace? {
        choice?.place ?? candidates.first?.place ?? regionFocusPlace ?? initialPlace ?? contextPlace
    }

    private var usingCustomBackend: Bool {
        MapDisplayBackend.configured(for: focusPlace, settings: settings) != nil
    }

    private var allowsAppleSuggestions: Bool {
        let sources = settings.effectiveSources
        let isMainland = region.isEmpty ? (GeographicMapProvider.place(focusPlace) == .amap)
            : (GeographicMapProvider.country(region) == .amap)
        if isMainland {
            return sources.mainlandAppleRoute || sources.vouserMainlandRoute
                || sources.routeSources(mainland: true).isEmpty
        }
        return sources.globalAppleRoute || sources.vouserGlobalRoute
            || sources.routeSources(mainland: false).isEmpty
    }

    private var activeMapRegionSummary: String {
        let isMainland = region.isEmpty ? (GeographicMapProvider.place(focusPlace) == .amap)
            : (GeographicMapProvider.country(region) == .amap)
        let mapRegion: MapRegion = isMainland ? .mainland : .global
        let baseNames = MapSourceCatalog.enabledNames(region: mapRegion, capability: .baseMap, sources: settings.effectiveSources)
        let routeNames = MapSourceCatalog.enabledNames(region: mapRegion, capability: .route, sources: settings.effectiveSources)
        let base = baseNames.isEmpty ? L("Apple 地图", "Apple Maps") : baseNames.joined(separator: L("、", ", "))
        let route = routeNames.isEmpty ? L("Apple 地图", "Apple Maps") : routeNames.joined(separator: L("、", ", "))
        return L("当前配置（\(mapRegion.title)）· 底图：\(base) · 搜索与路线：\(route)",
                 "Active (\(mapRegion.title)) · Map: \(base) · Search & Route: \(route)")
    }

    private var offlineSuggestions: [TravelPlace] { cachedOfflineSuggestions }

    private var scopedRecents: [TravelPlace] {
        region.isEmpty ? recents : recents.filter { WorldwidePlaceSearch.matchesRegion($0, region: region) }
    }

    private var contextMatchesSelectedRegion: Bool {
        guard !context.trimmed.isEmpty else { return false }
        guard !region.isEmpty else { return true }
        guard let contextPlace else { return false }
        return WorldwidePlaceSearch.matchesRegion(contextPlace, region: region)
    }

    var body: some View {
        let _ = LanguageManager.shared.current
        GeometryReader { proxy in
            let bottomInset = mapBottomInset(for: proxy.size.height)
            ZStack(alignment: .top) {
                mapCanvas(bottomInset: bottomInset)
                    .ignoresSafeArea()

                HStack(alignment: .top) {
                    GlassIconButton(icon: "xmark", title: "关闭") {
                        closePicker()
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
            .overlay(alignment: .bottomTrailing) {
                floatingMapControls
                    .padding(.trailing, 14)
                    .padding(.bottom, bottomInset + 14)
            }
        }
        .sheet(isPresented: $sheetPresented) {
            bottomSheetContent
                .presentationDetents([.height(108), .medium, .large], selection: $sheetDetent)
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .interactiveDismissDisabled(true)
                .presentationCornerRadius(32)
                .translationTask(translationConfig) { session in
                    guard let offer = translationOffer else {
                        await MainActor.run { translationConfig = nil }
                        return
                    }
                    do {
                        let response = try await session.translate(offer.original)
                        let translated = response.targetText.trimmed
                        await MainActor.run {
                            translationConfig = nil
                            if !translated.isEmpty && translated.caseInsensitiveCompare(offer.original) != .orderedSame {
                                translationOffer = nil
                                translationNotice = L("已使用系统翻译「\(translated)」检索",
                                                      "Searched with translated \"\(translated)\"")
                                search(localLanguageCode: offer.targetLanguageCode,
                                       overrideQuery: translated,
                                       allowTranslationFallback: false)
                            } else {
                                error = L("系统翻译未能生成不同语言关键词，请尝试手动输入当地语言或英文。",
                                          "Could not translate into another keyword. Try typing the local or English name.")
                            }
                        }
                    } catch {
                        await MainActor.run {
                            translationConfig = nil
                            if !Task.isCancelled {
                                self.error = L("翻译失败或语言包未下载完成，可重试或输入当地语言。",
                                               "Translation failed or language pack is unavailable. Try again or enter the local name.")
                            }
                        }
                    }
                }
        }
        .alert("当前位置", isPresented: Binding(
            get: { locator.message != nil },
            set: { if !$0 { locator.message = nil } }
        )) {
            if locator.status == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                Link("打开系统设置", destination: url)
            }
            Button("好", role: .cancel) {}
        } message: {
            Text(locator.message ?? "")
        }
        .onAppear {
            guard !hasInitialized else { return }
            hasInitialized = true
            configureInitialState()
        }
        .onChange(of: searchFocused) { _, focused in
            if focused { sheetDetent = .large }
        }
        .onChange(of: settings.sources) { _, _ in resetSearchResults() }
        .onChange(of: settings.keys) { _, _ in resetSearchResults() }
        .onChange(of: region) { _, newRegion in
            cachedCountryBounds = newRegion.isEmpty ? nil : WorldCityCatalog.bundled?.countryBounds(for: newRegion)
            clearChoice()
            resetSearchResults()
            if let countryRegion = selectedCountryRegion {
                visibleRegion = countryRegion
                withAnimation(.easeInOut(duration: 0.35)) {
                    position = .region(countryRegion)
                }
            }
            scheduleSuggestions(for: query)
            if !newRegion.trimmed.isEmpty {
                if let pending = pendingQuickCategory {
                    pendingQuickCategory = nil
                    searchCategory(pending)
                } else if let active = activeQuickCategory, query.trimmed == activeQuickQuery {
                    searchCategory(active)
                } else if !query.trimmed.isEmpty {
                    search()
                }
            } else {
                pendingQuickCategory = nil
                if activeQuickCategory != nil && query.trimmed == activeQuickQuery {
                    activeQuickCategory = nil
                    activeQuickQuery = nil
                    query = ""
                } else if !query.trimmed.isEmpty {
                    search()
                }
            }
        }
        .onChange(of: query) { _, value in
            if value.trimmed != activeQuickQuery {
                activeQuickCategory = nil
                activeQuickQuery = nil
            }
            scheduleSuggestions(for: value)
            if value.trimmed.isEmpty {
                searchTask?.cancel()
                candidates = []
                candidateMapItems = [:]
                candidateMetadata = [:]
                error = nil
                searching = false
            }
        }
        .onChange(of: locator.fix) { _, fix in
            guard let fix else { return }
            withAnimation(.easeInOut(duration: 0.35)) {
                position = .region(MKCoordinateRegion(center: fix.coordinate,
                                                      latitudinalMeters: 1_800, longitudinalMeters: 1_800))
            }
        }
        .onDisappear { cancelAllTasks() }
    }

    private func mapBottomInset(for height: CGFloat) -> CGFloat {
        switch sheetDetent {
        case .medium: min(height * 0.48, 390)
        default: 116
        }
    }

    @ViewBuilder
    private func mapCanvas(bottomInset: CGFloat) -> some View {
        if let backend = MapDisplayBackend.configured(for: focusPlace, settings: settings) {
            let markers = displayedPins.compactMap { pin in
                pin.place.coordinate.map {
                    MapSurfacePin(id: pin.id, title: pin.place.label, coordinate: $0)
                }
            }
            ConfiguredMapSurface(backend: backend,
                                 region: ConfiguredMapSurface.region(for: position, fallback: focusPlace?.coordinate),
                                 pins: markers,
                                 selected: choice?.id,
                                 select: { id in
                                     if let pin = displayedPins.first(where: { $0.id == id }) {
                                         selectCandidate(pin, mapItem: candidateMapItems[pin.id])
                                     }
                                 })
        } else if MapDisplayBackend.allowsApple(for: focusPlace, settings: settings) {
            Map(position: $position, selection: $mapSelection) {
                UserAnnotation()
                ForEach(displayedPins) { pin in
                    if let coordinate = pin.place.coordinate {
                        Marker(pin.place.label, systemImage: pin.icon, coordinate: coordinate)
                            .tint(pin.id == choice?.id ? Palette.accent : Palette.aqua)
                            .tag(MapSelection(pin.id))
                    }
                }
            }
            .mapStyle(satelliteStyle ? .hybrid(elevation: .realistic) : .standard(elevation: .realistic))
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .safeAreaPadding(.bottom, bottomInset)
            .onMapCameraChange(frequency: .onEnd) { context in
                visibleRegion = context.region
            }
            .onChange(of: mapSelection) { _, selection in
                handleMapSelection(selection)
            }
        } else {
            ContentUnavailableView("地图预览不可用", systemImage: "map")
                .background { TravelBackground() }
        }
    }

    private var floatingMapControls: some View {
        VStack(spacing: 4) {
            if !usingCustomBackend {
                mapControlButton(icon: satelliteStyle ? "map.fill" : "globe.asia.australia.fill",
                                 title: satelliteStyle ? L("切换标准地图", "Standard Map") : L("切换卫星混合地图", "Satellite Hybrid")) {
                    satelliteStyle.toggle()
                }
                Divider().frame(width: 24)
            }
            mapControlButton(icon: locator.locating ? "location.fill" : "location",
                             title: "定位到当前位置") {
                locator.locate()
            }
            .disabled(locator.locating)
            if choice != nil || !candidates.isEmpty {
                Divider().frame(width: 24)
                mapControlButton(icon: "scope", title: "居中显示目标地点") {
                    fitCameraToVisiblePins()
                }
            }
            Divider().frame(width: 24)
            mapControlButton(icon: "gearshape", title: "地图数据来源") {
                showingMapSettings = true
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func mapControlButton(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 40, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private var bottomSheetContent: some View {
        Group {
            if let active = choice {
                placeDetailSheet(for: active)
            } else {
                searchBrowseSheet
            }
        }
        .sheet(isPresented: $showingMapSettings) {
            NavigationStack { MapProviderSettingsPage(showsCancel: true) }
        }
        .mapItemDetailSheet(item: $presentedAppleDetail, displaysMap: false)
    }

    private func placeDetailSheet(for active: PlaceCandidate) -> some View {
        placeDetailCard(for: active)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                confirmationFooter(for: active.place)
            }
    }

    private static func phoneURL(for number: String) -> URL? {
        let cleaned = number.filter { $0.isNumber || $0 == "+" }
        guard !cleaned.isEmpty else { return nil }
        return URL(string: "tel:\(cleaned)")
    }

    private func placeDetailCard(for active: PlaceCandidate) -> some View {
        let meta = candidateMetadata[active.id]
        let resolvedAddress = active.place.address.trimmed.isEmpty
            ? (choiceMapItem?.address?.fullAddress.trimmed ?? "")
            : active.place.address.trimmed
        let applePhone = choiceMapItem?.phoneNumber?.trimmed ?? ""
        let phone = applePhone.isEmpty ? (meta?.phone?.trimmed ?? "") : applePhone
        let website = choiceMapItem?.url ?? meta?.url
        let openingHours = meta?.openingHours?.trimmed ?? ""
        let richAppleItem = choiceMapItem.flatMap { PlaceDetailsEnrichment.hasRichPlaceDetails($0) ? $0 : nil }

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(active.place.label)
                            .font(.system(.title2, design: .rounded, weight: .bold))
                            .foregroundStyle(Palette.ink)
                        if let category = active.categoryTitle {
                            Label(category, systemImage: active.icon)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Palette.accent)
                        }
                    }
                    Spacer(minLength: 8)
                    GlassIconButton(icon: "xmark", title: "返回搜索") {
                        clearChoice()
                    }
                }

                detailMetricsStrip(for: active.place)

                if let scene = lookAroundScene {
                    LookAroundPreview(initialScene: scene)
                        .frame(height: 172)
                        .clipShape(.rect(cornerRadius: 18))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18)
                                .strokeBorder(Palette.edge)
                                .allowsHitTesting(false)
                        }
                }

                if loadingDetail {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在获取地点介绍、营业信息与实景…")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    }
                    .padding(.vertical, 2)
                }

                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        if let richAppleItem {
                            Button {
                                presentedAppleDetail = richAppleItem
                            } label: {
                                Label("营业时间与更多详情", systemImage: "info.circle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Palette.accent)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .contentShape(.capsule)
                            }
                            .buttonStyle(.plain)
                            .glassEffect(.regular.interactive(), in: .capsule)
                        }

                        if choiceMapItem != nil || active.place.mapItem != nil {
                            Button {
                                let target = choiceMapItem ?? active.place.mapItem
                                _ = target?.openInMaps()
                            } label: {
                                Label("在 Apple 地图中查看照片与评价", systemImage: "map.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Palette.ink)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .contentShape(.capsule)
                            }
                            .buttonStyle(.plain)
                            .glassEffect(.regular.interactive(), in: .capsule)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)

                VStack(alignment: .leading, spacing: 12) {
                    Text("地点信息")
                        .font(.headline)
                        .foregroundStyle(Palette.ink)
                    if !resolvedAddress.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("地址").font(.caption).foregroundStyle(Palette.muted)
                            Text(resolvedAddress)
                                .font(.subheadline)
                                .foregroundStyle(Palette.ink)
                                .textSelection(.enabled)
                        }
                    }
                    if !openingHours.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("参考营业时间").font(.caption).foregroundStyle(Palette.muted)
                            Text(openingHours)
                                .font(.subheadline)
                                .foregroundStyle(Palette.ink)
                        }
                    }
                    if !phone.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("电话").font(.caption).foregroundStyle(Palette.muted)
                            if let telURL = Self.phoneURL(for: phone) {
                                Link(phone, destination: telURL)
                                    .font(.subheadline)
                            } else {
                                Text(phone)
                                    .font(.subheadline)
                                    .foregroundStyle(Palette.ink)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    if let website {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("网站").font(.caption).foregroundStyle(Palette.muted)
                            Link(website.host ?? website.absoluteString, destination: website)
                                .font(.subheadline)
                                .lineLimit(1)
                        }
                    }
                    if !active.place.mapsDestination.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("经纬度").font(.caption).foregroundStyle(Palette.muted)
                            Text(active.place.mapsDestination)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Palette.ink)
                                .textSelection(.enabled)
                        }
                    }
                    if active.place.source == .openStreetMap {
                        OpenStreetMapCredit()
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .travelPanel(radius: 18)
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
    }

    private func detailMetricsStrip(for place: TravelPlace) -> some View {
        HStack(spacing: 10) {
            metricTile(title: L("当地时区", "Local Time Zone"),
                       icon: "clock",
                       value: place.zoneID?.zoneLabel ?? L("待匹配", "Pending"))
            if let fix = locator.fix, let coord = place.coordinate {
                let meters = fix.distance(from: CLLocation(latitude: coord.latitude, longitude: coord.longitude))
                metricTile(title: L("距离", "Distance"),
                           icon: "location.north",
                           value: distanceStyle.text(meters: meters))
            }
            if let regionCode = place.countryCode, !regionCode.isEmpty {
                metricTile(title: L("国家或地区", "Country / Region"),
                           icon: "globe",
                           value: PlaceRegionSelector.label(regionCode))
            }
        }
    }

    private func metricTile(title: String, icon: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(Palette.muted)
            Label(value, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .travelPanel(radius: 14)
    }

    private func confirmationFooter(for place: TravelPlace) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if resolvingZone {
                    ProgressView().controlSize(.mini)
                    Text("正在匹配当地时区…")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                } else if unresolvedZone {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Palette.amber)
                    Text("暂未自动匹配到当地时区，使用后可在表单中手动核对。")
                        .font(.caption)
                        .foregroundStyle(Palette.amber)
                } else if let zone = place.zoneID {
                    Image(systemName: "clock.fill")
                        .font(.caption)
                        .foregroundStyle(Palette.accent)
                    Text(L("当地时区：\(zone)（\(zone.travelZone.utcOffsetLabel(at: .now))）",
                           "Time Zone: \(zone) (\(zone.travelZone.utcOffsetLabel(at: .now)))"))
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            Button {
                confirm(place)
            } label: {
                Label(unresolvedZone
                      ? L("使用此地点并手动核对时区", "Use Place & Set Time Zone")
                      : L("选定「\(place.label)」", "Select \"\(place.label)\""),
                      systemImage: "checkmark.circle.fill")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .lineLimit(1)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(resolvingZone)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Divider().opacity(0.4)
        }
    }

    private var searchBrowseSheet: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchHeaderBar
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if searching {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("正在搜索地点…")
                                    .font(.subheadline)
                                    .foregroundStyle(Palette.muted)
                            }
                            .padding(.horizontal, 4)
                        }

                        if let translationNotice {
                            Label(translationNotice, systemImage: "translate")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Palette.accent)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .travelPanel(radius: 12)
                        }

                        if let error {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(error)
                                    .font(.subheadline)
                                    .foregroundStyle(Palette.amber)
                                if let offer = translationOffer {
                                    Button {
                                        translationConfig = nil
                                        translationConfig = TranslationSession.Configuration(
                                            source: offer.source,
                                            target: offer.target
                                        )
                                    } label: {
                                        Label(L("使用系统翻译为\(offer.targetDisplayName)并重试",
                                                "Translate to \(offer.targetDisplayName) & retry"),
                                              systemImage: "translate")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Palette.accent)
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .travelPanel(radius: 14)
                        }

                        if case .point(let coordPlace) = PlaceCoordinateInput.parse(query.trimmed, name: initialName) {
                            coordinateCard(coordPlace)
                        }

                        if !candidates.isEmpty {
                            searchResultsSection
                        } else if !query.trimmed.isEmpty {
                            liveSuggestionsSection
                        } else {
                            idleExploreSection
                        }

                        sheetFooterCredits
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.hidden)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showingRegionPicker) {
                PlaceRegionSelector(selection: $region)
            }
            .onChange(of: showingRegionPicker) { _, presented in
                if !presented && region.trimmed.isEmpty {
                    pendingQuickCategory = nil
                }
            }
            .alert("请选择需要搜索的国家", isPresented: $showingRegionRequiredAlert) {
                Button("去选择国家") {
                    sheetDetent = .large
                    showingRegionPicker = true
                }
                Button("取消", role: .cancel) {
                    pendingQuickCategory = nil
                }
            } message: {
                Text("全球状态下暂不支持按分类快捷搜索，请先选择需要搜索的国家或地区。")
            }
        }
    }

    private var searchHeaderBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                TextField("搜索地点、地址或经纬度", text: $query)
                    .font(.subheadline)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .onSubmit { search() }
                if !query.isEmpty {
                    Button("清除搜索", systemImage: "xmark.circle.fill") {
                        query = ""
                        resetSearchResults()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.muted)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .glassEffect(.regular, in: .capsule)

            Button {
                sheetDetent = .large
                showingRegionPicker = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "globe")
                        .font(.caption.weight(.semibold))
                    Text(region.isEmpty ? L("全球", "Global") : PlaceRegionSelector.label(region))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .accessibilityLabel(L("筛选国家或地区，当前为\(PlaceRegionSelector.label(region))",
                                  "Filter country or region, current: \(PlaceRegionSelector.label(region))"))
        }
    }

    private func coordinateCard(_ place: TravelPlace) -> some View {
        Button {
            let candidate = PlaceCandidate.make(from: place, categoryTitle: "坐标位置", icon: "mappin.and.ellipse")
            selectCandidate(candidate, mapItem: nil)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.headline)
                    .foregroundStyle(Palette.accent)
                    .frame(width: 38, height: 38)
                    .background(Palette.accent.opacity(0.14), in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                    Text(place.mapsDestination)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.muted)
            }
            .padding(12)
            .travelPanel(radius: 16)
        }
        .buttonStyle(.plain)
    }

    private var searchResultsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("搜索结果")
                    .font(.headline)
                    .foregroundStyle(Palette.ink)
                Spacer()
                Button("清除结果") {
                    resetSearchResults()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.accent)
            }

            VStack(spacing: 8) {
                ForEach(candidates) { candidate in
                    Button {
                        selectCandidate(candidate, mapItem: candidateMapItems[candidate.id])
                    } label: {
                        candidateRow(candidate)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var liveSuggestionsSection: some View {
        let keyword = query.trimmed
        if !offlineSuggestions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("城市匹配")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                ForEach(offlineSuggestions.prefix(4), id: \.self) { city in
                    let candidate = PlaceCandidate.make(from: city, categoryTitle: "城市", icon: "building.2.fill")
                    Button {
                        selectCandidate(candidate, mapItem: nil)
                    } label: {
                        candidateRow(candidate)
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        if allowsAppleSuggestions && !completer.completions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("地点建议")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                VStack(spacing: 0) {
                    ForEach(Array(completer.completions.enumerated()), id: \.offset) { index, item in
                        Button {
                            selectCompletion(item)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "mappin.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(Palette.aqua)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(Palette.ink)
                                        .lineLimit(1)
                                    if !item.subtitle.isEmpty {
                                        Text(item.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(Palette.muted)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.left")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Palette.muted)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if index < completer.completions.count - 1 {
                            Divider().padding(.leading, 48)
                        }
                    }
                }
                .travelPanel(radius: 16)
            }
        }

        Button {
            search()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Palette.accent)
                Text(L("全面搜索「\(keyword)」", "Search Everywhere for \"\(keyword)\""))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.muted)
            }
            .padding(14)
            .travelPanel(radius: 16)
        }
        .buttonStyle(.plain)
    }

    private var idleExploreSection: some View {
        let popularCities = region.isEmpty ? [] : (WorldCityCatalog.bundled?.topCities(in: region, limit: 6) ?? [])
        let recentsList = scopedRecents
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 12) {
                Text(region.isEmpty ? L("快捷探索", "Quick Explore") : L("快捷探索 · \(PlaceRegionSelector.label(region))", "Quick Explore · \(PlaceRegionSelector.label(region))"))
                    .font(.headline)
                    .foregroundStyle(Palette.ink)
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        if contextMatchesSelectedRegion, let ctx = context.trimmed.isEmpty ? nil : context.trimmed {
                            quickExploreButton(title: ctx, icon: "mappin.and.ellipse", tint: Palette.success) {
                                query = ctx
                                search()
                            }
                        }
                        ForEach(Self.quickCategories) { item in
                            quickExploreButton(title: item.title, icon: item.icon, tint: item.tint) {
                                searchCategory(item)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
            }

            if !popularCities.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("热门城市 · \(PlaceRegionSelector.label(region))", "Popular Cities · \(PlaceRegionSelector.label(region))"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.muted)
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(popularCities, id: \.self) { city in
                                Button {
                                    let candidate = PlaceCandidate.make(from: city, categoryTitle: L("热门城市", "Popular City"), icon: "building.2.fill")
                                    selectCandidate(candidate, mapItem: nil)
                                } label: {
                                    Label(city.label, systemImage: "building.2.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Palette.ink)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .contentShape(.capsule)
                                }
                                .buttonStyle(.plain)
                                .glassEffect(.regular.interactive(), in: .capsule)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }

            if !recentsList.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("最近使用")
                            .font(.headline)
                            .foregroundStyle(Palette.ink)
                        Spacer()
                        Button("清除") {
                            RecentPlacesStore.clear()
                            recents = []
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.muted)
                    }
                    VStack(spacing: 8) {
                        ForEach(recentsList, id: \.self) { recent in
                            let candidate = PlaceCandidate.make(from: recent)
                            Button {
                                selectCandidate(candidate, mapItem: nil)
                            } label: {
                                candidateRow(candidate)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func quickExploreButton(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 54, height: 54)
                    .glassEffect(.regular.tint(tint.opacity(0.14)).interactive(), in: .circle)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .frame(maxWidth: 64)
            }
        }
        .buttonStyle(.plain)
    }

    private func candidateRow(_ candidate: PlaceCandidate) -> some View {
        HStack(spacing: 12) {
            Image(systemName: candidate.icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.accent)
                .frame(width: 36, height: 36)
                .background(Palette.accent.opacity(0.13), in: .circle)

            VStack(alignment: .leading, spacing: 3) {
                Text(candidate.place.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                if !candidate.place.address.isEmpty {
                    Text(candidate.place.address)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
                } else if let category = candidate.categoryTitle {
                    Text(category)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
            }

            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.muted)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .travelPanel(radius: 16)
    }

    private var sheetFooterCredits: some View {
        HStack(spacing: 10) {
            Button("地图数据来源") { showingMapSettings = true }
                .font(.caption)
            Spacer()
            if displayedPins.contains(where: { $0.place.source == .openStreetMap }) {
                OpenStreetMapCredit()
            } else if let geonames = URL(string: "https://www.geonames.org/") {
                Link("© GeoNames", destination: geonames)
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
            }
        }
        .padding(.top, 4)
    }

    private func refreshStaticCatalogCaches() {
        let trimmedContext = context.trimmed
        let trimmedRegion = region
        if trimmedContext.isEmpty {
            cachedContextPlace = nil
        } else {
            cachedContextPlace = WorldCityCatalog.bundled?.find(trimmedContext, country: "").places.first
        }
        cachedCountryBounds = trimmedRegion.isEmpty ? nil : WorldCityCatalog.bundled?.countryBounds(for: trimmedRegion)
    }

    private func scheduleSuggestions(for rawQuery: String) {
        suggestionTask?.cancel()
        let trimmed = rawQuery.trimmed
        guard !trimmed.isEmpty, case .text = PlaceCoordinateInput.parse(trimmed) else {
            cachedOfflineSuggestions = []
            completer.cancel()
            return
        }
        suggestionTask = Task {
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            let currentRegion = region
            let biasRegion = selectedCountryRegion ?? visibleRegion
            if allowsAppleSuggestions {
                completer.update(query: trimmed, region: biasRegion, countryCode: currentRegion)
            } else {
                completer.cancel()
            }
            let matches = await Task.detached(priority: .userInitiated) {
                WorldCityCatalog.bundled?.find(trimmed, country: currentRegion).places ?? []
            }.value
            guard !Task.isCancelled else { return }
            cachedOfflineSuggestions = matches
        }
    }

    private func configureInitialState() {
        refreshStaticCatalogCaches()
        if let initialPlace, initialPlace.coordinate != nil {
            let candidate = PlaceCandidate.make(from: initialPlace)
            selectCandidate(candidate, mapItem: nil)
        } else if !query.trimmed.isEmpty {
            search()
        } else if let ctx = contextPlace, let coordinate = ctx.coordinate {
            position = .region(MKCoordinateRegion(center: coordinate,
                                                  latitudinalMeters: 25_000, longitudinalMeters: 25_000))
        }
    }

    private func resetSearchResults() {
        searchTask?.cancel()
        candidates = []
        candidateMapItems = [:]
        candidateMetadata = [:]
        error = nil
        translationNotice = nil
        translationOffer = nil
        searching = false
        if query.trimmed.isEmpty {
            suggestionTask?.cancel()
            cachedOfflineSuggestions = []
        }
    }

    private func clearChoice() {
        detailTask?.cancel()
        cancelZoneLookup()
        choice = nil
        choiceMapItem = nil
        presentedAppleDetail = nil
        lookAroundScene = nil
        loadingDetail = false
        mapSelection = nil
        if !candidates.isEmpty {
            fitCameraToVisiblePins()
        }
    }

    private func searchCategory(_ item: QuickCategory) {
        let normalizedRegion = region.trimmed.uppercased()
        guard !normalizedRegion.isEmpty else {
            pendingQuickCategory = item
            showingRegionRequiredAlert = true
            return
        }
        let localized = QuickSearchLocalization.keywords(for: item.kind, countryCode: normalizedRegion)
        let trimmedContext = contextMatchesSelectedRegion ? context.trimmed : ""
        let canonicalContext = trimmedContext.isEmpty ? ""
            : (WorldCityCatalog.bundled?.find(trimmedContext, country: normalizedRegion).canonicalName ?? trimmedContext)
        let isChineseRegion = ["CN", "TW", "HK", "MO"].contains(normalizedRegion)
        let localContext = isChineseRegion ? trimmedContext : canonicalContext
        let primary = localContext.isEmpty ? localized.local : "\(localContext) \(localized.local)"
        let englishTerm = canonicalContext.isEmpty ? localized.english : "\(canonicalContext) \(localized.english)"
        activeQuickCategory = item
        activeQuickQuery = primary
        query = primary
        let fallback: String? = englishTerm.caseInsensitiveCompare(primary) == .orderedSame ? nil : englishTerm
        search(fallbackKeyword: fallback, category: item, localLanguageCode: localized.languageCode)
    }

    private func search(fallbackKeyword: String? = nil, category: QuickCategory? = nil,
                        localLanguageCode: String? = nil, overrideQuery: String? = nil,
                        allowTranslationFallback: Bool = true) {
        let keyword = (overrideQuery ?? query).trimmed
        guard !keyword.isEmpty else { return }
        searchFocused = false
        searchTask?.cancel()
        error = nil
        if overrideQuery == nil {
            translationNotice = nil
            translationOffer = nil
        }

        switch PlaceCoordinateInput.parse(keyword, name: initialName) {
        case .point(let place):
            let candidate = PlaceCandidate.make(from: place, categoryTitle: "坐标位置", icon: "mappin.and.ellipse")
            candidates = [candidate]
            candidateMapItems = [:]
            candidateMetadata = [:]
            selectCandidate(candidate, mapItem: nil)
            return
        case .outOfRange:
            error = "坐标请按「纬度, 经度」输入。纬度须在 −90 至 90，经度须在 −180 至 180。"
            return
        case .text:
            break
        }

        let scope = region
        let normalizedScope = scope.trimmed.uppercased()
        let scopedContext = contextMatchesSelectedRegion ? context : ""
        let bias: MKCoordinateRegion? = {
            if scope.isEmpty { return visibleRegion }
            if let visible = visibleRegion, let bounds = selectedCountryBounds {
                let latOK = ((bounds.minLatitude - 2)...(bounds.maxLatitude + 2)).contains(visible.center.latitude)
                let lonOK = ((bounds.minLongitude - 2)...(bounds.maxLongitude + 2)).contains(visible.center.longitude)
                if latOK && lonOK && visible.span.latitudeDelta <= 4.0 && visible.span.longitudeDelta <= 4.0 {
                    return visible
                }
            }
            if contextMatchesSelectedRegion, let ctxCoord = contextPlace?.coordinate {
                return MKCoordinateRegion(center: ctxCoord, latitudinalMeters: 25_000, longitudinalMeters: 25_000)
            }
            return selectedCountryRegion ?? visibleRegion
        }()
        let keys = settings.keys
        let sources = settings.sources
        let failedRouteProviders = Set(MapCredentialProvider.all
            .filter { MapAvailabilityStore.shared.hasFailed($0, .route) }
            .map(\.rawValue))

        let isMainlandScope = normalizedScope == "CN"
        let hasMainlandCustom = sources.mainlandAmapRoute
            && !keys.amapWeb.isEmpty
            && !failedRouteProviders.contains(MapCredentialProvider.mainlandAmap.rawValue)
        let hasGlobalCustom = (sources.globalAmapRoute
            && !keys.globalAmapWeb.isEmpty
            && !failedRouteProviders.contains(MapCredentialProvider.globalAmap.rawValue))
            || (sources.globalTomTomRoute
                && !keys.tomTom.isEmpty
                && !failedRouteProviders.contains(MapCredentialProvider.tomTom.rawValue))
        let allowsMainlandApple = sources.mainlandAppleRoute || sources.vouserMainlandRoute
            || sources.routeSources(mainland: true).isEmpty
        let allowsGlobalApple = sources.globalAppleRoute || sources.vouserGlobalRoute
            || sources.routeSources(mainland: false).isEmpty

        let preferAppleFirst: Bool
        let appleScope: WorldwidePlaceSearch.AppleRegionScope
        if normalizedScope.isEmpty {
            preferAppleFirst = (!hasMainlandCustom && !hasGlobalCustom) && (allowsMainlandApple || allowsGlobalApple)
            if allowsMainlandApple && allowsGlobalApple {
                appleScope = .any
            } else if allowsMainlandApple {
                appleScope = .mainland
            } else {
                appleScope = .overseas
            }
        } else if isMainlandScope {
            preferAppleFirst = !hasMainlandCustom && allowsMainlandApple
            appleScope = .mainland
        } else {
            preferAppleFirst = !hasGlobalCustom && allowsGlobalApple
            appleScope = .overseas
        }

        let explicitFallback = fallbackKeyword?.trimmed
        let effectiveAppleFallback: String? = (explicitFallback?.isEmpty == false ? explicitFallback : nil)
            ?? (isMainlandScope ? nil : WorldwidePlaceSearch.inferredOverseasFallback(for: keyword, region: normalizedScope))
        let appleCategories = category?.appleCategories ?? []
        let tomTomCategorySet = isMainlandScope ? nil : category?.tomTomCategorySet
        let tomTomCategoryQuery = isMainlandScope ? nil : category?.tomTomCategoryQuery
        let fallbackCategoryIcon = category?.icon ?? "mappin"
        let hasCommercialSource = !sources.routeSources(mainland: isMainlandScope).isEmpty

        searching = true
        searchTask = Task {
            defer { if !Task.isCancelled { searching = false } }
            var seen: Set<String> = []
            var built: [PlaceCandidate] = []
            var itemMap: [String: MKMapItem] = [:]
            var metaMap: [String: CommercialPlaceMetadata] = [:]

            var triedApple = false
            var appleSucceeded = false
            if preferAppleFirst {
                triedApple = true
                let appleResult = await WorldwidePlaceSearch.appleMapItems(
                    keyword,
                    fallbackKeyword: effectiveAppleFallback,
                    region: normalizedScope,
                    context: scopedContext,
                    scope: appleScope,
                    biasRegion: bias,
                    poiCategories: appleCategories,
                    localLanguageCode: localLanguageCode
                )
                guard !Task.isCancelled else { return }
                appleSucceeded = appleResult.succeeded
                for item in appleResult.items {
                    let candidate = PlaceCandidate.make(from: item)
                    guard !candidate.place.label.isEmpty, candidate.place.coordinate != nil,
                          WorldwidePlaceSearch.matchesRegion(candidate.place, region: scope) else { continue }
                    if seen.insert(candidate.id).inserted {
                        built.append(candidate)
                        itemMap[candidate.id] = item
                    }
                }
            }

            let needsMoreFromFallback = built.isEmpty
                || (category != nil && built.count < 8 && hasCommercialSource)

            if needsMoreFromFallback {
                do {
                    let results = try await WorldwidePlaceSearch.shared.find(
                        keyword,
                        region: scope,
                        context: scopedContext,
                        keys: keys,
                        sources: sources,
                        failedRouteProviders: failedRouteProviders,
                        biasRegion: bias,
                        fallbackKeyword: fallbackKeyword,
                        tomTomCategorySet: tomTomCategorySet,
                        tomTomCategoryQuery: tomTomCategoryQuery,
                        skipApple: triedApple,
                        priorOnlineSucceeded: appleSucceeded || !built.isEmpty
                    )
                    guard !Task.isCancelled else { return }
                    for hit in results where !hit.place.label.isEmpty && hit.place.coordinate != nil
                        && WorldwidePlaceSearch.matchesRegion(hit.place, region: scope) {
                        let candidate = PlaceCandidate.make(from: hit.place,
                                                            categoryTitle: hit.metadata?.category,
                                                            icon: fallbackCategoryIcon)
                        if seen.insert(candidate.id).inserted {
                            built.append(candidate)
                            if let meta = hit.metadata {
                                metaMap[candidate.id] = meta
                            }
                        }
                    }
                } catch WorldwidePlaceSearch.SearchError.rateLimited {
                    if built.isEmpty && !Task.isCancelled {
                        error = "全球搜索请求较多，请稍候再试，或直接输入经纬度。"
                        return
                    }
                } catch {
                    if built.isEmpty {
                        guard !Task.isCancelled else { return }
                        self.error = "暂时无法连接地点搜索。可稍后重试，或直接输入经纬度。"
                        return
                    }
                }
            }

            guard !Task.isCancelled else { return }
            candidates = built
            candidateMapItems = itemMap
            candidateMetadata = metaMap
            if built.count == 1, let sole = built.first {
                selectCandidate(sole, mapItem: itemMap[sole.id])
            } else if !built.isEmpty {
                choice = nil
                choiceMapItem = nil
                lookAroundScene = nil
                sheetDetent = .medium
                fitCameraToVisiblePins()
            } else {
                if allowTranslationFallback,
                   let offer = PlaceTranslationHelper.makeOffer(for: keyword, region: scope) {
                    let status = await PlaceTranslationHelper.availability(of: offer)
                    guard !Task.isCancelled else { return }
                    if status == .installed,
                       let translated = await PlaceTranslationHelper.translateInstalled(offer),
                       !Task.isCancelled {
                        translationNotice = L("已自动按\(offer.targetDisplayName)「\(translated)」检索",
                                              "Auto-translated to \(offer.targetDisplayName): \"\(translated)\"")
                        translationOffer = nil
                        search(localLanguageCode: offer.targetLanguageCode,
                               overrideQuery: translated,
                               allowTranslationFallback: false)
                        return
                    }
                    if status == .supported || status == .installed {
                        translationOffer = offer
                    }
                }
                error = "没有找到地点。可试当地语言、英文，或直接输入经纬度。"
            }
        }
    }

    private func selectCompletion(_ completion: MKLocalSearchCompletion) {
        searchFocused = false
        searchTask?.cancel()
        error = nil
        translationNotice = nil
        translationOffer = nil
        searching = true
        let scope = region
        let request = MKLocalSearch.Request(completion: completion)
        if let regionBias = scope.isEmpty ? visibleRegion : (selectedCountryRegion ?? visibleRegion) {
            request.region = regionBias
        }
        searchTask = Task {
            defer { if !Task.isCancelled { searching = false } }
            guard let response = try? await MKLocalSearch(request: request).start(),
                  !Task.isCancelled else {
                if !Task.isCancelled { search() }
                return
            }
            var seen: Set<String> = []
            var built: [PlaceCandidate] = []
            var itemMap: [String: MKMapItem] = [:]
            for item in response.mapItems {
                let candidate = PlaceCandidate.make(from: item)
                guard !candidate.place.label.isEmpty, candidate.place.coordinate != nil,
                      WorldwidePlaceSearch.matchesRegion(candidate.place, region: scope) else { continue }
                if seen.insert(candidate.id).inserted {
                    built.append(candidate)
                    itemMap[candidate.id] = item
                }
            }
            guard !built.isEmpty else {
                search()
                return
            }
            candidates = built
            candidateMapItems = itemMap
            candidateMetadata = [:]
            if let first = built.first {
                selectCandidate(first, mapItem: itemMap[first.id])
            }
        }
    }

    private func handleMapSelection(_ selection: MapSelection<String>?) {
        guard let selection else { return }
        if let feature = selection.feature {
            detailTask?.cancel()
            loadingDetail = true
            detailTask = Task {
                let request = MKMapItemRequest(feature: feature)
                if let item = try? await request.mapItem {
                    guard !Task.isCancelled else { return }
                    let candidate = PlaceCandidate.make(from: item)
                    candidateMapItems[candidate.id] = item
                    selectCandidate(candidate, mapItem: item)
                } else {
                    guard !Task.isCancelled else { return }
                    let title = feature.title?.trimmed ?? ""
                    let meta = PlaceCandidate.categoryMetadata(for: feature.pointOfInterestCategory)
                    let fallback = TravelPlace(name: title.isEmpty ? L("地图地点", "Map Pin") : title,
                                               latitude: feature.coordinate.latitude,
                                               longitude: feature.coordinate.longitude)
                    let candidate = PlaceCandidate.make(from: fallback,
                                                        categoryTitle: meta.title,
                                                        icon: meta.icon)
                    selectCandidate(candidate, mapItem: nil)
                }
            }
        } else if let pinID = selection.value,
                  let pin = displayedPins.first(where: { $0.id == pinID }),
                  pin.id != choice?.id {
            selectCandidate(pin, mapItem: candidateMapItems[pin.id])
        }
    }

    private func selectCandidate(_ candidate: PlaceCandidate, mapItem: MKMapItem?) {
        cancelZoneLookup()
        detailTask?.cancel()
        searchFocused = false

        var resolved = candidate
        if let coordinate = resolved.place.coordinate {
            if resolved.place.zoneID == nil {
                resolved.place.zoneID = WorldTimeZoneIndex.bundled?.identifier(latitude: coordinate.latitude,
                                                                                longitude: coordinate.longitude)
            }
            withAnimation(.easeInOut(duration: 0.35)) {
                position = .region(MKCoordinateRegion(center: coordinate,
                                                      latitudinalMeters: 2_200, longitudinalMeters: 2_200))
            }
        }
        choice = resolved
        choiceMapItem = mapItem
        presentedAppleDetail = nil
        lookAroundScene = nil
        mapSelection = MapSelection(resolved.id)
        if sheetDetent == .height(108) { sheetDetent = .medium }

        let targetID = resolved.id
        let placeSnapshot = resolved.place
        guard let coordinate = placeSnapshot.coordinate else {
            loadingDetail = false
            return
        }

        loadingDetail = true
        detailTask = Task {
            let enrichedItem: MKMapItem?
            if let mapItem {
                enrichedItem = mapItem
            } else {
                enrichedItem = await PlaceDetailsEnrichment.resolveAppleMapItem(for: placeSnapshot)
            }
            guard !Task.isCancelled, choice?.id == targetID else { return }

            if let enrichedItem {
                choiceMapItem = enrichedItem
                candidateMapItems[targetID] = enrichedItem
                if choice?.place.address.trimmed.isEmpty == true,
                   let address = enrichedItem.address?.fullAddress.trimmed, !address.isEmpty {
                    choice?.place.address = address
                }
                if choice?.place.zoneID == nil, let zone = enrichedItem.timeZone?.identifier {
                    choice?.place.zoneID = zone
                }
                if choice?.categoryTitle == nil {
                    let meta = PlaceCandidate.categoryMetadata(for: enrichedItem.pointOfInterestCategory)
                    choice?.categoryTitle = meta.title
                    if choice?.icon == "mappin" { choice?.icon = meta.icon }
                }
            }
            let scene = await PlaceDetailsEnrichment.resolveLookAroundScene(for: coordinate, mapItem: enrichedItem)
            guard !Task.isCancelled, choice?.id == targetID else { return }
            lookAroundScene = scene
            loadingDetail = false
        }
    }

    private func fitCameraToVisiblePins() {
        let points = displayedPins.compactMap { $0.place.coordinate }
        if let selectedCoord = choice?.place.coordinate {
            withAnimation(.easeInOut(duration: 0.35)) {
                position = .region(MKCoordinateRegion(center: selectedCoord,
                                                      latitudinalMeters: 2_200, longitudinalMeters: 2_200))
            }
        } else if points.count > 1 {
            let bounds = points.map { point -> MKMapRect in
                let mapPoint = MKMapPoint(point)
                return MKMapRect(x: mapPoint.x, y: mapPoint.y, width: 1, height: 1)
            }.reduce(MKMapRect.null) { $0.union($1) }
            withAnimation(.easeInOut(duration: 0.35)) {
                position = .rect(bounds.insetBy(dx: -max(6_000, bounds.width * 0.25),
                                                dy: -max(6_000, bounds.height * 0.25)))
            }
        } else if let first = points.first {
            withAnimation(.easeInOut(duration: 0.35)) {
                position = .region(MKCoordinateRegion(center: first,
                                                      latitudinalMeters: 2_700, longitudinalMeters: 2_700))
            }
        }
    }

    private func confirm(_ place: TravelPlace) {
        guard place.zoneID == nil, !unresolvedZone, let coordinate = place.coordinates else {
            RecentPlacesStore.record(place)
            selected(place)
            closePicker()
            return
        }
        resolvingZone = true
        selectionTask = Task {
            let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            var resolved = place
            resolved.zoneID = await zoneIdentifier(at: location)
            guard !Task.isCancelled else { return }
            resolvingZone = false
            selectionTask = nil
            if resolved.zoneID != nil {
                RecentPlacesStore.record(resolved)
                selected(resolved)
                closePicker()
            } else {
                unresolvedZone = true
            }
        }
    }

    private func zoneIdentifier(at location: CLLocation) async -> String? {
        if let offline = WorldTimeZoneIndex.bundled?.identifier(latitude: location.coordinate.latitude,
                                                                 longitude: location.coordinate.longitude) {
            return offline
        }
        if let request = MKReverseGeocodingRequest(location: location),
           let items = try? await request.mapItems,
           let zone = items.compactMap(\.timeZone).first {
            return zone.identifier
        }
        guard !Task.isCancelled,
              let placemarks = try? await CLGeocoder().reverseGeocodeLocation(location) else { return nil }
        return placemarks.compactMap(\.timeZone).first?.identifier
    }

    private func cancelZoneLookup() {
        selectionTask?.cancel()
        selectionTask = nil
        resolvingZone = false
        unresolvedZone = false
    }

    private func cancelAllTasks() {
        searchTask?.cancel()
        suggestionTask?.cancel()
        detailTask?.cancel()
        selectionTask?.cancel()
        completer.cancel()
    }

    private func closePicker() {
        cancelAllTasks()
        presentedAppleDetail = nil
        sheetPresented = false
        dismiss()
    }
}

private struct PlaceRegionSelector: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: String
    @State private var query = ""
    private static let regionCodes: [String] = Locale.Region.isoRegions.map(\.identifier).filter {
        $0.utf8.count == 2 && $0.utf8.allSatisfy { (65...90).contains($0) }
    }

    static func label(_ code: String, language: TravelFormatLanguage = .current) -> String {
        guard !code.isEmpty else { return L("不限", "Any Region", language: language) }
        return language.locale.localizedString(forRegionCode: code)
            ?? Locale(identifier: "zh_Hans").localizedString(forRegionCode: code)
            ?? code
    }

    var body: some View {
        let sortedRegions = Self.regionCodes.sorted {
            Self.label($0).localizedCompare(Self.label($1)) == .orderedAscending
        }
        List {
            if query.trimmed.isEmpty { row("") }
            ForEach(sortedRegions.filter { code in
                let key = query.trimmed
                return key.isEmpty || Self.label(code).localizedCaseInsensitiveContains(key)
                    || code.localizedCaseInsensitiveContains(key)
                    || (Locale(identifier: "en").localizedString(forRegionCode: code)?.localizedCaseInsensitiveContains(key) ?? false)
            }, id: \.self) { code in
                row(code)
            }
        }
        .searchable(text: $query, prompt: "搜索国家、地区或代码")
        .navigationTitle("国家或地区")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ code: String) -> some View {
        Button {
            selection = code
            dismiss()
        } label: {
            HStack {
                Text(Self.label(code)).foregroundStyle(.primary)
                Spacer()
                if selection == code { Image(systemName: "checkmark").foregroundStyle(Palette.success) }
            }
        }
    }
}

enum ImportedPhoto {
    static func optimizedData(_ data: Data, maximumSize: Int, preserveDetail: Bool) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumSize
              ] as CFDictionary) else { return nil }
        let photo = UIImage(cgImage: image)
        return preserveDetail ? photo.pngData() : photo.jpegData(compressionQuality: 0.83)
    }

    static func optimizedData(_ image: UIImage, maximumSize: Int, preserveDetail: Bool) -> Data? {
        if let raw = image.jpegData(compressionQuality: 0.95),
           let normalized = optimizedData(raw, maximumSize: maximumSize, preserveDetail: preserveDetail) {
            return normalized
        }
        let maxDimension = CGFloat(max(maximumSize, 1))
        let originalSize = image.size
        guard originalSize.width > 0, originalSize.height > 0 else { return nil }
        let scale = min(1, maxDimension / max(originalSize.width, originalSize.height))
        let targetSize = CGSize(width: floor(originalSize.width * scale), height: floor(originalSize.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return preserveDetail ? rendered.pngData() : rendered.jpegData(compressionQuality: 0.83)
    }
}

enum CameraPermission {
    enum Issue: Identifiable {
        case unavailable
        case denied

        var id: Self { self }
    }

    @MainActor
    static func ensureAuthorized() async -> Issue? {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            return .unavailable
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return nil
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            return granted ? nil : .denied
        case .denied, .restricted:
            return .denied
        @unknown default:
            return .denied
        }
    }

    @MainActor
    static func requestAndPresent(onReady: @escaping () -> Void, onIssue: @escaping (Issue) -> Void) {
        Task { @MainActor in
            if let issue = await ensureAuthorized() {
                onIssue(issue)
            } else {
                onReady()
            }
        }
    }
}

struct NativeCameraSheet: UIViewControllerRepresentable {
    var onCapture: (UIImage) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.showsCameraControls = true
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var parent: NativeCameraSheet

        init(parent: NativeCameraSheet) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = (info[.editedImage] ?? info[.originalImage]) as? UIImage {
                parent.onCapture(image)
            } else {
                parent.onCancel()
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onCancel()
        }
    }
}

private struct NativeCameraModifier: ViewModifier {
    @Environment(\.openURL) private var openURL
    @Binding var isPresented: Bool
    @Binding var issue: CameraPermission.Issue?
    var onCapture: (UIImage) -> Void

    func body(content: Content) -> some View {
        let _ = LanguageManager.shared.current
        content
            .fullScreenCover(isPresented: $isPresented) {
                NativeCameraSheet(
                    onCapture: { image in
                        isPresented = false
                        onCapture(image)
                    },
                    onCancel: {
                        isPresented = false
                    }
                )
                .ignoresSafeArea()
                .background(Color.black.ignoresSafeArea())
            }
            .alert(item: $issue) { activeIssue in
                switch activeIssue {
                case .unavailable:
                    return Alert(
                        title: Text("当前设备不支持相机"),
                        message: Text("此设备未检测到可用相机，请改为从相册选择照片。"),
                        dismissButton: .default(Text("好"))
                    )
                case .denied:
                    return Alert(
                        title: Text("需要相机权限"),
                        message: Text("请在系统设置中开启 Vouser 的相机权限，以便现场拍摄照片。"),
                        primaryButton: .default(Text("前往系统设置")) {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                openURL(url)
                            }
                        },
                        secondaryButton: .cancel(Text("取消"))
                    )
                }
            }
    }
}

extension View {
    func nativeCameraCapture(isPresented: Binding<Bool>,
                             issue: Binding<CameraPermission.Issue?>,
                             onCapture: @escaping (UIImage) -> Void) -> some View {
        modifier(NativeCameraModifier(isPresented: isPresented, issue: issue, onCapture: onCapture))
    }
}

struct CoverEditor: View {
    @Binding var trip: Trip
    @State private var picked: PhotosPickerItem?
    @State private var importing = false
    @State private var error = false
    @State private var showingCamera = false
    @State private var cameraIssue: CameraPermission.Issue?
    @State private var cropRequest: ImageCropRequest?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TripCover(trip: trip, showDates: false, height: 172)
            HStack(spacing: 8) {
                ForEach(CoverTheme.allCases) { theme in
                    Button {
                        trip.cover = nil
                        trip.coverImage = nil
                        trip.coverTheme = theme
                    } label: {
                        Text(theme.label)
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 13).padding(.vertical, 8)
                            .foregroundStyle(trip.coverTheme == theme && trip.coverImage == nil ? Palette.accent : Palette.ink)
                    }
                    .buttonStyle(.glass)
                    .disabled(importing)
                }
            }
            HStack(spacing: 10) {
                PhotosPicker(selection: $picked, matching: .images) {
                    Label(LocalizedStringKey(importing ? "正在读取照片" : "从相册选封面"), systemImage: "photo")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.glass)
                .disabled(importing)

                Button {
                    CameraPermission.requestAndPresent(
                        onReady: { showingCamera = true },
                        onIssue: { cameraIssue = $0 }
                    )
                } label: {
                    Label("现场拍摄封面", systemImage: "camera")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.glass)
                .disabled(importing)
            }
            if error { Text("照片读取失败，请重新选择。").font(.caption).foregroundStyle(Palette.amber) }
        }
        .onChange(of: picked) { _, photo in
            guard let photo else { return }
            importing = true
            error = false
            Task {
                defer { importing = false; picked = nil }
                guard let data = try? await photo.loadTransferable(type: Data.self),
                      let uiImage = UIImage(data: data) else {
                    error = true
                    return
                }
                cropRequest = ImageCropRequest(image: uiImage, style: .card(aspectRatio: 16.0 / 10.0))
            }
        }
        .nativeCameraCapture(isPresented: $showingCamera, issue: $cameraIssue) { image in
            error = false
            cropRequest = ImageCropRequest(image: image, style: .card(aspectRatio: 16.0 / 10.0))
        }
        .fullScreenCover(item: $cropRequest) { request in
            ImageCropperSheet(
                image: request.image,
                style: request.style,
                onCancel: { cropRequest = nil },
                onComplete: { cropped in
                    cropRequest = nil
                    if let compressed = ImportedPhoto.optimizedData(cropped, maximumSize: 1600, preserveDetail: false) {
                        trip.coverImage = compressed
                        trip.cover = nil
                        trip.coverTheme = nil
                    } else {
                        error = true
                    }
                }
            )
        }
    }
}

enum PlaceTranslationHelper {
    struct Offer: Sendable {
        let original: String
        let source: Locale.Language
        let target: Locale.Language
        let targetLanguageCode: String

        var targetDisplayName: String {
            let locale = TravelFormatLanguage.current.locale
            return locale.localizedString(forIdentifier: targetLanguageCode) ?? targetLanguageCode
        }
    }

    static func makeOffer(for text: String, region: String) -> Offer? {
        let clean = text.trimmed
        guard !clean.isEmpty else { return nil }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(clean)
        guard let dominant = recognizer.dominantLanguage, dominant != .undetermined else {
            return nil
        }

        let sourceCode = dominant.rawValue
        let source = Locale.Language(identifier: sourceCode)
        let targetCode: String
        let normalizedRegion = region.trimmed.uppercased()
        if !normalizedRegion.isEmpty {
            targetCode = QuickSearchLocalization.languageCode(for: normalizedRegion)
        } else {
            // Without a selected country, fall back to English only for non-ASCII / non-English queries.
            if sourceCode.lowercased().hasPrefix("en") { return nil }
            targetCode = "en"
        }

        let target = Locale.Language(identifier: targetCode)
        if sameLanguage(sourceCode, targetCode) { return nil }

        return Offer(
            original: clean,
            source: source,
            target: target,
            targetLanguageCode: targetCode
        )
    }

    static func availability(of offer: Offer) async -> LanguageAvailability.Status {
        await LanguageAvailability().status(from: offer.source, to: offer.target)
    }

    static func translateInstalled(_ offer: Offer) async -> String? {
        do {
            let session = TranslationSession(installedSource: offer.source, target: offer.target)
            let response = try await session.translate(offer.original)
            let translated = response.targetText.trimmed
            guard !translated.isEmpty,
                  translated.caseInsensitiveCompare(offer.original) != .orderedSame else {
                return nil
            }
            return translated
        } catch {
            return nil
        }
    }

    private static func sameLanguage(_ lhs: String, _ rhs: String) -> Bool {
        let a = lhs.lowercased()
        let b = rhs.lowercased()
        if a == b { return true }
        if a.hasPrefix("zh") && b.hasPrefix("zh") {
            return a.contains("hant") == b.contains("hant")
        }
        return a.split(separator: "-").first == b.split(separator: "-").first
    }
}

enum AIPlaceResolver {
    struct Summary: Sendable {
        var resolved: Int
        var total: Int
        var missing: Int { max(0, total - resolved) }
    }

    static func summary(for trip: Trip) -> Summary {
        var resolved = 0
        var total = 0
        for stop in trip.stops {
            if let journey = stop.journey {
                if !journey.origin.query.isEmpty {
                    total += 1
                    if journey.origin.coordinates != nil { resolved += 1 }
                }
                if !journey.destination.query.isEmpty {
                    total += 1
                    if journey.destination.coordinates != nil { resolved += 1 }
                }
            } else if !stop.navigablePlace.query.isEmpty {
                total += 1
                if stop.mappedPlace?.coordinates != nil { resolved += 1 }
            }
        }
        return Summary(resolved: resolved, total: total)
    }

    static func needsResolution(_ trip: Trip) -> Bool {
        if trip.overview?.destination.coordinates == nil && !trip.destination.trimmed.isEmpty {
            return true
        }
        return summary(for: trip).missing > 0
    }

    @MainActor
    static func resolve(
        _ original: Trip,
        onProgress: (@MainActor (_ completed: Int, _ total: Int, _ placeName: String) -> Void)? = nil
    ) async -> Trip {
        var trip = original
        guard !Task.isCancelled else { return trip }

        let settings = MapProviderSettings.shared
        let keys = settings.keys
        let sources = settings.sources
        let failedRouteProviders = Set(MapCredentialProvider.all
            .filter { MapAvailabilityStore.shared.hasFailed($0, .route) }
            .map(\.rawValue))

        let totalCount = max(1, trip.stops.count + (trip.overview?.destination.coordinates == nil && !trip.destination.trimmed.isEmpty ? 1 : 0))
        var completedCount = 0

        // Infer the expected country code from IANA time zone and destination text FIRST,
        // so Apple Maps / fallback providers NEVER return bogus results from the user's current country (e.g. China).
        let expectedCountry = inferredCountryCode(zoneID: trip.zoneID, destination: trip.destination)
        DeveloperLog.shared.record("Vouser AI", "开始定位目的地=\(trip.destination) zone=\(trip.zoneID) country=\(expectedCountry.isEmpty ? "auto" : expectedCountry) stops=\(trip.stops.count)")

        // 1. Resolve trip destination first to anchor country code and search region.
        var overview = trip.overview ?? TripOverview(
            destination: TravelPlace(name: trip.destination, zoneID: trip.zoneID),
            originZoneID: trip.zoneID
        )
        if overview.destination.coordinates == nil && !overview.destination.query.isEmpty {
            onProgress?(completedCount, totalCount, overview.destination.label)
            let resolvedDestination = await resolvePlace(
                overview.destination,
                region: expectedCountry,
                context: "",
                biasRegion: nil,
                isTransportEndpoint: false,
                keys: keys,
                sources: sources,
                failedRouteProviders: failedRouteProviders
            )
            if resolvedDestination.coordinates != nil,
               expectedCountry.isEmpty || WorldwidePlaceSearch.matchesRegion(resolvedDestination, region: expectedCountry) {
                overview.destination = resolvedDestination
                trip.overview = overview
            }
            completedCount += 1
            onProgress?(completedCount, totalCount, overview.destination.label)
        } else if trip.overview == nil {
            trip.overview = overview
        }

        let destinationCountry = expectedCountry.isEmpty
            ? (overview.destination.countryCode?.trimmed.uppercased() ?? "")
            : expectedCountry
        if overview.destination.coordinates == nil,
           let anchor = knownDestinationAnchor(destination: trip.destination, country: destinationCountry) {
            overview.destination = anchor
            trip.overview = overview
        }
        let destinationBias: MKCoordinateRegion? = {
            if let coord = overview.destination.coordinate {
                let isJeju = trip.destination.lowercased().contains("济州") || trip.destination.lowercased().contains("jeju")
                let spanMeters: CLLocationDistance = isJeju ? 70_000 : 120_000
                return MKCoordinateRegion(center: coord, latitudinalMeters: spanMeters, longitudinalMeters: spanMeters)
            }
            if !destinationCountry.isEmpty,
               let bounds = WorldCityCatalog.bundled?.countryBounds(for: destinationCountry) {
                return MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: bounds.anchorLatitude, longitude: bounds.anchorLongitude),
                    span: MKCoordinateSpan(latitudeDelta: min(bounds.latitudeDelta, 2.5),
                                           longitudeDelta: min(bounds.longitudeDelta, 2.5))
                )
            }
            return nil
        }()
        let destinationContext = trip.destination.trimmed

        // 2. Resolve unlocated stops (and transport endpoints) in bounded batches.
        let batchSize = 4
        for start in stride(from: 0, to: trip.stops.count, by: batchSize) {
            guard !Task.isCancelled else { break }
            let end = min(start + batchSize, trip.stops.count)
            let batch = Array(trip.stops[start..<end].enumerated())

            let updates = await withTaskGroup(of: (Int, Stop).self) { group in
                for (offset, stop) in batch {
                    let index = start + offset
                    group.addTask {
                        let updated = await resolveStop(
                            stop,
                            region: destinationCountry,
                            context: destinationContext,
                            biasRegion: destinationBias,
                            keys: keys,
                            sources: sources,
                            failedRouteProviders: failedRouteProviders
                        )
                        return (index, updated)
                    }
                }
                var results: [(Int, Stop)] = []
                for await pair in group {
                    results.append(pair)
                }
                return results
            }
            for (index, updated) in updates {
                trip.stops[index] = updated
                completedCount += 1
                let label = updated.navigablePlace.label.isEmpty ? updated.title : updated.navigablePlace.label
                onProgress?(completedCount, totalCount, label)
            }
        }

        let summaryInfo = summary(for: trip)
        DeveloperLog.shared.record("Vouser AI", "定位完成 \(summaryInfo.resolved)/\(summaryInfo.total) destination=\(trip.destination) country=\(destinationCountry.isEmpty ? "auto" : destinationCountry)")
        return trip
    }

    @MainActor
    private static func resolveStop(
        _ original: Stop,
        region: String,
        context: String,
        biasRegion: MKCoordinateRegion?,
        keys: MapServiceKeys,
        sources: MapSourceOptions,
        failedRouteProviders: Set<String>
    ) async -> Stop {
        var stop = original
        guard !Task.isCancelled else { return stop }

        if var journey = stop.journey {
            if journey.origin.coordinates == nil && !journey.origin.query.isEmpty {
                let resolvedOrigin = await resolvePlace(
                    journey.origin,
                    region: "",
                    context: "",
                    biasRegion: nil,
                    isTransportEndpoint: true,
                    keys: keys,
                    sources: sources,
                    failedRouteProviders: failedRouteProviders
                )
                journey.origin = resolvedOrigin
            }
            if journey.destination.coordinates == nil && !journey.destination.query.isEmpty {
                let resolvedDestination = await resolvePlace(
                    journey.destination,
                    region: "",
                    context: "",
                    biasRegion: nil,
                    isTransportEndpoint: true,
                    keys: keys,
                    sources: sources,
                    failedRouteProviders: failedRouteProviders
                )
                journey.destination = resolvedDestination
            }
            stop.journey = journey
            if journey.origin.coordinates != nil {
                stop.mappedPlace = journey.origin
                stop.place = journey.origin.label
                stop.address = journey.origin.address
            }
        } else if stop.mappedPlace?.coordinates == nil {
            let candidate = stop.navigablePlace
            if !candidate.query.isEmpty {
                let resolved = await resolvePlace(
                    candidate,
                    extraHints: extractAlternateSearchNames(from: stop.notes),
                    region: region,
                    context: context,
                    biasRegion: biasRegion,
                    isTransportEndpoint: false,
                    keys: keys,
                    sources: sources,
                    failedRouteProviders: failedRouteProviders
                )
                if resolved.coordinates != nil {
                    stop.mappedPlace = resolved
                    stop.place = resolved.label
                    stop.address = resolved.address
                }
            }
        }
        return stop
    }

    @MainActor
    private static func resolvePlace(
        _ place: TravelPlace,
        extraHints: [String] = [],
        region: String,
        context: String,
        biasRegion: MKCoordinateRegion?,
        isTransportEndpoint: Bool,
        keys: MapServiceKeys,
        sources: MapSourceOptions,
        failedRouteProviders: Set<String>
    ) async -> TravelPlace {
        if place.coordinates != nil { return place }

        let name = place.name.trimmed
        let searchName = place.searchName?.trimmed ?? ""
        let address = place.address.trimmed
        let ctx = context.trimmed
        let targetRegion = isTransportEndpoint ? "" : region.trimmed.uppercased()

        var queries: [String] = []
        var seen: Set<String> = []
        func appendQuery(_ value: String) {
            let clean = value.trimmed
            guard !clean.isEmpty, seen.insert(clean.lowercased()).inserted else { return }
            queries.append(clean)
        }

        // 1. Official local/English name from AI plan (never glue mismatched Chinese ctx onto Hangul/Kana/Latin!)
        if !searchName.isEmpty {
            appendQuery(searchName)
            let sameScript = sharesMajorScript(searchName, ctx)
            if !isTransportEndpoint && !ctx.isEmpty && sameScript && !searchName.localizedCaseInsensitiveContains(ctx) {
                appendQuery("\(searchName) \(ctx)")
            }
        }
        // 2. Any Hangul / Kana / official search hint embedded in stop notes (e.g. "地图搜索可使用 협재해수욕장")
        for hint in extraHints {
            appendQuery(hint)
        }
        // 3. Split bilingual names like "挟才海水浴场 Hyeopjae Beach" into separate foreign and Chinese queries
        if !name.isEmpty {
            for part in splitBilingualName(name) {
                appendQuery(part)
            }
            appendQuery(name)
            if !isTransportEndpoint && !ctx.isEmpty && sharesMajorScript(name, ctx) && !name.localizedCaseInsensitiveContains(ctx) {
                appendQuery("\(name) \(ctx)")
            }
        }
        if !address.isEmpty && address != name {
            appendQuery(address)
            // Also try simplified road/district segments when a long street address misses exact house numbers
            let segments = address.split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty }
            if segments.count >= 3 {
                appendQuery(segments.dropFirst().prefix(2).joined(separator: ", "))
                appendQuery(segments.prefix(2).joined(separator: ", "))
            }
        }
        if !name.isEmpty && !address.isEmpty && !address.localizedCaseInsensitiveContains(name) {
            appendQuery("\(name) \(address)")
        }

        let scope: WorldwidePlaceSearch.AppleRegionScope
        if targetRegion.isEmpty {
            scope = .any
        } else if targetRegion == "CN" {
            scope = .mainland
        } else {
            scope = .overseas
        }

        let effectiveContext = isTransportEndpoint ? "" : ctx
        let effectiveBias = isTransportEndpoint ? nil : biasRegion

        for query in queries {
            guard !Task.isCancelled else { return place }

            let localLangCode = targetRegion.isEmpty ? nil : QuickSearchLocalization.languageCode(for: targetRegion)
            let appleResult = await WorldwidePlaceSearch.appleMapItems(
                query,
                fallbackKeyword: nil,
                region: targetRegion,
                context: effectiveContext,
                scope: scope,
                biasRegion: effectiveBias,
                localLanguageCode: localLangCode
            )
            if let hit = bestMatch(
                from: appleResult.items.map(TravelPlace.init(mapItem:)),
                region: targetRegion,
                biasRegion: effectiveBias
            ) {
                return merged(original: place, resolved: hit)
            }

            guard !Task.isCancelled else { return place }
            if let hits = try? await WorldwidePlaceSearch.shared.find(
                query,
                region: targetRegion,
                context: effectiveContext,
                keys: keys,
                sources: sources,
                failedRouteProviders: failedRouteProviders,
                biasRegion: effectiveBias,
                skipApple: true,
                priorOnlineSucceeded: appleResult.succeeded
            ), let best = bestMatch(
                from: hits.map(\.place),
                region: targetRegion,
                biasRegion: effectiveBias
            ) {
                return merged(original: place, resolved: best)
            }
        }

        // Silent on-device fallback: if the user already has the target language pack installed,
        // translate the place name once and retry without showing any UI prompt.
        let baseQuery = name.isEmpty ? address : name
        if !baseQuery.isEmpty,
           let offer = PlaceTranslationHelper.makeOffer(for: baseQuery, region: targetRegion),
           await PlaceTranslationHelper.availability(of: offer) == .installed,
           let translated = await PlaceTranslationHelper.translateInstalled(offer),
           !Task.isCancelled {
            let localLangCode = targetRegion.isEmpty ? nil : QuickSearchLocalization.languageCode(for: targetRegion)
            let appleRetry = await WorldwidePlaceSearch.appleMapItems(
                translated,
                fallbackKeyword: nil,
                region: targetRegion,
                context: effectiveContext,
                scope: scope,
                biasRegion: effectiveBias,
                localLanguageCode: localLangCode
            )
            if let hit = bestMatch(
                from: appleRetry.items.map(TravelPlace.init(mapItem:)),
                region: targetRegion,
                biasRegion: effectiveBias
            ) {
                return merged(original: place, resolved: hit)
            }
            if let hits = try? await WorldwidePlaceSearch.shared.find(
                translated,
                region: targetRegion,
                context: effectiveContext,
                keys: keys,
                sources: sources,
                failedRouteProviders: failedRouteProviders,
                biasRegion: effectiveBias,
                skipApple: true,
                priorOnlineSucceeded: appleRetry.succeeded
            ), let best = bestMatch(
                from: hits.map(\.place),
                region: targetRegion,
                biasRegion: effectiveBias
            ) {
                return merged(original: place, resolved: best)
            }
        }
        DeveloperLog.shared.record("Vouser AI", "未能定位 name=\(name) local=\(searchName) addr=\(address) region=\(targetRegion) tried=\(queries.prefix(4).joined(separator: "|"))")
        return place
    }

    private static func sharesMajorScript(_ a: String, _ b: String) -> Bool {
        let aHangul = a.range(of: "\\p{Hangul}", options: .regularExpression) != nil
        let bHangul = b.range(of: "\\p{Hangul}", options: .regularExpression) != nil
        if aHangul || bHangul { return aHangul && bHangul }
        let aKana = a.range(of: "[\\p{Hiragana}\\p{Katakana}]", options: .regularExpression) != nil
        let bKana = b.range(of: "[\\p{Hiragana}\\p{Katakana}]", options: .regularExpression) != nil
        if aKana || bKana { return aKana && bKana }
        let aASCII = a.unicodeScalars.allSatisfy(\.isASCII)
        let bASCII = b.unicodeScalars.allSatisfy(\.isASCII)
        if aASCII || bASCII { return aASCII && bASCII }
        return true
    }

    private static func extractAlternateSearchNames(from notes: String) -> [String] {
        guard !notes.trimmed.isEmpty else { return [] }
        var results: [String] = []
        let patterns = [
            "[\\p{Hangul}][\\p{Hangul}\\s0-9\\-]{1,32}",
            "[\\p{Hiragana}\\p{Katakana}\\p{Han}][\\p{Hiragana}\\p{Katakana}\\p{Han}\\s0-9\\-]{1,24}"
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(notes.startIndex..., in: notes)
                for match in regex.matches(in: notes, range: range).prefix(3) {
                    if let r = Range(match.range, in: notes) {
                        let s = String(notes[r]).trimmed
                        let isPureHangulOrKana = s.range(of: "[\\p{Hangul}\\p{Hiragana}\\p{Katakana}]", options: .regularExpression) != nil
                        if isPureHangulOrKana && s.count >= 2 && !results.contains(s) {
                            results.append(s)
                        }
                    }
                }
            }
        }
        return Array(results.prefix(4))
    }

    private static func splitBilingualName(_ raw: String) -> [String] {
        var parts: [String] = []
        // Extract pure Latin/English suffix or phrase (e.g. "Hyeopjae Beach")
        let latinPattern = "[A-Za-z][A-Za-z0-9'&\\-\\s]{2,40}"
        if let regex = try? NSRegularExpression(pattern: latinPattern) {
            let range = NSRange(raw.startIndex..., in: raw)
            for match in regex.matches(in: raw, range: range) {
                if let r = Range(match.range, in: raw) {
                    let s = String(raw[r]).trimmed
                    if s.count >= 3 && s != raw { parts.append(s) }
                }
            }
        }
        // Extract pure CJK portion without Latin suffix
        let stripped = raw.replacingOccurrences(of: latinPattern, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "()", with: "")
            .trimmed
        if !stripped.isEmpty && stripped != raw {
            parts.append(stripped)
        }
        return parts
    }

    private static func bestMatch(
        from candidates: [TravelPlace],
        region: String,
        biasRegion: MKCoordinateRegion?
    ) -> TravelPlace? {
        let targetRegion = region.trimmed.uppercased()
        let chinaTimeZones: Set<String> = [
            "Asia/Shanghai", "Asia/Chongqing", "Asia/Chungking", "Asia/Harbin", "Asia/Urumqi", "Asia/Kashgar", "PRC"
        ]
        let chinaAddressTokens = ["中国", "china", "jiangxi", "hunan", "hubei", "zhejiang", "guangdong", "sichuan", "nanchang", "zhangjiajie", "南昌", "张家界"]

        let valid = candidates.filter { place in
            guard let coord = place.coordinate else { return false }
            if !targetRegion.isEmpty {
                // Hard country check via offline timezone index (does NOT trust deprecated MKPlacemark.isoCountryCode)
                if let tz = WorldTimeZoneIndex.bundled?.identifier(latitude: coord.latitude, longitude: coord.longitude) {
                    let isChinaCoord = chinaTimeZones.contains(tz)
                    if targetRegion == "CN" && !isChinaCoord { return false }
                    if targetRegion != "CN" && isChinaCoord { return false }
                }
                // Hard address check against obvious wrong-country China results for overseas trips
                if targetRegion != "CN" {
                    let addr = place.address.lowercased()
                    if chinaAddressTokens.contains(where: { addr.contains($0) }) { return false }
                }
                // Hard bounding box check for South Korea (and Jeju-specific trips)
                if targetRegion == "KR" {
                    let inKorea = (33.0...38.8).contains(coord.latitude) && (124.5...131.1).contains(coord.longitude)
                    if !inKorea { return false }
                }
                if !WorldwidePlaceSearch.matchesRegion(place, region: targetRegion) {
                    return false
                }
            }
            return true
        }
        guard !valid.isEmpty else { return nil }
        guard let center = biasRegion?.center else { return valid.first }
        let anchor = CLLocation(latitude: center.latitude, longitude: center.longitude)
        let sorted = valid.sorted { lhs, rhs in
            let d1 = lhs.coordinate.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: anchor) } ?? .greatestFiniteMagnitude
            let d2 = rhs.coordinate.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: anchor) } ?? .greatestFiniteMagnitude
            return d1 < d2
        }
        // Reject extreme outlier matches when anchored to a tight city/island region
        if let best = sorted.first, let bestCoord = best.coordinate, let biasRegion {
            let maxSpanMeters = max(biasRegion.span.latitudeDelta, biasRegion.span.longitudeDelta) * 111_000
            let dist = CLLocation(latitude: bestCoord.latitude, longitude: bestCoord.longitude).distance(from: anchor)
            if maxSpanMeters <= 180_000 && dist > 150_000 {
                return nil
            }
            return best
        }
        return sorted.first
    }

    private static func knownDestinationAnchor(destination: String, country: String) -> TravelPlace? {
        let text = destination.lowercased()
        let anchors: [(tokens: [String], country: String, name: String, lat: Double, lon: Double, zone: String)] = [
            (["济州", "jeju"], "KR", "Jeju Island", 33.4996, 126.5312, "Asia/Seoul"),
            (["首尔", "seoul"], "KR", "Seoul", 37.5665, 126.9780, "Asia/Seoul"),
            (["釜山", "busan"], "KR", "Busan", 35.1796, 129.0756, "Asia/Seoul"),
            (["东京", "tokyo"], "JP", "Tokyo", 35.6762, 139.6503, "Asia/Tokyo"),
            (["京都", "kyoto"], "JP", "Kyoto", 35.0116, 135.7681, "Asia/Tokyo"),
            (["大阪", "osaka"], "JP", "Osaka", 34.6937, 135.5023, "Asia/Tokyo"),
            (["冲绳", "okinawa"], "JP", "Okinawa", 26.2124, 127.6809, "Asia/Tokyo"),
            (["曼谷", "bangkok"], "TH", "Bangkok", 13.7563, 100.5018, "Asia/Bangkok"),
            (["普吉", "phuket"], "TH", "Phuket", 7.8804, 98.3923, "Asia/Bangkok"),
            (["新加坡", "singapore"], "SG", "Singapore", 1.3521, 103.8198, "Asia/Singapore"),
            (["巴厘", "bali"], "ID", "Bali", -8.4095, 115.1889, "Asia/Makassar"),
            (["巴黎", "paris"], "FR", "Paris", 48.8566, 2.3522, "Europe/Paris"),
            (["伦敦", "london"], "GB", "London", 51.5074, -0.1278, "Europe/London")
        ]
        for entry in anchors where (country.isEmpty || entry.country == country) && entry.tokens.contains(where: { text.contains($0) }) {
            return TravelPlace(
                name: destination.trimmed.isEmpty ? entry.name : destination.trimmed,
                address: entry.name,
                latitude: entry.lat,
                longitude: entry.lon,
                zoneID: entry.zone,
                source: .geoNames,
                countryCode: entry.country
            )
        }
        return nil
    }

    private static func inferredCountryCode(zoneID: String, destination: String) -> String {
        let text = destination.lowercased()
        let hints: [(String, [String])] = [
            ("KR", ["韩国", "南韩", "济州", "首尔", "釜山", "korea", "jeju", "seoul", "busan"]),
            ("JP", ["日本", "东京", "大阪", "京都", "北海道", "冲绳", "福冈", "奈良", "japan", "tokyo", "osaka", "kyoto", "hokkaido", "okinawa"]),
            ("TH", ["泰国", "曼谷", "普吉", "清迈", "芭堤雅", "thailand", "bangkok", "phuket", "chiang mai"]),
            ("SG", ["新加坡", "singapore"]),
            ("MY", ["马来西亚", "吉隆坡", "槟城", "亚庇", "malaysia", "kuala lumpur", "penang"]),
            ("VN", ["越南", "河内", "胡志明", "岘港", "芽庄", "vietnam", "hanoi", "saigon", "da nang"]),
            ("ID", ["印尼", "印度尼西亚", "巴厘岛", "雅加达", "indonesia", "bali", "jakarta"]),
            ("PH", ["菲律宾", "马尼拉", "宿务", "长滩", "philippines", "manila", "cebu", "boracay"]),
            ("HK", ["香港", "hong kong"]),
            ("MO", ["澳门", "macau", "macao"]),
            ("TW", ["台湾", "台北", "高雄", "台南", "花莲", "taiwan", "taipei"]),
            ("CN", ["中国", "北京", "上海", "广州", "深圳", "杭州", "成都", "重庆", "西安", "南京", "武汉", "厦门", "青岛", "三亚", "丽江", "china"]),
            ("FR", ["法国", "巴黎", "尼斯", "france", "paris", "nice"]),
            ("GB", ["英国", "伦敦", "爱丁堡", "united kingdom", "london", "edinburgh"]),
            ("IT", ["意大利", "罗马", "米兰", "威尼斯", "佛罗伦萨", "italy", "rome", "milan", "venice", "florence"]),
            ("ES", ["西班牙", "马德里", "巴塞罗那", "塞维利亚", "spain", "madrid", "barcelona"]),
            ("DE", ["德国", "柏林", "慕尼黑", "法兰克福", "germany", "berlin", "munich"]),
            ("CH", ["瑞士", "苏黎世", "日内瓦", "因特拉肯", "switzerland", "zurich", "geneva"]),
            ("NL", ["荷兰", "阿姆斯特丹", "netherlands", "amsterdam"]),
            ("AT", ["奥地利", "维也纳", "萨尔茨堡", "austria", "vienna"]),
            ("CZ", ["捷克", "布拉格", "czech", "prague"]),
            ("GR", ["希腊", "雅典", "圣托里尼", "greece", "athens", "santorini"]),
            ("TR", ["土耳其", "伊斯坦布尔", "卡帕多奇亚", "turkey", "türkiye", "istanbul"]),
            ("PT", ["葡萄牙", "里斯本", "波尔图", "portugal", "lisbon", "porto"]),
            ("US", ["美国", "纽约", "洛杉矶", "旧金山", "拉斯维加斯", "夏威夷", "西雅图", "united states", "new york", "los angeles", "san francisco", "hawaii"]),
            ("CA", ["加拿大", "温哥华", "多伦多", "canada", "vancouver", "toronto"]),
            ("AU", ["澳大利亚", "澳洲", "悉尼", "墨尔本", "australia", "sydney", "melbourne"]),
            ("NZ", ["新西兰", "奥克兰", "皇后镇", "new zealand", "auckland", "queenstown"]),
            ("AE", ["阿联酋", "迪拜", "阿布扎比", "dubai", "abu dhabi", "uae"])
        ]
        for (code, words) in hints {
            if words.contains(where: { text.contains($0) }) { return code }
        }
        let zones: [String: String] = [
            "Asia/Seoul": "KR", "Asia/Tokyo": "JP", "Asia/Shanghai": "CN", "Asia/Chongqing": "CN",
            "Asia/Hong_Kong": "HK", "Asia/Macau": "MO", "Asia/Taipei": "TW",
            "Asia/Bangkok": "TH", "Asia/Singapore": "SG", "Asia/Kuala_Lumpur": "MY",
            "Asia/Ho_Chi_Minh": "VN", "Asia/Jakarta": "ID", "Asia/Makassar": "ID", "Asia/Manila": "PH",
            "Asia/Dubai": "AE", "Europe/Paris": "FR", "Europe/London": "GB", "Europe/Rome": "IT",
            "Europe/Madrid": "ES", "Europe/Berlin": "DE", "Europe/Zurich": "CH", "Europe/Amsterdam": "NL",
            "Europe/Vienna": "AT", "Europe/Prague": "CZ", "Europe/Athens": "GR", "Europe/Istanbul": "TR",
            "Europe/Lisbon": "PT", "Europe/Moscow": "RU", "America/New_York": "US",
            "America/Los_Angeles": "US", "America/Chicago": "US", "America/Denver": "US",
            "Pacific/Honolulu": "US", "America/Toronto": "CA", "America/Vancouver": "CA",
            "Australia/Sydney": "AU", "Australia/Melbourne": "AU", "Pacific/Auckland": "NZ"
        ]
        return zones[zoneID] ?? ""
    }

    private static func merged(original: TravelPlace, resolved: TravelPlace) -> TravelPlace {
        let name = original.name.trimmed.isEmpty ? resolved.name.trimmed : original.name.trimmed
        let address = resolved.address.trimmed.isEmpty ? original.address.trimmed : resolved.address.trimmed
        return TravelPlace(
            name: name,
            address: address,
            latitude: resolved.latitude,
            longitude: resolved.longitude,
            zoneID: resolved.zoneID ?? original.zoneID,
            source: resolved.source ?? original.source,
            countryCode: resolved.countryCode ?? original.countryCode,
            searchName: original.searchName
        )
    }
}


