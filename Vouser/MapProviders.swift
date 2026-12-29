import Foundation
import Observation
import Security
import SwiftUI

struct MapServiceKeys: Hashable, Sendable {
    var amapWeb = ""
    var amapSDK = ""
    var tomTom = ""
    var globalAmapWeb = ""
    var globalAmapSDK = ""
    var hereTransit = ""
}

/// Server-side proxy routing for Vouser Pro built-in map configuration.
/// Real third-party API keys are stored strictly on the Vouser backend server and never shipped in the iOS binary.
enum VouserMapProxy {
    static let sentinel = "__VOUSER_SERVER_PROXY__"

    static func isProxyKey(_ value: String) -> Bool {
        value == sentinel
    }

    static func buildRequest(host: String, path: String, items: [URLQueryItem],
                             encodedPath: Bool = false, token: String) -> URLRequest? {
        let usesProxy = items.contains { $0.value == sentinel }
        var address = URLComponents()
        if usesProxy {
            let prefix: String
            switch host {
            case "restapi.amap.com", "sg-restapi.opnavi.com":
                prefix = "/api/v1/maps/amap"
            case "api.tomtom.com":
                prefix = "/api/v1/maps/tomtom"
            case "transit.router.hereapi.com":
                prefix = "/api/v1/maps/here"
            default:
                return nil
            }
            address.scheme = VouserServerConfig.baseURL.scheme
            address.host = VouserServerConfig.baseURL.host
            address.port = VouserServerConfig.baseURL.port
            let root = VouserServerConfig.baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let servicePath = root.isEmpty ? prefix : "/" + root + prefix
            if encodedPath {
                address.percentEncodedPath = servicePath + path
            } else {
                address.path = servicePath + path
            }
            address.queryItems = items.filter { $0.value != sentinel }
        } else {
            address.scheme = "https"
            address.host = host
            if encodedPath {
                address.percentEncodedPath = path
            } else {
                address.path = path
            }
            address.queryItems = items
        }

        guard let url = address.url else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if usesProxy {
            req.setValue(String(VouserServerConfig.currentBuild), forHTTPHeaderField: "X-Vouser-Build")
            req.setValue(VouserServerConfig.currentVersion, forHTTPHeaderField: "X-Vouser-Version")
            if !token.isEmpty {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
        }
        return req
    }
}

extension MapServiceKeys {
    func resolvedHereTransit(useVouserConfig: Bool) -> String {
        let custom = hereTransit.trimmed
        if !custom.isEmpty { return custom }
        return useVouserConfig ? VouserMapProxy.sentinel : ""
    }

    func applying(_ source: MapCommercialSource) -> MapServiceKeys {
        guard source.usesVouserKeys else { return self }
        var keys = self
        switch source.provider {
        case .amap:
            keys.amapWeb = VouserMapProxy.sentinel
        case .amapGlobal:
            keys.globalAmapWeb = VouserMapProxy.sentinel
        case .tomTom:
            keys.tomTom = VouserMapProxy.sentinel
        }
        return keys
    }
}

@MainActor
@Observable
final class MapProviderSettings {
    static let shared = MapProviderSettings()
    private static let service = "com.albertmc.vouser.mapping"
    private static let privacyKey = "amapSDKPrivacyConsent"
    private static let sourcesKey = "mapSourceOptions"
    private(set) var keys = MapServiceKeys()
    private(set) var amapConsent = false
    private(set) var sources = MapSourceOptions()

    private init() {
        keys = MapServiceKeys(amapWeb: Self.read("amapWeb"), amapSDK: Self.read("amapSDK"),
                              tomTom: Self.read("tomTom"), globalAmapWeb: Self.read("globalAmapWeb"),
                              globalAmapSDK: Self.read("globalAmapSDK"), hereTransit: Self.read("hereTransit"))
        amapConsent = UserDefaults.standard.bool(forKey: Self.privacyKey)
        if let data = UserDefaults.standard.data(forKey: Self.sourcesKey),
           let saved = try? JSONDecoder().decode(MapSourceOptions.self, from: data) {
            sources = saved
        }
    }

    func save(_ new: MapServiceKeys, amapConsent: Bool) -> Bool {
        let values = MapServiceKeys(amapWeb: new.amapWeb.trimmed, amapSDK: new.amapSDK.trimmed,
                                    tomTom: new.tomTom.trimmed, globalAmapWeb: new.globalAmapWeb.trimmed,
                                    globalAmapSDK: new.globalAmapSDK.trimmed, hereTransit: new.hereTransit.trimmed)
        let changes = [("amapWeb", keys.amapWeb, values.amapWeb),
                       ("amapSDK", keys.amapSDK, values.amapSDK), ("tomTom", keys.tomTom, values.tomTom),
                       ("globalAmapWeb", keys.globalAmapWeb, values.globalAmapWeb),
                       ("globalAmapSDK", keys.globalAmapSDK, values.globalAmapSDK),
                       ("hereTransit", keys.hereTransit, values.hereTransit)]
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
        setAmapConsent(amapConsent)
        return true
    }

    func setAmapConsent(_ consent: Bool) {
        guard amapConsent != consent else { return }
        amapConsent = consent
        UserDefaults.standard.set(consent, forKey: Self.privacyKey)
        DeveloperLog.shared.record("隐私", consent ? "已允许高德底图" : "已撤回高德底图授权")
    }

    var effectiveSources: MapSourceOptions {
        VouserAccountStore.shared.isMember ? sources : sources.strippingVouserOnly()
    }

    func enforceAppleOnlyForNonMember() {
        guard !VouserAccountStore.shared.isMember else { return }
        let stripped = sources.strippingVouserOnly()
        if sources != stripped {
            sources = stripped
            if let data = try? JSONEncoder().encode(sources) {
                UserDefaults.standard.set(data, forKey: Self.sourcesKey)
            }
        }
    }

    func applyVouserProDefaults() {
        let proDefaults = MapSourceOptions.vouserProAll
        sources = proDefaults
        if let data = try? JSONEncoder().encode(proDefaults) {
            UserDefaults.standard.set(data, forKey: Self.sourcesKey)
        }
        DeveloperLog.shared.record("地图", "开通会员后已默认切换全部地图数据源为 Vouser 配置")
    }

    func setSource(_ option: WritableKeyPath<MapSourceOptions, Bool>, enabled: Bool) {
        if option == \.vouserMainlandRoute || option == \.vouserGlobalRoute {
            UserDefaults.standard.set(!enabled, forKey: "vouserMapUserDisabled")
        }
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
                NavigationLink {
                    MapRegionSettingsPage(region: .mainland)
                } label: {
                    regionRow(.mainland)
                }
                NavigationLink {
                    MapRegionSettingsPage(region: .global)
                } label: {
                    regionRow(.global)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .listSectionSpacing(18)
        .background { TravelBackground() }
        .navigationTitle("地图数据来源")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCancel {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }

    private func regionRow(_ region: MapRegion) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(region.title).font(.body.weight(.semibold))
            Text(regionSummary(region))
                .font(.caption)
                .foregroundStyle(Palette.muted)
        }
    }

    private func regionSummary(_ region: MapRegion) -> String {
        let map = MapSourceCatalog.enabledNames(region: region, capability: .baseMap, sources: settings.effectiveSources)
        let route = MapSourceCatalog.enabledNames(region: region, capability: .route, sources: settings.effectiveSources)
        let mapText = map.isEmpty ? L("Apple 地图", "Apple Maps") : map.joined(separator: L("、", ", "))
        let routeText = route.isEmpty ? L("Apple 地图", "Apple Maps") : route.joined(separator: L("、", ", "))
        return L("底图：\(mapText) · 路线：\(routeText)", "Map: \(mapText) · Route: \(routeText)")
    }
}

enum MapRegion: String, CaseIterable, Hashable, Sendable {
    case mainland, global

    var title: String {
        switch self {
        case .mainland: L("中国大陆", "Mainland China")
        case .global: L("全球", "Global")
        }
    }
}

private struct MapRegionSettingsPage: View {
    let region: MapRegion
    @State private var settings = MapProviderSettings.shared

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    MapCapabilitySettingsPage(region: region, capability: .baseMap)
                } label: {
                    capabilityRow(.baseMap)
                }
                NavigationLink {
                    MapCapabilitySettingsPage(region: region, capability: .route)
                } label: {
                    capabilityRow(.route)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .listSectionSpacing(18)
        .background { TravelBackground() }
        .navigationTitle(region.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func capabilityRow(_ capability: MapCapability) -> some View {
        let names = MapSourceCatalog.enabledNames(region: region, capability: capability, sources: settings.effectiveSources)
        let summary = names.isEmpty ? L("Apple 地图", "Apple Maps") : names.joined(separator: L("、", ", "))
        return VStack(alignment: .leading, spacing: 4) {
            Label(capability.title, systemImage: capability.icon)
            Text(summary)
                .font(.caption)
                .foregroundStyle(Palette.muted)
        }
    }
}

private enum MapSourceKind: Equatable {
    case apple
    case vouser
    case custom(MapCredentialProvider)
}

private struct MapSourceOption: Identifiable {
    let id: String
    let title: String
    let kind: MapSourceKind
    let enabled: WritableKeyPath<MapSourceOptions, Bool>
}

enum MapSourceCatalog {
    fileprivate static func options(region: MapRegion, capability: MapCapability) -> [MapSourceOption] {
        switch (region, capability) {
        case (.mainland, .baseMap):
            [MapSourceOption(id: "vouserMainlandMap", title: "Vouser 配置", kind: .vouser, enabled: \.vouserMainlandMap),
             MapSourceOption(id: "mainlandAppleMap", title: "Apple 地图", kind: .apple, enabled: \.mainlandAppleMap),
             MapSourceOption(id: "mainlandAmapMap", title: "高德地图", kind: .custom(.mainlandAmap), enabled: \.mainlandAmapMap)]
        case (.mainland, .route):
            [MapSourceOption(id: "vouserMainlandRoute", title: "Vouser 配置", kind: .vouser, enabled: \.vouserMainlandRoute),
             MapSourceOption(id: "mainlandAppleRoute", title: "Apple 地图", kind: .apple, enabled: \.mainlandAppleRoute),
             MapSourceOption(id: "mainlandAmapRoute", title: "高德地图", kind: .custom(.mainlandAmap), enabled: \.mainlandAmapRoute)]
        case (.global, .baseMap):
            [MapSourceOption(id: "vouserGlobalMap", title: "Vouser 配置", kind: .vouser, enabled: \.vouserGlobalMap),
             MapSourceOption(id: "globalTomTomMap", title: "TomTom", kind: .custom(.tomTom), enabled: \.globalTomTomMap),
             MapSourceOption(id: "globalAmapMap", title: "Amap", kind: .custom(.globalAmap), enabled: \.globalAmapMap),
             MapSourceOption(id: "globalAppleMap", title: "Apple 地图", kind: .apple, enabled: \.globalAppleMap)]
        case (.global, .route):
            [MapSourceOption(id: "vouserGlobalRoute", title: "Vouser 配置", kind: .vouser, enabled: \.vouserGlobalRoute),
             MapSourceOption(id: "globalTomTomRoute", title: "TomTom", kind: .custom(.tomTom), enabled: \.globalTomTomRoute),
             MapSourceOption(id: "globalAmapRoute", title: "Amap", kind: .custom(.globalAmap), enabled: \.globalAmapRoute),
             MapSourceOption(id: "globalAppleRoute", title: "Apple 地图", kind: .apple, enabled: \.globalAppleRoute)]
        }
    }

    static func enabledNames(region: MapRegion, capability: MapCapability,
                             sources: MapSourceOptions) -> [String] {
        options(region: region, capability: capability)
            .filter { sources[keyPath: $0.enabled] }
            .map(\.title)
    }
}

private struct MapCapabilitySettingsPage: View {
    private enum Route: Hashable {
        case credentials(MapCredentialProvider)
        case report(MapCredentialProvider)
    }

    let region: MapRegion
    let capability: MapCapability

    @State private var settings = MapProviderSettings.shared
    @State private var availability = MapAvailabilityStore.shared
    @State private var account = VouserAccountStore.shared
    @State private var route: Route?

    private var options: [MapSourceOption] {
        MapSourceCatalog.options(region: region, capability: capability)
    }

    var body: some View {
        Form {
            Section {
                ForEach(options) { option in
                    optionRow(option)
                }
            } header: {
                Label("\(region.title) · \(capability.title)", systemImage: capability.icon)
            }
            if capability == .baseMap && amapSelected {
                Section {
                    AmapPrivacyRows()
                } header: {
                    Text("高德隐私授权")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .listSectionSpacing(18)
        .background { TravelBackground() }
        .navigationDestination(item: $route) { route in
            switch route {
            case .credentials(let provider):
                MapCredentialEditor(provider: provider, capability: capability)
            case .report(let provider):
                MapAvailabilityDetailPage(provider: provider, capability: capability)
            }
        }
        .navigationTitle(capability.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { autoRunEnabledChecks() }
    }

    private var capabilityCopy: String {
        switch (region, capability) {
        case (.mainland, .baseMap):
            L("底图方案决定了地图绘制样式。\n默认启用 Vouser 配置，底层使用 Apple 地图绘制，无需额外配置。\n也可手动开启高德地图作为绘制方；届时高德地图优先，Apple 地图用于回退。",
              "Map engine controls tile rendering.\nDefault Vouser config renders via Apple Maps with no setup required. You can also enable Amap (prioritized with Apple Maps fallback).")
        case (.mainland, .route):
            L("路线测算用于测算大致路程与时间。\n默认启用 Vouser 配置：地点搜索优先 Apple 地图，不可用时回退内置高德；路线由内置高德测算。\n也可手动开启 Apple 地图与 OSRM，或使用自己的高德 Key；商业服务不可用时会自动回退。",
              "Routing estimates distance and ETA.\nDefault uses Apple Maps search (with built-in Amap fallback) and Amap routing. You can enable Apple Maps + OSRM or supply your own key.")
        case (.global, .baseMap):
            L("底图方案决定了地图绘制样式。\n默认启用 Vouser 配置，底层使用 Apple 地图绘制，无需额外配置。\n也可手动开启 TomTom 或 Amap 作为绘制方；Amap 优先，TomTom 作为回退。",
              "Map engine controls tile rendering.\nDefault renders via Apple Maps. You can also enable TomTom or Amap.")
        case (.global, .route):
            L("路线测算用于测算大致路程与时间。\n默认启用 Vouser 配置：地点搜索优先 Apple 地图，不可用时回退内置 TomTom；驾车与步行由内置 TomTom 测算，公共交通由内置 HERE 公交测算（无需填写密钥）。\n也可手动开启 Amap，或填写个人 TomTom / HERE 密钥；商业服务不可用时会回退到 Apple 地图与 OSRM。",
              "Routing estimates distance and ETA.\nDefault Vouser config uses Apple Maps search (with built-in TomTom fallback), TomTom for driving/walking, and built-in HERE Transit for public transit (no key required). You can also enable Amap or enter your own TomTom / HERE keys, with Apple/OSRM fallback when unavailable.")
        }
    }

    private var amapSelected: Bool {
        switch region {
        case .mainland:
            settings.sources.mainlandAmapMap
        case .global:
            settings.sources.globalAmapMap
        }
    }

    private func optionRow(_ option: MapSourceOption) -> some View {
        let requiresMember = option.kind == .vouser && !account.isMember
        return VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: binding(option)) {
                HStack(spacing: 6) {
                    if option.kind == .apple && isOnlyEnabled(option) {
                        Image(systemName: "lock.fill")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    }
                    Label(option.title, systemImage: capability.icon)
                    if requiresMember {
                        Text("Pro")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Palette.amber)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Palette.amber.opacity(0.14), in: .capsule)
                    }
                }
            }
            .disabled(option.kind == .apple && isOnlyEnabled(option))
            if settings.effectiveSources[keyPath: option.enabled] {
                if case .custom(let provider) = option.kind {
                    VStack(alignment: .leading, spacing: 10) {
                        Button {
                            route = .credentials(provider)
                        } label: {
                            Label("自定义", systemImage: "slider.horizontal.3")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .capsule)
                        .padding(.top, 2)
                        Text(capability == .baseMap ? provider.mapKeyStatus(with: settings.keys)
                                                   : provider.routeKeyStatus(with: settings.keys))
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                            .padding(.horizontal, 2)
                        availabilityStatus(provider)
                            .padding(.top, 2)
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func binding(_ option: MapSourceOption) -> Binding<Bool> {
        Binding(
            get: { settings.effectiveSources[keyPath: option.enabled] },
            set: { isOn in
                if option.kind == .vouser && !account.isMember {
                    account.presentMembershipGate(L("Vouser 配置为会员专属功能，升级 Vouser Pro 即可使用。",
                                                    "Vouser Config requires Vouser Pro."))
                    return
                }
                if !isOn && enabledCount(excluding: option) == 0 {
                    if option.kind != .apple, let apple = options.first(where: { $0.kind == .apple }) {
                        settings.setSource(apple.enabled, enabled: true)
                        settings.setSource(option.enabled, enabled: false)
                    }
                    return
                }
                settings.setSource(option.enabled, enabled: isOn)
                if isOn, case let .custom(provider) = option.kind {
                    autoRun(provider)
                }
            }
        )
    }

    private func enabledCount(excluding option: MapSourceOption) -> Int {
        options.filter { $0.id != option.id && settings.effectiveSources[keyPath: $0.enabled] }.count
    }

    private func isOnlyEnabled(_ option: MapSourceOption) -> Bool {
        settings.effectiveSources[keyPath: option.enabled] && enabledCount(excluding: option) == 0
    }

    @ViewBuilder
    private func availabilityStatus(_ provider: MapCredentialProvider) -> some View {
        let key = provider.checkKey(capability)
        if availability.running.contains(key) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("正在验证可用性…")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            }
        } else if let report = availability.reports[key] {
            Button {
                route = .report(provider)
            } label: {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: report.success ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    Text(report.success ? "可用性验证已通过" : "验证未通过 · 查看详情")
                        .multilineTextAlignment(.leading)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(report.success ? Palette.success : Palette.danger)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 14))
        }
    }

    private func autoRun(_ provider: MapCredentialProvider) {
        guard !provider.key(for: capability, in: settings.keys).isEmpty else { return }
        guard availability.reports[provider.checkKey(capability)] == nil else { return }
        startCheck(provider)
    }

    private func autoRunEnabledChecks() {
        for option in options {
            if case let .custom(provider) = option.kind, settings.sources[keyPath: option.enabled] {
                autoRun(provider)
            }
        }
    }

    private func startCheck(_ provider: MapCredentialProvider) {
        let key = provider.checkKey(capability)
        guard !availability.running.contains(key) else { return }
        availability.begin(provider, capability)
        let keys = settings.keys
        let consent = settings.amapConsent
        Task {
            let report = await MapAvailabilityTester.shared.test(provider: provider, capability: capability,
                                                                 keys: keys, consent: consent)
            await MainActor.run { availability.finish(report) }
        }
    }
}


enum MapCapability: String, Codable, Hashable, Sendable {
    case baseMap, route

    var title: String {
        switch self {
        case .baseMap: L("底图", "Base Map")
        case .route: L("路线测算", "Routing")
        }
    }

    var icon: String {
        switch self {
        case .baseMap: "map.fill"
        case .route: "car.fill"
        }
    }
}

enum MapCredentialProvider: String, Codable, Hashable, Sendable {
    case mainlandAmap, tomTom, globalAmap

    static let all: [MapCredentialProvider] = [.mainlandAmap, .tomTom, .globalAmap]

    var title: String {
        switch self {
        case .mainlandAmap: L("高德地图", "Amap")
        case .tomTom: "TomTom"
        case .globalAmap: "Amap"
        }
    }

    func icon(for capability: MapCapability) -> String {
        switch capability {
        case .baseMap: "map.fill"
        case .route: "car.fill"
        }
    }

    func mapKeyStatus(with keys: MapServiceKeys) -> String {
        switch self {
        case .mainlandAmap:
            keys.amapSDK.isEmpty ? L("底图 Key 待配置", "Map Key Needed") : L("底图 Key 已配置", "Map Key Configured")
        case .tomTom:
            keys.tomTom.isEmpty ? L("底图 Key 待配置", "Map Key Needed") : L("底图 Key 已配置", "Map Key Configured")
        case .globalAmap:
            keys.globalAmapSDK.isEmpty ? L("世界地图 SDK Key 待配置", "Global SDK Key Needed") : L("世界地图 SDK Key 已配置", "Global SDK Key Configured")
        }
    }

    func routeKeyStatus(with keys: MapServiceKeys) -> String {
        switch self {
        case .mainlandAmap:
            keys.amapWeb.isEmpty ? L("Web 服务 Key 待配置", "Web Key Needed") : L("Web 服务 Key 已配置", "Web Key Configured")
        case .tomTom:
            keys.tomTom.isEmpty ? L("API Key 待配置", "API Key Needed") : L("API Key 已配置", "API Key Configured")
        case .globalAmap:
            keys.globalAmapWeb.isEmpty ? L("海外 Web 服务 Key 待配置", "Global Web Key Needed") : L("海外 Web 服务 Key 已配置", "Global Web Key Configured")
        }
    }

    func key(for capability: MapCapability, in keys: MapServiceKeys) -> String {
        switch (self, capability) {
        case (.mainlandAmap, .baseMap): keys.amapSDK
        case (.mainlandAmap, .route): keys.amapWeb
        case (.globalAmap, .baseMap): keys.globalAmapSDK
        case (.globalAmap, .route): keys.globalAmapWeb
        case (.tomTom, _): keys.tomTom
        }
    }

    func checkKey(_ capability: MapCapability) -> String {
        "\(rawValue).\(capability.rawValue)"
    }
}

extension GeographicMapProvider {
    var credentialProvider: MapCredentialProvider {
        switch self {
        case .amap: .mainlandAmap
        case .amapGlobal: .globalAmap
        case .tomTom: .tomTom
        }
    }
}

private struct MapCredentialEditor: View {
    let provider: MapCredentialProvider
    let capability: MapCapability
    @Environment(\.dismiss) private var dismiss
    @State private var settings = MapProviderSettings.shared
    @State private var keys = MapServiceKeys()
    @State private var consent = false
    @State private var savingFailed = false

    var body: some View {
        Form {
            Section {
                switch (provider, capability) {
                case (.mainlandAmap, .baseMap):
                    FormInputField(title: "iOS SDK Key · 底图", text: $keys.amapSDK, isSecure: true, autocapitalization: .never, disableAutocorrection: true)
                case (.mainlandAmap, .route):
                    FormInputField(title: "Web 服务 Key · 路线与搜索", text: $keys.amapWeb, isSecure: true, autocapitalization: .never, disableAutocorrection: true)
                case (.globalAmap, .baseMap):
                    FormInputField(title: "世界地图 SDK Key · 底图", text: $keys.globalAmapSDK, isSecure: true, autocapitalization: .never, disableAutocorrection: true)
                case (.globalAmap, .route):
                    FormInputField(title: "海外 Web 服务 Key · 路线与搜索", text: $keys.globalAmapWeb, isSecure: true, autocapitalization: .never, disableAutocorrection: true)
                case (.tomTom, .baseMap), (.tomTom, .route):
                    FormInputField(title: "API Key · \(capability.title)", text: $keys.tomTom, isSecure: true, autocapitalization: .never, disableAutocorrection: true)
                }
            } header: {
                Label(capability.title, systemImage: provider.icon(for: capability))
            }
            if provider != .tomTom && capability == .baseMap {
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
        .navigationTitle("\(provider.title) · \(capability.title)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存并验证", action: save)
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
        switch (provider, capability) {
        case (.mainlandAmap, .baseMap): updated.amapSDK = keys.amapSDK
        case (.mainlandAmap, .route): updated.amapWeb = keys.amapWeb
        case (.globalAmap, .baseMap): updated.globalAmapSDK = keys.globalAmapSDK
        case (.globalAmap, .route): updated.globalAmapWeb = keys.globalAmapWeb
        case (.tomTom, .baseMap), (.tomTom, .route): updated.tomTom = keys.tomTom
        }
        let consentValue = provider != .tomTom && capability == .baseMap ? consent : settings.amapConsent
        guard settings.save(updated, amapConsent: consentValue) else {
            savingFailed = true
            return
        }
        MapAvailabilityStore.shared.begin(provider, capability)
        let savedKeys = settings.keys
        let savedConsent = settings.amapConsent
        Task {
            let report = await MapAvailabilityTester.shared.test(provider: provider, capability: capability,
                                                                 keys: savedKeys, consent: savedConsent)
            await MainActor.run { MapAvailabilityStore.shared.finish(report) }
        }
        dismiss()
    }

    private var credentialHelp: String {
        switch (provider, capability) {
        case (.mainlandAmap, .baseMap):
            "底图使用 iOS SDK Key，并需要同意高德隐私政策。Key 保存在本机钥匙串。"
        case (.mainlandAmap, .route):
            "路线与搜索使用 Web 服务 Key，和底图 Key 互相独立。Key 保存在本机钥匙串。"
        case (.globalAmap, .baseMap):
            "底图使用已开通世界地图权限的 iOS SDK Key，并需要同意高德隐私政策。Key 保存在本机钥匙串。"
        case (.globalAmap, .route):
            "路线与搜索使用已开通海外权限的 Web 服务 Key，和底图 Key 互相独立。Key 保存在本机钥匙串。"
        case (.tomTom, .baseMap):
            "同一个 API Key 同时用于底图瓦片、路线和搜索，需开启地图瓦片权限。Key 保存在本机钥匙串。"
        case (.tomTom, .route):
            "同一个 API Key 同时用于底图瓦片、路线和搜索，需开启路线权限。Key 保存在本机钥匙串。"
        }
    }
}

struct HereTransitKeyEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var settings = MapProviderSettings.shared
    @State private var hereKey = ""
    @State private var savingFailed = false

    var body: some View {
        Form {
            Section {
                FormInputField(title: "自定义 HERE API Key（可选）", text: $hereKey, isSecure: true, autocapitalization: .never, disableAutocorrection: true)
            } header: {
                Label("HERE 公交路线", systemImage: "tram.fill")
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background { TravelBackground() }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .navigationTitle("海外精准公共交通")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    var updated = settings.keys
                    updated.hereTransit = hereKey
                    if settings.save(updated, amapConsent: settings.amapConsent) {
                        dismiss()
                    } else {
                        savingFailed = true
                    }
                }
            }
        }
        .onAppear {
            hereKey = settings.keys.hereTransit
        }
        .alert("无法保存密钥", isPresented: $savingFailed) {
            Button("好", role: .cancel) {}
        }
    }
}

struct MapAvailabilityStep: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var detail: String
    var passed: Bool
    var explanation: String?
}

struct MapAvailabilityReport: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var provider: MapCredentialProvider
    var capability: MapCapability
    var createdAt: Date
    var success: Bool
    var summary: String
    var steps: [MapAvailabilityStep]

    var key: String { provider.checkKey(capability) }
}

@MainActor
@Observable
final class MapAvailabilityStore {
    static let shared = MapAvailabilityStore()
    private static let defaultsKey = "mapAvailabilityReportsV1"

    private(set) var reports: [String: MapAvailabilityReport] = [:]
    private(set) var running: Set<String> = []

    private init() { load() }

    func report(_ provider: MapCredentialProvider, _ capability: MapCapability) -> MapAvailabilityReport? {
        reports[provider.checkKey(capability)]
    }

    func hasFailed(_ provider: MapCredentialProvider, _ capability: MapCapability) -> Bool {
        report(provider, capability)?.success == false
    }

    func begin(_ provider: MapCredentialProvider, _ capability: MapCapability) {
        running.insert(provider.checkKey(capability))
    }

    func finish(_ report: MapAvailabilityReport) {
        reports[report.key] = report
        running.remove(report.key)
        DeveloperLog.shared.record("地图", "\(report.provider.title) · \(report.capability.title)验证\(report.success ? "成功" : "失败")")
        persist()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode([MapAvailabilityReport].self, from: data) else { return }
        reports = Dictionary(uniqueKeysWithValues: decoded.map { ($0.key, $0) })
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(Array(reports.values)) else { return }
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
    }
}

actor MapAvailabilityTester {
    static let shared = MapAvailabilityTester()

    private struct Response {
        var status: Int?
        var data: Data
        var contentType: String
        var error: String?
    }

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 12
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()

    func test(provider: MapCredentialProvider, capability: MapCapability,
              keys: MapServiceKeys, consent: Bool) async -> MapAvailabilityReport {
        switch (provider, capability) {
        case (.mainlandAmap, .route):
            return await amapRoute(provider: .mainlandAmap, worldwide: false, keys: keys)
        case (.globalAmap, .route):
            return await amapRoute(provider: .globalAmap, worldwide: true, keys: keys)
        case (.tomTom, .route):
            return await tomTomRoute(keys: keys)
        case (.mainlandAmap, .baseMap):
            return await amapBaseMap(provider: .mainlandAmap, worldwide: false, keys: keys, consent: consent)
        case (.globalAmap, .baseMap):
            return await amapBaseMap(provider: .globalAmap, worldwide: true, keys: keys, consent: consent)
        case (.tomTom, .baseMap):
            return await tomTomTile(keys: keys)
        }
    }

    private func amapRoute(provider: MapCredentialProvider, worldwide: Bool,
                           keys: MapServiceKeys) async -> MapAvailabilityReport {
        let key = worldwide ? keys.globalAmapWeb : keys.amapWeb
        var steps = [keyStep(title: "Web 服务 Key", key: key,
                             missing: "未填写\(worldwide ? "海外" : "") Web 服务 Key")]
        guard !key.isEmpty else {
            return makeReport(provider, .route, steps: steps, summary: "路线 Key 未配置")
        }
        let queryItems = [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "origin", value: worldwide ? "139.767125,35.681236" : "116.397428,39.90923"),
            URLQueryItem(name: "destination", value: worldwide ? "139.796655,35.713749" : "116.410880,39.881950")
        ]
        let token = await MainActor.run { VouserAccountStore.shared.sessionToken }
        guard let req = VouserMapProxy.buildRequest(
            host: worldwide ? "sg-restapi.opnavi.com" : "restapi.amap.com",
            path: "/v3/direction/driving",
            items: queryItems,
            token: token
        ) else {
            return makeReport(provider, .route, steps: steps, summary: "验证地址构造失败")
        }
        let response = await fetch(req)
        let reachable = response.error == nil && response.status == 200
        steps.append(MapAvailabilityStep(
            title: "网络请求",
            detail: response.error.map { "连接失败：\($0)" } ?? "HTTP \(response.status ?? -1)",
            passed: reachable,
            explanation: reachable ? nil : "无法连接高德路线服务，请检查网络或稍后重试。"
        ))
        guard reachable else {
            return makeReport(provider, .route, steps: steps, summary: "高德路线服务不可达")
        }
        let json = (try? JSONSerialization.jsonObject(with: response.data)) as? [String: Any]
        let status = json?["status"] as? String
        let info = json?["info"] as? String
        let code = json?["infocode"] as? String
        let accepted = status == "1"
        steps.append(MapAvailabilityStep(
            title: "接口鉴权",
            detail: info.map { "\($0)" } ?? "无业务状态",
            passed: accepted,
            explanation: accepted ? nil : amapExplanation(info, code)
        ))
        guard accepted else {
            return makeReport(provider, .route, steps: steps, summary: "高德拒绝了路线请求")
        }
        let paths = (json?["route"] as? [String: Any])?["paths"] as? [[String: Any]]
        let distance = paths?.first?["distance"] as? String
        let duration = paths?.first?["duration"] as? String
        let hasRoute = paths?.isEmpty == false
        steps.append(MapAvailabilityStep(
            title: "路线结果",
            detail: hasRoute ? "距离 \(distance ?? "-") 米 · 用时 \(duration ?? "-") 秒" : "没有返回路线",
            passed: hasRoute,
            explanation: hasRoute ? nil : "服务可用，但该测试路线没有返回结果。"
        ))
        return makeReport(provider, .route, steps: steps,
                          summary: hasRoute ? "高德路线接口可用" : "高德没有返回可用路线")
    }

    private func amapBaseMap(provider: MapCredentialProvider, worldwide: Bool,
                             keys: MapServiceKeys, consent: Bool) async -> MapAvailabilityReport {
        let key = worldwide ? keys.globalAmapSDK : keys.amapSDK
        let sdkAvailable = await MainActor.run { VOUAmapMapView.hasSDK() }
        var steps = [keyStep(title: worldwide ? "世界地图 SDK Key" : "iOS SDK Key", key: key,
                             missing: "未填写底图 SDK Key")]
        steps.append(MapAvailabilityStep(
            title: "隐私授权",
            detail: consent ? "已同意高德隐私政策" : "尚未同意",
            passed: consent,
            explanation: consent ? nil : "需要同意高德开放平台隐私政策后才能启用高德底图。"
        ))
        steps.append(MapAvailabilityStep(
            title: "地图 SDK",
            detail: sdkAvailable ? "已链接 MAMapKit" : "应用未包含高德地图 SDK",
            passed: sdkAvailable,
            explanation: sdkAvailable ? nil : "当前构建没有链接高德地图 SDK，无法绘制高德底图。"
        ))
        steps.append(MapAvailabilityStep(
            title: "验证方式",
            detail: "SDK Key 只能在设备端由地图 SDK 使用，这里检查 Key、隐私授权与 SDK 链接状态。",
            passed: true,
            explanation: nil
        ))
        return makeReport(provider, .baseMap, steps: steps,
                          summary: steps.allSatisfy(\.passed) ? "高德底图必要条件已满足" : "高德底图配置不完整")
    }

    private func tomTomRoute(keys: MapServiceKeys) async -> MapAvailabilityReport {
        var steps = [keyStep(title: "API Key", key: keys.tomTom, missing: "未填写 TomTom API Key")]
        guard !keys.tomTom.isEmpty else {
            return makeReport(.tomTom, .route, steps: steps, summary: "路线 Key 未配置")
        }
        let queryItems = [URLQueryItem(name: "key", value: keys.tomTom),
                          URLQueryItem(name: "travelMode", value: "car"),
                          URLQueryItem(name: "traffic", value: "false")]
        let token = await MainActor.run { VouserAccountStore.shared.sessionToken }
        guard let req = VouserMapProxy.buildRequest(
            host: "api.tomtom.com",
            path: "/routing/1/calculateRoute/52.50931,13.42936:52.50274,13.43872/json",
            items: queryItems,
            token: token
        ) else {
            return makeReport(.tomTom, .route, steps: steps, summary: "验证地址构造失败")
        }
        let response = await fetch(req)
        let reachable = response.error == nil && response.status == 200
        steps.append(MapAvailabilityStep(
            title: "接口请求",
            detail: response.error.map { "连接失败：\($0)" } ?? "HTTP \(response.status ?? -1)",
            passed: reachable,
            explanation: reachable ? nil : httpExplanation(response.status)
        ))
        guard reachable else {
            return makeReport(.tomTom, .route, steps: steps, summary: "TomTom 路线服务不可用")
        }
        let json = (try? JSONSerialization.jsonObject(with: response.data)) as? [String: Any]
        let routes = json?["routes"] as? [[String: Any]]
        let summary = routes?.first?["summary"] as? [String: Any]
        let length = summary?["lengthInMeters"] as? Double
        let duration = summary?["travelTimeInSeconds"] as? Double
        let hasRoute = routes?.isEmpty == false
        steps.append(MapAvailabilityStep(
            title: "路线结果",
            detail: hasRoute ? "距离 \(Int(length ?? 0)) 米 · 用时 \(Int(duration ?? 0)) 秒" : "没有返回路线",
            passed: hasRoute,
            explanation: hasRoute ? nil : "接口可用，但测试路线没有返回结果。"
        ))
        return makeReport(.tomTom, .route, steps: steps,
                          summary: hasRoute ? "TomTom 路线接口可用" : "TomTom 没有返回可用路线")
    }

    private func tomTomTile(keys: MapServiceKeys) async -> MapAvailabilityReport {
        var steps = [keyStep(title: "API Key", key: keys.tomTom, missing: "未填写 TomTom API Key")]
        guard !keys.tomTom.isEmpty else {
            return makeReport(.tomTom, .baseMap, steps: steps, summary: "底图 Key 未配置")
        }
        var address = URLComponents()
        address.scheme = "https"
        address.host = "api.tomtom.com"
        address.path = "/map/1/tile/basic/main/0/0/0.png"
        address.queryItems = [URLQueryItem(name: "key", value: keys.tomTom)]
        guard let url = address.url else {
            return makeReport(.tomTom, .baseMap, steps: steps, summary: "验证地址构造失败")
        }
        let response = await fetch(url)
        let reachable = response.error == nil && response.status == 200
        steps.append(MapAvailabilityStep(
            title: "瓦片请求",
            detail: response.error.map { "连接失败：\($0)" } ?? "HTTP \(response.status ?? -1)",
            passed: reachable,
            explanation: reachable ? nil : httpExplanation(response.status)
        ))
        let image = response.contentType.contains("image")
        steps.append(MapAvailabilityStep(
            title: "瓦片内容",
            detail: image ? "返回图片（\(response.contentType)）" : "返回内容不是图片",
            passed: image,
            explanation: image ? nil : "底图接口没有返回图片，可能 Key 没有地图瓦片权限。"
        ))
        return makeReport(.tomTom, .baseMap, steps: steps,
                          summary: reachable && image ? "TomTom 底图瓦片可用" : "TomTom 底图不可用")
    }

    private func fetch(_ url: URL) async -> Response {
        await fetch(URLRequest(url: url))
    }

    private func fetch(_ request: URLRequest) async -> Response {
        do {
            let (data, response) = try await session.data(for: request)
            let http = response as? HTTPURLResponse
            return Response(status: http?.statusCode, data: data,
                            contentType: http?.value(forHTTPHeaderField: "Content-Type") ?? "",
                            error: nil)
        } catch {
            return Response(status: nil, data: Data(), contentType: "", error: error.localizedDescription)
        }
    }

    private func keyStep(title: String, key: String, missing: String) -> MapAvailabilityStep {
        let detail: String
        if key.isEmpty {
            detail = "未填写"
        } else if VouserMapProxy.isProxyKey(key) {
            detail = "Vouser 服务端安全代理"
        } else {
            detail = "已填写（长度 \(key.count)）"
        }
        return MapAvailabilityStep(title: title,
                                   detail: detail,
                                   passed: !key.isEmpty,
                                   explanation: key.isEmpty ? missing : nil)
    }

    private func makeReport(_ provider: MapCredentialProvider, _ capability: MapCapability,
                            steps: [MapAvailabilityStep], summary: String) -> MapAvailabilityReport {
        MapAvailabilityReport(provider: provider, capability: capability, createdAt: Date(),
                              success: steps.allSatisfy(\.passed), summary: summary, steps: steps)
    }

    private func amapExplanation(_ info: String?, _ code: String?) -> String {
        switch code ?? "" {
        case "10001": return "Key 无效或已过期。"
        case "10002": return "该 Key 没有启用路线规划服务。"
        case "10009": return "Key 类型不是 Web 服务，平台不匹配。"
        case "10012": return "该 Key 没有路线权限，海外路线需要单独开通。"
        case "10029": return "海外接口调用额度已用完。"
        case "10044": return "账号或 Key 的当日调用额度已用完。"
        case "10003": return "访问已超出日访问量。"
        case "10004": return "单位时间访问过于频繁。"
        default: return info.map { "高德返回：\($0)" } ?? "高德拒绝了请求。"
        }
    }

    private func httpExplanation(_ status: Int?) -> String {
        switch status {
        case .some(401), .some(403): return "Key 无效，或该 Key 没有开通此服务权限。"
        case .some(404): return "验证地址不存在，服务可能已调整。"
        case .some(429): return "调用额度已用完，请稍后重试或升级套餐。"
        case .some(let status): return "服务返回 HTTP \(status)。"
        case .none: return "未能连接服务，请检查网络。"
        }
    }
}

private struct MapAvailabilityDetailPage: View {
    let provider: MapCredentialProvider
    let capability: MapCapability

    @State private var store = MapAvailabilityStore.shared
    @State private var settings = MapProviderSettings.shared

    private var key: String { provider.checkKey(capability) }
    private var report: MapAvailabilityReport? { store.reports[key] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let report {
                    resultHeader(report)
                    ForEach(report.steps) { step in
                        stepRow(step)
                    }
                    Text(report.success
                         ? "恭喜，\(provider.title) 的\(capability.title)配置已通过轻量验证，请求、权限和返回数据都正常。"
                         : "\(report.summary)。应用会自动回退到其他已启用且可用的服务；如果没有可用配置，则使用 Apple 地图与 OSRM 的默认回退。")
                        .font(.subheadline)
                        .foregroundStyle(report.success ? Palette.success : Palette.danger)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.surface.opacity(0.72), in: .rect(cornerRadius: 16))
                        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.edge) }
                    Button(action: rerun) {
                        Label(store.running.contains(key) ? "正在重新验证…" : "重新验证",
                              systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(store.running.contains(key))
                } else {
                    ProgressView("正在验证…")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 48)
                }
            }
            .padding(20)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background { TravelBackground() }
        .navigationTitle(L("\(provider.title) · \(capability.title)验证", "\(provider.title) · \(capability.title) Check"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func resultHeader(_ report: MapAvailabilityReport) -> some View {
        HStack(spacing: 12) {
            Image(systemName: report.success ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.title2)
            VStack(alignment: .leading, spacing: 3) {
                Text(report.success ? "可用性验证已通过" : "可用性验证未通过")
                    .font(.headline)
                Text(report.createdAt.formatted(date: .abbreviated, time: .standard))
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            }
            Spacer()
        }
        .foregroundStyle(report.success ? Palette.success : Palette.danger)
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
    }

    private func stepRow(_ step: MapAvailabilityStep) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: step.passed ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(step.passed ? Palette.success : Palette.danger)
            VStack(alignment: .leading, spacing: 3) {
                Text(step.title).font(.subheadline.weight(.semibold))
                Text(step.detail)
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                if let explanation = step.explanation {
                    Text(explanation)
                        .font(.caption)
                        .foregroundStyle(Palette.danger)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface.opacity(0.72), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.edge) }
    }

    private func rerun() {
        guard !store.running.contains(key) else { return }
        store.begin(provider, capability)
        let keys = settings.keys
        let consent = settings.amapConsent
        Task {
            let report = await MapAvailabilityTester.shared.test(provider: provider, capability: capability,
                                                                 keys: keys, consent: consent)
            await MainActor.run {
                store.finish(report)
            }
        }
    }
}

struct CommercialPlaceMetadata: Hashable, Sendable {
    var phone: String?
    var url: URL?
    var category: String?
    var openingHours: String?

    var isEmpty: Bool {
        (phone?.trimmed ?? "").isEmpty && url == nil && (category?.trimmed ?? "").isEmpty && (openingHours?.trimmed ?? "").isEmpty
    }
}

struct CommercialPlaceHit: Sendable {
    var place: TravelPlace
    var metadata: CommercialPlaceMetadata?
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

    func search(_ keyword: String, region: String, provider: GeographicMapProvider, keys: MapServiceKeys,
                near: (latitude: Double, longitude: Double)? = nil) async throws -> [TravelPlace] {
        try await searchDetailed(keyword, region: region, provider: provider, keys: keys, near: near).map(\.place)
    }

    func searchDetailed(_ keyword: String, region: String, provider: GeographicMapProvider, keys: MapServiceKeys,
                        near: (latitude: Double, longitude: Double)? = nil,
                        categorySet: String? = nil,
                        useCategoryEndpoint: Bool = false,
                        limit: Int = 15) async throws -> [CommercialPlaceHit] {
        let targetRegion = region.trimmed.uppercased()
        let clampedLimit = min(max(limit, 8), 25)
        if provider != .tomTom {
            let worldwide = provider == .amapGlobal
            let key = worldwide ? keys.globalAmapWeb : keys.amapWeb
            guard !key.isEmpty else { return [] }
            var params = [URLQueryItem(name: "key", value: key),
                          URLQueryItem(name: "keywords", value: String(keyword.prefix(80))),
                          URLQueryItem(name: "offset", value: "\(min(clampedLimit, 20))"),
                          URLQueryItem(name: "extensions", value: "base")]
            if worldwide && !targetRegion.isEmpty {
                params.append(URLQueryItem(name: "city", value: AMapWorldRegion.adcode(for: targetRegion)))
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
                          targetRegion.isEmpty || country == nil || country == targetRegion else { return nil }
                }
                var sourced = place
                sourced.source = worldwide ? .amapGlobal : .amap
                let phone = entry.tel?.value.trimmed
                let rawCategory = entry.type?.value.split(separator: ";").last.map { String($0).trimmed }
                let meta = CommercialPlaceMetadata(phone: phone?.isEmpty == false ? phone : nil,
                                                   url: nil,
                                                   category: rawCategory?.isEmpty == false ? rawCategory : nil,
                                                   openingHours: nil)
                return CommercialPlaceHit(place: sourced, metadata: meta.isEmpty ? nil : meta)
            }
        }

        guard !keys.tomTom.isEmpty else { return [] }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        guard let encoded = keyword.addingPercentEncoding(withAllowedCharacters: allowed) else { return [] }
        var params = [URLQueryItem(name: "key", value: keys.tomTom),
                      URLQueryItem(name: "limit", value: "\(clampedLimit)"),
                      URLQueryItem(name: "language", value: "zh-CN"),
                      URLQueryItem(name: "openingHours", value: "nextSevenDays")]
        if let categorySet, !categorySet.trimmed.isEmpty {
            params.append(URLQueryItem(name: "categorySet", value: categorySet.trimmed))
        }
        if !targetRegion.isEmpty { params.append(URLQueryItem(name: "countrySet", value: targetRegion)) }
        if let near {
            params.append(URLQueryItem(name: "lat", value: String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), near.latitude)))
            params.append(URLQueryItem(name: "lon", value: String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), near.longitude)))
        }
        let endpoint = (useCategoryEndpoint && !(categorySet?.trimmed.isEmpty ?? true))
            ? "/search/2/categorySearch/\(encoded).json"
            : "/search/2/search/\(encoded).json"
        let response: TomTomSearch = try await request(host: "api.tomtom.com", path: endpoint,
                                                       items: params, encodedPath: true)
        return response.results.compactMap { item in
            let country = item.address?.countryCode?.uppercased()
            guard country != "CN", country != "CHN", item.position.point.valid,
                  targetRegion.isEmpty || country == targetRegion else { return nil }
            let address = item.address?.freeformAddress ?? ""
            let place = TravelPlace(name: item.poi?.name ?? item.address?.municipality ?? address,
                                    address: address, latitude: item.position.lat, longitude: item.position.lon,
                                    source: .tomTom, countryCode: country)
            let phone = item.poi?.phone?.trimmed
            let url = Self.normalizedURL(item.poi?.url)
            let category = item.poi?.categories?.first?.trimmed
            let hours = Self.formattedOpeningHours(item.poi?.openingHours)
            let meta = CommercialPlaceMetadata(phone: phone?.isEmpty == false ? phone : nil,
                                               url: url,
                                               category: category?.isEmpty == false ? category : nil,
                                               openingHours: hours)
            return CommercialPlaceHit(place: place, metadata: meta.isEmpty ? nil : meta)
        }
    }

    private static func normalizedURL(_ raw: String?) -> URL? {
        guard let text = raw?.trimmed, !text.isEmpty else { return nil }
        if let url = URL(string: text), url.scheme != nil { return url }
        return URL(string: "https://\(text)")
    }

    private static func formattedOpeningHours(_ hours: TomTomSearch.OpeningHours?) -> String? {
        guard let ranges = hours?.timeRanges, !ranges.isEmpty else { return nil }
        for range in ranges {
            guard let sh = range.startTime?.hour, let sm = range.startTime?.minute,
                  let eh = range.endTime?.hour, let em = range.endTime?.minute else { continue }
            if sh == 0 && sm == 0 && ((eh == 0 && em == 0) || (eh == 23 && em == 59)) {
                return "24 小时营业"
            }
            let start = String(format: "%02d:%02d", sh, sm)
            let end = String(format: "%02d:%02d", eh, em)
            return "\(start)–\(end)"
        }
        return nil
    }

    struct TransitSegment: Sendable, Hashable {
        enum Kind: Sendable, Hashable { case walk, subway, bus, rail }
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
        let distance: Double
        let duration: Double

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
             distance: Double,
             duration: Double) {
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

    struct TransitRouteResult: Sendable {
        let points: [MainlandMapCoordinates.Point]
        let distance: Double
        let duration: Double
        let segments: [TransitSegment]
        let fareText: String?

        init(points: [MainlandMapCoordinates.Point],
             distance: Double,
             duration: Double,
             segments: [TransitSegment],
             fareText: String? = nil) {
            self.points = points
            self.distance = distance
            self.duration = duration
            self.segments = segments
            self.fareText = fareText
        }
    }

    func transitRoute(from: TravelPlace, to: TravelPlace, keys: MapServiceKeys) async throws -> TransitRouteResult? {
        guard !keys.amapWeb.isEmpty, let fromCoords = from.coordinates, let toCoords = to.coordinates else { return nil }
        let a = MainlandMapCoordinates.toGCJ(MainlandMapCoordinates.Point(latitude: fromCoords.latitude, longitude: fromCoords.longitude))
        let b = MainlandMapCoordinates.toGCJ(MainlandMapCoordinates.Point(latitude: toCoords.latitude, longitude: toCoords.longitude))

        async let city1Task = amapCityCode(for: a, key: keys.amapWeb)
        async let city2Task = amapCityCode(for: b, key: keys.amapWeb)
        let (city1, city2) = await (city1Task, city2Task)
        guard let c1 = city1, !c1.isEmpty else { return nil }
        let c2 = (city2?.isEmpty == false ? city2 : nil) ?? c1

        let params = [
            URLQueryItem(name: "key", value: keys.amapWeb),
            URLQueryItem(name: "origin", value: a.amapText),
            URLQueryItem(name: "destination", value: b.amapText),
            URLQueryItem(name: "city1", value: c1),
            URLQueryItem(name: "city2", value: c2),
            URLQueryItem(name: "AlternativeRoute", value: "1"),
            URLQueryItem(name: "show_fields", value: "cost,polyline")
        ]
        let response: AMapTransitRoute = try await request(host: "restapi.amap.com",
                                                           path: "/v5/direction/transit/integrated",
                                                           items: params)
        guard response.status == "1", let transit = response.route?.transits?.first else { return nil }

        var allPoints: [MainlandMapCoordinates.Point] = []
        var segments: [TransitSegment] = []
        var fallbackDistance = 0.0
        var fallbackDuration = 0.0

        for seg in transit.segments ?? [] {
            if let walk = seg.walking {
                let walkDist = Double(walk.distance?.value ?? "") ?? 0
                let walkDur = Double(walk.cost?.duration?.value ?? walk.duration?.value ?? "") ?? (walkDist / 1.18)
                if walkDist > 10 || walkDur > 20 {
                    fallbackDistance += walkDist
                    fallbackDuration += walkDur
                    for step in walk.steps ?? [] {
                        allPoints.append(contentsOf: Self.decodeAMapPolyline(step.polyline?.raw ?? "", toWGS: true))
                    }
                    let mins = max(1, Int((walkDur / 60).rounded()))
                    let title = L("步行约 \(mins) 分钟（\(Int(walkDist.rounded())) 米）",
                                  "Walk ~\(mins) min (\(Int(walkDist.rounded())) m)")
                    segments.append(TransitSegment(kind: .walk, title: title, detail: nil, lineName: nil,
                                                   distance: walkDist, duration: walkDur))
                }
            }

            if let bus = seg.bus?.buslines?.first {
                let rawName = bus.name?.value.trimmed ?? ""
                let cleanLine = rawName.components(separatedBy: "(").first?.trimmed ?? rawName
                let typeText = bus.type?.value ?? ""
                let isSubway = typeText.contains("地铁") || typeText.contains("轻轨") || typeText.contains("轨交")
                    || rawName.contains("地铁") || rawName.contains("线")
                let dep = bus.departure_stop?.name?.value.trimmed ?? ""
                let arr = bus.arrival_stop?.name?.value.trimmed ?? ""
                let dist = Double(bus.distance?.value ?? "") ?? 0
                let dur = Double(bus.cost?.duration?.value ?? bus.duration?.value ?? "") ?? max(180, dist / 7.5)
                fallbackDistance += dist
                fallbackDuration += dur
                allPoints.append(contentsOf: Self.decodeAMapPolyline(bus.polyline?.raw ?? "", toWGS: true))

                let viaCount = Int(bus.via_num?.value ?? "") ?? 0
                let mins = max(1, Int((dur / 60).rounded()))
                let stopSpan = (!dep.isEmpty && !arr.isEmpty) ? "\(dep) → \(arr)" : ""
                let title = cleanLine.isEmpty ? (stopSpan.isEmpty ? L("乘坐公共交通", "Take Public Transit") : stopSpan) : cleanLine
                let totalStops = viaCount + 1
                let stopDetail = totalStops > 1
                    ? L("乘坐 \(totalStops) 站 · 约 \(mins) 分钟", "\(totalStops) stops · ~\(mins) min")
                    : L("约 \(mins) 分钟", "~\(mins) min")
                segments.append(TransitSegment(kind: isSubway ? .subway : .bus,
                                               title: title, detail: stopDetail,
                                               lineName: cleanLine.isEmpty ? nil : cleanLine,
                                               lineShortName: cleanLine.isEmpty ? nil : String(cleanLine.prefix(6)),
                                               departureStop: dep.isEmpty ? nil : dep,
                                               arrivalStop: arr.isEmpty ? nil : arr,
                                               stopCount: totalStops,
                                               distance: dist, duration: dur))
            }

            if let rail = seg.railway {
                let name = rail.name?.value.trimmed ?? L("铁路列车", "Rail")
                let dep = rail.departure_stop?.name?.value.trimmed ?? ""
                let arr = rail.arrival_stop?.name?.value.trimmed ?? ""
                let dist = Double(rail.distance?.value ?? "") ?? 0
                let dur = Double(rail.time?.value ?? "") ?? max(300, dist / 22.0)
                fallbackDistance += dist
                fallbackDuration += dur
                let mins = max(1, Int((dur / 60).rounded()))
                segments.append(TransitSegment(kind: .rail, title: name,
                                               detail: L("约 \(mins) 分钟", "~\(mins) min"),
                                               lineName: name,
                                               lineShortName: String(name.prefix(6)),
                                               departureStop: dep.isEmpty ? nil : dep,
                                               arrivalStop: arr.isEmpty ? nil : arr,
                                               distance: dist, duration: dur))
            }
        }

        let totalDist = Double(transit.distance?.value ?? "") ?? fallbackDistance
        let totalDur = Double(transit.cost?.duration?.value ?? "") ?? fallbackDuration
        guard totalDur.isFinite, totalDur > 0 else { return nil }
        if allPoints.count < 2 {
            allPoints = [
                MainlandMapCoordinates.Point(latitude: fromCoords.latitude, longitude: fromCoords.longitude),
                MainlandMapCoordinates.Point(latitude: toCoords.latitude, longitude: toCoords.longitude)
            ]
        }
        return TransitRouteResult(points: allPoints, distance: max(0, totalDist), duration: totalDur, segments: segments)
    }

    private func amapCityCode(for gcjPoint: MainlandMapCoordinates.Point, key: String) async -> String? {
        let params = [
            URLQueryItem(name: "key", value: key),
            URLQueryItem(name: "location", value: gcjPoint.amapText)
        ]
        guard let regeo: AMapRegeo = try? await request(host: "restapi.amap.com", path: "/v3/geocode/regeo", items: params),
              regeo.status == "1" else { return nil }
        if let city = regeo.regeocode?.addressComponent?.citycode?.value.trimmed, !city.isEmpty { return city }
        if let ad = regeo.regeocode?.addressComponent?.adcode?.value.trimmed, !ad.isEmpty { return ad }
        return nil
    }

    func hereTransitRoute(from: TravelPlace, to: TravelPlace, key: String,
                          departureDate: Date?, isEnglish: Bool) async throws -> TransitRouteResult? {
        guard !key.isEmpty, let a = from.coordinates, let b = to.coordinates else { return nil }
        var params = [
            URLQueryItem(name: "origin", value: "\(a.latitude),\(a.longitude)"),
            URLQueryItem(name: "destination", value: "\(b.latitude),\(b.longitude)"),
            URLQueryItem(name: "return", value: "polyline,intermediate,travelSummary,fares"),
            URLQueryItem(name: "lang", value: isEnglish ? "en-US" : "zh-CN"),
            URLQueryItem(name: "apiKey", value: key)
        ]
        if let dep = departureDate, dep.timeIntervalSinceNow > 60 {
            let formatter = ISO8601DateFormatter()
            params.append(URLQueryItem(name: "departureTime", value: formatter.string(from: dep)))
        }
        let response: HereTransitResponse = try await request(
            host: "transit.router.hereapi.com",
            path: "/v8/routes",
            items: params
        )
        guard let route = response.routes?.first, let sections = route.sections, !sections.isEmpty else {
            return nil
        }

        var allPoints: [MainlandMapCoordinates.Point] = []
        var totalDistance = 0.0
        var totalDuration = 0.0
        var segments: [TransitSegment] = []
        var fareCurrency: String?
        var fareSum = 0.0
        var hasConsistentFare = true

        for section in sections {
            if let encoded = section.polyline, !encoded.isEmpty {
                allPoints.append(contentsOf: Self.decodeHereFlexiblePolyline(encoded))
            } else {
                if let depLoc = section.departure?.place?.location,
                   let lat = depLoc.lat, let lng = depLoc.lng {
                    let pt = MainlandMapCoordinates.Point(latitude: lat, longitude: lng)
                    if pt.valid { allPoints.append(pt) }
                }
                if let arrLoc = section.arrival?.place?.location,
                   let lat = arrLoc.lat, let lng = arrLoc.lng {
                    let pt = MainlandMapCoordinates.Point(latitude: lat, longitude: lng)
                    if pt.valid { allPoints.append(pt) }
                }
            }

            let stepDist = section.travelSummary?.length ?? 0
            let stepDur = section.travelSummary?.duration
                ?? Self.isoInterval(from: section.departure?.time, to: section.arrival?.time)
                ?? 0
            totalDistance += max(0, stepDist)
            totalDuration += max(0, stepDur)

            if let fares = section.fares {
                for fare in fares {
                    if let val = fare.price?.value, val > 0,
                       let cur = fare.price?.currency?.trimmed, !cur.isEmpty {
                        if let existing = fareCurrency {
                            if existing == cur { fareSum += val } else { hasConsistentFare = false }
                        } else {
                            fareCurrency = cur
                            fareSum = val
                        }
                    }
                }
            }

            let mins = max(1, Int((stepDur / 60).rounded()))
            if section.type?.lowercased() == "transit" {
                let kind = Self.hereTransitKind(for: section.transport?.mode)
                let fullName = section.transport?.name?.trimmed ?? ""
                let shortName = section.transport?.shortName?.trimmed
                let title = !fullName.isEmpty ? fullName : (shortName ?? L("乘坐公共交通", "Take Transit"))
                let numStops = (section.intermediateStops?.count ?? 0) + 1
                let detail = L("乘坐 \(numStops) 站 · 约 \(mins) 分钟", "\(numStops) stops · ~\(mins) min")
                segments.append(TransitSegment(
                    kind: kind,
                    title: title,
                    detail: detail,
                    lineName: shortName ?? (fullName.isEmpty ? nil : fullName),
                    lineShortName: shortName,
                    headsign: section.transport?.headsign?.trimmed,
                    departureStop: section.departure?.place?.name?.trimmed,
                    arrivalStop: section.arrival?.place?.name?.trimmed,
                    departureTime: Self.localClockTime(fromISO8601: section.departure?.time),
                    arrivalTime: Self.localClockTime(fromISO8601: section.arrival?.time),
                    stopCount: numStops,
                    distance: max(0, stepDist),
                    duration: max(0, stepDur)
                ))
            } else {
                if stepDist < 10 && stepDur < 30 { continue }
                let arrivalName = section.arrival?.place?.name?.trimmed ?? ""
                let title = arrivalName.isEmpty
                    ? L("步行约 \(mins) 分钟（\(Int(stepDist.rounded())) 米）",
                        "Walk ~\(mins) min (\(Int(stepDist.rounded())) m)")
                    : L("步行前往\(arrivalName)", "Walk to \(arrivalName)")
                let detail = L("\(Int(stepDist.rounded())) 米 · 约 \(mins) 分钟",
                               "\(Int(stepDist.rounded())) m · ~\(mins) min")
                segments.append(TransitSegment(
                    kind: .walk,
                    title: title,
                    detail: detail,
                    lineName: nil,
                    distance: max(0, stepDist),
                    duration: max(0, stepDur)
                ))
            }
        }

        if allPoints.count < 2 {
            allPoints = [
                MainlandMapCoordinates.Point(latitude: a.latitude, longitude: a.longitude),
                MainlandMapCoordinates.Point(latitude: b.latitude, longitude: b.longitude)
            ]
        }
        guard totalDuration.isFinite, totalDuration > 0 else { return nil }

        var fareText: String? = nil
        if hasConsistentFare, let fareCurrency, fareSum > 0 {
            fareText = TravelCurrencyFormat.format(fareSum, currency: fareCurrency,
                                                   language: isEnglish ? .english : .chinese)
        }

        return TransitRouteResult(points: allPoints, distance: max(0, totalDistance),
                                  duration: totalDuration, segments: segments, fareText: fareText)
    }

    private static func hereTransitKind(for mode: String?) -> TransitSegment.Kind {
        let lower = mode?.trimmed.lowercased() ?? ""
        if ["subway", "lightrail", "monorail", "tram"].contains(lower) {
            return .subway
        } else if ["bus", "busrapid", "privatebus"].contains(lower) {
            return .bus
        }
        return .rail
    }

    private static func localClockTime(fromISO8601 raw: String?) -> String? {
        guard let raw = raw?.trimmed, let tIndex = raw.firstIndex(of: "T") else { return nil }
        let afterT = raw[raw.index(after: tIndex)...]
        guard afterT.count >= 5 else { return nil }
        let hhmm = String(afterT.prefix(5))
        return hhmm.contains(":") ? hhmm : nil
    }

    private static func isoInterval(from startRaw: String?, to endRaw: String?) -> Double? {
        guard let startRaw = startRaw?.trimmed, let endRaw = endRaw?.trimmed else { return nil }
        let formatter = ISO8601DateFormatter()
        guard let start = formatter.date(from: startRaw), let end = formatter.date(from: endRaw) else {
            return nil
        }
        return max(0, end.timeIntervalSince(start))
    }

    private static let herePolylineDecodingTable: [Int] = [
        62, -1, -1, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, -1, -1, -1, -1, -1, -1, -1,
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25,
        -1, -1, -1, -1, 63, -1,
        26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51
    ]

    private static func decodeHereFlexiblePolyline(_ encoded: String) -> [MainlandMapCoordinates.Point] {
        guard !encoded.isEmpty else { return [] }
        let bytes = Array(encoded.utf8)
        var index = 0

        func readUnsigned() -> UInt64? {
            var result: UInt64 = 0
            var shift = 0
            while index < bytes.count {
                let code = Int(bytes[index]) - 45
                index += 1
                guard code >= 0, code < herePolylineDecodingTable.count else { return nil }
                let val = herePolylineDecodingTable[code]
                guard val >= 0 else { return nil }
                guard shift < 60 else { return nil }
                result |= UInt64(val & 0x1F) << shift
                if (val & 0x20) == 0 { return result }
                shift += 5
            }
            return nil
        }

        func readSigned() -> Int64? {
            guard let raw = readUnsigned() else { return nil }
            if (raw & 1) != 0 {
                return ~Int64(raw >> 1)
            }
            return Int64(raw >> 1)
        }

        guard let version = readUnsigned(), version == 1,
              let header = readUnsigned() else { return [] }
        let precision = Int(header & 0x0F)
        let thirdDimType = Int((header >> 4) & 0x07)
        guard precision <= 12 else { return [] }
        let factor = pow(10.0, Double(precision))

        var points: [MainlandMapCoordinates.Point] = []
        var lat: Int64 = 0
        var lon: Int64 = 0
        while index < bytes.count {
            guard let dLat = readSigned(), let dLon = readSigned() else { break }
            lat += dLat
            lon += dLon
            if thirdDimType != 0 {
                guard readSigned() != nil else { break }
            }
            let pt = MainlandMapCoordinates.Point(latitude: Double(lat) / factor,
                                                  longitude: Double(lon) / factor)
            if pt.valid { points.append(pt) }
        }
        return points
    }

    private static func decodeAMapPolyline(_ raw: String, toWGS: Bool) -> [MainlandMapCoordinates.Point] {
        raw.split(separator: ";").compactMap { token in
            guard let point = MainlandMapCoordinates.Point(amapText: String(token)) else { return nil }
            return toWGS ? MainlandMapCoordinates.toWGS(point) : point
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
            var params = [URLQueryItem(name: "key", value: key),
                          URLQueryItem(name: "origin", value: origin.amapText),
                          URLQueryItem(name: "destination", value: destination.amapText),
                          worldwide ? URLQueryItem(name: "extensions", value: "all")
                                    : URLQueryItem(name: "show_fields", value: "cost,polyline")]
            if !worldwide && !walking {
                params.append(URLQueryItem(name: "strategy", value: "32"))
            }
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
                      URLQueryItem(name: "traffic", value: "true")]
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
        let token = await MainActor.run { VouserAccountStore.shared.sessionToken }
        guard let request = VouserMapProxy.buildRequest(
            host: host,
            path: path,
            items: items,
            encodedPath: encodedPath,
            token: token
        ) else { throw URLError(.badURL) }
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
            let tel: AMapText?
            let type: AMapText?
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

    private struct AMapRegeo: Decodable {
        let status: String
        let regeocode: Regeocode?

        struct Regeocode: Decodable { let addressComponent: Component? }
        struct Component: Decodable {
            let citycode: AMapText?
            let adcode: AMapText?
        }
    }

    private struct AMapPolyline: Decodable {
        let raw: String

        init(from decoder: Decoder) throws {
            if let container = try? decoder.container(keyedBy: CodingKeys.self),
               let inner = try? container.decode(AMapText.self, forKey: .polyline) {
                raw = inner.value
            } else if let single = try? decoder.singleValueContainer(),
                      let str = try? single.decode(String.self) {
                raw = str
            } else {
                raw = ""
            }
        }

        enum CodingKeys: String, CodingKey { case polyline }
    }

    private struct AMapTransitRoute: Decodable {
        let status: String
        let route: RouteBody?

        struct RouteBody: Decodable { let transits: [Transit]? }
        struct Transit: Decodable {
            let distance: AMapText?
            let cost: Cost?
            let segments: [Segment]?
        }
        struct Cost: Decodable { let duration: AMapText? }
        struct Segment: Decodable {
            let walking: Walking?
            let bus: BusGroup?
            let railway: Railway?
        }
        struct Walking: Decodable {
            let distance: AMapText?
            let cost: Cost?
            let duration: AMapText?
            let steps: [WalkStep]?
        }
        struct WalkStep: Decodable {
            let polyline: AMapPolyline?
        }
        struct BusGroup: Decodable { let buslines: [BusLine]? }
        struct BusLine: Decodable {
            let name: AMapText?
            let type: AMapText?
            let distance: AMapText?
            let via_num: AMapText?
            let cost: Cost?
            let duration: AMapText?
            let polyline: AMapPolyline?
            let departure_stop: StopPoint?
            let arrival_stop: StopPoint?
        }
        struct StopPoint: Decodable { let name: AMapText? }
        struct Railway: Decodable {
            let name: AMapText?
            let distance: AMapText?
            let time: AMapText?
            let departure_stop: StopPoint?
            let arrival_stop: StopPoint?
        }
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
        struct POI: Decodable {
            let name: String?
            let phone: String?
            let url: String?
            let categories: [String]?
            let openingHours: OpeningHours?
        }
        struct OpeningHours: Decodable {
            let timeRanges: [TimeRange]?

            struct TimeRange: Decodable {
                let startTime: ClockPoint?
                let endTime: ClockPoint?
            }
            struct ClockPoint: Decodable {
                let date: String?
                let hour: Int?
                let minute: Int?
            }
        }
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

    private struct HereTransitResponse: Decodable {
        let routes: [Route]?

        struct Route: Decodable { let sections: [Section]? }
        struct Section: Decodable {
            let type: String?
            let departure: Endpoint?
            let arrival: Endpoint?
            let travelSummary: TravelSummary?
            let transport: Transport?
            let polyline: String?
            let intermediateStops: [IntermediateStop]?
            let fares: [Fare]?
        }
        struct Endpoint: Decodable {
            let time: String?
            let place: Place?
        }
        struct Place: Decodable {
            let name: String?
            let location: Location?
        }
        struct Location: Decodable {
            let lat: Double?
            let lng: Double?
        }
        struct TravelSummary: Decodable {
            let duration: Double?
            let length: Double?
        }
        struct Transport: Decodable {
            let mode: String?
            let name: String?
            let shortName: String?
            let headsign: String?
        }
        struct IntermediateStop: Decodable {
            let departure: IntermediateDeparture?
        }
        struct IntermediateDeparture: Decodable {
            let time: String?
        }
        struct Fare: Decodable {
            let price: Price?
        }
        struct Price: Decodable {
            let currency: String?
            let value: Double?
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
