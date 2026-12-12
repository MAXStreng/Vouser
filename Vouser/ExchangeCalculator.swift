import SwiftUI

private struct CurrencyPair: Hashable {
    let base: String
    let quote: String

    var key: String { "\(base)/\(quote)" }
    var isSameCurrency: Bool { base == quote }
}

enum TravelYahooRateBridge {
    static func cachedPairs() -> [String: Double] {
        guard let data = UserDefaults.standard.data(forKey: "yahooTravelRateCache"),
              let saved = try? JSONDecoder().decode([String: YahooRate].self, from: data) else {
            return [:]
        }
        return saved.mapValues { NSDecimalNumber(decimal: $0.rate).doubleValue }
    }
}

private struct YahooRate: Codable {
    let rate: Decimal
    let quotedAt: Date
    let updatedAt: Date
}

private enum YahooExchange {
    private struct Response: Decodable {
        let chart: Chart

        struct Chart: Decodable {
            let result: [Result]?
        }

        struct Result: Decodable {
            let meta: Quote
        }
    }

    private struct Quote: Decodable {
        let symbol: String
        let currency: String
        let regularMarketPrice: Decimal
        let regularMarketTime: TimeInterval
    }

    static func fetch(_ pair: CurrencyPair) async throws -> YahooRate {
        guard !pair.isSameCurrency, toolCurrencies.contains(pair.base), toolCurrencies.contains(pair.quote) else {
            throw URLError(.badURL)
        }
        let direct = pair.base == "USD" ? "\(pair.quote)=X" : "\(pair.base)\(pair.quote)=X"
        do {
            let quote = try await fetchSymbol(direct, currency: pair.quote)
            return YahooRate(rate: quote.regularMarketPrice,
                             quotedAt: Date(timeIntervalSince1970: quote.regularMarketTime), updatedAt: .now)
        } catch {
            try Task.checkCancellation()
            guard pair.base != "USD" else { throw error }
        }

        let baseSymbol = "\(pair.base)=X"
        if pair.quote == "USD" {
            let base = try await fetchSymbol(baseSymbol, currency: pair.base)
            return YahooRate(rate: 1 / base.regularMarketPrice,
                             quotedAt: Date(timeIntervalSince1970: base.regularMarketTime), updatedAt: .now)
        }
        // Some crosses are unavailable on Yahoo. Derive them from its two USD quotes.
        async let base = fetchSymbol(baseSymbol, currency: pair.base)
        async let quote = fetchSymbol("\(pair.quote)=X", currency: pair.quote)
        let (baseQuote, targetQuote) = try await (base, quote)
        return YahooRate(rate: targetQuote.regularMarketPrice / baseQuote.regularMarketPrice,
                         quotedAt: Date(timeIntervalSince1970: min(baseQuote.regularMarketTime, targetQuote.regularMarketTime)),
                         updatedAt: .now)
    }

    private static func fetchSymbol(_ symbol: String, currency: String) async throws -> Quote {
        var lastError: Error = URLError(.badServerResponse)
        for host in ["query1.finance.yahoo.com", "query2.finance.yahoo.com"] {
            try Task.checkCancellation()
            var url = URLComponents()
            url.scheme = "https"
            url.host = host
            url.path = "/v8/finance/chart/\(symbol)"
            url.queryItems = [URLQueryItem(name: "range", value: "1d"), URLQueryItem(name: "interval", value: "1m")]
            guard let endpoint = url.url else { throw URLError(.badURL) }
            var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
            request.setValue("Vouser/0.1 (iOS)", forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let payload = try JSONDecoder().decode(Response.self, from: data)
                guard let quote = payload.chart.result?.first?.meta,
                      quote.symbol == symbol, quote.currency == currency,
                      quote.regularMarketPrice > 0, !quote.regularMarketPrice.isNaN,
                      quote.regularMarketTime.isFinite, quote.regularMarketTime > 0 else {
                    throw URLError(.cannotParseResponse)
                }
                return quote
            } catch {
                lastError = error
            }
        }
        throw lastError
    }
}

private enum CalculatorOperation: String {
    case add = "+", subtract = "−", multiply = "×", divide = "÷"

    var title: String {
        switch self {
        case .add: L("加", "Add")
        case .subtract: L("减", "Subtract")
        case .multiply: L("乘", "Multiply")
        case .divide: L("除", "Divide")
        }
    }
}

private struct ExchangeArithmetic {
    private static let posix = Locale(identifier: "en_US_POSIX")

    private(set) var entry = "0"
    private(set) var pending: CalculatorOperation?
    private var accumulator: Decimal?
    private var replaceEntry = false
    private var hasError = false

    var value: Decimal? {
        guard !hasError else { return nil }
        return Decimal(string: entry, locale: Self.posix)
    }

    mutating func digit(_ digit: String) {
        if replaceEntry || hasError { beginEntry() }
        guard entry.filter(\.isNumber).count < 15 else { return }
        if entry == "0" { entry = digit }
        else if entry == "-0" { entry = "-" + digit }
        else { entry += digit }
    }

    mutating func decimalPoint() {
        if replaceEntry || hasError { beginEntry() }
        if !entry.contains(".") { entry += "." }
    }

    mutating func backspace() {
        if hasError { self = Self() }
        guard !replaceEntry else { return }
        entry.removeLast()
        if entry.isEmpty || entry == "-" { entry = "0" }
    }

    mutating func negate() {
        if hasError || (replaceEntry && pending != nil) { beginEntry() }
        if entry.hasPrefix("-") { entry.removeFirst() }
        else { entry = "-" + entry }
    }

    mutating func percent() {
        guard let value, !replaceEntry || pending == nil else { return }
        if let accumulator, pending == .add || pending == .subtract {
            show(accumulator * value / 100)
        } else {
            show(value / 100)
        }
    }

    mutating func select(_ operation: CalculatorOperation) {
        if !replaceEntry { equals() }
        guard let value else { return }
        accumulator = value
        pending = operation
        replaceEntry = true
    }

    mutating func equals() {
        guard let first = accumulator, let operation = pending, let second = value else { return }
        accumulator = nil
        pending = nil
        replaceEntry = true
        switch operation {
        case .add: show(first + second)
        case .subtract: show(first - second)
        case .multiply: show(first * second)
        case .divide:
            if second == 0 { hasError = true }
            else { show(first / second) }
        }
    }

    private mutating func beginEntry() {
        if hasError { self = Self() }
        entry = "0"
        replaceEntry = false
    }

    private mutating func show(_ value: Decimal) {
        hasError = value.isNaN
        if !hasError { entry = NSDecimalNumber(decimal: value).stringValue }
    }
}

struct ExchangePage: View {
    @AppStorage("toolBaseCurrency") private var base = "JPY"
    @AppStorage("toolQuoteCurrency") private var quote = "CNY"
    @AppStorage("yahooTravelRateCache") private var cache = Data()
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .title2) private var keyFont: CGFloat = 27
    @State private var calculator = ExchangeArithmetic()
    @State private var refreshing = false
    @State private var failed = false
    @State private var retry = 0

    private var pair: CurrencyPair { CurrencyPair(base: base, quote: quote) }
    private var saved: [String: YahooRate] {
        (try? JSONDecoder().decode([String: YahooRate].self, from: cache)) ?? [:]
    }

    var body: some View {
        let lang = LanguageManager.shared.current
        let pair = pair
        let entry = saved[pair.key]
        ScrollView {
            VStack(spacing: 16) {
                display(entry, language: lang)
                    .padding(18)
                    .travelPanel(radius: 28)
                keypad
                pageFooter(entry, pair: pair, language: lang)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: 450)
            .frame(maxWidth: .infinity)
        }
        .background { TravelBackground() }
        .navigationTitle("汇率计算")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(pair.key)-\(retry)") { await refresh(pair) }
    }

    private func display(_ entry: YahooRate?, language: TravelFormatLanguage) -> some View {
        VStack(spacing: 10) {
            valueRow(calculator.value == nil ? L("计算错误", "Error", language: language) : localizedInput,
                     currency: $base, title: L("原币", "From", language: language), isResult: false)
            HStack(spacing: 12) {
                GlassIconButton(icon: "arrow.up.arrow.down", title: L("对调币种", "Swap Currencies", language: language)) {
                    let original = base
                    base = quote
                    quote = original
                }
                Divider().frame(height: 1)
                    .overlay(Palette.edge)
            }
            valueRow(converted(using: entry), currency: $quote, title: L("目标币", "To", language: language), isResult: true)
            HStack(alignment: .center, spacing: 8) {
                Group {
                    if pair.isSameCurrency {
                        Text(L("同币种换算", "Same Currency", language: language))
                    } else if let entry {
                        let formattedRate = entry.rate.formatted(.number.precision(.significantDigits(1...8)).locale(locale))
                        Text("1 \(base) = \(formattedRate) \(quote)")
                            .monospacedDigit()
                    } else {
                        Text("—")
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(Palette.muted)
                Spacer(minLength: 0)
                if !pair.isSameCurrency {
                    if refreshing { ProgressView().accessibilityLabel("正在更新汇率") }
                    else {
                        GlassIconButton(icon: "arrow.clockwise", title: L("更新汇率", "Refresh Rate", language: language)) { retry += 1 }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func pageFooter(_ entry: YahooRate?, pair: CurrencyPair, language: TravelFormatLanguage) -> some View {
        if !pair.isSameCurrency {
            HStack(spacing: 6) {
                if failed {
                    Text(entry == nil
                         ? L("汇率获取失败", "Rate unavailable", language: language)
                         : L("更新失败，显示缓存汇率", "Update failed · Cached rate", language: language))
                    Button(L("重试", "Retry", language: language)) { retry += 1 }
                        .fontWeight(.semibold)
                } else if let entry {
                    let updatedText = entry.updatedAt.formatted(.dateTime.month().day().hour().minute().locale(locale))
                    Text(L("Yahoo Finance · 更新于 \(updatedText) · 汇率仅供参考",
                           "Yahoo Finance · Updated \(updatedText) · For reference only",
                           language: language))
                } else {
                    Text(L("Yahoo Finance · 汇率仅供参考",
                           "Yahoo Finance · For reference only",
                           language: language))
                }
            }
            .font(.caption2)
            .foregroundStyle(Palette.muted)
            .multilineTextAlignment(.center)
            .padding(.top, 2)
        }
    }

    private func valueRow(_ amount: String, currency: Binding<String>, title: String, isResult: Bool) -> some View {
        HStack(spacing: 10) {
            Text(amount)
                .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(isResult ? Palette.accent : Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.45)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel(isResult ? L("换算结果 \(amount)", "Result \(amount)") : L("输入金额 \(amount)", "Amount \(amount)"))
            Menu {
                currencyPicker(title, selection: currency)
            } label: {
                Label(currency.wrappedValue, systemImage: "chevron.up.chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize()
            }
            .buttonStyle(.glass)
            .accessibilityLabel("\(title) \(currency.wrappedValue)")
        }
    }

    private var localizedInput: String {
        calculator.entry.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
    }

    private func converted(using entry: YahooRate?) -> String {
        guard let number = calculator.value,
              let rate = pair.isSameCurrency ? Decimal(1) : entry?.rate else { return "—" }
        let result = rate * number
        return result.isNaN ? "—" : result.formatted(.number.precision(.fractionLength(0...6)).locale(locale))
    }

    private var keypad: some View {
        Grid(horizontalSpacing: 9, verticalSpacing: 9) {
            GridRow {
                key(L("删除一位", "Backspace"), icon: "delete.left", action: { calculator.backspace() })
                key(L("清除", "Clear"), caption: "AC", action: { calculator = ExchangeArithmetic() })
                key(L("百分比", "Percent"), caption: "%", action: { calculator.percent() })
                operationKey(.divide)
            }
            GridRow {
                digit("7")
                digit("8")
                digit("9")
                operationKey(.multiply)
            }
            GridRow {
                digit("4")
                digit("5")
                digit("6")
                operationKey(.subtract)
            }
            GridRow {
                digit("1")
                digit("2")
                digit("3")
                operationKey(.add)
            }
            GridRow {
                key(L("正负切换", "Toggle Sign"), caption: "±", action: { calculator.negate() })
                digit("0")
                key(L("小数点", "Decimal Point"), caption: locale.decimalSeparator ?? ".", action: { calculator.decimalPoint() })
                key(L("等于", "Equals"), caption: "=", tint: Palette.accent.opacity(0.27), action: { calculator.equals() })
            }
        }
    }

    private func digit(_ value: String) -> some View {
        key(value) { calculator.digit(value) }
    }

    private func operationKey(_ operation: CalculatorOperation) -> some View {
        let selected = calculator.pending == operation
        return key(operation.title, caption: operation.rawValue, tint: Palette.amber.opacity(selected ? 0.40 : 0.16)) {
            calculator.select(operation)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func key(_ title: String, caption: String? = nil, icon: String? = nil,
                     tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let icon { Image(systemName: icon) }
                else { Text(caption ?? title) }
            }
            .font(.system(size: min(keyFont, 41), weight: .semibold, design: .rounded))
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, minHeight: 54)
            .padding(.vertical, 4)
            .contentShape(.rect(cornerRadius: 21))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(tint).interactive(), in: .rect(cornerRadius: 21))
        .accessibilityLabel(title)
    }

    @MainActor private func refresh(_ pair: CurrencyPair) async {
        failed = false
        refreshing = !pair.isSameCurrency
        guard !pair.isSameCurrency else { return }
        defer {
            if !Task.isCancelled && self.pair == pair { refreshing = false }
        }
        do {
            let entry = try await YahooExchange.fetch(pair)
            guard !Task.isCancelled, self.pair == pair else { return }
            var updated = saved
            updated[pair.key] = entry
            cache = try JSONEncoder().encode(updated)
        } catch {
            guard !Task.isCancelled, self.pair == pair else { return }
            failed = true
            DeveloperLog.shared.failure("汇率", "Yahoo Finance 汇率更新失败", error)
        }
    }
}
