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
    var cardID: UUID?
    var tripID: UUID?
    var categoryID: String?
    var sortOrder: Int?
    var subtitle: String?
    var referenceCode: String?
    var note: String?
    var toneRaw: String?
    var pinnedAt: Date?

    init(name: String, isPDF: Bool, contents: Data,
         tripID: UUID? = nil, categoryID: String? = nil, sortOrder: Int? = nil,
         subtitle: String? = nil, referenceCode: String? = nil, note: String? = nil,
         toneRaw: String? = nil, pinnedAt: Date? = nil) {
        self.name = name
        self.isPDF = isPDF
        self.contents = contents
        added = .now
        cardID = UUID()
        self.tripID = tripID
        self.categoryID = categoryID
        self.sortOrder = sortOrder
        self.subtitle = subtitle
        self.referenceCode = referenceCode
        self.note = note
        self.toneRaw = toneRaw
        self.pinnedAt = pinnedAt
    }

    var stableCardID: String {
        cardID?.uuidString ?? String(describing: persistentModelID)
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

let toolCurrencies = TravelHomeCurrency.supportedCodes

func currencyPicker(_ title: String, selection: Binding<String>) -> some View {
    Picker(LocalizedStringKey(title), selection: selection) {
        ForEach(toolCurrencies, id: \.self) { code in Text(code).tag(code) }
    }
}

private enum ToolKind: String, CaseIterable, Identifiable {
    case wallet, exchange, notes, expenses
    var id: Self { self }

    var title: String {
        switch self {
        case .wallet: L("票券与证件夹", "Ticket & ID Wallet")
        case .exchange: L("汇率计算", "Exchange Rate")
        case .notes: L("随记", "Notes")
        case .expenses: L("旅行账本", "Travel Ledger")
        }
    }

    var appearance: (icon: String, color: Color) {
        switch self {
        case .wallet: ("ticket.fill", Palette.accent)
        case .exchange: ("arrow.left.arrow.right", Palette.amber)
        case .notes: ("pencil.line", Palette.violet)
        case .expenses: ("book.closed.fill", Palette.success)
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
    @State private var ledgerStore = TravelLedgerStore.shared

    private var ticketCount: Int {
        trips.trips.reduce(documents.count) { count, trip in count + trip.stops.reduce(0) { $0 + $1.tickets.count } }
    }

    var body: some View {
        let _ = LanguageManager.shared.current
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
                                Text(kind.title).font(.headline)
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
        .task {
            ledgerStore.migrateLegacyExpensesIfNeeded(expenses)
        }
    }

    private func summary(_ kind: ToolKind) -> String {
        switch kind {
        case .wallet:
            return ticketCount > 0
                ? L("\(ticketCount) 份票券与证件", "\(ticketCount) cards & passes")
                : L("收藏票券与证件", "Passes & documents")
        case .exchange:
            return "\(base) → \(quote)"
        case .notes:
            return notes.isEmpty
                ? L("记录旅途见闻", "Jot down memories")
                : L("\(notes.count) 篇随记", "\(notes.count) notes")
        case .expenses:
            let bookCount = ledgerStore.books.count
            let entryCount = ledgerStore.books.reduce(0) { $0 + $1.entries.count }
            if bookCount == 0 {
                return L("多账本记账与 AA 均摊", "Ledgers & AA Split")
            }
            return L("\(bookCount) 本账本 · \(entryCount) 笔", "\(bookCount) books · \(entryCount) entries")
        }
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
                        do { try context.commitToolChange() } catch { self.error = L("未能删除随记。", "Couldn't delete note.") }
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
        guard let first = note.text.split(whereSeparator: \.isNewline).first else { return L("图片随记", "Photo Note") }
        let title = String(first).trimmed
        return title.isEmpty ? L("图片随记", "Photo Note") : title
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
                .navigationTitle(LocalizedStringKey(note == nil ? "写随记" : "编辑随记"))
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
                            catch { self.error = L("未能保存随记，请重试。", "Couldn't save note. Please try again.") }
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
            error = L("每篇随记最多添加 8 张图片。", "Up to 8 photos per note.")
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
            error = L("部分图片无法加入，请确认每篇随记不超过 8 张。", "Some photos couldn't be added (limit 8 per note).")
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
        .accessibilityLabel(L("\(images.count) 张随记图片", "\(images.count) note photos"))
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

private extension String {
    var nonEmptyTrimmed: String? {
        let value = trimmed
        return value.isEmpty ? nil : value
    }
}

private extension WalletCardTone {
    var color: Color {
        switch self {
        case .accent: Palette.accent
        case .aqua: Palette.aqua
        case .violet: Palette.violet
        case .amber: Palette.amber
        case .success: Palette.success
        case .muted: Palette.muted
        }
    }
}

@MainActor
@Observable
private final class WalletCategoryStore {
    static let shared = WalletCategoryStore()

    private(set) var catalog: WalletCategoryCatalog
    @ObservationIgnored private let fileURL: URL

    var categories: [WalletCategory] { catalog.categories }

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        fileURL = support.appendingPathComponent("Vouser/wallet_categories.json")
        do {
            let data = try Data(contentsOf: fileURL)
            catalog = try JSONDecoder().decode(WalletCategoryCatalog.self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            catalog = WalletCategoryCatalog()
        } catch {
            catalog = WalletCategoryCatalog()
            DeveloperLog.shared.failure("票券分类", "读取分类失败", error)
        }
    }

    func category(for rawID: String?) -> WalletCategory {
        catalog.category(for: rawID)
    }

    func resolvedCategoryID(_ rawID: String?) -> String {
        catalog.resolvedCategoryID(rawID)
    }

    @discardableResult
    func addCustom(name: String, icon: String, tone: WalletCardTone) -> WalletCategory? {
        var next = catalog
        guard let created = next.addCustom(name: name, icon: icon, tone: tone),
              persist(next) else { return nil }
        return created
    }

    @discardableResult
    func update(id: String, name: String, icon: String, tone: WalletCardTone) -> Bool {
        var next = catalog
        guard next.update(id: id, name: name, icon: icon, tone: tone) else { return false }
        return persist(next)
    }

    @discardableResult
    func delete(id: String) -> Bool {
        var next = catalog
        guard next.delete(id: id) else { return false }
        return persist(next)
    }

    @discardableResult
    func move(fromOffsets source: IndexSet, toOffset destination: Int) -> Bool {
        var next = catalog
        next.move(fromOffsets: source, toOffset: destination)
        return persist(next)
    }

    @discardableResult
    func restoreDefaults() -> Bool {
        var next = catalog
        next.restoreDefaults()
        return persist(next)
    }

    @discardableResult
    private func persist(_ updated: WalletCategoryCatalog) -> Bool {
        let previous = catalog
        catalog = updated
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(updated).write(to: fileURL, options: .atomic)
            return true
        } catch {
            catalog = previous
            DeveloperLog.shared.failure("票券分类", "写入分类失败", error)
            return false
        }
    }
}

private enum WalletPreviewCache {
    private static let images: NSCache<NSData, UIImage> = {
        let cache = NSCache<NSData, UIImage>()
        cache.totalCostLimit = 30 * 1024 * 1024
        return cache
    }()

    static func thumbnail(for data: Data, isPDF: Bool, targetSize: CGSize) -> UIImage? {
        guard !data.isEmpty else { return nil }
        let key = data as NSData
        if let cached = images.object(forKey: key) { return cached }
        let rendered: UIImage?
        if isPDF {
            rendered = PDFDocument(data: data)?.page(at: 0)?.thumbnail(of: targetSize, for: .mediaBox)
        } else {
            rendered = UIImage(data: data)
        }
        guard let rendered else { return nil }
        let cost = Int(rendered.size.width * rendered.size.height * rendered.scale * rendered.scale * 4)
        images.setObject(rendered, forKey: key, cost: max(cost, 1))
        return rendered
    }
}

private enum WalletTripScope: Identifiable, Hashable {
    case general
    case trip(UUID)

    var id: String {
        switch self {
        case .general: "general"
        case .trip(let tripID): "trip-\(tripID.uuidString)"
        }
    }

    var tripID: UUID? {
        switch self {
        case .general: nil
        case .trip(let id): id
        }
    }
}

private struct WalletCardItem: Identifiable {
    enum Source {
        case document(WalletDocument)
        case stopTicket(tripID: UUID, tripTitle: String, stopID: UUID, stopTitle: String,
                        stopKind: StopKind, stopDate: Date, stopBookingCode: String?, ticket: Ticket)
    }

    let source: Source
    let category: WalletCategory
    let tripTitle: String?

    var id: String {
        switch source {
        case .document(let doc): "doc-\(doc.stableCardID)"
        case .stopTicket(let tripID, _, let stopID, _, _, _, _, let ticket):
            "stop-\(tripID.uuidString)-\(stopID.uuidString)-\(ticket.id.uuidString)"
        }
    }

    var title: String {
        switch source {
        case .document(let doc): doc.name.nonEmptyTrimmed ?? L("未命名凭证", "Untitled Pass")
        case .stopTicket(_, _, _, _, _, _, _, let ticket): ticket.title.nonEmptyTrimmed ?? L("未命名票券", "Untitled Ticket")
        }
    }

    var subtitle: String? {
        switch source {
        case .document(let doc): doc.subtitle?.nonEmptyTrimmed
        case .stopTicket(_, _, _, let stopTitle, _, _, _, _): stopTitle.nonEmptyTrimmed
        }
    }

    var categoryID: String { category.id }

    var tripID: UUID? {
        switch source {
        case .document(let doc): doc.tripID
        case .stopTicket(let tripID, _, _, _, _, _, _, _): tripID
        }
    }

    var stopTitle: String? {
        if case .stopTicket(_, _, _, let stopTitle, _, _, _, _) = source { return stopTitle }
        return nil
    }

    var referenceCode: String? {
        switch source {
        case .document(let doc): return doc.referenceCode?.nonEmptyTrimmed
        case .stopTicket(_, _, _, _, _, _, let stopBookingCode, let ticket):
            if let explicit = ticket.walletCode { return explicit.nonEmptyTrimmed }
            return stopBookingCode?.nonEmptyTrimmed
        }
    }

    var note: String? {
        switch source {
        case .document(let doc): doc.note?.nonEmptyTrimmed
        case .stopTicket(_, _, _, _, _, _, _, let ticket): ticket.walletNote?.nonEmptyTrimmed
        }
    }

    var isPDF: Bool {
        if case .document(let doc) = source { return doc.isPDF }
        return false
    }

    var attachmentData: Data {
        switch source {
        case .document(let doc): doc.contents
        case .stopTicket(_, _, _, _, _, _, _, let ticket): ticket.image
        }
    }

    var hasAttachment: Bool { !attachmentData.isEmpty }

    var added: Date {
        switch source {
        case .document(let doc): doc.added
        case .stopTicket(_, _, _, _, _, let stopDate, _, _): stopDate
        }
    }

    var sortOrder: Int? {
        switch source {
        case .document(let doc): doc.sortOrder
        case .stopTicket(_, _, _, _, _, _, _, let ticket): ticket.walletSortOrder
        }
    }

    var pinnedAt: Date? {
        switch source {
        case .document(let doc): doc.pinnedAt
        case .stopTicket(_, _, _, _, _, _, _, let ticket): ticket.walletPinnedAt
        }
    }

    var toneOverride: WalletCardTone? {
        let raw: String? = switch source {
        case .document(let doc): doc.toneRaw
        case .stopTicket(_, _, _, _, _, _, _, let ticket): ticket.walletToneRaw
        }
        return raw.flatMap(WalletCardTone.init(rawValue:))
    }

    var tone: WalletCardTone { toneOverride ?? category.tone }

    var isFromItinerary: Bool {
        if case .stopTicket = source { return true }
        return false
    }

    var sortKey: WalletCardSortKey {
        WalletCardSortKey(id: id, title: title, added: added, sortOrder: sortOrder, pinnedAt: pinnedAt)
    }

    func matches(_ query: String, tripTitle: String?) -> Bool {
        let needle = query.trimmed
        guard !needle.isEmpty else { return true }
        return title.localizedStandardContains(needle)
            || (subtitle?.localizedStandardContains(needle) == true)
            || (referenceCode?.localizedStandardContains(needle) == true)
            || (note?.localizedStandardContains(needle) == true)
            || category.displayName().localizedStandardContains(needle)
            || (tripTitle?.localizedStandardContains(needle) == true)
    }
}

private struct WalletDeckSection: Identifiable {
    let id: String
    let title: String
    let icon: String
    let tone: WalletCardTone
    let cards: [WalletCardItem]
    let category: WalletCategory?
    let tripScope: WalletTripScope?
}

private struct WalletPage: View {
    private enum EditorRoute: Identifiable {
        case add(categoryID: String?, tripID: UUID?)
        case edit(WalletCardItem)

        var id: String {
            switch self {
            case .add(let categoryID, let tripID):
                "add-\(categoryID ?? "none")-\(tripID?.uuidString ?? "none")"
            case .edit(let item): "edit-\(item.id)"
            }
        }
    }

    private struct ReorderScope: Identifiable {
        let id = UUID()
        let title: String
        let sections: [WalletDeckSection]
    }

    @Environment(TripStore.self) private var trips
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \WalletDocument.added, order: .reverse) private var documents: [WalletDocument]
    @State private var categoryStore = WalletCategoryStore.shared

    @AppStorage("walletGroupingMode") private var groupingRaw = WalletGroupingMode.content.rawValue
    @AppStorage("walletSortMode") private var sortRaw = WalletSortMode.manual.rawValue
    @AppStorage("walletDeckStyle") private var deckStyle = "stacked"

    @State private var query = ""
    @State private var selectedCategoryFilter: String?
    @State private var selectedTripFilter: WalletTripScope?
    @State private var expandedDeckIDs: Set<String> = []
    @State private var editorRoute: EditorRoute?
    @State private var detailCard: WalletCardItem?
    @State private var showCategoryManager = false
    @State private var quickCategoryEditor = false
    @State private var reorderScope: ReorderScope?
    @State private var cardToDelete: WalletCardItem?
    @State private var categoryToDelete: WalletCategory?
    @State private var error: String?

    private var grouping: WalletGroupingMode {
        WalletGroupingMode(rawValue: groupingRaw) ?? .content
    }

    private var sortMode: WalletSortMode {
        WalletSortMode(rawValue: sortRaw) ?? .manual
    }

    private var isStackedStyle: Bool { deckStyle != "expanded" }

    private var isDark: Bool { colorScheme == .dark }

    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.34) }

    private var orderedTrips: [Trip] {
        trips.trips.sorted(by: Trip.comesBeforeInList)
    }

    private var tripTitleByID: [UUID: String] {
        Dictionary(uniqueKeysWithValues: trips.trips.map { ($0.id, $0.title) })
    }

    private var allCards: [WalletCardItem] {
        var items: [WalletCardItem] = documents.map { doc in
            let category = categoryStore.category(for: doc.categoryID)
            let resolvedTripID = doc.tripID.flatMap { tripTitleByID[$0] != nil ? $0 : nil }
            let tripTitle = resolvedTripID.flatMap { tripTitleByID[$0] }
            return WalletCardItem(source: .document(doc), category: category, tripTitle: tripTitle)
        }

        for trip in orderedTrips {
            for stop in trip.stops where !stop.tickets.isEmpty {
                let stopDate = stop.start ?? stop.day.date(in: stop.zone)
                let stopBooking = stop.bookingEntries.first?.content.nonEmptyTrimmed
                    ?? stop.bookingCode.nonEmptyTrimmed
                for ticket in stop.tickets {
                    let fallbackID = WalletCategory.defaultCategoryID(for: stop.kind)
                    let category = categoryStore.category(for: ticket.walletCategoryID ?? fallbackID)
                    items.append(WalletCardItem(
                        source: .stopTicket(tripID: trip.id, tripTitle: trip.title,
                                            stopID: stop.id, stopTitle: stop.title,
                                            stopKind: stop.kind, stopDate: stopDate,
                                            stopBookingCode: stopBooking, ticket: ticket),
                        category: category,
                        tripTitle: trip.title
                    ))
                }
            }
        }
        return items
    }

    var body: some View {
        let _ = ThemeManager.shared.current
        let cards = allCards
        let visibleCards = cards.filter { $0.matches(query, tripTitle: $0.tripTitle) }
        let sections = buildSections(from: visibleCards)
        let effectiveCategoryFilter = selectedCategoryFilter.flatMap { id in
            categoryStore.categories.contains(where: { $0.id == id }) ? id : nil
        }

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                searchBar
                modeAndControlBar
                filterStrip(cards: cards, selectedCategory: effectiveCategoryFilter)

                if cards.isEmpty {
                    emptyWalletView
                } else if visibleCards.isEmpty {
                    EmptyTravelState(icon: "magnifyingglass", title: "没有匹配的票券或证件",
                                     message: "试试搜索名称、编号、备注或切换顶部分类。")
                } else if sections.isEmpty {
                    filteredEmptyView(selectedCategory: effectiveCategoryFilter)
                } else {
                    ForEach(sections) { section in
                        deckView(for: section, forceExpanded: isFilteringSingleScope(effectiveCategoryFilter))
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 28)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .background { TravelBackground() }
        .navigationTitle("票券与证件夹")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Menu("排序方式", systemImage: "arrow.up.arrow.down") {
                        ForEach(WalletSortMode.allCases) { mode in
                            Button {
                                withAnimation(motion) { sortRaw = mode.rawValue }
                            } label: {
                                if sortMode == mode {
                                    Label(mode.label, systemImage: "checkmark")
                                } else {
                                    Label(mode.label, systemImage: mode.icon)
                                }
                            }
                        }
                    }

                    Button(isStackedStyle ? "切换为展开卡片" : "切换为叠放卡包",
                           systemImage: isStackedStyle ? "rectangle.grid.1x2" : "rectangle.stack") {
                        withAnimation(motion) {
                            deckStyle = isStackedStyle ? "expanded" : "stacked"
                        }
                    }

                    if !sections.isEmpty {
                        Button("调整卡片排序", systemImage: "line.3.horizontal") {
                            reorderScope = ReorderScope(title: "调整卡片顺序", sections: sections)
                        }
                    }

                    Divider()

                    Button("管理内容分类", systemImage: "folder.badge.gearshape") {
                        showCategoryManager = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("卡包选项")
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button("添加票券或证件", systemImage: "plus") {
                    openAddSheet(categoryID: effectiveCategoryFilter)
                }
            }
        }
        .sheet(item: $editorRoute) { route in
            switch route {
            case .add(let categoryID, let tripID):
                WalletCardEditorSheet(
                    editingCard: nil,
                    initialCategoryID: categoryID,
                    initialTripID: tripID,
                    trips: orderedTrips,
                    categoryStore: categoryStore,
                    onSaveDocument: { saveNewDocument($0) },
                    onUpdateDocument: { _, _ in true },
                    onUpdateStopTicket: { _, _ in true },
                    onDeleteCard: { _ in }
                )
            case .edit(let card):
                WalletCardEditorSheet(
                    editingCard: card,
                    initialCategoryID: card.categoryID,
                    initialTripID: card.tripID,
                    trips: orderedTrips,
                    categoryStore: categoryStore,
                    onSaveDocument: { _ in true },
                    onUpdateDocument: { doc, draft in updateDocument(doc, with: draft) },
                    onUpdateStopTicket: { ref, ticket in updateStopTicket(ref, with: ticket) },
                    onDeleteCard: { deleteCard($0) }
                )
            }
        }
        .sheet(item: $detailCard) { card in
            let current = allCards.first(where: { $0.id == card.id }) ?? card
            WalletCardDetailSheet(
                card: current,
                onTogglePin: { togglePin(current) },
                onEdit: {
                    detailCard = nil
                    editorRoute = .edit(current)
                },
                onDelete: {
                    detailCard = nil
                    deleteCard(current)
                }
            )
        }
        .sheet(isPresented: $showCategoryManager) {
            WalletCategoryManagerSheet(
                categoryStore: categoryStore,
                cards: cards,
                onConfirmDelete: { deleteCategory($0) }
            )
        }
        .sheet(isPresented: $quickCategoryEditor) {
            WalletCategoryEditorSheet(
                editing: nil,
                canDelete: false,
                onSave: { name, icon, tone in
                    if let created = categoryStore.addCustom(name: name, icon: icon, tone: tone) {
                        withAnimation(motion) {
                            groupingRaw = WalletGroupingMode.content.rawValue
                            selectedCategoryFilter = created.id
                        }
                        return true
                    }
                    error = "未能创建分类，请检查名称后重试。"
                    return false
                },
                onDelete: {}
            )
        }
        .sheet(item: $reorderScope) { scope in
            WalletReorderSheet(
                title: scope.title,
                sections: scope.sections,
                onReorder: { orderedIDs, groupCards in
                    applyCardOrder(orderedIDs, in: groupCards)
                },
                onDelete: { card in
                    deleteCard(card)
                }
            )
        }
        .alert("移除这张卡片？", isPresented: Binding(
            get: { cardToDelete != nil },
            set: { if !$0 { cardToDelete = nil } }
        ), presenting: cardToDelete) { card in
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) { deleteCard(card) }
        } message: { card in
            if card.isFromItinerary {
                Text(L("「\(card.title)」关联自行程，移除后也会同步从对应行程中删除。",
                       "\"\(card.title)\" is linked to a stop and will also be removed from the itinerary."))
            } else {
                Text(L("「\(card.title)」将从票券与证件夹永久移除。",
                       "\"\(card.title)\" will be permanently deleted from your wallet."))
            }
        }
        .alert(L("删除分类「\(categoryToDelete?.displayName() ?? "")」？",
                 "Delete Category \"\(categoryToDelete?.displayName() ?? "")\"?"), isPresented: Binding(
            get: { categoryToDelete != nil },
            set: { if !$0 { categoryToDelete = nil } }
        ), presenting: categoryToDelete) { category in
            Button("取消", role: .cancel) {}
            Button("删除分类", role: .destructive) { deleteCategory(category) }
        } message: { category in
            let count = cards.filter { $0.categoryID == category.id }.count
            if count > 0 {
                Text(L("该分类下有 \(count) 张卡片，删除后将自动归入「其他票券」。",
                       "\(count) card(s) in this category will move to Other."))
            } else {
                Text("删除后可在管理分类中随时恢复默认分类。")
            }
        }
        .toolError($error)
    }

    private var searchBar: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
            TextField("搜索票券、证件、编号或备注", text: $query)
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

    private var modeAndControlBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(WalletGroupingMode.allCases) { mode in
                    let active = grouping == mode
                    Button {
                        withAnimation(motion) { groupingRaw = mode.rawValue }
                    } label: {
                        Label(mode.label, systemImage: mode.icon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(active ? Palette.background : Palette.ink)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(active ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(Color.clear), in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .glassEffect(.regular, in: .capsule)

            Spacer(minLength: 4)

            Button {
                withAnimation(motion) {
                    deckStyle = isStackedStyle ? "expanded" : "stacked"
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isStackedStyle ? "rectangle.stack" : "rectangle.grid.1x2")
                    Text(isStackedStyle ? "叠放" : "展开")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .accessibilityLabel(isStackedStyle ? "当前叠放显示，点击切换展开" : "当前展开显示，点击切换叠放")

            Menu {
                ForEach(WalletSortMode.allCases) { mode in
                    Button {
                        withAnimation(motion) { sortRaw = mode.rawValue }
                    } label: {
                        if sortMode == mode {
                            Label(mode.label, systemImage: "checkmark")
                        } else {
                            Label(mode.label, systemImage: mode.icon)
                        }
                    }
                }
            } label: {
                Image(systemName: sortMode.icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(L("排序方式：\(sortMode.label)", "Sort: \(sortMode.label)"))
        }
    }

    private func filterStrip(cards: [WalletCardItem], selectedCategory: String?) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if grouping == .content {
                    filterChip(
                        title: "全部",
                        icon: "wallet.pass.fill",
                        count: cards.count,
                        tone: .accent,
                        selected: selectedCategory == nil
                    ) {
                        withAnimation(motion) { selectedCategoryFilter = nil }
                    }

                    ForEach(categoryStore.categories) { category in
                        let count = cards.filter { $0.categoryID == category.id }.count
                        filterChip(
                            title: category.displayName(),
                            icon: category.icon,
                            count: count,
                            tone: category.tone,
                            selected: selectedCategory == category.id
                        ) {
                            withAnimation(motion) {
                                selectedCategoryFilter = selectedCategory == category.id ? nil : category.id
                            }
                        }
                    }

                    Button {
                        quickCategoryEditor = true
                    } label: {
                        Label("新建分类", systemImage: "plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
                } else {
                    filterChip(
                        title: "全部",
                        icon: "wallet.pass.fill",
                        count: cards.count,
                        tone: .accent,
                        selected: selectedTripFilter == nil
                    ) {
                        withAnimation(motion) { selectedTripFilter = nil }
                    }

                    let generalCount = cards.filter { $0.tripID == nil }.count
                    filterChip(
                        title: "通用证件",
                        icon: "person.text.rectangle",
                        count: generalCount,
                        tone: .muted,
                        selected: selectedTripFilter == .general
                    ) {
                        withAnimation(motion) {
                            selectedTripFilter = selectedTripFilter == .general ? nil : .general
                        }
                    }

                    let activeTrips = orderedTrips.filter { trip in !trip.isHistorical || cards.contains { $0.tripID == trip.id } }
                    ForEach(activeTrips) { trip in
                        let count = cards.filter { $0.tripID == trip.id }.count
                        let scope = WalletTripScope.trip(trip.id)
                        filterChip(
                            title: trip.title,
                            icon: trip.isHistorical ? "archivebox" : "suitcase.rolling",
                            count: count,
                            tone: .aqua,
                            selected: selectedTripFilter == scope
                        ) {
                            withAnimation(motion) {
                                selectedTripFilter = selectedTripFilter == scope ? nil : scope
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func filterChip(title: String, icon: String, count: Int,
                            tone: WalletCardTone, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selected ? Palette.background : tone.color)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(selected ? Palette.background.opacity(0.9) : Palette.muted)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(selected ? Palette.background.opacity(0.18) : Palette.edge.opacity(0.45), in: .capsule)
                }
            }
            .foregroundStyle(selected ? Palette.background : Palette.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(selected ? AnyShapeStyle(tone.color) : AnyShapeStyle(Color.clear), in: .capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func isFilteringSingleScope(_ effectiveCategory: String?) -> Bool {
        grouping == .content ? effectiveCategory != nil : selectedTripFilter != nil
    }

    private func buildSections(from cards: [WalletCardItem]) -> [WalletDeckSection] {
        if grouping == .content {
            let categories: [WalletCategory]
            if let selected = selectedCategoryFilter,
               let match = categoryStore.categories.first(where: { $0.id == selected }) {
                categories = [match]
            } else {
                categories = categoryStore.categories
            }
            return categories.compactMap { category in
                let matched = cards.filter { $0.categoryID == category.id }
                    .sorted { sortMode.comesBefore($0.sortKey, $1.sortKey) }
                guard !matched.isEmpty else { return nil }
                return WalletDeckSection(
                    id: "cat-\(category.id)",
                    title: category.displayName(),
                    icon: category.icon,
                    tone: category.tone,
                    cards: matched,
                    category: category,
                    tripScope: nil
                )
            }
        } else {
            var sections: [WalletDeckSection] = []
            let scopes: [WalletTripScope]
            if let selectedTripFilter {
                scopes = [selectedTripFilter]
            } else {
                scopes = [.general] + orderedTrips.map { WalletTripScope.trip($0.id) }
            }

            for scope in scopes {
                let matched = cards.filter { $0.tripID == scope.tripID }
                    .sorted { sortMode.comesBefore($0.sortKey, $1.sortKey) }
                guard !matched.isEmpty else { continue }
                switch scope {
                case .general:
                    sections.append(WalletDeckSection(
                        id: scope.id,
                        title: "通用证件与票券",
                        icon: "person.text.rectangle.fill",
                        tone: .muted,
                        cards: matched,
                        category: nil,
                        tripScope: .general
                    ))
                case .trip(let id):
                    let title = tripTitleByID[id] ?? "关联旅行"
                    sections.append(WalletDeckSection(
                        id: scope.id,
                        title: title,
                        icon: "suitcase.rolling.fill",
                        tone: .accent,
                        cards: matched,
                        category: nil,
                        tripScope: scope
                    ))
                }
            }
            return sections
        }
    }

    private func deckView(for section: WalletDeckSection, forceExpanded: Bool) -> some View {
        let isDeckExpanded = forceExpanded || !isStackedStyle || expandedDeckIDs.contains(section.id) || section.cards.count <= 1
        let stackedLimit = 5
        let stackedCards = Array(section.cards.prefix(stackedLimit))

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: section.icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(section.tone.color)
                    .frame(width: 32, height: 32)
                    .background(section.tone.color.opacity(isDark ? 0.22 : 0.13), in: .rect(cornerRadius: 10))
                    .accessibilityHidden(true)

                Text(section.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)

                Text("\(section.cards.count)")
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Palette.panel, in: .capsule)
                    .overlay { Capsule().strokeBorder(Palette.edge) }

                Spacer(minLength: 4)

                if !forceExpanded && isStackedStyle && section.cards.count > 1 {
                    Button {
                        withAnimation(motion) {
                            if expandedDeckIDs.contains(section.id) {
                                expandedDeckIDs.remove(section.id)
                            } else {
                                expandedDeckIDs.insert(section.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(isDeckExpanded ? "收起" : "展开")
                            Image(systemName: "chevron.down")
                                .rotationEffect(.degrees(isDeckExpanded ? 180 : 0))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
                }

                Menu {
                    Button("添加到此分组", systemImage: "plus") {
                        editorRoute = .add(categoryID: section.category?.id, tripID: section.tripScope?.tripID)
                    }
                    if section.cards.count > 1 {
                        Button("调整组内排序", systemImage: "arrow.up.arrow.down") {
                            reorderScope = ReorderScope(title: section.title, sections: [section])
                        }
                    }
                    if let category = section.category {
                        Divider()
                        Button("编辑分类", systemImage: "pencil") {
                            showCategoryManager = true
                        }
                        if category.canDelete {
                            Button("删除分类", systemImage: "trash", role: .destructive) {
                                categoryToDelete = category
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 30, height: 30)
                        .contentShape(.circle)
                }
                .accessibilityLabel(L("「\(section.title)」选项", "\"\(section.title)\" Options"))
            }

            if isDeckExpanded {
                VStack(spacing: 12) {
                    ForEach(Array(section.cards.enumerated()), id: \.element.id) { index, card in
                        interactiveCard(card, in: section.cards, index: index)
                    }
                }
            } else {
                let count = stackedCards.count
                let peekHeight: CGFloat = 54
                let cardHeight: CGFloat = 162

                ZStack(alignment: .top) {
                    ForEach(Array(stackedCards.enumerated()), id: \.element.id) { index, card in
                        let reverseDepth = count - 1 - index
                        interactiveCard(card, in: section.cards, index: index, fixedHeight: cardHeight)
                            .scaleEffect(1 - CGFloat(index) * 0.022, anchor: .top)
                            .offset(y: CGFloat(reverseDepth) * peekHeight)
                            .zIndex(Double(count - index))
                    }
                }
                .frame(height: cardHeight + CGFloat(max(0, count - 1)) * peekHeight, alignment: .top)

                if section.cards.count > stackedLimit {
                    Button {
                        withAnimation(motion) {
                            _ = expandedDeckIDs.insert(section.id)
                        }
                    } label: {
                        Label(L("展开全部 \(section.cards.count) 张卡片", "Show All \(section.cards.count) Cards"),
                              systemImage: "chevron.down.circle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
                }
            }
        }
    }

    private func interactiveCard(_ card: WalletCardItem, in group: [WalletCardItem],
                                 index: Int, fixedHeight: CGFloat? = nil) -> some View {
        Button {
            detailCard = card
        } label: {
            WalletPassCardFace(card: card, showCategoryBadge: grouping == .trip, fixedHeight: fixedHeight)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("查看卡片详情", systemImage: "rectangle.portrait.and.arrow.right") {
                detailCard = card
            }
            Button("编辑卡片信息", systemImage: "pencil") {
                editorRoute = .edit(card)
            }
            Button(LocalizedStringKey(card.pinnedAt == nil ? "置顶卡片" : "取消置顶"),
                   systemImage: card.pinnedAt == nil ? "pin" : "pin.slash") {
                togglePin(card)
            }

            Menu("移至分类", systemImage: "folder") {
                ForEach(categoryStore.categories) { category in
                    Button {
                        reassignCategory(card, to: category.id)
                    } label: {
                        if category.id == card.categoryID {
                            Label(category.displayName(), systemImage: "checkmark")
                        } else {
                            Label(category.displayName(), systemImage: category.icon)
                        }
                    }
                }
            }

            if case .document(let doc) = card.source {
                Menu("关联旅行", systemImage: "suitcase.rolling") {
                    Button {
                        reassignTrip(doc, to: nil)
                    } label: {
                        if doc.tripID == nil {
                            Label("通用证件（不限旅行）", systemImage: "checkmark")
                        } else {
                            Text("通用证件（不限旅行）")
                        }
                    }
                    ForEach(orderedTrips) { trip in
                        Button {
                            reassignTrip(doc, to: trip.id)
                        } label: {
                            if doc.tripID == trip.id {
                                Label(trip.title, systemImage: "checkmark")
                            } else {
                                Text(trip.title)
                            }
                        }
                    }
                }
            }

            if group.count > 1 {
                Divider()
                if index > 0 {
                    Button("上移一位", systemImage: "arrow.up") {
                        moveCard(card, in: group, by: -1)
                    }
                }
                if index + 1 < group.count {
                    Button("下移一位", systemImage: "arrow.down") {
                        moveCard(card, in: group, by: 1)
                    }
                }
            }

            Divider()
            Button("移除", systemImage: "trash", role: .destructive) {
                cardToDelete = card
            }
        }
    }

    private var emptyWalletView: some View {
        VStack(spacing: 16) {
            EmptyTravelState(icon: "wallet.pass.fill", title: "卡包里还没有票券或证件",
                             message: "收纳护照签证、机票车票、酒店确认单和门票二维码，按旅行或内容分类管理。")
            HStack(spacing: 12) {
                Button("添加票券或证件", systemImage: "plus") {
                    openAddSheet(categoryID: selectedCategoryFilter)
                }
                .buttonStyle(.glassProminent)

                Button("管理分类", systemImage: "folder.badge.gearshape") {
                    showCategoryManager = true
                }
                .buttonStyle(.glass)
            }
        }
    }

    private func filteredEmptyView(selectedCategory: String?) -> some View {
        let title: String
        if grouping == .content, let selectedCategory {
            title = categoryStore.category(for: selectedCategory).displayName()
        } else if grouping == .trip, let selectedTripFilter {
            switch selectedTripFilter {
            case .general: title = L("通用证件", "General")
            case .trip(let id): title = tripTitleByID[id] ?? L("此旅行", "This Trip")
            }
        } else {
            title = L("当前分组", "Current Group")
        }

        return VStack(spacing: 14) {
            EmptyTravelState(icon: "tray",
                             title: L("「\(title)」还没有卡片", "No Cards in \"\(title)\""),
                             message: L("可以直接添加到这个分组，或切换其他分类查看。", "Add a card directly or switch groups."))
            Button(L("添加到「\(title)」", "Add to \"\(title)\""), systemImage: "plus") {
                openAddSheet(categoryID: selectedCategory)
            }
            .buttonStyle(.glassProminent)
        }
    }

    private func openAddSheet(categoryID: String?) {
        let preselectedCategory = grouping == .content ? categoryID : nil
        let preselectedTrip = grouping == .trip ? selectedTripFilter?.tripID : nil
        editorRoute = .add(categoryID: preselectedCategory, tripID: preselectedTrip)
    }

    private func saveNewDocument(_ draft: WalletDocumentDraft) -> Bool {
        let categoryID = categoryStore.resolvedCategoryID(draft.categoryID)
        let order = (allCards.compactMap(\.sortOrder).max() ?? -1) + 1
        let doc = WalletDocument(
            name: draft.name.trimmed,
            isPDF: draft.isPDF,
            contents: draft.data ?? Data(),
            tripID: draft.tripID,
            categoryID: categoryID,
            sortOrder: order,
            subtitle: draft.subtitle.nonEmptyTrimmed,
            referenceCode: draft.referenceCode.nonEmptyTrimmed,
            note: draft.note.nonEmptyTrimmed,
            toneRaw: draft.toneOverride?.rawValue,
            pinnedAt: draft.isPinned ? .now : nil
        )
        context.insert(doc)
        do {
            try context.commitToolChange()
            return true
        } catch {
            self.error = L("未能保存卡片，请重试。", "Couldn't save card. Please try again.")
            return false
        }
    }

    private func updateDocument(_ doc: WalletDocument, with draft: WalletDocumentDraft) -> Bool {
        doc.name = draft.name.trimmed
        doc.isPDF = draft.isPDF
        doc.contents = draft.data ?? Data()
        doc.tripID = draft.tripID
        doc.categoryID = categoryStore.resolvedCategoryID(draft.categoryID)
        doc.subtitle = draft.subtitle.nonEmptyTrimmed
        doc.referenceCode = draft.referenceCode.nonEmptyTrimmed
        doc.note = draft.note.nonEmptyTrimmed
        doc.toneRaw = draft.toneOverride?.rawValue
        if draft.isPinned {
            if doc.pinnedAt == nil { doc.pinnedAt = .now }
        } else {
            doc.pinnedAt = nil
        }
        do {
            try context.commitToolChange()
            return true
        } catch {
            self.error = L("未能更新卡片，请重试。", "Couldn't update card. Please try again.")
            return false
        }
    }

    private func updateStopTicket(_ ref: (tripID: UUID, stopID: UUID, ticketID: UUID), with updated: Ticket) -> Bool {
        guard var trip = trips.trip(ref.tripID),
              let stopIndex = trip.stops.firstIndex(where: { $0.id == ref.stopID }),
              let ticketIndex = trip.stops[stopIndex].tickets.firstIndex(where: { $0.id == ref.ticketID }) else {
            error = L("找不到对应的行程票券。", "Matching trip ticket not found.")
            return false
        }
        trip.stops[stopIndex].tickets[ticketIndex] = updated
        if !trips.save(trip) {
            error = L("未能更新行程票券。", "Couldn't update trip ticket.")
            return false
        }
        return true
    }

    private func togglePin(_ card: WalletCardItem) {
        let newPin: Date? = card.pinnedAt == nil ? .now : nil
        switch card.source {
        case .document(let doc):
            doc.pinnedAt = newPin
            do { try context.commitToolChange() } catch { self.error = L("未能更新置顶状态。", "Couldn't update pin status.") }
        case .stopTicket(let tripID, _, let stopID, _, _, _, _, var ticket):
            ticket.walletPinnedAt = newPin
            _ = updateStopTicket((tripID, stopID, ticket.id), with: ticket)
        }
    }

    private func reassignCategory(_ card: WalletCardItem, to categoryID: String) {
        let resolved = categoryStore.resolvedCategoryID(categoryID)
        switch card.source {
        case .document(let doc):
            doc.categoryID = resolved
            do { try context.commitToolChange() } catch { self.error = L("未能更改分类。", "Couldn't move card category.") }
        case .stopTicket(let tripID, _, let stopID, _, _, _, _, var ticket):
            ticket.walletCategoryID = resolved
            _ = updateStopTicket((tripID, stopID, ticket.id), with: ticket)
        }
    }

    private func reassignTrip(_ doc: WalletDocument, to tripID: UUID?) {
        doc.tripID = tripID
        do { try context.commitToolChange() } catch { self.error = L("未能更改关联旅行。", "Couldn't update linked trip.") }
    }

    private func moveCard(_ card: WalletCardItem, in cards: [WalletCardItem], by step: Int) {
        guard let currentIndex = cards.firstIndex(where: { $0.id == card.id }) else { return }
        let targetIndex = currentIndex + step
        guard cards.indices.contains(targetIndex) else { return }
        var reordered = cards.map(\.id)
        reordered.swapAt(currentIndex, targetIndex)
        applyCardOrder(reordered, in: cards)
    }

    private func applyCardOrder(_ orderedIDs: [String], in groupCards: [WalletCardItem]) {
        let positionByID = Dictionary(uniqueKeysWithValues: orderedIDs.enumerated().map { ($0.element, $0.offset) })
        var touchedDocuments = false
        var modifiedTrips: [UUID: Trip] = [:]

        for card in groupCards {
            guard let order = positionByID[card.id] else { continue }
            switch card.source {
            case .document(let doc):
                doc.sortOrder = order
                touchedDocuments = true
            case .stopTicket(let tripID, _, let stopID, _, _, _, _, let ticket):
                guard var currentTrip = modifiedTrips[tripID] ?? trips.trip(tripID),
                      let stopIndex = currentTrip.stops.firstIndex(where: { $0.id == stopID }),
                      let ticketIndex = currentTrip.stops[stopIndex].tickets.firstIndex(where: { $0.id == ticket.id }) else {
                    continue
                }
                currentTrip.stops[stopIndex].tickets[ticketIndex].walletSortOrder = order
                modifiedTrips[tripID] = currentTrip
            }
        }

        if touchedDocuments {
            do { try context.commitToolChange() } catch { self.error = L("未能保存卡片排序。", "Couldn't save card order.") }
        }
        for trip in modifiedTrips.values {
            _ = trips.save(trip)
        }
        withAnimation(motion) {
            sortRaw = WalletSortMode.manual.rawValue
        }
    }

    private func deleteCard(_ card: WalletCardItem) {
        switch card.source {
        case .document(let doc):
            context.delete(doc)
            do { try context.commitToolChange() } catch { self.error = L("未能删除卡片。", "Couldn't delete card.") }
        case .stopTicket(let tripID, _, let stopID, _, _, _, _, let ticket):
            guard var trip = trips.trip(tripID),
                  let stopIndex = trip.stops.firstIndex(where: { $0.id == stopID }) else { return }
            trip.stops[stopIndex].tickets.removeAll { $0.id == ticket.id }
            if !trips.save(trip) {
                self.error = L("未能移除行程票券。", "Couldn't remove ticket.")
            }
        }
    }

    private func deleteCategory(_ category: WalletCategory) {
        guard category.canDelete else { return }
        var touchedDocs = false
        for doc in documents where doc.categoryID == category.id {
            doc.categoryID = WalletCategory.otherID
            touchedDocs = true
        }
        if touchedDocs {
            do { try context.commitToolChange() } catch {
                self.error = L("迁移分类下的卡片失败。", "Couldn't move cards to Other.")
                return
            }
        }

        var modifiedTrips: [Trip] = []
        for var trip in trips.trips {
            var changed = false
            for sIndex in trip.stops.indices {
                for tIndex in trip.stops[sIndex].tickets.indices
                where trip.stops[sIndex].tickets[tIndex].walletCategoryID == category.id {
                    trip.stops[sIndex].tickets[tIndex].walletCategoryID = WalletCategory.otherID
                    changed = true
                }
            }
            if changed { modifiedTrips.append(trip) }
        }
        for trip in modifiedTrips {
            _ = trips.save(trip)
        }

        if selectedCategoryFilter == category.id {
            selectedCategoryFilter = nil
        }
        if !categoryStore.delete(id: category.id) {
            error = L("未能删除分类。", "Couldn't delete category.")
        }
    }
}

private struct WalletPassCardFace: View {
    @Environment(\.colorScheme) private var colorScheme
    let card: WalletCardItem
    let showCategoryBadge: Bool
    var fixedHeight: CGFloat? = nil

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        let tint = card.tone.color
        let thumbnail = card.hasAttachment
            ? WalletPreviewCache.thumbnail(for: card.attachmentData, isPDF: card.isPDF,
                                           targetSize: CGSize(width: 240, height: 240))
            : nil

        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: card.category.icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(isDark ? 0.24 : 0.14), in: .rect(cornerRadius: 9))
                    .accessibilityHidden(true)

                Text(card.title)
                    .font(.headline)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)

                Spacer(minLength: 6)

                if card.pinnedAt != nil {
                    Image(systemName: "pin.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                        .accessibilityLabel("已置顶")
                }

                if card.isPDF {
                    badgePill("PDF", color: tint)
                } else if card.isFromItinerary {
                    badgePill("行程", color: tint)
                }
            }
            .padding(.horizontal, 15)
            .frame(height: 54)
            .background(
                LinearGradient(
                    colors: [tint.opacity(isDark ? 0.22 : 0.13), tint.opacity(isDark ? 0.08 : 0.04)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            Rectangle()
                .fill(.clear)
                .frame(height: 1)
                .overlay {
                    Path { path in
                        path.move(to: CGPoint(x: 14, y: 0.5))
                        path.addLine(to: CGPoint(x: 600, y: 0.5))
                    }
                    .stroke(Palette.edge, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .clipped()
                }

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    if let subtitle = card.subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    } else if let note = card.note {
                        Text(note)
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    } else {
                        Text(card.hasAttachment ? "点击查看凭证原件" : "点击查看卡片详情")
                            .font(.subheadline)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    }

                    if let code = card.referenceCode {
                        Text(code)
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(tint.opacity(isDark ? 0.22 : 0.11), in: .rect(cornerRadius: 7))
                    }

                    HStack(spacing: 8) {
                        if showCategoryBadge {
                            Label(card.category.displayName(), systemImage: card.category.icon)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(tint)
                                .lineLimit(1)
                        } else if let tripTitle = card.tripTitle {
                            Label(tripTitle, systemImage: "suitcase.rolling")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                        } else {
                            Label("通用证件", systemImage: "person.text.rectangle")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                        }

                        Text(card.added, format: .dateTime.month().day())
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Palette.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Group {
                    if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: card.referenceCode == nil ? card.category.icon : "qrcode")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(tint)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(tint.opacity(isDark ? 0.20 : 0.11))
                    }
                }
                .frame(width: 60, height: 60)
                .clipShape(.rect(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Palette.edge, lineWidth: 1)
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: fixedHeight)
        .background(Palette.panel, in: .rect(cornerRadius: 22))
        .clipShape(.rect(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(tint.opacity(isDark ? 0.34 : 0.22), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: Color.black.opacity(isDark ? 0.28 : 0.08), radius: 8, x: 0, y: 4)
    }

    private func badgePill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(isDark ? 0.22 : 0.13), in: .capsule)
    }
}

private struct WalletCardDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let card: WalletCardItem
    var onTogglePin: () -> Void
    var onEdit: () -> Void
    var onDelete: () -> Void

    @State private var fullImageTicket: Ticket?
    @State private var viewingPDF: WalletDocument?
    @State private var copiedCode = false
    @State private var brightnessBoost = false
    @State private var savedBrightness: CGFloat?
    @State private var confirmingDelete = false

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        let tint = card.tone.color
        let preview = card.hasAttachment
            ? WalletPreviewCache.thumbnail(for: card.attachmentData, isPDF: card.isPDF,
                                           targetSize: CGSize(width: 900, height: 900))
            : nil

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            Image(systemName: card.category.icon)
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(tint)
                                .frame(width: 44, height: 44)
                                .background(tint.opacity(isDark ? 0.24 : 0.14), in: .rect(cornerRadius: 13))

                            VStack(alignment: .leading, spacing: 3) {
                                Text(card.title)
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(Palette.ink)
                                if let subtitle = card.subtitle {
                                    Text(subtitle)
                                        .font(.subheadline)
                                        .foregroundStyle(Palette.muted)
                                }
                            }
                            Spacer()
                        }

                        HStack(spacing: 8) {
                            Label(card.category.displayName(), systemImage: card.category.icon)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(tint)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(tint.opacity(isDark ? 0.22 : 0.12), in: .capsule)

                            Label(card.tripTitle ?? L("通用证件", "General"),
                                  systemImage: card.tripTitle == nil ? "person.text.rectangle" : "suitcase.rolling")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Palette.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Palette.edge.opacity(0.45), in: .capsule)

                            if card.isFromItinerary {
                                Label("关联行程", systemImage: "link")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Palette.muted)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Palette.edge.opacity(0.35), in: .capsule)
                            }
                        }

                        if let code = card.referenceCode {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("凭证 / 预订编号")
                                        .font(.caption)
                                        .foregroundStyle(Palette.muted)
                                    Text(code)
                                        .font(.title3.monospaced().weight(.bold))
                                        .foregroundStyle(Palette.ink)
                                        .textSelection(.enabled)
                                }
                                Spacer()
                                Button {
                                    UIPasteboard.general.string = code
                                    copiedCode = true
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .seconds(1.8))
                                        copiedCode = false
                                    }
                                } label: {
                                    Label(LocalizedStringKey(copiedCode ? "已复制" : "复制"),
                                          systemImage: copiedCode ? "checkmark" : "doc.on.doc")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.glass)
                            }
                            .padding(12)
                            .background(tint.opacity(isDark ? 0.16 : 0.08), in: .rect(cornerRadius: 14))
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .travelPanel(radius: 23)

                    if let preview {
                        Button {
                            openFullPreview()
                        } label: {
                            VStack(spacing: 10) {
                                Image(uiImage: preview)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: .infinity, maxHeight: 340)
                                    .clipShape(.rect(cornerRadius: 16))
                                HStack {
                                    Label(card.isPDF ? pdfLabel(for: card.attachmentData) : L("点击查看大图或双指缩放", "Tap to view full image or zoom"),
                                          systemImage: card.isPDF ? "doc.richtext" : "arrow.up.left.and.arrow.down.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Palette.accent)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.bold())
                                        .foregroundStyle(Palette.muted)
                                }
                            }
                            .padding(14)
                            .travelPanel(radius: 23)
                        }
                        .buttonStyle(.plain)
                    } else if !card.hasAttachment {
                        VStack(spacing: 10) {
                            Image(systemName: "qrcode")
                                .font(.system(size: 46, weight: .regular))
                                .foregroundStyle(tint)
                            Text(card.referenceCode ?? card.title)
                                .font(.headline.monospaced())
                                .foregroundStyle(Palette.ink)
                                .multilineTextAlignment(.center)
                            Text("此卡片未附带图片或 PDF，已离线保存文字凭证。")
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        }
                        .padding(22)
                        .frame(maxWidth: .infinity)
                        .travelPanel(radius: 23)
                    }

                    HStack(spacing: 10) {
                        Button {
                            toggleBrightness()
                        } label: {
                            Label(LocalizedStringKey(brightnessBoost ? "还原屏幕亮度" : "高亮方便扫码"),
                                  systemImage: brightnessBoost ? "sun.max.fill" : "sun.max")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.glass)

                        Button {
                            onTogglePin()
                        } label: {
                            Label(LocalizedStringKey(card.pinnedAt == nil ? "置顶卡片" : "已置顶"),
                                  systemImage: card.pinnedAt == nil ? "pin" : "pin.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.glass)
                    }

                    if let note = card.note {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("备注说明", systemImage: "note.text")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.ink)
                            Text(note)
                                .font(.subheadline)
                                .foregroundStyle(Palette.ink)
                                .textSelection(.enabled)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .travelPanel(radius: 20)
                    }

                    VStack(spacing: 10) {
                        Button {
                            onEdit()
                        } label: {
                            Label("编辑卡片信息", systemImage: "pencil")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.glassProminent)

                        Button(role: .destructive) {
                            confirmingDelete = true
                        } label: {
                            Label("移除这张卡片", systemImage: "trash")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.glass)
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background { TravelBackground() }
            .navigationTitle("卡片详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("编辑") { onEdit() }
                }
            }
            .sheet(item: $fullImageTicket) { TicketPreview(ticket: $0) }
            .sheet(item: $viewingPDF) { DocumentPDFPreview(document: $0) }
            .alert("移除这张卡片？", isPresented: $confirmingDelete) {
                Button("取消", role: .cancel) {}
                Button("移除", role: .destructive) { onDelete() }
            } message: {
                Text(card.isFromItinerary
                     ? "「\(card.title)」关联自行程，移除后也会同步从对应行程中删除。"
                     : "「\(card.title)」将从票券与证件夹永久移除。")
            }
            .onDisappear { restoreBrightness() }
        }
    }

    private func openFullPreview() {
        if card.isPDF, case .document(let doc) = card.source {
            viewingPDF = doc
        } else if card.hasAttachment {
            fullImageTicket = Ticket(title: card.title, image: card.attachmentData)
        }
    }

    private func pdfLabel(for data: Data) -> String {
        let count = PDFDocument(data: data)?.pageCount ?? 1
        return L("点击阅读完整 PDF（共 \(count) 页）", "Tap to view full PDF (\(count) pages)")
    }

    private static func activeScreen() -> UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .screen
        ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?
            .screen
    }

    private func toggleBrightness() {
        guard let screen = Self.activeScreen() else { return }
        if brightnessBoost {
            restoreBrightness()
        } else {
            if savedBrightness == nil { savedBrightness = screen.brightness }
            screen.brightness = 1.0
            brightnessBoost = true
        }
    }

    private func restoreBrightness() {
        if let saved = savedBrightness {
            Self.activeScreen()?.brightness = saved
            savedBrightness = nil
        }
        brightnessBoost = false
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

private struct WalletDocumentDraft {
    var name: String
    var subtitle: String
    var referenceCode: String
    var note: String
    var categoryID: String
    var tripID: UUID?
    var toneOverride: WalletCardTone?
    var isPinned: Bool
    var data: Data?
    var isPDF: Bool
}

private struct WalletCardEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let editingCard: WalletCardItem?
    let trips: [Trip]
    let categoryStore: WalletCategoryStore
    var onSaveDocument: (WalletDocumentDraft) -> Bool
    var onUpdateDocument: (WalletDocument, WalletDocumentDraft) -> Bool
    var onUpdateStopTicket: ((tripID: UUID, stopID: UUID, ticketID: UUID), Ticket) -> Bool
    var onDeleteCard: (WalletCardItem) -> Void

    @State private var name: String
    @State private var subtitle: String
    @State private var referenceCode: String
    @State private var note: String
    @State private var categoryID: String
    @State private var tripID: UUID?
    @State private var toneOverride: WalletCardTone?
    @State private var isPinned: Bool
    @State private var data: Data?
    @State private var isPDF: Bool

    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var busy = false
    @State private var showingNewCategory = false
    @State private var confirmingDelete = false
    @State private var error: String?

    init(editingCard: WalletCardItem?,
         initialCategoryID: String?,
         initialTripID: UUID?,
         trips: [Trip],
         categoryStore: WalletCategoryStore,
         onSaveDocument: @escaping (WalletDocumentDraft) -> Bool,
         onUpdateDocument: @escaping (WalletDocument, WalletDocumentDraft) -> Bool,
         onUpdateStopTicket: @escaping ((tripID: UUID, stopID: UUID, ticketID: UUID), Ticket) -> Bool,
         onDeleteCard: @escaping (WalletCardItem) -> Void) {
        self.editingCard = editingCard
        self.trips = trips
        self.categoryStore = categoryStore
        self.onSaveDocument = onSaveDocument
        self.onUpdateDocument = onUpdateDocument
        self.onUpdateStopTicket = onUpdateStopTicket
        self.onDeleteCard = onDeleteCard

        if let card = editingCard {
            _name = State(initialValue: card.title)
            _subtitle = State(initialValue: card.subtitle ?? "")
            _referenceCode = State(initialValue: card.referenceCode ?? "")
            _note = State(initialValue: card.note ?? "")
            _categoryID = State(initialValue: card.categoryID)
            _tripID = State(initialValue: card.tripID)
            _toneOverride = State(initialValue: card.toneOverride)
            _isPinned = State(initialValue: card.pinnedAt != nil)
            _data = State(initialValue: card.hasAttachment ? card.attachmentData : nil)
            _isPDF = State(initialValue: card.isPDF)
        } else {
            _name = State(initialValue: "")
            _subtitle = State(initialValue: "")
            _referenceCode = State(initialValue: "")
            _note = State(initialValue: "")
            _categoryID = State(initialValue: categoryStore.resolvedCategoryID(initialCategoryID))
            _tripID = State(initialValue: initialTripID)
            _toneOverride = State(initialValue: nil)
            _isPinned = State(initialValue: false)
            _data = State(initialValue: nil)
            _isPDF = State(initialValue: false)
        }
    }

    private var isStopTicket: Bool {
        editingCard?.isFromItinerary == true
    }

    private var canSave: Bool {
        guard !busy, !name.trimmed.isEmpty else { return false }
        if isStopTicket { return true }
        return data != nil || !referenceCode.trimmed.isEmpty || !note.trimmed.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                if let card = editingCard, case .stopTicket(_, let tripTitle, _, let stopTitle, _, _, _, _) = card.source {
                    Section("关联行程") {
                        LabeledContent("所属旅行", value: tripTitle)
                        LabeledContent("行程节点", value: stopTitle)
                    }
                } else {
                    Section {
                        PhotosPicker(selection: $photo, matching: .images) {
                            Label("从相册选择图片", systemImage: "photo")
                        }
                        Button("从文件导入图片或 PDF", systemImage: "folder") { importing = true }
                        if busy {
                            ProgressView("正在读取文件")
                        } else if let data {
                            HStack {
                                Label(LocalizedStringKey(isPDF ? "PDF 已就绪" : "图片已就绪"), systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(Palette.success)
                                Spacer()
                                Text(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))
                                    .font(.caption)
                                    .foregroundStyle(Palette.muted)
                            }
                            Button("移除附件", role: .destructive) {
                                self.data = nil
                                isPDF = false
                            }
                        }
                    } header: {
                        Text("附件文件（选填）")
                    } footer: {
                        Text("支持上传图片或 PDF，也可仅填写编号与文字凭证保存。")
                    }
                    .disabled(busy)
                }

                Section("卡片信息") {
                    TextField("卡片名称（如：日本签证、东京塔门票）", text: $name)
                    if !isStopTicket {
                        TextField("副标题或有效期（选填）", text: $subtitle)
                    }
                    TextField("证件号 / 订单号 / 取票码（选填）", text: $referenceCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }

                Section("分类与卡面") {
                    Picker("内容分类", selection: $categoryID) {
                        ForEach(categoryStore.categories) { category in
                            Label(category.displayName(), systemImage: category.icon).tag(category.id)
                        }
                    }

                    Button("新建自定义分类...", systemImage: "plus.circle") {
                        showingNewCategory = true
                    }

                    if !isStopTicket {
                        Picker("所属旅行", selection: $tripID) {
                            Text("通用证件（不限旅行）").tag(Optional<UUID>.none)
                            ForEach(trips) { trip in
                                Text(trip.title).tag(Optional(trip.id))
                            }
                        }
                    }

                    Picker("卡面色调", selection: $toneOverride) {
                        Text("跟随分类默认").tag(Optional<WalletCardTone>.none)
                        ForEach(WalletCardTone.allCases) { tone in
                            Text(tone.label).tag(Optional(tone))
                        }
                    }

                    Toggle("在分组内保持置顶", isOn: $isPinned)
                }

                Section("备注") {
                    TextField("入场说明、窗口位置或注意事项（选填）", text: $note, axis: .vertical)
                        .lineLimit(2...6)
                }

                if editingCard != nil {
                    Section {
                        Button("移除这张卡片", role: .destructive) {
                            confirmingDelete = true
                        }
                    }
                }
            }
            .navigationTitle(LocalizedStringKey(editingCard == nil ? "添加票券或证件" : "编辑卡片"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(!canSave)
                }
            }
            .sheet(isPresented: $showingNewCategory) {
                WalletCategoryEditorSheet(
                    editing: nil,
                    canDelete: false,
                    onSave: { name, icon, tone in
                        if let created = categoryStore.addCustom(name: name, icon: icon, tone: tone) {
                            categoryID = created.id
                            return true
                        }
                        error = "未能创建分类。"
                        return false
                    },
                    onDelete: {}
                )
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
                catch { self.error = L("无法读取该文件，请选择可打开的 PDF 或图片。", "Couldn't read file. Please choose a valid PDF or image.") }
            }
            .task(id: photo) {
                guard let photo else { return }
                busy = true
                defer { busy = false; self.photo = nil }
                do {
                    guard let bytes = try await photo.loadTransferable(type: Data.self) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    try Task.checkCancellation()
                    try prepare(bytes, suggestedName: L("旅行凭证", "Travel Pass"), pdf: false)
                } catch {
                    if !Task.isCancelled { self.error = L("无法读取所选照片。", "Couldn't load the selected photo.") }
                }
            }
            .toolError($error)
            .alert("移除这张卡片？", isPresented: $confirmingDelete) {
                Button("取消", role: .cancel) {}
                Button("移除", role: .destructive) {
                    if let editingCard {
                        onDeleteCard(editingCard)
                    }
                    dismiss()
                }
            } message: {
                if let editingCard {
                    Text(editingCard.isFromItinerary
                         ? "「\(editingCard.title)」关联自行程，移除后也会同步从对应行程中删除。"
                         : "「\(editingCard.title)」将从票券与证件夹永久移除。")
                }
            }
        }
    }

    private func save() {
        if let editingCard {
            switch editingCard.source {
            case .document(let doc):
                let draft = WalletDocumentDraft(
                    name: name, subtitle: subtitle, referenceCode: referenceCode, note: note,
                    categoryID: categoryID, tripID: tripID, toneOverride: toneOverride,
                    isPinned: isPinned, data: data, isPDF: isPDF
                )
                if onUpdateDocument(doc, draft) { dismiss() }
            case .stopTicket(let ticketTripID, _, let stopID, _, _, _, let stopBooking, var ticket):
                ticket.title = name.trimmed
                ticket.walletCategoryID = categoryStore.resolvedCategoryID(categoryID)
                let trimmedCode = referenceCode.trimmed
                if trimmedCode.isEmpty {
                    ticket.walletCode = stopBooking == nil ? nil : ""
                } else {
                    ticket.walletCode = trimmedCode
                }
                ticket.walletNote = note.nonEmptyTrimmed
                ticket.walletToneRaw = toneOverride?.rawValue
                if isPinned {
                    if ticket.walletPinnedAt == nil { ticket.walletPinnedAt = .now }
                } else {
                    ticket.walletPinnedAt = nil
                }
                if onUpdateStopTicket((ticketTripID, stopID, ticket.id), ticket) { dismiss() }
            }
        } else {
            let draft = WalletDocumentDraft(
                name: name, subtitle: subtitle, referenceCode: referenceCode, note: note,
                categoryID: categoryID, tripID: tripID, toneOverride: toneOverride,
                isPinned: isPinned, data: data, isPDF: isPDF
            )
            if onSaveDocument(draft) { dismiss() }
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

private struct WalletCategoryManagerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let categoryStore: WalletCategoryStore
    let cards: [WalletCardItem]
    var onConfirmDelete: (WalletCategory) -> Void

    @State private var editMode: EditMode = .inactive
    @State private var editingCategory: WalletCategory?
    @State private var addingCategory = false
    @State private var pendingDeleteCategory: WalletCategory?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(categoryStore.categories) { category in
                        let count = cards.filter { $0.categoryID == category.id }.count
                        Button {
                            guard editMode == .inactive else { return }
                            editingCategory = category
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: category.icon)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(category.tone.color)
                                    .frame(width: 34, height: 34)
                                    .background(category.tone.color.opacity(0.14), in: .rect(cornerRadius: 10))
                                    .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(category.displayName())
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(Palette.ink)
                                    Text(category.isBuiltIn
                                         ? L("系统预设 · \(count) 张卡片", "Built-in · \(count) cards")
                                         : L("自定义 · \(count) 张卡片", "Custom · \(count) cards"))
                                        .font(.caption)
                                        .foregroundStyle(Palette.muted)
                                }

                                Spacer()

                                if editMode == .inactive {
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.bold())
                                        .foregroundStyle(Palette.muted)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if category.canDelete {
                                Button("删除", role: .destructive) {
                                    pendingDeleteCategory = category
                                }
                            }
                        }
                    }
                    .onMove { offsets, destination in
                        if !categoryStore.move(fromOffsets: offsets, toOffset: destination) {
                            error = L("未能保存分类排序。", "Couldn't save category order.")
                        }
                    }
                } footer: {
                    Text("点击分类可改名、换图标或配色；点击右上角「排序」可拖动调整分类顺序。系统保留的「其他票券」用于收纳已删分类中的卡片。")
                }

                if categoryStore.catalog.hasMissingBuiltInDefaults {
                    Section {
                        Button("恢复默认分类", systemImage: "arrow.counterclockwise") {
                            if !categoryStore.restoreDefaults() {
                                error = L("未能恢复默认分类。", "Couldn't restore default categories.")
                            }
                        }
                    }
                }
            }
            .environment(\.editMode, $editMode)
            .navigationTitle("管理内容分类")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(LocalizedStringKey(editMode == .active ? "完成排序" : "排序")) {
                        withAnimation { editMode = editMode == .active ? .inactive : .active }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("新建分类", systemImage: "plus") {
                        addingCategory = true
                    }
                }
            }
            .sheet(isPresented: $addingCategory) {
                WalletCategoryEditorSheet(
                    editing: nil,
                    canDelete: false,
                    onSave: { name, icon, tone in
                        if categoryStore.addCustom(name: name, icon: icon, tone: tone) != nil {
                            return true
                        }
                        error = "未能创建分类。"
                        return false
                    },
                    onDelete: {}
                )
            }
            .sheet(item: $editingCategory) { category in
                WalletCategoryEditorSheet(
                    editing: category,
                    canDelete: category.canDelete,
                    onSave: { name, icon, tone in
                        if categoryStore.update(id: category.id, name: name, icon: icon, tone: tone) {
                            return true
                        }
                        error = "未能更新分类。"
                        return false
                    },
                    onDelete: {
                        onConfirmDelete(category)
                    }
                )
            }
            .alert(L("删除分类「\(pendingDeleteCategory?.displayName() ?? "")」？",
                     "Delete Category \"\(pendingDeleteCategory?.displayName() ?? "")\"?"), isPresented: Binding(
                get: { pendingDeleteCategory != nil },
                set: { if !$0 { pendingDeleteCategory = nil } }
            ), presenting: pendingDeleteCategory) { category in
                Button("取消", role: .cancel) {}
                Button("删除分类", role: .destructive) { onConfirmDelete(category) }
            } message: { category in
                let count = cards.filter { $0.categoryID == category.id }.count
                if count > 0 {
                    Text(L("该分类下有 \(count) 张卡片，删除后将自动归入「其他票券」。",
                           "\(count) card(s) in this category will move to Other."))
                } else {
                    Text("删除后可在管理分类中随时恢复默认分类。")
                }
            }
            .toolError($error)
        }
    }
}

private struct WalletCategoryEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let editing: WalletCategory?
    let canDelete: Bool
    var onSave: (String, String, WalletCardTone) -> Bool
    var onDelete: () -> Void

    @State private var name: String
    @State private var icon: String
    @State private var tone: WalletCardTone
    @State private var confirmingDelete = false

    init(editing: WalletCategory?,
         canDelete: Bool,
         onSave: @escaping (String, String, WalletCardTone) -> Bool,
         onDelete: @escaping () -> Void) {
        self.editing = editing
        self.canDelete = canDelete
        self.onSave = onSave
        self.onDelete = onDelete
        _name = State(initialValue: editing?.name ?? "")
        _icon = State(initialValue: editing?.icon ?? WalletCategory.availableIcons[0])
        _tone = State(initialValue: editing?.tone ?? .accent)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("分类名称") {
                    TextField("例如：免税购物、租车协议", text: $name)
                }

                Section("卡面色调") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                        ForEach(WalletCardTone.allCases) { option in
                            let selected = tone == option
                            Button {
                                tone = option
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(option.color)
                                        .frame(width: 14, height: 14)
                                    Text(option.label)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Palette.ink)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(selected ? option.color.opacity(0.16) : Palette.panel,
                                            in: .rect(cornerRadius: 11))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 11)
                                        .strokeBorder(selected ? option.color : Palette.edge, lineWidth: selected ? 1.5 : 1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("分类图标") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                        ForEach(WalletCategory.availableIcons, id: \.self) { symbol in
                            let selected = icon == symbol
                            Button {
                                icon = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(selected ? Palette.background : tone.color)
                                    .frame(width: 42, height: 42)
                                    .background(selected ? tone.color : tone.color.opacity(0.12),
                                                in: .rect(cornerRadius: 11))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if canDelete {
                    Section {
                        Button("删除这个分类", role: .destructive) {
                            confirmingDelete = true
                        }
                    }
                }
            }
            .navigationTitle(editing == nil ? "新建分类" : "编辑分类")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if onSave(name.trimmed, icon, tone) { dismiss() }
                    }
                    .disabled(name.trimmed.isEmpty)
                }
            }
            .alert(L("删除分类「\(editing?.displayName() ?? "")」？",
                     "Delete Category \"\(editing?.displayName() ?? "")\"?"), isPresented: $confirmingDelete) {
                Button("取消", role: .cancel) {}
                Button("删除分类", role: .destructive) {
                    onDelete()
                    dismiss()
                }
            } message: {
                Text("删除后，该分类下的卡片将自动归入「其他票券」。")
            }
        }
    }
}

private struct WalletReorderSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    @State private var sections: [WalletDeckSection]
    var onReorder: ([String], [WalletCardItem]) -> Void
    var onDelete: (WalletCardItem) -> Void

    init(title: String,
         sections: [WalletDeckSection],
         onReorder: @escaping ([String], [WalletCardItem]) -> Void,
         onDelete: @escaping (WalletCardItem) -> Void) {
        self.title = title
        _sections = State(initialValue: sections)
        self.onReorder = onReorder
        self.onDelete = onDelete
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(sections.enumerated()), id: \.element.id) { sectionIndex, section in
                    Section(section.title) {
                        ForEach(section.cards) { card in
                            HStack(spacing: 10) {
                                Image(systemName: card.category.icon)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(card.tone.color)
                                    .frame(width: 30, height: 30)
                                    .background(card.tone.color.opacity(0.13), in: .rect(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(card.title)
                                        .font(.body.weight(.medium))
                                    if let code = card.referenceCode {
                                        Text(code)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(Palette.muted)
                                    } else if let subtitle = card.subtitle {
                                        Text(subtitle)
                                            .font(.caption)
                                            .foregroundStyle(Palette.muted)
                                    }
                                }
                                Spacer()
                                if card.pinnedAt != nil {
                                    Image(systemName: "pin.fill")
                                        .font(.caption)
                                        .foregroundStyle(card.tone.color)
                                }
                            }
                        }
                        .onMove { offsets, destination in
                            var updated = section.cards
                            updated.move(fromOffsets: offsets, toOffset: destination)
                            sections[sectionIndex] = WalletDeckSection(
                                id: section.id, title: section.title, icon: section.icon,
                                tone: section.tone, cards: updated,
                                category: section.category, tripScope: section.tripScope
                            )
                            onReorder(updated.map(\.id), updated)
                        }
                        .onDelete { offsets in
                            let targets = offsets.compactMap { section.cards.indices.contains($0) ? section.cards[$0] : nil }
                            var updated = section.cards
                            updated.remove(atOffsets: offsets)
                            sections[sectionIndex] = WalletDeckSection(
                                id: section.id, title: section.title, icon: section.icon,
                                tone: section.tone, cards: updated,
                                category: section.category, tripScope: section.tripScope
                            )
                            for card in targets { onDelete(card) }
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Multi-Book Travel Ledger (旅行账本)

private extension LedgerCoverStyle {
    var gradientColors: [Color] {
        switch self {
        case .sunset: [Palette.amber.opacity(0.85), Palette.buttonFill]
        case .ocean: [Palette.aqua, Palette.accent]
        case .aurora: [Palette.violet, Palette.aqua]
        case .forest: [Palette.success, Palette.aqua.opacity(0.85)]
        case .midnight: [Palette.accent, Palette.violet.opacity(0.9)]
        case .terracotta: [Palette.amber, Palette.danger.opacity(0.82)]
        }
    }
}

@MainActor
@Observable
final class TravelLedgerStore {
    static let shared = TravelLedgerStore()
    private static let migrationKey = "didMigrateLegacyTravelExpenses"

    private(set) var books: [TravelLedgerBook] = []
    var storageError: String?

    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL.temporaryDirectory
        let folder = base.appending(path: "Vouser", directoryHint: .isDirectory)
        fileURL = folder.appending(path: "ledgers.json")
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([TravelLedgerBook].self, from: data) else {
            return
        }
        books = Self.sorted(decoded)
    }

    private func persist() {
        books = Self.sorted(books)
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(books)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            storageError = L("未能保存旅行账本数据，请重试。", "Couldn't save travel ledgers. Please try again.")
            DeveloperLog.shared.failure("账本", "保存账本失败", error)
        }
    }

    private static func sorted(_ list: [TravelLedgerBook]) -> [TravelLedgerBook] {
        list.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            if let lPin = lhs.pinnedAt, let rPin = rhs.pinnedAt, lPin != rPin { return lPin > rPin }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    func migrateLegacyExpensesIfNeeded(_ expenses: [TravelExpense]) {
        guard !UserDefaults.standard.bool(forKey: Self.migrationKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.migrationKey)
        guard !expenses.isEmpty else { return }

        let selfMember = LedgerMember(name: L("我", "Me"), isSelf: true, colorTone: .accent)
        let primaryCurrency = expenses.first?.currency ?? TravelHomeCurrency.current
        let migratedEntries = expenses.map { item in
            LedgerEntry(
                title: item.name,
                amount: NSDecimalNumber(decimal: item.amount).doubleValue,
                currency: item.currency,
                category: .other,
                date: item.added,
                paidByMemberID: selfMember.id,
                participantMemberIDs: [selfMember.id],
                splitMode: .payerOnly,
                createdAt: item.added
            )
        }
        let book = TravelLedgerBook(
            name: L("早期费用记录", "Imported Expenses"),
            subtitle: L("从费用计算器迁移", "Migrated from Expense Calculator"),
            defaultCurrency: primaryCurrency,
            coverStyle: .ocean,
            icon: "tray.full.fill",
            members: [selfMember],
            entries: migratedEntries
        )
        books.insert(book, at: 0)
        persist()
    }

    func book(for id: UUID) -> TravelLedgerBook? {
        books.first { $0.id == id }
    }

    func saveBook(_ book: TravelLedgerBook) {
        var updated = book
        updated.updatedAt = .now
        if let idx = books.firstIndex(where: { $0.id == book.id }) {
            books[idx] = updated
        } else {
            books.insert(updated, at: 0)
        }
        persist()
    }

    func deleteBook(_ id: UUID) {
        books.removeAll { $0.id == id }
        persist()
    }

    func togglePin(_ id: UUID) {
        guard let idx = books.firstIndex(where: { $0.id == id }) else { return }
        books[idx].isPinned.toggle()
        books[idx].pinnedAt = books[idx].isPinned ? .now : nil
        persist()
    }

    func addEntry(_ entry: LedgerEntry, to bookID: UUID) {
        guard let idx = books.firstIndex(where: { $0.id == bookID }) else { return }
        books[idx].entries.insert(entry, at: 0)
        books[idx].updatedAt = .now
        persist()
    }

    func updateEntry(_ entry: LedgerEntry, in bookID: UUID) {
        guard let bIdx = books.firstIndex(where: { $0.id == bookID }),
              let eIdx = books[bIdx].entries.firstIndex(where: { $0.id == entry.id }) else { return }
        books[bIdx].entries[eIdx] = entry
        books[bIdx].updatedAt = .now
        persist()
    }

    func deleteEntry(_ entryID: UUID, from bookID: UUID) {
        guard let bIdx = books.firstIndex(where: { $0.id == bookID }) else { return }
        books[bIdx].entries.removeAll { $0.id == entryID }
        books[bIdx].updatedAt = .now
        persist()
    }
}

private enum LedgerBookTab: String, CaseIterable, Identifiable {
    case entries, analytics, split

    var id: Self { self }

    var title: String {
        switch self {
        case .entries: L("明细", "Entries")
        case .analytics: L("统计", "Analytics")
        case .split: L("均摊结算", "Split & Settle")
        }
    }
}

private struct ExpensePage: View {
    @Environment(TripStore.self) private var tripStore
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \TravelExpense.added, order: .reverse) private var legacyExpenses: [TravelExpense]
    @AppStorage(TravelHomeCurrency.storageKey) private var homeCurrency = TravelHomeCurrency.defaultCode

    @State private var ledgerStore = TravelLedgerStore.shared
    @State private var showInHomeCurrency = false
    @State private var creatingBook = false
    @State private var editingBook: TravelLedgerBook?
    @State private var pendingDeleteBook: TravelLedgerBook?

    private var isDark: Bool { colorScheme == .dark }
    private var cachedRates: [String: Double] { TravelYahooRateBridge.cachedPairs() }

    private var totalInHomeCurrency: Double {
        ledgerStore.books.reduce(0) { sum, book in
            sum + book.total(in: homeCurrency, cachedPairs: cachedRates)
        }
    }

    private var totalEntriesCount: Int {
        ledgerStore.books.reduce(0) { $0 + $1.entries.count }
    }

    var body: some View {
        let lang = LanguageManager.shared.current
        ScrollView {
            VStack(spacing: 16) {
                overviewBanner(language: lang)

                if ledgerStore.books.isEmpty {
                    emptyShelf(language: lang)
                } else {
                    VStack(spacing: 12) {
                        ForEach(ledgerStore.books) { book in
                            NavigationLink {
                                LedgerBookDetailPage(bookID: book.id)
                            } label: {
                                LedgerBookRowCard(
                                    book: book,
                                    linkedTrip: book.linkedTripID.flatMap { tripStore.trip($0) },
                                    displayCurrency: showInHomeCurrency ? homeCurrency : book.defaultCurrency,
                                    homeCurrency: homeCurrency,
                                    cachedRates: cachedRates,
                                    language: lang
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(L("编辑账本", "Edit Book", language: lang), systemImage: "pencil") {
                                    editingBook = book
                                }
                                Button(book.isPinned ? L("取消置顶", "Unpin", language: lang) : L("置顶账本", "Pin Book", language: lang),
                                       systemImage: book.isPinned ? "pin.slash" : "pin") {
                                    ledgerStore.togglePin(book.id)
                                }
                                Button(L("删除账本", "Delete Book", language: lang), systemImage: "trash", role: .destructive) {
                                    pendingDeleteBook = book
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background { TravelBackground() }
        .navigationTitle(LocalizedStringKey(L("旅行账本", "Travel Ledger", language: lang)))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    creatingBook = true
                } label: {
                    Image(systemName: "plus")
                        .fontWeight(.semibold)
                }
                .accessibilityLabel(L("新建账本", "New Book", language: lang))
            }
        }
        .sheet(isPresented: $creatingBook) {
            LedgerBookEditorSheet(book: nil, trips: tripStore.trips, defaultHomeCurrency: homeCurrency) { created in
                ledgerStore.saveBook(created)
            }
        }
        .sheet(item: $editingBook) { book in
            LedgerBookEditorSheet(book: book, trips: tripStore.trips, defaultHomeCurrency: homeCurrency) { updated in
                ledgerStore.saveBook(updated)
            }
        }
        .alert(L("删除账本「\(pendingDeleteBook?.name ?? "")」？", "Delete Book \"\(pendingDeleteBook?.name ?? "")\"?", language: lang),
               isPresented: Binding(
                get: { pendingDeleteBook != nil },
                set: { if !$0 { pendingDeleteBook = nil } }
               ),
               presenting: pendingDeleteBook) { book in
            Button("取消", role: .cancel) {}
            Button("删除账本", role: .destructive) { ledgerStore.deleteBook(book.id) }
        } message: { book in
            Text(L("将一并移除该账本下的 \(book.entries.count) 条消费记录，此操作不可撤销。",
                   "This removes all \(book.entries.count) entries in this book and cannot be undone.",
                   language: lang))
        }
        .toolError(Binding(get: { ledgerStore.storageError }, set: { ledgerStore.storageError = $0 }))
        .task {
            ledgerStore.migrateLegacyExpensesIfNeeded(legacyExpenses)
        }
    }

    private func overviewBanner(language: TravelFormatLanguage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("全部账本总支出 · \(homeCurrency)", "Total Across Books · \(homeCurrency)", language: language))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.muted)
                    Text(TravelCurrencyFormat.format(totalInHomeCurrency, currency: homeCurrency, language: language))
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink)
                }
                Spacer(minLength: 8)
                Button {
                    withAnimation(.snappy(duration: 0.25)) {
                        showInHomeCurrency.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: showInHomeCurrency ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.bold))
                        Text(showInHomeCurrency
                             ? L("已折合 \(homeCurrency)", "In \(homeCurrency)", language: language)
                             : L("折合母币种", "Home Currency", language: language))
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(showInHomeCurrency ? .white : Palette.accent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(showInHomeCurrency ? Palette.buttonFill : Palette.accent.opacity(isDark ? 0.22 : 0.12),
                                in: .capsule)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 14) {
                Label(L("\(ledgerStore.books.count) 本账本", "\(ledgerStore.books.count) books", language: language),
                      systemImage: "books.vertical.fill")
                Label(L("\(totalEntriesCount) 笔消费", "\(totalEntriesCount) entries", language: language),
                      systemImage: "list.bullet.rectangle.portrait")
                Spacer()
                Text(L("母币种：\(homeCurrency)", "Home: \(homeCurrency)", language: language))
                    .foregroundStyle(Palette.accent)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(Palette.muted)
        }
        .padding(16)
        .travelPanel(radius: 24)
    }

    private func emptyShelf(language: TravelFormatLanguage) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "book.closed.fill")
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(Palette.accent)
                .frame(width: 72, height: 72)
                .background(Palette.accent.opacity(isDark ? 0.20 : 0.12), in: .rect(cornerRadius: 22))

            VStack(spacing: 6) {
                Text("创建你的第一本旅行账本")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Palette.ink)
                Text("按趟建立独立账本，支持自定义封面、关联旅行、多币种实时折算母币种以及好友 AA 均摊结算。")
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 10) {
                Button {
                    creatingBook = true
                } label: {
                    Label("新建旅行账本", systemImage: "plus")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                }
                .buttonStyle(.glassProminent)
                .tint(Palette.buttonFill)

                if let activeTrip = tripStore.trips.first(where: { !$0.isHistorical }) {
                    Button {
                        let book = TravelLedgerBook(
                            name: activeTrip.title,
                            subtitle: activeTrip.destination,
                            defaultCurrency: homeCurrency,
                            linkedTripID: activeTrip.id,
                            coverStyle: .sunset,
                            icon: "airplane"
                        )
                        ledgerStore.saveBook(book)
                    } label: {
                        Label(L("为「\(activeTrip.title)」快速建本", "Create Book for \"\(activeTrip.title)\"", language: language),
                              systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.glass)
                }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .travelPanel(radius: 26)
    }
}

private struct LedgerBookRowCard: View {
    let book: TravelLedgerBook
    let linkedTrip: Trip?
    let displayCurrency: String
    let homeCurrency: String
    let cachedRates: [String: Double]
    let language: TravelFormatLanguage

    var body: some View {
        let convertedTotal = book.total(in: displayCurrency, cachedPairs: cachedRates)
        let nativeTotal = book.total(in: book.defaultCurrency, cachedPairs: cachedRates)

        ZStack(alignment: .bottomLeading) {
            coverLayer
                .frame(height: 158)
                .clipped()

            LinearGradient(
                colors: [Color.black.opacity(0.08), Color.black.opacity(0.68)],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: book.icon)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(.ultraThinMaterial, in: .rect(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(book.name)
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if book.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.9))
                            }
                        }
                        if !book.subtitle.trimmed.isEmpty {
                            Text(book.subtitle)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.82))
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    if let linkedTrip {
                        Label(linkedTrip.title, systemImage: "suitcase.rolling")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial, in: .capsule)
                    }
                }

                Spacer(minLength: 4)

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(TravelCurrencyFormat.format(convertedTotal, currency: displayCurrency, language: language))
                            .font(.system(.title2, design: .rounded, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)

                        if displayCurrency != book.defaultCurrency {
                            Text("\(L("原币种", "Book", language: language)) \(TravelCurrencyFormat.format(nativeTotal, currency: book.defaultCurrency, language: language))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.82))
                        }
                    }

                    Spacer()

                    HStack(spacing: 8) {
                        Label("\(book.entries.count)", systemImage: "list.bullet")
                        if book.members.count > 1 {
                            Label("\(book.members.count)", systemImage: "person.2.fill")
                        }
                        Text(book.defaultCurrency)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.white.opacity(0.22), in: .capsule)
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                }
            }
            .padding(16)
        }
        .frame(height: 158)
        .clipShape(.rect(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(Palette.edge)
        }
    }

    @ViewBuilder
    private var coverLayer: some View {
        if let data = book.coverImage, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            LinearGradient(
                colors: book.coverStyle.gradientColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .overlay(alignment: .trailing) {
                Image(systemName: book.icon)
                    .font(.system(size: 108, weight: .ultraLight))
                    .foregroundStyle(.white.opacity(0.16))
                    .rotationEffect(.degrees(-14))
                    .padding(.trailing, -8)
            }
        }
    }
}

private struct LedgerBookDetailPage: View {
    @Environment(TripStore.self) private var tripStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(TravelHomeCurrency.storageKey) private var homeCurrency = TravelHomeCurrency.defaultCode

    let bookID: UUID

    @State private var ledgerStore = TravelLedgerStore.shared
    @State private var selectedTab: LedgerBookTab = .entries
    @State private var showInHomeCurrency = false
    @State private var selectedCategory: ExpenseCategory? = nil
    @State private var searchText = ""
    @State private var addingEntry = false
    @State private var editingEntry: LedgerEntry?
    @State private var editingBook = false
    @State private var confirmingDeleteBook = false
    @State private var newMemberName = ""
    @State private var copiedSettlementToast = false

    private var isDark: Bool { colorScheme == .dark }
    private var cachedRates: [String: Double] { TravelYahooRateBridge.cachedPairs() }

    private var book: TravelLedgerBook? { ledgerStore.book(for: bookID) }

    var body: some View {
        let lang = LanguageManager.shared.current
        Group {
            if let book {
                detailContent(for: book, language: lang)
            } else {
                ContentUnavailableView(
                    L("账本不存在", "Book Not Found", language: lang),
                    systemImage: "book.closed",
                    description: Text(L("该账本可能已被删除。", "This book may have been deleted.", language: lang))
                )
            }
        }
        .background { TravelBackground() }
        .navigationTitle(book?.name ?? L("旅行账本", "Travel Ledger", language: lang))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let book {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(L("编辑账本设置", "Edit Book Settings", language: lang), systemImage: "slider.horizontal.3") {
                            editingBook = true
                        }
                        Button(book.isPinned ? L("取消置顶", "Unpin", language: lang) : L("置顶账本", "Pin Book", language: lang),
                               systemImage: book.isPinned ? "pin.slash" : "pin") {
                            ledgerStore.togglePin(book.id)
                        }
                        Divider()
                        Button(L("删除账本", "Delete Book", language: lang), systemImage: "trash", role: .destructive) {
                            confirmingDeleteBook = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .sheet(isPresented: $addingEntry) {
            if let book {
                LedgerEntryEditorSheet(
                    book: book,
                    linkedTrip: book.linkedTripID.flatMap { tripStore.trip($0) },
                    entry: nil,
                    homeCurrency: homeCurrency
                ) { created in
                    ledgerStore.addEntry(created, to: book.id)
                }
            }
        }
        .sheet(item: $editingEntry) { entry in
            if let book {
                LedgerEntryEditorSheet(
                    book: book,
                    linkedTrip: book.linkedTripID.flatMap { tripStore.trip($0) },
                    entry: entry,
                    homeCurrency: homeCurrency
                ) { updated in
                    ledgerStore.updateEntry(updated, in: book.id)
                }
            }
        }
        .sheet(isPresented: $editingBook) {
            if let book {
                LedgerBookEditorSheet(book: book, trips: tripStore.trips, defaultHomeCurrency: homeCurrency) { updated in
                    ledgerStore.saveBook(updated)
                }
            }
        }
        .alert(L("删除这本账本？", "Delete This Book?", language: lang), isPresented: $confirmingDeleteBook) {
            Button("取消", role: .cancel) {}
            Button("删除账本", role: .destructive) {
                ledgerStore.deleteBook(bookID)
                dismiss()
            }
        } message: {
            Text("账本内的全部消费记录与分摊明细将被永久移除。")
        }
    }

    @ViewBuilder
    private func detailContent(for book: TravelLedgerBook, language: TravelFormatLanguage) -> some View {
        let displayCurrency = showInHomeCurrency ? homeCurrency : book.defaultCurrency
        let total = book.total(in: displayCurrency, cachedPairs: cachedRates)
        let nativeTotal = book.total(in: book.defaultCurrency, cachedPairs: cachedRates)

        ScrollView {
            VStack(spacing: 16) {
                headerCard(book: book, displayCurrency: displayCurrency, total: total, nativeTotal: nativeTotal, language: language)

                Picker("", selection: $selectedTab) {
                    ForEach(LedgerBookTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)

                switch selectedTab {
                case .entries:
                    entriesSection(book: book, displayCurrency: displayCurrency, language: language)
                case .analytics:
                    analyticsSection(book: book, displayCurrency: displayCurrency, total: total, language: language)
                case .split:
                    splitSection(book: book, displayCurrency: displayCurrency, language: language)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 92)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .bottomTrailing) {
            Button {
                addingEntry = true
            } label: {
                Label(L("记一笔", "Add Expense", language: language), systemImage: "plus")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.glassProminent)
            .tint(Palette.buttonFill)
            .padding(.trailing, 20)
            .padding(.bottom, 16)
        }
    }

    private func headerCard(book: TravelLedgerBook, displayCurrency: String,
                            total: Double, nativeTotal: Double,
                            language: TravelFormatLanguage) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("总支出（\(displayCurrency)）", "Total Spent (\(displayCurrency))", language: language))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.84))
                    Text(TravelCurrencyFormat.format(total, currency: displayCurrency, language: language))
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)

                    if showInHomeCurrency && displayCurrency != book.defaultCurrency {
                        Text("\(L("账本原币种", "Book Currency", language: language))：\(TravelCurrencyFormat.format(nativeTotal, currency: book.defaultCurrency, language: language))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.82))
                    }
                }

                Spacer(minLength: 8)

                Button {
                    withAnimation(.snappy(duration: 0.24)) {
                        showInHomeCurrency.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: showInHomeCurrency ? "checkmark.circle.fill" : "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.bold))
                        Text(showInHomeCurrency
                             ? L("母币种 \(homeCurrency)", "Home \(homeCurrency)", language: language)
                             : L("切换母币种 \(homeCurrency)", "Show in \(homeCurrency)", language: language))
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: .capsule)
                }
                .buttonStyle(.plain)
            }

            if let budget = book.budget, budget > 0 {
                let convertedBudget = TravelExchangeRates.convert(budget, from: book.defaultCurrency, to: displayCurrency, cachedPairs: cachedRates)
                let ratio = min(1.0, max(0.0, convertedBudget > 0 ? total / convertedBudget : 0))
                let remaining = convertedBudget - total

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(L("预算", "Budget", language: language)) \(TravelCurrencyFormat.format(convertedBudget, currency: displayCurrency, language: language))")
                        Spacer()
                        Text(remaining >= 0
                             ? L("剩余 \(TravelCurrencyFormat.format(remaining, currency: displayCurrency, language: language))",
                                 "\(TravelCurrencyFormat.format(remaining, currency: displayCurrency, language: language)) left",
                                 language: language)
                             : L("超支 \(TravelCurrencyFormat.format(-remaining, currency: displayCurrency, language: language))",
                                 "\(TravelCurrencyFormat.format(-remaining, currency: displayCurrency, language: language)) over",
                                 language: language))
                            .fontWeight(.semibold)
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.92))

                    GeometryReader { geo in
                        Capsule()
                            .fill(.white.opacity(0.24))
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(remaining >= 0 ? .white : Palette.amber)
                                    .frame(width: geo.size.width * CGFloat(ratio))
                            }
                    }
                    .frame(height: 6)
                }
            }

            HStack(spacing: 10) {
                if let tripID = book.linkedTripID, let trip = tripStore.trip(tripID) {
                    Label(trip.title, systemImage: "suitcase.rolling")
                        .lineLimit(1)
                }
                Label(L("\(book.members.count) 位成员", "\(book.members.count) members", language: language), systemImage: "person.2.fill")
                Spacer()
                Label(L("\(book.entries.count) 笔", "\(book.entries.count) items", language: language), systemImage: "doc.plaintext")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white.opacity(0.88))
        }
        .padding(18)
        .background {
            if let data = book.coverImage, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .overlay(Color.black.opacity(0.45))
            } else {
                LinearGradient(colors: book.coverStyle.gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Color.black.opacity(0.22))
            }
        }
        .clipShape(.rect(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(Palette.edge)
        }
    }

    @ViewBuilder
    private func entriesSection(book: TravelLedgerBook, displayCurrency: String, language: TravelFormatLanguage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                TextField(L("搜索用途、备注或付款人", "Search title, note, or payer", language: language), text: $searchText)
                    .font(.subheadline)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Palette.muted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .travelPanel(radius: 14)

            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    categoryChip(title: L("全部", "All", language: language), icon: "square.grid.2x2.fill",
                                 selected: selectedCategory == nil, color: Palette.accent) {
                        selectedCategory = nil
                    }
                    ForEach(ExpenseCategory.allCases) { category in
                        categoryChip(title: category.label, icon: category.icon,
                                     selected: selectedCategory == category, color: category.tone.color) {
                            selectedCategory = selectedCategory == category ? nil : category
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)

            let filtered = filteredEntries(in: book)
            if filtered.isEmpty {
                EmptyTravelState(
                    icon: "tray",
                    title: L("暂无消费明细", "No Expenses Yet", language: language),
                    message: L("点击右下角「记一笔」记录这趟旅途的第一笔开销。", "Tap Add Expense below to record your first trip expense.", language: language)
                )
            } else {
                let grouped = groupByDay(filtered)
                ForEach(grouped, id: \.day) { section in
                    let daySum = section.items.reduce(0.0) {
                        $0 + TravelExchangeRates.convert($1.amount, from: $1.currency, to: displayCurrency, cachedPairs: cachedRates)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(section.day.display("M月d日 EEE"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Palette.muted)
                            Spacer()
                            Text(TravelCurrencyFormat.format(daySum, currency: displayCurrency, language: language))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(Palette.muted)
                        }
                        .padding(.horizontal, 4)

                        VStack(spacing: 0) {
                            ForEach(Array(section.items.enumerated()), id: \.element.id) { index, entry in
                                entryRow(entry, in: book, displayCurrency: displayCurrency, language: language)
                                if index + 1 < section.items.count {
                                    Divider().overlay(Palette.edge).padding(.leading, 56)
                                }
                            }
                        }
                        .travelPanel(radius: 20)
                    }
                }
            }
        }
    }

    private func entryRow(_ entry: LedgerEntry, in book: TravelLedgerBook,
                          displayCurrency: String, language: TravelFormatLanguage) -> some View {
        let converted = TravelExchangeRates.convert(entry.amount, from: entry.currency, to: displayCurrency, cachedPairs: cachedRates)
        let payerName = book.members.first(where: { $0.id == entry.resolvedPayerID(in: book.members) })?.name ?? L("我", "Me", language: language)

        return Button {
            editingEntry = entry
        } label: {
            HStack(spacing: 12) {
                Image(systemName: entry.category.icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(entry.category.tone.color)
                    .frame(width: 36, height: 36)
                    .background(entry.category.tone.color.opacity(isDark ? 0.22 : 0.12), in: .rect(cornerRadius: 11))

                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(entry.category.label)
                        Text("·")
                        Text(L("\(payerName) 付款", "Paid by \(payerName)", language: language))
                        if entry.splitMode == .equal && entry.resolvedParticipants(in: book.members).count > 1 {
                            Text("· AA \(entry.resolvedParticipants(in: book.members).count)")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(TravelCurrencyFormat.format(converted, currency: displayCurrency, language: language))
                        .font(.subheadline.monospacedDigit().weight(.bold))
                        .foregroundStyle(Palette.ink)

                    if displayCurrency != entry.currency {
                        Text(TravelCurrencyFormat.format(entry.amount, currency: entry.currency, language: language))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Palette.muted)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L("编辑记录", "Edit Entry", language: language), systemImage: "pencil") {
                editingEntry = entry
            }
            Button(L("删除记录", "Delete Entry", language: language), systemImage: "trash", role: .destructive) {
                ledgerStore.deleteEntry(entry.id, from: book.id)
            }
        }
    }

    @ViewBuilder
    private func analyticsSection(book: TravelLedgerBook, displayCurrency: String,
                                  total: Double, language: TravelFormatLanguage) -> some View {
        let categories = book.categoryTotals(in: displayCurrency, cachedPairs: cachedRates)
        let daily = book.dailyTotals(in: displayCurrency, cachedPairs: cachedRates)
        let dayCount = max(daily.count, 1)
        let maxSingle = book.entries.map {
            TravelExchangeRates.convert($0.amount, from: $0.currency, to: displayCurrency, cachedPairs: cachedRates)
        }.max() ?? 0

        if book.entries.isEmpty {
            EmptyTravelState(
                icon: "chart.bar.xaxis",
                title: L("暂无消费统计", "No Analytics Yet", language: language),
                message: L("记入消费后，此处会自动生成分类占比与每日趋势图表。", "Record expenses to view category breakdown and daily spending trends.", language: language)
            )
        } else {
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    statMiniCard(title: L("日均支出", "Daily Avg", language: language),
                                 value: TravelCurrencyFormat.format(total / Double(dayCount), currency: displayCurrency, language: language),
                                 icon: "calendar", color: Palette.aqua)
                    statMiniCard(title: L("最高单笔", "Max Entry", language: language),
                                 value: TravelCurrencyFormat.format(maxSingle, currency: displayCurrency, language: language),
                                 icon: "arrow.up.right.circle.fill", color: Palette.amber)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text(L("分类支出占比", "Category Breakdown", language: language))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Palette.ink)

                    ForEach(categories, id: \.category) { item in
                        let fraction = total > 0 ? item.amount / total : 0
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Label(item.category.label, systemImage: item.category.icon)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(item.category.tone.color)
                                Spacer()
                                Text("\(Int((fraction * 100).rounded()))% · \(TravelCurrencyFormat.format(item.amount, currency: displayCurrency, language: language))")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(Palette.ink)
                            }
                            GeometryReader { geo in
                                Capsule()
                                    .fill(item.category.tone.color.opacity(isDark ? 0.18 : 0.12))
                                    .overlay(alignment: .leading) {
                                        Capsule()
                                            .fill(item.category.tone.color)
                                            .frame(width: max(6, geo.size.width * CGFloat(fraction)))
                                    }
                            }
                            .frame(height: 8)
                        }
                    }
                }
                .padding(16)
                .travelPanel(radius: 22)

                VStack(alignment: .leading, spacing: 12) {
                    Text(L("每日开销趋势", "Daily Spending", language: language))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Palette.ink)

                    let peak = max(daily.map(\.amount).max() ?? 1, 1)
                    ForEach(daily.reversed(), id: \.day) { item in
                        HStack(spacing: 10) {
                            Text(item.day.display("M月d日"))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Palette.muted)
                                .frame(width: 66, alignment: .leading)

                            GeometryReader { geo in
                                Capsule()
                                    .fill(Palette.accent.opacity(isDark ? 0.20 : 0.12))
                                    .overlay(alignment: .leading) {
                                        Capsule()
                                            .fill(LinearGradient(colors: [Palette.accent, Palette.aqua],
                                                                 startPoint: .leading, endPoint: .trailing))
                                            .frame(width: max(6, geo.size.width * CGFloat(item.amount / peak)))
                                    }
                            }
                            .frame(height: 8)

                            Text(TravelCurrencyFormat.format(item.amount, currency: displayCurrency, language: language))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(Palette.ink)
                                .frame(minWidth: 74, alignment: .trailing)
                        }
                    }
                }
                .padding(16)
                .travelPanel(radius: 22)
            }
        }
    }

    @ViewBuilder
    private func splitSection(book: TravelLedgerBook, displayCurrency: String, language: TravelFormatLanguage) -> some View {
        let balances = book.memberBalances(in: displayCurrency, cachedPairs: cachedRates)
        let transfers = book.settlements(in: displayCurrency, cachedPairs: cachedRates)

        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(L("同行成员（\(book.members.count)）", "Companions (\(book.members.count))", language: language))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Palette.ink)
                    Spacer()
                }

                HStack(spacing: 8) {
                    TextField(L("添加同伴姓名（如：小李）", "Add companion name", language: language), text: $newMemberName)
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Palette.background.opacity(0.65), in: .rect(cornerRadius: 11))
                    Button(L("添加", "Add", language: language)) {
                        let trimmed = newMemberName.trimmed
                        guard !trimmed.isEmpty else { return }
                        var updated = book
                        let tones: [WalletCardTone] = [.aqua, .violet, .amber, .success, .accent]
                        let tone = tones[updated.members.count % tones.count]
                        updated.members.append(LedgerMember(name: trimmed, colorTone: tone))
                        ledgerStore.saveBook(updated)
                        newMemberName = ""
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Palette.buttonFill)
                    .disabled(newMemberName.trimmed.isEmpty)
                }

                ForEach(balances) { balance in
                    HStack(spacing: 12) {
                        Circle()
                            .fill(balance.member.colorTone.color.opacity(0.18))
                            .frame(width: 36, height: 36)
                            .overlay {
                                Text(String(balance.member.name.prefix(1)))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(balance.member.colorTone.color)
                            }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(balance.member.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Palette.ink)
                                if balance.member.isSelf {
                                    Text("自己")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Palette.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Palette.accent.opacity(0.12), in: .capsule)
                                }
                            }
                            Text("\(L("实付", "Paid", language: language)) \(TravelCurrencyFormat.format(balance.paid, currency: displayCurrency, language: language)) · \(L("应付", "Share", language: language)) \(TravelCurrencyFormat.format(balance.owed, currency: displayCurrency, language: language))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Palette.muted)
                        }

                        Spacer()

                        Text(balance.net >= 0
                             ? "+\(TravelCurrencyFormat.format(balance.net, currency: displayCurrency, language: language))"
                             : TravelCurrencyFormat.format(balance.net, currency: displayCurrency, language: language))
                            .font(.subheadline.monospacedDigit().weight(.bold))
                            .foregroundStyle(abs(balance.net) < 0.01 ? Palette.muted : (balance.net >= 0 ? Palette.success : Palette.amber))
                    }
                    .padding(.vertical, 4)
                }
            }
            .padding(16)
            .travelPanel(radius: 22)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(L("AA 最优结算方案", "Settlement Plan", language: language), systemImage: "arrow.left.arrow.right.circle.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Palette.ink)
                    Spacer()
                    if !transfers.isEmpty {
                        Button(copiedSettlementToast ? L("已复制", "Copied", language: language) : L("复制清单", "Copy", language: language)) {
                            UIPasteboard.general.string = settlementCopyText(book: book, transfers: transfers, currency: displayCurrency, language: language)
                            copiedSettlementToast = true
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                    }
                }

                if transfers.isEmpty {
                    Text(L("当前账目已平账，无需转账结算。", "All settled up—no transfers needed.", language: language))
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                } else {
                    ForEach(transfers) { transfer in
                        HStack(spacing: 10) {
                            Text(transfer.fromMember.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.amber)
                            Image(systemName: "arrow.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Palette.muted)
                            Text(transfer.toMember.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.success)
                            Spacer()
                            Text(TravelCurrencyFormat.format(transfer.amount, currency: displayCurrency, language: language))
                                .font(.subheadline.monospacedDigit().weight(.bold))
                                .foregroundStyle(Palette.ink)
                        }
                        .padding(12)
                        .background(Palette.background.opacity(0.65), in: .rect(cornerRadius: 14))
                    }
                }
            }
            .padding(16)
            .travelPanel(radius: 22)
        }
    }

    private func categoryChip(title: String, icon: String, selected: Bool,
                              color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? .white : Palette.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(selected ? color : Palette.panel, in: .capsule)
                .overlay {
                    Capsule().strokeBorder(selected ? .clear : Palette.edge)
                }
        }
        .buttonStyle(.plain)
    }

    private func statMiniCard(title: String, value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
            Text(value)
                .font(.headline.monospacedDigit().weight(.bold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .travelPanel(radius: 18)
    }

    private func filteredEntries(in book: TravelLedgerBook) -> [LedgerEntry] {
        let needle = searchText.trimmed
        return book.entries
            .filter { entry in
                if let selectedCategory, entry.category != selectedCategory { return false }
                if !needle.isEmpty {
                    let payer = book.members.first(where: { $0.id == entry.resolvedPayerID(in: book.members) })?.name ?? ""
                    let matches = entry.title.localizedStandardContains(needle)
                        || entry.note.localizedStandardContains(needle)
                        || payer.localizedStandardContains(needle)
                    if !matches { return false }
                }
                return true
            }
            .sorted { $0.date > $1.date }
    }

    private func groupByDay(_ entries: [LedgerEntry]) -> [(day: TravelDay, items: [LedgerEntry])] {
        var bucket: [TravelDay: [LedgerEntry]] = [:]
        for entry in entries {
            let day = TravelDay(entry.date, in: .current)
            bucket[day, default: []].append(entry)
        }
        return bucket.map { ($0.key, $0.value) }.sorted { $0.day > $1.day }
    }

    private func settlementCopyText(book: TravelLedgerBook, transfers: [LedgerSettlementTransfer],
                                    currency: String, language: TravelFormatLanguage) -> String {
        let lines = transfers.map { item in
            "\(item.fromMember.name) → \(item.toMember.name): \(TravelCurrencyFormat.format(item.amount, currency: currency, language: language))"
        }
        return ([book.name] + lines).joined(separator: "\n")
    }
}

private struct LedgerEntryEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let book: TravelLedgerBook
    let linkedTrip: Trip?
    let entry: LedgerEntry?
    let homeCurrency: String
    var onSave: (LedgerEntry) -> Void

    @State private var title: String
    @State private var amountText: String
    @State private var currency: String
    @State private var category: ExpenseCategory
    @State private var date: Date
    @State private var paidByID: UUID
    @State private var splitMode: ExpenseSplitMode
    @State private var selectedParticipants: Set<UUID>
    @State private var customShares: [UUID: String]
    @State private var linkedStopID: UUID?
    @State private var note: String

    init(book: TravelLedgerBook, linkedTrip: Trip?, entry: LedgerEntry?,
         homeCurrency: String, onSave: @escaping (LedgerEntry) -> Void) {
        self.book = book
        self.linkedTrip = linkedTrip
        self.entry = entry
        self.homeCurrency = homeCurrency
        self.onSave = onSave

        let fallbackMemberID = book.members.first(where: \.isSelf)?.id ?? book.members.first?.id ?? UUID()
        _title = State(initialValue: entry?.title ?? "")
        _amountText = State(initialValue: entry.map { String(format: "%.2f", $0.amount).replacingOccurrences(of: ".00", with: "") } ?? "")
        _currency = State(initialValue: entry?.currency ?? book.defaultCurrency)
        _category = State(initialValue: entry?.category ?? .dining)
        _date = State(initialValue: entry?.date ?? .now)
        _paidByID = State(initialValue: entry?.resolvedPayerID(in: book.members) ?? fallbackMemberID)
        _splitMode = State(initialValue: entry?.splitMode ?? (book.members.count > 1 ? .equal : .payerOnly))
        _selectedParticipants = State(initialValue: Set(entry?.resolvedParticipants(in: book.members) ?? book.members.map(\.id)))
        var shareMap: [UUID: String] = [:]
        if let shares = entry?.customShares {
            for (k, v) in shares { shareMap[k] = String(format: "%.2f", v).replacingOccurrences(of: ".00", with: "") }
        }
        _customShares = State(initialValue: shareMap)
        _linkedStopID = State(initialValue: entry?.linkedStopID)
        _note = State(initialValue: entry?.note ?? "")
    }

    private var parsedAmount: Double? {
        let normalized = amountText.replacingOccurrences(of: ",", with: ".").trimmed
        guard let value = Double(normalized), value > 0 else { return nil }
        return value
    }

    var body: some View {
        let lang = LanguageManager.shared.current
        NavigationStack {
            Form {
                Section("消费信息") {
                    TextField("用途名称（例如：表参道午餐）", text: $title)
                    HStack {
                        TextField("金额", text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(.title3.monospacedDigit().weight(.semibold))
                        currencyPicker("币种", selection: $currency)
                            .labelsHidden()
                    }
                    if let parsedAmount, currency != homeCurrency {
                        let approx = TravelExchangeRates.convert(parsedAmount, from: currency, to: homeCurrency,
                                                                cachedPairs: TravelYahooRateBridge.cachedPairs())
                        LabeledContent("约合母币种") {
                            Text("≈ \(TravelCurrencyFormat.format(approx, currency: homeCurrency, language: lang))")
                                .monospacedDigit()
                                .foregroundStyle(Palette.accent)
                        }
                    }
                    Picker("分类", selection: $category) {
                        ForEach(ExpenseCategory.allCases) { item in
                            Label(item.label, systemImage: item.icon).tag(item)
                        }
                    }
                    DatePicker("日期与时间", selection: $date)
                }

                if let linkedTrip, !linkedTrip.stops.isEmpty {
                    Section("关联行程节点") {
                        Picker("对应行程站点", selection: $linkedStopID) {
                            Text("不关联").tag(Optional<UUID>.none)
                            ForEach(linkedTrip.stops) { stop in
                                Text(stop.title).tag(Optional(stop.id))
                            }
                        }
                    }
                }

                Section("付款与均摊") {
                    Picker("付款人", selection: $paidByID) {
                        ForEach(book.members) { member in
                            Text(member.name).tag(member.id)
                        }
                    }
                    Picker("分摊方式", selection: $splitMode) {
                        ForEach(ExpenseSplitMode.allCases) { mode in
                            Label(mode.label, systemImage: mode.icon).tag(mode)
                        }
                    }

                    if splitMode == .equal {
                        ForEach(book.members) { member in
                            Toggle(member.name, isOn: Binding(
                                get: { selectedParticipants.contains(member.id) },
                                set: { included in
                                    if included { selectedParticipants.insert(member.id) }
                                    else if selectedParticipants.count > 1 { selectedParticipants.remove(member.id) }
                                }
                            ))
                        }
                    } else if splitMode == .custom {
                        ForEach(book.members) { member in
                            HStack {
                                Text(member.name)
                                Spacer()
                                TextField("0", text: Binding(
                                    get: { customShares[member.id] ?? "" },
                                    set: { customShares[member.id] = $0 }
                                ))
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 110)
                            }
                        }
                    }
                }

                Section("备注") {
                    TextField("补充说明（选填）", text: $note, axis: .vertical)
                        .lineLimit(2...4)
                }
            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle(LocalizedStringKey(entry == nil ? "记一笔" : "编辑消费"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        guard let parsedAmount, !title.trimmed.isEmpty else { return }
                        var parsedCustom: [UUID: Double] = [:]
                        for (id, text) in customShares {
                            if let val = Double(text.replacingOccurrences(of: ",", with: ".").trimmed), val > 0 {
                                parsedCustom[id] = val
                            }
                        }
                        let saved = LedgerEntry(
                            id: entry?.id ?? UUID(),
                            title: title.trimmed,
                            amount: parsedAmount,
                            currency: currency,
                            category: category,
                            date: date,
                            paidByMemberID: paidByID,
                            participantMemberIDs: Array(selectedParticipants),
                            customShares: splitMode == .custom ? parsedCustom : nil,
                            splitMode: splitMode,
                            note: note.trimmed,
                            linkedStopID: linkedStopID,
                            createdAt: entry?.createdAt ?? .now
                        )
                        onSave(saved)
                        dismiss()
                    }
                    .disabled(title.trimmed.isEmpty || parsedAmount == nil)
                }
            }
        }
    }
}

private struct LedgerBookEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    let book: TravelLedgerBook?
    let trips: [Trip]
    let defaultHomeCurrency: String
    var onSave: (TravelLedgerBook) -> Void

    @State private var name: String
    @State private var subtitle: String
    @State private var defaultCurrency: String
    @State private var budgetText: String
    @State private var linkedTripID: UUID?
    @State private var coverStyle: LedgerCoverStyle
    @State private var coverImage: Data?
    @State private var icon: String
    @State private var members: [LedgerMember]
    @State private var newMemberName = ""
    @State private var photoPickerItem: PhotosPickerItem?

    init(book: TravelLedgerBook?, trips: [Trip], defaultHomeCurrency: String,
         onSave: @escaping (TravelLedgerBook) -> Void) {
        self.book = book
        self.trips = trips
        self.defaultHomeCurrency = defaultHomeCurrency
        self.onSave = onSave

        _name = State(initialValue: book?.name ?? "")
        _subtitle = State(initialValue: book?.subtitle ?? "")
        _defaultCurrency = State(initialValue: book?.defaultCurrency ?? defaultHomeCurrency)
        _budgetText = State(initialValue: book?.budget.map { String(format: "%.2f", $0).replacingOccurrences(of: ".00", with: "") } ?? "")
        _linkedTripID = State(initialValue: book?.linkedTripID)
        _coverStyle = State(initialValue: book?.coverStyle ?? .sunset)
        _coverImage = State(initialValue: book?.coverImage)
        _icon = State(initialValue: book?.icon ?? "book.closed.fill")
        _members = State(initialValue: book?.members ?? [LedgerMember(name: L("我", "Me"), isSelf: true, colorTone: .accent)])
    }

    var body: some View {
        let _ = LanguageManager.shared.current
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("账本名称（如：关西红叶之旅）", text: $name)
                    TextField("副标题或备注（选填）", text: $subtitle)
                    currencyPicker("账本默认币种", selection: $defaultCurrency)
                    TextField("预算总额（选填，按账本币种）", text: $budgetText)
                        .keyboardType(.decimalPad)
                }

                if !trips.isEmpty {
                    Section("绑定旅行") {
                        Picker("关联旅行", selection: $linkedTripID) {
                            Text("独立账本（不绑定）").tag(Optional<UUID>.none)
                            ForEach(trips) { trip in
                                Text(trip.title).tag(Optional(trip.id))
                            }
                        }
                        .onChange(of: linkedTripID) { _, id in
                            if name.trimmed.isEmpty, let id, let trip = trips.first(where: { $0.id == id }) {
                                name = trip.title
                                if subtitle.trimmed.isEmpty { subtitle = trip.destination }
                            }
                        }
                    }
                }

                Section("封面与图标") {
                    PhotosPicker(selection: $photoPickerItem, matching: .images) {
                        Label(coverImage == nil ? "上传自定义封面图片" : "更换封面图片", systemImage: "photo")
                    }
                    if coverImage != nil {
                        Button("移除封面图片", role: .destructive) {
                            coverImage = nil
                        }
                    }

                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(LedgerCoverStyle.allCases) { style in
                                Button {
                                    coverImage = nil
                                    coverStyle = style
                                } label: {
                                    VStack(spacing: 4) {
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(LinearGradient(colors: style.gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                            .frame(width: 48, height: 34)
                                            .overlay {
                                                if coverImage == nil && coverStyle == style {
                                                    Image(systemName: "checkmark")
                                                        .font(.caption.bold())
                                                        .foregroundStyle(.white)
                                                }
                                            }
                                        Text(style.label)
                                            .font(.caption2)
                                            .foregroundStyle(Palette.muted)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .scrollIndicators(.hidden)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 10) {
                        ForEach(TravelLedgerBook.availableIcons, id: \.self) { symbol in
                            Button {
                                icon = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(icon == symbol ? .white : Palette.ink)
                                    .frame(width: 38, height: 38)
                                    .background(icon == symbol ? Palette.buttonFill : Palette.edge.opacity(0.45),
                                                in: .rect(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("同行成员") {
                    ForEach(members) { member in
                        HStack {
                            Text(member.name)
                            if member.isSelf {
                                Spacer()
                                Text("默认付款人")
                                    .font(.caption)
                                    .foregroundStyle(Palette.muted)
                            }
                        }
                    }
                    .onDelete { offsets in
                        let deletable = offsets.filter { !members[$0].isSelf && members.count > 1 }
                        for index in deletable.sorted(by: >) {
                            members.remove(at: index)
                        }
                    }

                    HStack {
                        TextField("新增成员名称", text: $newMemberName)
                        Button("添加") {
                            let trimmed = newMemberName.trimmed
                            guard !trimmed.isEmpty else { return }
                            let tones: [WalletCardTone] = [.aqua, .violet, .amber, .success, .accent]
                            members.append(LedgerMember(name: trimmed, colorTone: tones[members.count % tones.count]))
                            newMemberName = ""
                        }
                        .disabled(newMemberName.trimmed.isEmpty)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { TravelBackground() }
            .navigationTitle(LocalizedStringKey(book == nil ? "新建旅行账本" : "编辑旅行账本"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let trimmedName = name.trimmed
                        guard !trimmedName.isEmpty else { return }
                        let parsedBudget = Double(budgetText.replacingOccurrences(of: ",", with: ".").trimmed)
                        let saved = TravelLedgerBook(
                            id: book?.id ?? UUID(),
                            name: trimmedName,
                            subtitle: subtitle.trimmed,
                            defaultCurrency: defaultCurrency,
                            budget: (parsedBudget ?? 0) > 0 ? parsedBudget : nil,
                            linkedTripID: linkedTripID,
                            coverStyle: coverStyle,
                            coverImage: coverImage,
                            icon: icon,
                            members: members,
                            entries: book?.entries ?? [],
                            isPinned: book?.isPinned ?? false,
                            pinnedAt: book?.pinnedAt,
                            createdAt: book?.createdAt ?? .now,
                            updatedAt: .now
                        )
                        onSave(saved)
                        dismiss()
                    }
                    .disabled(name.trimmed.isEmpty)
                }
            }
            .task(id: photoPickerItem) {
                guard let photoPickerItem else { return }
                if let data = try? await photoPickerItem.loadTransferable(type: Data.self),
                   let compressed = ImportedPhoto.optimizedData(data, maximumSize: 900, preserveDetail: false) {
                    coverImage = compressed
                }
                self.photoPickerItem = nil
            }
        }
    }
}

