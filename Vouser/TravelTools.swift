import PhotosUI
import PDFKit
import Observation
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@Model final class TravelNote {
    var text: String
    var updated: Date
    @Attribute(.externalStorage) var richTextData: Data = Data()
    @Attribute(.externalStorage) var imageArchive: Data = Data()

    init(text: String, richTextData: Data = Data(), imageArchive: Data = Data()) {
        self.text = text
        self.richTextData = richTextData
        self.imageArchive = imageArchive
        updated = .now
    }

    var images: [Data] {
        (try? JSONDecoder().decode([Data].self, from: imageArchive)) ?? []
    }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \TravelNote.updated, order: .reverse) private var notes: [TravelNote]
    @State private var query = ""
    @State private var adding = false
    @State private var editing: TravelNote?
    @State private var error: String?

    var body: some View {
        let visible = notes.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) }
        List {
            searchField
                .listRowInsets(EdgeInsets(top: 8, leading: 18, bottom: 12, trailing: 18))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .moveDisabled(true)

            Text("随记")
                .font(.largeTitle.bold())
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 12, trailing: 20))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            ForEach(visible) { note in
                Button { editing = note } label: {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(noteTitle(note))
                                .font(.headline)
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(note.updated, format: .dateTime.month().day().hour().minute())
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        }
                        if !note.text.trimmed.isEmpty {
                            Text(note.text)
                                .font(.subheadline)
                                .foregroundStyle(Palette.ink)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                        }
                        if !note.images.isEmpty {
                            NoteImageStrip(images: Array(note.images.prefix(4)))
                        }
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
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
        .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: visible.map(\.id))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("写随记", systemImage: "plus") { adding = true } }
        .sheet(isPresented: $adding) { NoteEditor(note: nil) }
        .sheet(item: $editing) { NoteEditor(note: $0) }
        .toolError($error)
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
            TextField("搜索随记", text: $query)
                .font(.subheadline)
                .submitLabel(.search)
            if !query.isEmpty {
                Button("清除搜索", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.muted)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 43)
        .glassEffect(.regular, in: .capsule)
    }

    private func noteTitle(_ note: TravelNote) -> String {
        guard let first = note.text.split(whereSeparator: \.isNewline).first else { return "图片随记" }
        let title = String(first).trimmed
        return title.isEmpty ? "图片随记" : title
    }
}

private struct NoteEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let note: TravelNote?
    @State private var editor: RichTextModel
    @State private var images: [Data]
    @State private var pickedImages: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var error: String?

    init(note: TravelNote?) {
        self.note = note
        _editor = State(initialValue: RichTextModel(data: note?.richTextData ?? Data(),
                                                   fallback: note?.text ?? ""))
        _images = State(initialValue: note?.images ?? [])
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                RichTextEditor(model: editor)
                    .accessibilityLabel("随记正文")
                if importing {
                    ProgressView("正在读取图片")
                        .font(.caption)
                        .padding(.vertical, 8)
                }
                if !images.isEmpty {
                    attachmentStrip
                }
            }
                .background(Palette.background.opacity(0.86))
                .navigationTitle(note == nil ? "写随记" : "编辑随记")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            let attributed = editor.currentAttributedText()
                            let text = attributed.string.trimmed
                            let rich = RichTextCodec.encode(attributed)
                            let archive = (try? JSONEncoder().encode(images)) ?? Data()
                            if let note {
                                note.text = text
                                note.richTextData = rich
                                note.imageArchive = archive
                                note.updated = .now
                            } else {
                                context.insert(TravelNote(text: text, richTextData: rich, imageArchive: archive))
                            }
                            do { try context.commitToolChange(); dismiss() }
                            catch { self.error = "未能保存随记，请重试。" }
                        }
                        .disabled(editor.plainText.trimmed.isEmpty && images.isEmpty)
                    }
                }
                .toolError($error)
                .safeAreaInset(edge: .bottom) { formattingBar }
                .onChange(of: pickedImages) { _, items in
                    guard !items.isEmpty else { return }
                    Task { await importImages(items) }
                }
        }
        .interactiveDismissDisabled(editor.plainText != (note?.text ?? "") || images != (note?.images ?? []))
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(Array(images.enumerated()), id: \.offset) { index, data in
                    if let image = UIImage(data: data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 104, height: 82)
                            .clipShape(.rect(cornerRadius: 13))
                            .overlay(alignment: .topTrailing) {
                                Button("移除图片", systemImage: "xmark") { images.remove(at: index) }
                                    .labelStyle(.iconOnly)
                                    .font(.caption.bold())
                                    .foregroundStyle(Palette.background)
                                    .frame(width: 25, height: 25)
                                    .background(.black.opacity(0.62), in: .circle)
                                    .padding(5)
                            }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .scrollIndicators(.hidden)
        .background(.ultraThinMaterial)
    }

    private var formattingBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                formatButton("加粗", icon: "bold") { editor.toggleBold() }
                formatButton("斜体", icon: "italic") { editor.toggleItalic() }
                formatButton("下划线", icon: "underline") { editor.toggleUnderline() }
                formatButton("标题", icon: "textformat.size") { editor.toggleHeading() }
                formatButton("复选框", icon: "checklist") { editor.insertChecklist() }
                formatButton("表格", icon: "tablecells") { editor.insertTable() }
                PhotosPicker(selection: $pickedImages, maxSelectionCount: 8, matching: .images) {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 38, height: 34)
                }
                .buttonStyle(.glass)
                .accessibilityLabel("添加图片")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
        .background(.ultraThinMaterial)
    }

    private func formatButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 38, height: 34)
        }
        .buttonStyle(.glass)
        .accessibilityLabel(title)
    }

    @MainActor
    private func importImages(_ items: [PhotosPickerItem]) async {
        importing = true
        defer {
            importing = false
            pickedImages = []
        }
        let remaining = max(0, 8 - images.count)
        guard remaining > 0 else {
            error = "每篇随记最多添加 8 张图片。"
            return
        }
        var failures = 0
        for item in items.prefix(remaining) {
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let saved = ImportedPhoto.optimizedData(data, maximumSize: 1800, preserveDetail: false) else {
                    failures += 1
                    continue
                }
                images.append(saved)
            } catch {
                failures += 1
            }
        }
        if items.count > remaining || failures > 0 {
            error = "部分图片无法加入，请确认每篇随记不超过 8 张。"
        }
    }
}

private struct NoteImageStrip: View {
    let images: [Data]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(images.enumerated()), id: \.offset) { _, data in
                if let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 48, height: 38)
                        .clipShape(.rect(cornerRadius: 8))
                }
            }
        }
        .accessibilityLabel("\(images.count) 张随记图片")
    }
}

private struct RichTextEditor: UIViewRepresentable {
    let model: RichTextModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.textColor = UIColor(Palette.ink)
        textView.tintColor = UIColor(Palette.accent)
        textView.font = UIFont.preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 13, bottom: 20, right: 13)
        textView.keyboardDismissMode = .interactive
        textView.allowsEditingTextAttributes = true
        textView.typingAttributes = RichTextModel.baseAttributes
        model.attach(to: textView)
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.model = model
        if model.textView !== textView {
            model.attach(to: textView)
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var model: RichTextModel

        init(model: RichTextModel) {
            self.model = model
        }

        func textViewDidChange(_ textView: UITextView) {
            model.plainText = textView.text
        }
    }
}

@MainActor
@Observable
private final class RichTextModel {
    nonisolated static let baseAttributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.preferredFont(forTextStyle: .body),
        .foregroundColor: UIColor.label
    ]

    @ObservationIgnored weak var textView: UITextView?
    @ObservationIgnored private var initialText: NSAttributedString
    var plainText: String

    init(data: Data, fallback: String) {
        let document = RichTextCodec.decode(data, fallback: fallback)
        initialText = document
        plainText = document.string
    }

    func attach(to textView: UITextView) {
        self.textView = textView
        if textView.attributedText.length == 0 && !initialText.string.isEmpty {
            textView.attributedText = initialText
        }
        textView.typingAttributes = Self.baseAttributes
        plainText = textView.text
    }

    func currentAttributedText() -> NSAttributedString {
        textView?.attributedText ?? initialText
    }

    func toggleBold() {
        toggleFontTrait(.traitBold)
    }

    func toggleItalic() {
        toggleFontTrait(.traitItalic)
    }

    func toggleUnderline() {
        guard let textView else { return }
        let range = textView.selectedRange
        if range.length == 0 {
            let current = textView.typingAttributes[.underlineStyle] as? Int ?? 0
            textView.typingAttributes[.underlineStyle] = current == 0 ? NSUnderlineStyle.single.rawValue : 0
            return
        }
        let current = textView.textStorage.attribute(.underlineStyle, at: range.location,
                                                     effectiveRange: nil) as? Int ?? 0
        textView.textStorage.addAttribute(.underlineStyle,
                                          value: current == 0 ? NSUnderlineStyle.single.rawValue : 0,
                                          range: range)
        textView.selectedRange = range
        plainText = textView.text
    }

    func toggleHeading() {
        guard let textView else { return }
        let range = paragraphRange(in: textView)
        guard range.length > 0 else { return }
        let font = textView.textStorage.attribute(.font, at: range.location,
                                                   effectiveRange: nil) as? UIFont
            ?? UIFont.preferredFont(forTextStyle: .body)
        let isHeading = font.pointSize >= 24
        let updated = isHeading
            ? UIFont.systemFont(ofSize: 17, weight: .regular)
            : UIFont.systemFont(ofSize: 28, weight: .semibold)
        textView.textStorage.addAttribute(.font, value: updated, range: range)
        textView.selectedRange = range
        plainText = textView.text
    }

    func insertChecklist() {
        guard let textView else { return }
        let attributed = NSMutableAttributedString(attributedString: textView.attributedText)
        let string = attributed.string as NSString
        let range = paragraphRange(in: textView)
        let lines = lineRanges(in: string, range: range)
        let allChecked = !lines.isEmpty && lines.allSatisfy {
            string.substring(with: $0).hasPrefix("☐ ")
        }
        for line in lines.reversed() {
            if allChecked {
                let prefix = NSRange(location: line.location, length: 2)
                if NSMaxRange(prefix) <= attributed.length { attributed.deleteCharacters(in: prefix) }
            } else {
                let font = attributed.length > 0
                    ? (attributed.attribute(.font, at: min(line.location, attributed.length - 1),
                                            effectiveRange: nil) as? UIFont
                        ?? UIFont.preferredFont(forTextStyle: .body))
                    : UIFont.preferredFont(forTextStyle: .body)
                attributed.insert(NSAttributedString(string: "☐ ", attributes: [.font: font]),
                                  at: line.location)
            }
        }
        textView.attributedText = attributed
        textView.selectedRange = NSRange(location: min(attributed.length, range.location + (allChecked ? 0 : 2)),
                                         length: 0)
        plainText = textView.text
    }

    func insertTable() {
        guard let textView else { return }
        let range = textView.selectedRange
        let template = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        template.append(NSAttributedString(string: "标题\t说明\n", attributes: [
            .paragraphStyle: paragraph,
            .font: UIFont.monospacedSystemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: UIColor(Palette.accent),
            .backgroundColor: UIColor(Palette.accent).withAlphaComponent(0.10)
        ]))
        template.append(NSAttributedString(string: "────────\t────────\n", attributes: [
            .paragraphStyle: paragraph,
            .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: UIColor(Palette.muted)
        ]))
        template.append(NSAttributedString(string: "内容\t内容\n", attributes: [
            .paragraphStyle: paragraph,
            .font: UIFont.monospacedSystemFont(ofSize: 15, weight: .regular),
            .foregroundColor: UIColor(Palette.ink)
        ]))
        let attributed = NSMutableAttributedString(attributedString: textView.attributedText)
        if range.length > 0 {
            attributed.replaceCharacters(in: range, with: template)
        } else {
            attributed.insert(template, at: min(range.location, attributed.length))
        }
        textView.attributedText = attributed
        textView.selectedRange = NSRange(location: min(attributed.length, range.location + template.length),
                                         length: 0)
        plainText = textView.text
    }

    private func toggleFontTrait(_ trait: UIFontDescriptor.SymbolicTraits) {
        guard let textView else { return }
        let range = textView.selectedRange
        if range.length == 0 {
            let font = textView.typingAttributes[.font] as? UIFont ?? UIFont.preferredFont(forTextStyle: .body)
            textView.typingAttributes[.font] = toggled(font, trait: trait)
            return
        }
        textView.textStorage.beginEditing()
        textView.textStorage.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let font = value as? UIFont ?? UIFont.preferredFont(forTextStyle: .body)
            textView.textStorage.addAttribute(.font, value: toggled(font, trait: trait), range: subrange)
        }
        textView.textStorage.endEditing()
        textView.selectedRange = range
        plainText = textView.text
    }

    private func toggled(_ font: UIFont, trait: UIFontDescriptor.SymbolicTraits) -> UIFont {
        var traits = font.fontDescriptor.symbolicTraits
        if traits.contains(trait) { traits.remove(trait) } else { traits.insert(trait) }
        guard let descriptor = font.fontDescriptor.withSymbolicTraits(traits) else { return font }
        return UIFont(descriptor: descriptor, size: font.pointSize)
    }

    private func paragraphRange(in textView: UITextView) -> NSRange {
        let source = textView.text as NSString
        let selection = textView.selectedRange
        let location = min(selection.location, source.length)
        let length = min(selection.length, source.length - location)
        return source.lineRange(for: NSRange(location: location, length: length))
    }

    private func lineRanges(in source: NSString, range: NSRange) -> [NSRange] {
        if range.length == 0 { return [range] }
        var result: [NSRange] = []
        var location = range.location
        while location < NSMaxRange(range) {
            let line = source.lineRange(for: NSRange(location: location, length: 0))
            result.append(line)
            guard NSMaxRange(line) > location else { break }
            location = NSMaxRange(line)
        }
        return result
    }
}

private enum RichTextCodec {
    static func decode(_ data: Data, fallback: String) -> NSAttributedString {
        if !data.isEmpty,
           let decoded = try? NSAttributedString(
            data: data,
            options: [
                .documentType: NSAttributedString.DocumentType.html,
                .characterEncoding: String.Encoding.utf8.rawValue
            ],
            documentAttributes: nil
           ) {
            return decoded
        }
        return NSAttributedString(string: fallback, attributes: RichTextModel.baseAttributes)
    }

    static func encode(_ attributed: NSAttributedString) -> Data {
        let range = NSRange(location: 0, length: attributed.length)
        return (try? attributed.data(from: range, documentAttributes: [
            .documentType: NSAttributedString.DocumentType.html,
            .characterEncoding: String.Encoding.utf8.rawValue
        ])) ?? Data()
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
