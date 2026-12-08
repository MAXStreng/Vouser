import Foundation
import Observation
import Security
import SwiftUI

struct MapServiceKeys: Equatable, Sendable {
    var amapWeb = ""
    var amapSDK = ""
    var tomTom = ""
    var globalAmapWeb = ""
    var globalAmapSDK = ""
}

@MainActor
@Observable
final class MapProviderSettings {
    static let shared = MapProviderSettings()
    private static let service = "dev.vouser.travel.mapping"
    private static let privacyKey = "amapSDKPrivacyConsent"
    private static let sourcesKey = "mapSourceOptions"
    private(set) var keys = MapServiceKeys()
    private(set) var amapConsent = false
    private(set) var sources = MapSourceOptions()

    private init() {
        keys = MapServiceKeys(amapWeb: Self.read("amapWeb"), amapSDK: Self.read("amapSDK"),
                              tomTom: Self.read("tomTom"), globalAmapWeb: Self.read("globalAmapWeb"),
                              globalAmapSDK: Self.read("globalAmapSDK"))
        amapConsent = UserDefaults.standard.bool(forKey: Self.privacyKey)
        if let data = UserDefaults.standard.data(forKey: Self.sourcesKey),
           let saved = try? JSONDecoder().decode(MapSourceOptions.self, from: data) {
            sources = saved
        }
    }

    func save(_ new: MapServiceKeys, amapConsent: Bool) -> Bool {
        let values = MapServiceKeys(amapWeb: new.amapWeb.trimmed, amapSDK: new.amapSDK.trimmed,
                                    tomTom: new.tomTom.trimmed, globalAmapWeb: new.globalAmapWeb.trimmed,
                                    globalAmapSDK: new.globalAmapSDK.trimmed)
        let changes = [("amapWeb", keys.amapWeb, values.amapWeb),
                       ("amapSDK", keys.amapSDK, values.amapSDK), ("tomTom", keys.tomTom, values.tomTom),
                       ("globalAmapWeb", keys.globalAmapWeb, values.globalAmapWeb),
                       ("globalAmapSDK", keys.globalAmapSDK, values.globalAmapSDK)]
            .filter { $0.1 != $0.2 }
        var written: [(String, String)] = []
        for (account, old, value) in changes {
            guard Self.write(value, account: account) else {
                for (key, previous) in written.reversed() { _ = Self.write(previous, account: key) }
                return false
            }
            written.append((account, old))
        }
        keys = values
        self.amapConsent = amapConsent
        UserDefaults.standard.set(amapConsent, forKey: Self.privacyKey)
        return true
    }

    func setSource(_ option: WritableKeyPath<MapSourceOptions, Bool>, enabled: Bool) {
        var updated = sources
        updated[keyPath: option] = enabled
        guard let data = try? JSONEncoder().encode(updated) else { return }
        UserDefaults.standard.set(data, forKey: Self.sourcesKey)
        sources = updated
    }

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func read(_ account: String) -> String {
        var request = query(account)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let value = String(data: data, encoding: .utf8) else { return "" }
        return value
    }

    private static func write(_ value: String, account: String) -> Bool {
        let request = query(account)
        if value.isEmpty {
            let deleted = SecItemDelete(request as CFDictionary)
            return deleted == errSecSuccess || deleted == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let updated = SecItemUpdate(request as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        var item = request
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

struct MapProviderSettingsPage: View {
    var showsCancel = false
    @Environment(\.dismiss) private var dismiss
    @State private var settings = MapProviderSettings.shared

    var body: some View {
        Form {
            Section {
                Toggle(isOn: toggle(\.mainlandApple)) {
                    Label("Apple 地图", systemImage: "map")
                }
                sourceRow(.mainlandAmap, enabled: \.mainlandAmap)
            } header: {
                Text("中国大陆")
            } footer: {
                Text("默认使用 Apple 地图。开启并配置高德后，优先使用高德已配置的服务。")
            }
            Section {
                sourceRow(.tomTom, enabled: \.globalTomTom)
                sourceRow(.globalAmap, enabled: \.globalAmap)
            } header: {
                Text("全球")
            } footer: {
                Text("适用于中国大陆以外的地点。默认使用 TomTom，开启并配置 Amap 后优先使用 Amap 已配置的服务。")
            }
        }
        .scrollContentBackground(.hidden)
        .background { TravelBackground() }
        .navigationTitle("地图数据来源")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCancel {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }

    private func toggle(_ option: WritableKeyPath<MapSourceOptions, Bool>) -> Binding<Bool> {
        Binding(get: { settings.sources[keyPath: option] },
                set: { settings.setSource(option, enabled: $0) })
    }

    private func sourceRow(_ provider: MapCredentialProvider, enabled: WritableKeyPath<MapSourceOptions, Bool>) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle(isOn: toggle(enabled)) {
                Label(provider.title, systemImage: provider == .tomTom ? "globe" : "map")
            }
            HStack {
                Text(provider.isConfigured(with: settings.keys) ? "已填写 Key" : "待配置")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                Spacer()
                NavigationLink {
                    MapCredentialEditor(provider: provider)
                } label: {
                    Text("自定义").font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.glass)
                .accessibilityLabel("自定义\(provider.title)")
            }
        }
        .padding(.vertical, 4)
    }
}

private enum MapCredentialProvider {
    case mainlandAmap, tomTom, globalAmap

    var title: String {
        switch self {
        case .mainlandAmap: "高德地图"
        case .tomTom: "TomTom"
        case .globalAmap: "Amap"
        }
    }

    func isConfigured(with keys: MapServiceKeys) -> Bool {
        switch self {
        case .mainlandAmap: !keys.amapWeb.isEmpty || !keys.amapSDK.isEmpty
        case .tomTom: !keys.tomTom.isEmpty
        case .globalAmap: !keys.globalAmapWeb.isEmpty || !keys.globalAmapSDK.isEmpty
        }
    }
}

private struct MapCredentialEditor: View {
    let provider: MapCredentialProvider
    @Environment(\.dismiss) private var dismiss
    @State private var settings = MapProviderSettings.shared
    @State private var keys = MapServiceKeys()
    @State private var consent = false
    @State private var savingFailed = false

    var body: some View {
        Form {
            Section {
                switch provider {
                case .mainlandAmap:
                    SecureField("Web 服务 Key", text: $keys.amapWeb)
                    SecureField("iOS 地图 SDK Key", text: $keys.amapSDK)
                case .tomTom:
                    SecureField("TomTom API Key", text: $keys.tomTom)
                case .globalAmap:
                    SecureField("海外 Web 服务 Key", text: $keys.globalAmapWeb)
                    SecureField("世界地图 iOS SDK Key", text: $keys.globalAmapSDK)
                }
            } footer: {
                Text(credentialHelp)
            }
            if provider != .tomTom {
                Section {
                    if let privacy = URL(string: "https://lbs.amap.com/pages/privacy/") {
                        Link("高德开放平台隐私政策", destination: privacy)
                    }
                    Toggle("同意使用高德底图", isOn: $consent)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background { TravelBackground() }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .navigationTitle(provider.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", action: save)
            }
        }
        .onAppear {
            keys = settings.keys
            consent = settings.amapConsent
        }
        .alert("无法保存地图服务设置", isPresented: $savingFailed) {
            Button("好", role: .cancel) {}
        }
    }

    private func save() {
        var updated = settings.keys
        switch provider {
        case .mainlandAmap:
            updated.amapWeb = keys.amapWeb
            updated.amapSDK = keys.amapSDK
        case .tomTom:
            updated.tomTom = keys.tomTom
        case .globalAmap:
            updated.globalAmapWeb = keys.globalAmapWeb
            updated.globalAmapSDK = keys.globalAmapSDK
        }
        if settings.save(updated, amapConsent: provider == .tomTom ? settings.amapConsent : consent) { dismiss() }
        else { savingFailed = true }
    }

    private var credentialHelp: String {
        switch provider {
        case .mainlandAmap:
            "Web 服务 Key 用于搜索和路线，iOS SDK Key 用于高德底图。Key 保存在本机钥匙串。"
        case .tomTom:
            "Key 需启用搜索、路线和地图瓦片服务。Key 保存在本机钥匙串。"
        case .globalAmap:
            "搜索和路线使用已开通海外权限的 Web Key，底图使用已开通世界地图权限的 iOS SDK Key。Key 保存在本机钥匙串。"
        }
    }
}

actor CommercialMapServices {
    static let shared = CommercialMapServices()

    struct RoadRoute: Sendable {
        let points: [MainlandMapCoordinates.Point]
        let distance: Double
        let duration: Double
    }

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 18
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()

    func search(_ keyword: String, region: String, provider: GeographicMapProvider, keys: MapServiceKeys) async throws -> [TravelPlace] {
        if provider != .tomTom {
            let worldwide = provider == .amapGlobal
            let key = worldwide ? keys.globalAmapWeb : keys.amapWeb
            guard !key.isEmpty else { return [] }
            var params = [URLQueryItem(name: "key", value: key),
                          URLQueryItem(name: "keywords", value: String(keyword.prefix(80))),
                          URLQueryItem(name: "offset", value: "8"),
                          URLQueryItem(name: "extensions", value: "base")]
            if worldwide {
                params.append(URLQueryItem(name: "city", value: AMapWorldRegion.adcode(for: region)))
            }
            let host = worldwide ? "sg-restapi.opnavi.com" : "restapi.amap.com"
            let response: AMapSearch = try await request(host: host, path: "/v3/place/text", items: params)
            guard response.status == "1" else { throw URLError(.cannotParseResponse) }
            return (response.pois ?? []).compactMap { entry in
                guard let center = MainlandMapCoordinates.Point(amapText: entry.location ?? "") else { return nil }
                let point = worldwide ? center : MainlandMapCoordinates.toWGS(center)
                let adcode = entry.adcode?.value
                let country = worldwide ? AMapWorldRegion.region(for: adcode) : "CN"
                let place = TravelPlace(name: entry.name, address: entry.address?.value ?? "",
                                        latitude: point.latitude, longitude: point.longitude, countryCode: country)
                if worldwide {
                    guard GeographicMapProvider.place(place) != .amap,
                          region.isEmpty || country == nil || country == region else { return nil }
                }
                var sourced = place
                sourced.source = worldwide ? .amapGlobal : .amap
                return sourced
            }
        }

        guard !keys.tomTom.isEmpty else { return [] }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        guard let encoded = keyword.addingPercentEncoding(withAllowedCharacters: allowed) else { return [] }
        var params = [URLQueryItem(name: "key", value: keys.tomTom),
                      URLQueryItem(name: "limit", value: "8"),
                      URLQueryItem(name: "language", value: "zh-CN")]
        if !region.isEmpty { params.append(URLQueryItem(name: "countrySet", value: region)) }
        let response: TomTomSearch = try await request(host: "api.tomtom.com", path: "/search/2/search/\(encoded).json",
                                                       items: params, encodedPath: true)
        return response.results.compactMap { item in
            let country = item.address?.countryCode?.uppercased()
            guard country != "CN", country != "CHN", item.position.point.valid else { return nil }
            let address = item.address?.freeformAddress ?? ""
            return TravelPlace(name: item.poi?.name ?? item.address?.municipality ?? address,
                               address: address, latitude: item.position.lat, longitude: item.position.lon,
                               source: .tomTom, countryCode: country)
        }
    }

    func route(from: TravelPlace, to: TravelPlace, walking: Bool, provider: GeographicMapProvider,
               keys: MapServiceKeys) async throws -> RoadRoute? {
        guard let from = from.coordinates, let to = to.coordinates else { return nil }
        let a = MainlandMapCoordinates.Point(latitude: from.latitude, longitude: from.longitude)
        let b = MainlandMapCoordinates.Point(latitude: to.latitude, longitude: to.longitude)

        if provider != .tomTom {
            let worldwide = provider == .amapGlobal
            let key = worldwide ? keys.globalAmapWeb : keys.amapWeb
            guard !key.isEmpty else { return nil }
            let origin = worldwide ? a : MainlandMapCoordinates.toGCJ(a)
            let destination = worldwide ? b : MainlandMapCoordinates.toGCJ(b)
            let params = [URLQueryItem(name: "key", value: key),
                          URLQueryItem(name: "origin", value: origin.amapText),
                          URLQueryItem(name: "destination", value: destination.amapText),
                          worldwide ? URLQueryItem(name: "extensions", value: "all")
                                    : URLQueryItem(name: "show_fields", value: "cost,polyline")]
            let routePath = walking ? "/direction/walking" : "/direction/driving"
            let host = worldwide ? "sg-restapi.opnavi.com" : "restapi.amap.com"
            let response: AMapRoute = try await request(host: host,
                path: (worldwide ? "/v3" : "/v5") + routePath, items: params)
            guard response.status == "1", let path = response.route?.paths.first,
                  let distance = Double(path.distance),
                  let duration = Double(path.cost?.duration ?? path.duration ?? "") else { return nil }
            let points: [MainlandMapCoordinates.Point] = path.steps.flatMap { step in
                (step.polyline ?? "").split(separator: ";").compactMap {
                    guard let point = MainlandMapCoordinates.Point(amapText: String($0)) else { return nil }
                    return worldwide ? point : MainlandMapCoordinates.toWGS(point)
                }
            }
            return validated(points: points, distance: distance, duration: duration)
        }

        guard !keys.tomTom.isEmpty else { return nil }
        let params = [URLQueryItem(name: "key", value: keys.tomTom),
                      URLQueryItem(name: "travelMode", value: walking ? "pedestrian" : "car"),
                      URLQueryItem(name: "routeType", value: "fastest"),
                      URLQueryItem(name: "traffic", value: "false")]
        let response: TomTomRoutes = try await request(host: "api.tomtom.com",
            path: "/routing/1/calculateRoute/\(a.tomTomText):\(b.tomTomText)/json", items: params)
        guard let route = response.routes.first else { return nil }
        return validated(points: route.legs.flatMap(\.points).map {
            MainlandMapCoordinates.Point(latitude: $0.latitude, longitude: $0.longitude)
        }, distance: route.summary.lengthInMeters, duration: route.summary.travelTimeInSeconds)
    }

    private func validated(points: [MainlandMapCoordinates.Point], distance: Double, duration: Double) -> RoadRoute? {
        guard points.count >= 2, points.allSatisfy(\.valid), distance.isFinite, duration.isFinite,
              distance > 0, duration > 0, duration < 31_536_000 else { return nil }
        return RoadRoute(points: points, distance: distance, duration: duration)
    }

    private func request<T: Decodable>(host: String, path: String, items: [URLQueryItem],
                                       encodedPath: Bool = false) async throws -> T {
        var address = URLComponents()
        address.scheme = "https"
        address.host = host
        if encodedPath { address.percentEncodedPath = path } else { address.path = path }
        address.queryItems = items
        guard let url = address.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private struct AMapSearch: Decodable {
        let status: String
        let pois: [POI]?

        struct POI: Decodable {
            let name: String
            let location: String?
            let address: AMapText?
            let adcode: AMapText?
        }
    }

    private struct AMapText: Decodable {
        let value: String
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            value = (try? container.decode(String.self)) ?? ""
        }
    }

    private struct AMapRoute: Decodable {
        let status: String
        let route: Options?

        struct Options: Decodable { let paths: [Path] }
        struct Path: Decodable {
            let distance: String
            let cost: Cost?
            let duration: String?
            let steps: [Step]
        }
        struct Cost: Decodable { let duration: String? }
        struct Step: Decodable { let polyline: String? }
    }

    private struct TomTomSearch: Decodable {
        let results: [Place]

        struct Place: Decodable {
            let position: Position
            let address: Address?
            let poi: POI?
        }
        struct Position: Decodable {
            let lat: Double
            let lon: Double
            var point: MainlandMapCoordinates.Point { .init(latitude: lat, longitude: lon) }
        }
        struct Address: Decodable {
            let countryCode: String?
            let municipality: String?
            let freeformAddress: String?
        }
        struct POI: Decodable { let name: String? }
    }

    private struct TomTomRoutes: Decodable {
        let routes: [Route]

        struct Route: Decodable {
            let summary: Summary
            let legs: [Leg]
        }
        struct Summary: Decodable {
            let lengthInMeters: Double
            let travelTimeInSeconds: Double
        }
        struct Leg: Decodable { let points: [Point] }
        struct Point: Decodable {
            let latitude: Double
            let longitude: Double
        }
    }
}

private enum AMapWorldRegion {
    // First three digits of the country-level codes in AMap's World Maps adcode table.
    private static let countryPrefixes: [String: String] = [
        "AD": "020", "AE": "784", "AF": "004", "AG": "028", "AI": "660", "AL": "008",
        "AM": "051", "AO": "024", "AR": "032", "AS": "016", "AT": "040", "AU": "036",
        "AW": "533", "AZ": "031", "BA": "070", "BB": "052", "BD": "050", "BE": "056",
        "BF": "854", "BG": "100", "BH": "048", "BI": "108", "BJ": "204", "BL": "652",
        "BM": "060", "BN": "096", "BO": "068", "BQ": "535", "BR": "076", "BS": "044",
        "BT": "064", "BW": "072", "BY": "112", "BZ": "084", "CA": "124", "CC": "166",
        "CD": "180", "CF": "140", "CG": "178", "CH": "756", "CI": "384", "CK": "184",
        "CL": "152", "CM": "120", "CO": "170", "CR": "188", "CU": "192", "CV": "132",
        "CW": "531", "CX": "162", "CY": "196", "CZ": "203", "DE": "276", "DJ": "262",
        "DK": "208", "DM": "212", "DO": "214", "DZ": "012", "EC": "218", "EE": "233",
        "EG": "818", "EH": "732", "ER": "232", "ES": "724", "ET": "231", "FI": "246",
        "FJ": "242", "FK": "238", "FM": "583", "FO": "234", "FR": "250", "GA": "266",
        "GB": "826", "GD": "308", "GE": "268", "GF": "254", "GH": "288", "GI": "292",
        "GL": "304", "GM": "270", "GN": "324", "GP": "312", "GQ": "226", "GR": "300",
        "GS": "239", "GT": "320", "GU": "316", "GW": "624", "GY": "328", "HN": "340",
        "HR": "191", "HT": "332", "HU": "348", "ID": "360", "IE": "372", "IL": "376",
        "IM": "833", "IN": "356", "IO": "086", "IQ": "368", "IR": "364", "IS": "352",
        "IT": "380", "JM": "388", "JO": "400", "JP": "392", "KE": "404", "KG": "417",
        "KH": "116", "KI": "296", "KM": "174", "KN": "659", "KP": "408", "KR": "410",
        "KW": "414", "KY": "136", "KZ": "398", "LA": "418", "LB": "422", "LC": "662",
        "LI": "438", "LK": "144", "LR": "430", "LS": "426", "LT": "440", "LU": "442",
        "LV": "428", "LY": "434", "MA": "504", "MC": "492", "MD": "498", "ME": "499",
        "MF": "663", "MG": "450", "MH": "584", "MK": "807", "ML": "466", "MM": "104",
        "MN": "496", "MP": "580", "MQ": "474", "MR": "478", "MS": "500", "MT": "470",
        "MU": "480", "MV": "462", "MW": "454", "MX": "484", "MY": "458", "MZ": "508",
        "NA": "516", "NC": "540", "NE": "562", "NF": "574", "NG": "566", "NI": "558",
        "NL": "528", "NO": "578", "NP": "524", "NR": "520", "NU": "570", "NZ": "554",
        "OM": "512", "PA": "591", "PE": "604", "PF": "258", "PG": "598", "PH": "608",
        "PK": "586", "PL": "616", "PM": "666", "PN": "612", "PR": "630", "PT": "620",
        "PW": "585", "PY": "600", "QA": "634", "RE": "638", "RO": "642", "RS": "688",
        "RU": "643", "RW": "646", "SA": "682", "SB": "090", "SC": "690", "SD": "729",
        "SE": "752", "SG": "702", "SH": "654", "SI": "705", "SJ": "744", "SK": "703",
        "SL": "694", "SM": "674", "SN": "686", "SO": "706", "SR": "740", "SS": "728",
        "ST": "678", "SV": "222", "SX": "534", "SY": "760", "SZ": "748", "TC": "796",
        "TD": "148", "TG": "768", "TH": "764", "TJ": "762", "TK": "772", "TL": "626",
        "TM": "795", "TN": "788", "TO": "776", "TR": "792", "TT": "780", "TV": "798",
        "TZ": "834", "UA": "804", "UG": "800", "US": "840", "UY": "858", "UZ": "860",
        "VA": "336", "VC": "670", "VE": "862", "VG": "092", "VI": "850", "VN": "704",
        "VU": "548", "WF": "876", "WS": "882", "YE": "887", "YT": "175", "ZA": "710",
        "ZM": "894", "ZW": "716"
    ]
    private static let regions = Dictionary(uniqueKeysWithValues: countryPrefixes.map { ($0.value, $0.key) })

    static func adcode(for region: String) -> String {
        countryPrefixes[region].map { $0 + "000000" } ?? "000000000"
    }

    static func region(for adcode: String?) -> String? {
        adcode.flatMap { regions[String($0.prefix(3))] }
    }
}
