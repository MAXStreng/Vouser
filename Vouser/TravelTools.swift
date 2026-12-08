import PhotosUI
import PDFKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

@Model final class TravelNote {
    var text: String
    var updated: Date
    init(text: String) { self.text = text; updated = .now }
}

@Model final class WalletDocument {
    var name: String
    var isPDF: Bool
    var added: Date
    @Attribute(.externalStorage) var contents: Data
    init(name: String, isPDF: Bool, contents: Data) {
        self.name = name
        self.isPDF = isPDF
        self.contents = contents
        added = .now
    }
}

@Model final class TravelExpense {
    var name: String
    var currency: String
    var amount: Decimal
    var added: Date
    init(name: String, currency: String, amount: Decimal) {
        self.name = name
        self.currency = currency
        self.amount = amount
        added = .now
    }
}

private let toolCurrencies = ["CNY", "JPY", "USD", "EUR", "GBP", "HKD", "SGD", "KRW", "THB", "AUD", "CAD", "CHF", "TWD"]

private func currencyPicker(_ title: String, selection: Binding<String>) -> some View {
    Picker(title, selection: selection) {
        ForEach(toolCurrencies, id: \.self) { code in Text(code).tag(code) }
    }
}

private enum ToolKind: String, CaseIterable, Identifiable {
    case wallet = "票券与证件夹", exchange = "汇率计算", notes = "随记", expenses = "费用计算器"
    var id: Self { self }
    var appearance: (icon: String, color: Color) {
        switch self {
        case .wallet: ("ticket.fill", Palette.accent)
        case .exchange: ("arrow.left.arrow.right", Palette.amber)
        case .notes: ("pencil.line", Palette.violet)
        case .expenses: ("plus.forwardslash.minus", Palette.success)
        }
    }
}

struct TravelToolCards: View {
    @Environment(TripStore.self) private var trips
    @Environment(\.dynamicTypeSize) private var size
    @Query private var documents: [WalletDocument]
    @Query private var notes: [TravelNote]
    @Query private var expenses: [TravelExpense]
    @AppStorage("toolBaseCurrency") private var base = "JPY"
    @AppStorage("toolQuoteCurrency") private var quote = "CNY"

    private var ticketCount: Int {
        trips.trips.reduce(documents.count) { count, trip in count + trip.stops.reduce(0) { $0 + $1.tickets.count } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("出行随手工具")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.muted)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                     count: size.isAccessibilitySize ? 1 : 2), spacing: 10) {
                ForEach(ToolKind.allCases) { kind in
                    NavigationLink {
                        switch kind {
                        case .wallet: WalletPage()
                        case .exchange: ExchangePage()
                        case .notes: NotesPage()
                        case .expenses: ExpensePage()
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 11) {
                            HStack {
                                Image(systemName: kind.appearance.icon)
                                    .foregroundStyle(kind.appearance.color)
                                    .frame(width: 33, height: 33)
                                    .background(kind.appearance.color.opacity(0.13), in: .rect(cornerRadius: 10))
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(Palette.muted)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(kind.rawValue).font(.headline)
                                Text(summary(kind)).font(.caption).foregroundStyle(Palette.muted)
                            }
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
                        .contentShape(.rect(cornerRadius: 20))
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
                }
            }
        }
    }

    private func summary(_ kind: ToolKind) -> String {
        switch kind {
        case .wallet: ticketCount > 0 ? "\(ticketCount) 份票券与证件" : "收藏票券与证件"
        case .exchange: "\(base) → \(quote)"
        case .notes: notes.isEmpty ? "记录旅途见闻" : "\(notes.count) 篇随记"
        case .expenses: expenses.isEmpty ? "记账与均摊" : "已记录 \(expenses.count) 笔"
        }
    }
}

private struct RateQuote: Codable {
    let base: String
    let quote: String
    let date: String
    let rate: Decimal
}

private struct ExchangePage: View {
    @AppStorage("toolBaseCurrency") private var base = "JPY"
    @AppStorage("toolQuoteCurrency") private var quote = "CNY"
    @AppStorage("travelRateCache") private var cache = Data()
    @State private var amount: Decimal? = 100
    @State private var refreshing = false
    @State private var failed = false
    @State private var retry = 0
    private var pair: String { "\(base)/\(quote)" }
    private var saved: [String: RateQuote] {
        (try? JSONDecoder().decode([String: RateQuote].self, from: cache)) ?? [:]
    }

    var body: some View {
        Form {
            Section {
                currencyPicker("原币", selection: $base)
                currencyPicker("目标币", selection: $quote)
                Button("对调币种", systemImage: "arrow.up.arrow.down") {
                    let oldBase = base
                    base = quote
                    quote = oldBase
                }
                TextField("换算金额", value: $amount, format: .number)
                    .keyboardType(.decimalPad)
            }
            Section("换算结果") {
                if let rate = base == quote ? Decimal(1) : saved[pair]?.rate, let amount, amount >= 0 {
                    Text((amount * rate).formatted(.currency(code: quote)))
                        .font(.title.bold()).monospacedDigit().foregroundStyle(Palette.accent)
                } else {
                    Text("—").font(.title)
                }
                if base != quote {
                    if let entry = saved[pair] {
                        Text("1 \(base) = \(entry.rate.formatted(.number.precision(.significantDigits(1...8)))) \(quote)")
                        Text("Frankfurter 参考汇率 · \(entry.date)").font(.caption).foregroundStyle(.secondary)
                    }
                    if failed {
                        Text(saved[pair] == nil ? "暂时无法获取汇率，请联网重试。" : "未能更新，已使用上次保存的汇率。")
                            .font(.footnote)
                    }
                    if refreshing { ProgressView("更新汇率") }
                    else { Button("更新汇率") { retry += 1 } }
                }
            }
        }
        .navigationTitle("汇率计算")
        .task(id: "\(pair)-\(retry)") { await refresh() }
    }

    @MainActor private func refresh() async {
        let key = pair
        let source = base
        let target = quote
        failed = false
        refreshing = source != target
        guard source != target, toolCurrencies.contains(source), toolCurrencies.contains(target),
              let url = URL(string: "https://api.frankfurter.dev/v2/rate/\(key)") else { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let entry = try JSONDecoder().decode(RateQuote.self, from: data)
            guard entry.base == source, entry.quote == target, entry.rate > 0 else { throw URLError(.cannotParseResponse) }
            guard !Task.isCancelled, key == pair else { return }
            var all = saved
            all[key] = entry
            cache = try JSONEncoder().encode(all)
        } catch {
            guard !Task.isCancelled, key == pair else { return }
            failed = true
        }
        refreshing = false
    }
}

// Each edit is committed before the editor is dismissed.
private extension ModelContext {
    func commitToolChange() throws {
        do { try save() }
        catch { rollback(); throw error }
    }
}

private extension View {
    func toolError(_ message: Binding<String?>) -> some View {
        alert("操作未完成", isPresented: Binding(get: { message.wrappedValue != nil },
                                           set: { if !$0 { message.wrappedValue = nil } })) {
            Button("好") { message.wrappedValue = nil }
        } message: { Text(message.wrappedValue ?? "") }
    }
}

private struct NotesPage: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \TravelNote.updated, order: .reverse) private var notes: [TravelNote]
    @State private var query = ""
    @State private var adding = false
    @State private var editing: TravelNote?
    @State private var error: String?

    var body: some View {
        let visible = notes.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) }
        List {
            ForEach(visible) { note in
                Button { editing = note } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(note.text).lineLimit(2).foregroundStyle(.primary)
                        Text(note.updated, format: .dateTime.year().month().day().hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    Button("删除", role: .destructive) {
                        context.delete(note)
                        do { try context.commitToolChange() } catch { self.error = "未能删除随记。" }
                    }
                }
            }
        }
        .overlay {
            if notes.isEmpty {
                ContentUnavailableView("还没有随记", systemImage: "square.and.pencil", description: Text("点右上角加号，记下旅途中想留住的一刻。"))
            } else if visible.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .searchable(text: $query, prompt: "搜索随记")
        .navigationTitle("随记")
        .toolbar { Button("写随记", systemImage: "plus") { adding = true } }
        .sheet(isPresented: $adding) { NoteEditor(note: nil) }
        .sheet(item: $editing) { NoteEditor(note: $0) }
        .toolError($error)
    }
}

private struct NoteEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let note: TravelNote?
    @State private var text: String
    @State private var error: String?
    init(note: TravelNote?) {
        self.note = note
        _text = State(initialValue: note?.text ?? "")
    }

    var body: some View {
        NavigationStack {
            TextEditor(text: $text).padding().accessibilityLabel("随记正文")
                .navigationTitle(note == nil ? "写随记" : "编辑随记")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            if let note {
                                note.text = text.trimmed
                                note.updated = .now
                            } else { context.insert(TravelNote(text: text.trimmed)) }
                            do { try context.commitToolChange(); dismiss() }
                            catch { self.error = "未能保存随记，请重试。" }
                        }
                        .disabled(text.trimmed.isEmpty)
                    }
                }
                .toolError($error)
        }
        .interactiveDismissDisabled(text.trimmed != (note?.text ?? ""))
    }
}

private struct WalletPage: View {
    @Environment(TripStore.self) private var trips
    @Environment(\.modelContext) private var context
    @Query(sort: \WalletDocument.added, order: .reverse) private var documents: [WalletDocument]
    @State private var adding = false
    @State private var ticket: Ticket?
    @State private var viewing: WalletDocument?
    @State private var error: String?

    var body: some View {
        List {
            Section("我的文件") {
                if documents.isEmpty {
                    Button("添加票券或证件", systemImage: "plus") { adding = true }
                }
                ForEach(documents) { doc in
                    Button { viewing = doc } label: {
                        Label(doc.name, systemImage: doc.isPDF ? "doc.richtext" : "photo")
                    }
                    .swipeActions {
                        Button("删除", role: .destructive) {
                            context.delete(doc)
                            do { try context.commitToolChange() } catch { self.error = "未能删除文件。" }
                        }
                    }
                }
            }
            ForEach(trips.trips) { trip in
                let stops = trip.stops.filter { !$0.tickets.isEmpty }
                if !stops.isEmpty {
                    Section(trip.title) {
                        ForEach(stops) { stop in
                            ForEach(stop.tickets) { item in
                                Button { ticket = item } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Label(item.title, systemImage: "ticket")
                                        Text(stop.title).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("票券与证件夹")
        .toolbar { Button("添加文件", systemImage: "plus") { adding = true } }
        .sheet(isPresented: $adding) { DocumentImporter() }
        .sheet(item: $ticket) { TicketPreview(ticket: $0) }
        .sheet(item: $viewing) { doc in
            if doc.isPDF { DocumentPDFPreview(document: doc) }
            else { TicketPreview(ticket: Ticket(title: doc.name, image: doc.contents)) }
        }
        .toolError($error)
    }
}

private struct DocumentPDFPreview: View {
    @Environment(\.dismiss) private var dismiss
    let document: WalletDocument
    var body: some View {
        NavigationStack {
            PDFSurface(data: document.contents)
                .navigationTitle(document.name).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { dismiss() } }
        }
    }

    private struct PDFSurface: UIViewRepresentable {
        let data: Data
        func makeUIView(context: Context) -> PDFView {
            let view = PDFView()
            view.document = PDFDocument(data: data)
            view.autoScales = true
            return view
        }
        func updateUIView(_ view: PDFView, context: Context) {}
    }
}

private struct DocumentImporter: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var name = ""
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var busy = false
    @State private var data: Data?
    @State private var isPDF = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("选择文件") {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("从相册选择", systemImage: "photo")
                    }
                    Button("从文件导入图片或 PDF", systemImage: "folder") { importing = true }
                }
                .disabled(busy)
                Section {
                    TextField("文件名称", text: $name)
                    if busy { ProgressView("正在读取") }
                    else if let data {
                        Label(isPDF ? "PDF 已就绪" : "图片已就绪", systemImage: "checkmark.circle")
                        Text(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("添加票券或证件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        guard let data else { return }
                        context.insert(WalletDocument(name: name.trimmed, isPDF: isPDF, contents: data))
                        do { try context.commitToolChange(); dismiss() }
                        catch { self.error = "未能保存文件，请重试。" }
                    }.disabled(busy || data == nil || name.trimmed.isEmpty)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image]) { result in
                do {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
                    try prepare(bytes, suggestedName: url.deletingPathExtension().lastPathComponent,
                                pdf: url.pathExtension.lowercased() == "pdf")
                } catch CocoaError.userCancelled { }
                catch { self.error = "无法读取该文件，请选择可打开的 PDF 或图片。" }
            }
            .task(id: photo) {
                guard let photo else { return }
                busy = true
                defer { busy = false }
                do {
                    guard let bytes = try await photo.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                    try Task.checkCancellation()
                    try prepare(bytes, suggestedName: "旅行凭证", pdf: false)
                } catch {
                    if !Task.isCancelled { self.error = "无法读取所选照片。" }
                }
            }
            .toolError($error)
        }
    }

    private func prepare(_ bytes: Data, suggestedName: String, pdf: Bool) throws {
        if pdf {
            guard let document = PDFDocument(data: bytes), !document.isLocked, document.pageCount > 0
            else { throw CocoaError(.fileReadCorruptFile) }
            data = bytes
        } else {
            guard let image = ImportedPhoto.optimizedData(bytes, maximumSize: 2800, preserveDetail: true)
            else { throw CocoaError(.fileReadCorruptFile) }
            data = image
        }
        isPDF = pdf
        if name.trimmed.isEmpty { name = suggestedName }
    }
}

private struct ExpensePage: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \TravelExpense.added, order: .reverse) private var expenses: [TravelExpense]
    @AppStorage("expenseCurrency") private var currency = "CNY"
    @AppStorage("expensePeople") private var people = 1
    @State private var name = ""
    @State private var amount: Decimal?
    @State private var error: String?

    var body: some View {
        let entries = expenses.filter { $0.currency == currency }
        let total = entries.reduce(Decimal.zero) { $0 + $1.amount }
        Form {
            Section("费用汇总") {
                currencyPicker("账本币种", selection: $currency)
                LabeledContent("合计", value: total.formatted(.currency(code: currency)))
                Stepper("均摊人数 · \(people)", value: $people, in: 1...99)
                LabeledContent("人均约", value: (total / Decimal(max(people, 1))).formatted(.currency(code: currency)))
            }
            Section("记一笔") {
                TextField("用途，例如交通或午餐", text: $name)
                TextField("金额（\(currency)）", value: $amount, format: .number).keyboardType(.decimalPad)
                Button("添加费用", systemImage: "plus") {
                    guard let amount, amount > 0, !name.trimmed.isEmpty else { return }
                    context.insert(TravelExpense(name: name.trimmed, currency: currency, amount: amount))
                    do {
                        try context.commitToolChange()
                        name = ""
                        self.amount = nil
                    } catch { self.error = "未能保存费用。" }
                }
                .disabled(name.trimmed.isEmpty || (amount ?? 0) <= 0)
            }
            Section("\(currency) 明细") {
                if entries.isEmpty { Text("这个币种还没有费用记录。").foregroundStyle(.secondary) }
                ForEach(entries) { entry in
                    LabeledContent {
                        Text(entry.amount.formatted(.currency(code: entry.currency))).monospacedDigit()
                    } label: {
                        Text(entry.name)
                        Text(entry.added, format: .dateTime.month().day())
                    }
                    .swipeActions {
                        Button("删除", role: .destructive) {
                            context.delete(entry)
                            do { try context.commitToolChange() } catch { self.error = "未能删除费用。" }
                        }
                    }
                }
            }
        }
        .navigationTitle("费用计算器")
        .scrollDismissesKeyboard(.interactively)
        .toolError($error)
    }
}
