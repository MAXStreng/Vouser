import ImageIO
import MapKit
import PhotosUI
import SwiftUI
import UIKit

extension TravelPlace {
    init(mapItem: MKMapItem) {
        let point = mapItem.location.coordinate
        self.init(name: mapItem.name ?? "", address: mapItem.address?.fullAddress ?? "",
                  latitude: point.latitude, longitude: point.longitude,
                  zoneID: mapItem.timeZone?.identifier)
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

    var body: some View {
        TextField(title, text: Binding(
            get: { place.name },
            set: { value in clearCoordinates(); place.name = value }
        ))
        if supportsAddress {
            TextField("详细地址（选填）", text: Binding(
                get: { place.address },
                set: { value in clearCoordinates(); place.address = value }
            ))
        }
        Button {
            searching = true
        } label: {
            Label(place.coordinates != nil ? "更改地图位置" : "在地图上搜索\(title)",
                  systemImage: place.coordinates != nil ? "mappin.circle.fill" : "magnifyingglass")
        }
        .sheet(isPresented: $searching) {
            PlaceSearchSheet(initialQuery: place.query, initialName: place.name, context: searchContext) { place = $0 }
        }
    }

    private func clearCoordinates() {
        place.latitude = nil
        place.longitude = nil
        place.zoneID = nil
        place.source = nil
    }
}

private enum PlaceLookupProvider: String, CaseIterable, Identifiable {
    case apple
    case worldwide

    var id: Self { self }
    var label: String { self == .apple ? "Apple 地图" : "全球地点" }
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

    func find(_ keyword: String, region: String) async throws -> [TravelPlace] {
        if let city = WorldwideCityAliases.city(for: keyword, country: region) {
            let matches = try await request(city.name, region: city.country, layer: "city")
            if !matches.isEmpty { return matches }
            let translated = try await request(city.name, region: city.country)
            if !translated.isEmpty { return translated }
        }
        return try await request(keyword, region: region)
    }

    private func request(_ keyword: String, region: String, layer: String? = nil) async throws -> [TravelPlace] {
        let configured = Bundle.main.object(forInfoDictionaryKey: "VouserPhotonSearchURL") as? String
        let endpoint = configured.flatMap { URLComponents(string: $0) }
            ?? URLComponents(string: "https://photon.komoot.io/api")
        guard var url = endpoint, url.scheme == "https", url.host != nil else { throw SearchError.unavailable }
        url.queryItems = [
            URLQueryItem(name: "q", value: keyword),
            URLQueryItem(name: "limit", value: "8")
        ]
        if !region.isEmpty { url.queryItems?.append(URLQueryItem(name: "countrycode", value: region)) }
        if let layer { url.queryItems?.append(URLQueryItem(name: "layer", value: layer)) }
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
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SearchError.unavailable }
        if http.statusCode == 429 { throw SearchError.rateLimited }
        guard (200..<300).contains(http.statusCode) else { throw SearchError.unavailable }
        let places = try JSONDecoder().decode(PhotonPlaceResults.self, from: data).places
        if cache.count >= 32, let oldest = cache.min(by: { $0.value.date < $1.value.date })?.key {
            cache.removeValue(forKey: oldest)
        }
        cache[address] = CachedSearch(date: .now, places: places)
        return places
    }
}

struct PlaceSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("placeLookupProvider") private var provider = PlaceLookupProvider.apple
    let context: String
    let initialName: String
    let selected: (TravelPlace) -> Void
    @State private var query: String
    @State private var region = ""
    @State private var candidates: [TravelPlace] = []
    @State private var choice: TravelPlace?
    @State private var searching = false
    @State private var error: String?
    @State private var position: MapCameraPosition = .automatic
    @State private var searchTask: Task<Void, Never>?
    @State private var selectionTask: Task<Void, Never>?
    @State private var resolvingZone = false
    @State private var unresolvedZone = false

    init(initialQuery: String, initialName: String = "", context: String = "",
         selected: @escaping (TravelPlace) -> Void) {
        _query = State(initialValue: initialQuery)
        self.initialName = initialName
        self.context = context
        self.selected = selected
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("搜索来源", selection: $provider) {
                        ForEach(PlaceLookupProvider.allCases) { source in
                            Text(source.label).tag(source)
                        }
                    }
                    .pickerStyle(.segmented)
                    if provider == .worldwide {
                        NavigationLink {
                            PlaceRegionSelector(selection: $region)
                        } label: {
                            LabeledContent("国家或地区", value: PlaceRegionSelector.label(region))
                        }
                    }
                    HStack {
                        TextField("地点、地址或经纬度", text: $query)
                            .submitLabel(.search)
                            .onSubmit(search)
                        Button("搜索", action: search).disabled(query.trimmed.isEmpty || searching)
                    }
                    if searching { ProgressView("正在搜索\(provider.label)") }
                    if let error { Text(error).foregroundStyle(.secondary) }
                } footer: {
                    if provider == .worldwide {
                        Text("支持中文、当地名称和经纬度。地点数据由 Photon 提供。")
                        OpenStreetMapCredit()
                    } else {
                        Text("搜索海外地点时，可以切换到「全球地点」。")
                    }
                }
                if let choice, let coordinate = choice.coordinate {
                    Section {
                        Map(position: $position) { Marker(choice.label, coordinate: coordinate) }
                            .frame(height: 145)
                            .clipShape(.rect(cornerRadius: 12))
                        if choice.source == .openStreetMap {
                            Text(choice.mapsDestination)
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        if resolvingZone {
                            ProgressView("正在匹配当地时区")
                        }
                        Button {
                            confirm(choice)
                        } label: {
                            Label {
                                Text(unresolvedZone ? "使用地点并手动确认时区" : "使用 \(choice.label)")
                            } icon: {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.success)
                            }
                        }
                        .disabled(resolvingZone)
                    } header: {
                        Text("地图预览")
                    } footer: {
                        if unresolvedZone {
                            Text("暂时无法匹配当地时区。可使用地点，再在表单里核对时区。")
                        }
                    }
                }
                if !candidates.isEmpty {
                    Section("搜索结果") {
                        ForEach(candidates, id: \.self) { candidate in
                            Button {
                                show(candidate)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(candidate.label).foregroundStyle(.primary)
                                    if !candidate.address.isEmpty {
                                        Text(candidate.address).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .accessibilityAddTraits(choice == candidate ? .isSelected : [])
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle("选择地图位置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
        }
        .task {
            if provider == .apple && !query.trimmed.isEmpty { search() }
        }
        .onChange(of: provider) { _, _ in resetSearch() }
        .onChange(of: region) { _, _ in resetSearch() }
        .onChange(of: query) { _, _ in resetSearch() }
        .onDisappear {
            searchTask?.cancel()
            selectionTask?.cancel()
        }
    }

    private func resetSearch() {
        searchTask?.cancel()
        cancelZoneLookup()
        candidates = []
        choice = nil
        error = nil
        searching = false
    }

    private func search() {
        let keyword = query.trimmed
        guard !keyword.isEmpty else { return }
        resetSearch()
        switch PlaceCoordinateInput.parse(keyword, name: initialName) {
        case .point(let place):
            show(place)
            return
        case .outOfRange:
            error = "坐标请按「纬度, 经度」输入。纬度须在 −90 至 90，经度须在 −180 至 180。"
            return
        case .text:
            break
        }

        let source = provider
        let scope = region
        searching = true
        searchTask = Task {
            do {
                let results: [TravelPlace]
                switch source {
                case .apple:
                    let localQuery = context.isEmpty || keyword.localizedCaseInsensitiveContains(context)
                        ? keyword : "\(keyword) \(context)"
                    results = try await applePlaces(localQuery)
                case .worldwide:
                    do {
                        let matches = try await WorldwidePlaceSearch.shared.find(keyword, region: scope)
                        if matches.isEmpty {
                            results = (try? await applePlaces(keyword, region: scope)) ?? []
                        } else {
                            results = matches
                        }
                    } catch {
                        try Task.checkCancellation()
                        guard let fallback = try? await applePlaces(keyword, region: scope),
                              !fallback.isEmpty else { throw error }
                        results = fallback
                    }
                }
                guard !Task.isCancelled else { return }
                var seen: Set<TravelPlace> = []
                candidates = results.filter { !$0.label.isEmpty && $0.coordinate != nil && seen.insert($0).inserted }
                if let first = candidates.first {
                    show(first)
                } else {
                    error = source == .apple ? "Apple 地图没有找到地点。海外地点可以改用「全球地点」。"
                                             : "没有找到地点。可试当地语言、英文，或直接输入经纬度。"
                }
            } catch WorldwidePlaceSearch.SearchError.rateLimited {
                if !Task.isCancelled { error = "全球搜索请求较多，请稍候再试，或直接输入经纬度。" }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = source == .apple ? "暂时无法搜索 Apple 地图。可切换到「全球地点」。"
                                              : "暂时无法连接全球搜索。可稍后重试，或直接输入经纬度。"
            }
            if !Task.isCancelled { searching = false }
        }
    }

    private func applePlaces(_ keyword: String, region: String = "") async throws -> [TravelPlace] {
        try Task.checkCancellation()
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = region.isEmpty ? keyword : "\(keyword) \(PlaceRegionSelector.label(region))"
        let response = try await MKLocalSearch(request: request).start()
        return response.mapItems.filter {
            region.isEmpty || $0.addressRepresentations?.regionCode?.uppercased() == region
        }.map(TravelPlace.init(mapItem:))
    }

    private func confirm(_ place: TravelPlace) {
        guard place.zoneID == nil, !unresolvedZone, let coordinate = place.coordinates else {
            selected(place)
            dismiss()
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
                selected(resolved)
                dismiss()
            } else {
                unresolvedZone = true
            }
        }
    }

    private func zoneIdentifier(at location: CLLocation) async -> String? {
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

    private func show(_ place: TravelPlace) {
        cancelZoneLookup()
        choice = place
        if let coordinate = place.coordinate {
            position = .region(MKCoordinateRegion(center: coordinate,
                                                  latitudinalMeters: 2_700, longitudinalMeters: 2_700))
        }
    }
}

private struct PlaceRegionSelector: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selection: String
    @State private var query = ""
    private static let regionLocale = Locale(identifier: "zh_Hans")
    private static let regions = Locale.Region.isoRegions.map(\.identifier).filter {
        $0.utf8.count == 2 && $0.utf8.allSatisfy { (65...90).contains($0) }
    }.sorted { label($0).localizedCompare(label($1)) == .orderedAscending }

    static func label(_ code: String) -> String {
        code.isEmpty ? "不限" : regionLocale.localizedString(forRegionCode: code) ?? code
    }

    var body: some View {
        List {
            if query.trimmed.isEmpty { row("") }
            ForEach(Self.regions.filter { code in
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
}

struct CoverEditor: View {
    @Binding var trip: Trip
    @State private var picked: PhotosPickerItem?
    @State private var importing = false
    @State private var error = false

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
            PhotosPicker(selection: $picked, matching: .images) {
                Label(importing ? "正在读取照片" : "从相册选封面", systemImage: "photo")
                    .font(.subheadline.weight(.semibold))
            }
            .disabled(importing)
            if error { Text("照片读取失败，请重新选择。").font(.caption).foregroundStyle(Palette.amber) }
        }
        .onChange(of: picked) { _, photo in
            guard let photo else { return }
            importing = true
            error = false
            Task {
                defer { importing = false; picked = nil }
                guard let data = try? await photo.loadTransferable(type: Data.self),
                      let image = ImportedPhoto.optimizedData(data, maximumSize: 1600, preserveDetail: false) else {
                    error = true
                    return
                }
                trip.coverImage = image
                trip.cover = nil
                trip.coverTheme = nil
            }
        }
    }
}

