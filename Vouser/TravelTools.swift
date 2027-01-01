import ImageIO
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
    @Attribute(.externalStorage) var richTextData: Data?
    @Attribute(.externalStorage) var imageArchive: Data?

    init(text: String, richTextData: Data = Data(), imageArchive: Data = Data()) {
        self.text = text
        self.richTextData = richTextData
        self.imageArchive = imageArchive
        updated = .now
    }

    var images: [Data] {
        guard let imageArchive, !imageArchive.isEmpty else { return [] }
        return (try? JSONDecoder().decode([Data].self, from: imageArchive)) ?? []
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

@MainActor
enum VouserToolsStorage {
    static let schema = Schema([TravelNote.self, WalletDocument.self, TravelExpense.self])

    static func makeModelContainer() -> ModelContainer {
        let fm = FileManager.default
        if let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            try? fm.createDirectory(at: appSupport, withIntermediateDirectories: true)
            let legacyURL = appSupport.appendingPathComponent("default.store")
            let dedicatedURL = appSupport.appendingPathComponent("VouserTools.store")
            let preferredURL = fm.fileExists(atPath: legacyURL.path) ? legacyURL : dedicatedURL

            if let container = try? ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: preferredURL)]
            ) {
                return container
            }

            if fm.fileExists(atPath: preferredURL.path) {
                let stamp = Int(Date.now.timeIntervalSince1970)
                for suffix in ["", "-wal", "-shm"] {
                    let source = URL(fileURLWithPath: preferredURL.path + suffix)
                    guard fm.fileExists(atPath: source.path) else { continue }
                    let backup = appSupport.appendingPathComponent("VouserTools-backup-\(stamp).store\(suffix)")
                    try? fm.moveItem(at: source, to: backup)
                }
                DeveloperLog.shared.record("存储", "SwiftData 存储迁移异常，已自动备份旧库并重建本地库")
            }

            if let container = try? ModelContainer(
                for: schema,
                configurations: [ModelConfiguration(schema: schema, url: dedicatedURL)]
            ) {
                return container
            }
        }

        if let fallback = try? ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        ) {
            DeveloperLog.shared.record("存储", "无法打开持久化目录，已降级为内存存储")
            return fallback
        }
        fatalError("Unable to create SwiftData ModelContainer")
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

    var illustration: String {
        switch self {
        case .wallet: "🎟️"
        case .exchange: "🪙"
        case .notes: "📝"
        case .expenses: "👛"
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
        let columns = size.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        VStack(alignment: .leading, spacing: 10) {
            Text("出行随手工具")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.muted)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: 12) {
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
                                Text(kind.illustration).font(.system(size: 38)).accessibilityHidden(true)
                                    .rotationEffect(.degrees(-7))
                                    .shadow(color: .black.opacity(0.08), radius: 5, y: 4)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(Palette.muted)
                                    .frame(width: 30, height: 30).background(Palette.muted.opacity(0.07), in: .circle)
                            }
                            Spacer(minLength: 0)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(kind.title).font(.headline).lineLimit(1)
                                Text(summary(kind)).font(.caption).foregroundStyle(Palette.muted).lineLimit(2)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
                        .contentShape(.rect(cornerRadius: 24))
                    }
                    .buttonStyle(.plain)
                    .travelPanel(radius: 24, tint: Palette.apricot)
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
                : L("暂无卡片", "No cards")
        case .exchange:
            return "\(base) → \(quote)"
        case .notes:
            return notes.isEmpty
                ? L("暂无随记", "No notes")
                : L("\(notes.count) 篇随记", "\(notes.count) notes")
        case .expenses:
            let bookCount = ledgerStore.books.count
            let entryCount = ledgerStore.books.reduce(0) { $0 + $1.entries.count }
            if bookCount == 0 {
                return L("暂无账本", "No books")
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

// MARK: - 随记 · Travel Notes

extension TravelNote {
    fileprivate var contentLines: [String] {
        text.components(separatedBy: .newlines)
            .map { line in RichListPrefix.strip(line).trimmingCharacters(in: .whitespaces) }
            .filter { line in !line.isEmpty && !RichListPrefix.isDivider(line) }
    }

    var displayTitle: String {
        if let first = contentLines.first { return first }
        return images.isEmpty ? L("无标题随记", "Untitled Note") : L("图片随记", "Photo Note")
    }

    var displayExcerpt: String {
        contentLines.dropFirst().prefix(4)
            .map { line in line.replacingOccurrences(of: "\t", with: "  ") }
            .joined(separator: " · ")
    }

    var checklistProgress: (completed: Int, total: Int) {
        var completed = 0
        var total = 0
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix(RichListPrefix.checked) {
                completed += 1
                total += 1
            } else if line.hasPrefix(RichListPrefix.unchecked) {
                total += 1
            }
        }
        return (completed, total)
    }

    var characterCount: Int {
        text.reduce(0) { count, character in character.isWhitespace ? count : count + 1 }
    }
}

private struct NotePhotoSelection: Identifiable {
    let index: Int
    var id: Int { index }
}

private struct NotesPage: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \TravelNote.updated, order: .reverse) private var notes: [TravelNote]
    @State private var query = ""
    @State private var adding = false
    @State private var editing: TravelNote?
    @State private var pendingDelete: TravelNote?
    @State private var error: String?

    var body: some View {
        let _ = LanguageManager.shared.current
        let visible = notes.filter { note in query.isEmpty || note.text.localizedCaseInsensitiveContains(query) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                searchField
                header
                if notes.isEmpty {
                    emptyState
                } else if visible.isEmpty {
                    EmptyTravelState(icon: "magnifyingglass",
                                     message: L("没有匹配的随记", "No matching notes"),
                                     actionTitle: L("清除搜索", "Clear Search"),
                                     actionIcon: "xmark") { query = "" }
                } else {
                    ForEach(visible) { note in
                        Button { editing = note } label: {
                            NoteCard(note: note)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button { editing = note } label: {
                                Label("编辑", systemImage: "pencil")
                            }
                            Button { UIPasteboard.general.string = note.text } label: {
                                Label("复制文本", systemImage: "doc.on.doc")
                            }
                            .disabled(note.text.isEmpty)
                            Button(role: .destructive) { pendingDelete = note } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 28)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .background { TravelBackground() }
        .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: visible.map(\.id))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("写随记", systemImage: "plus") { adding = true } }
        .sheet(isPresented: $adding) { NoteEditor(note: nil) }
        .sheet(item: $editing) { NoteEditor(note: $0) }
        .alert("删除这篇随记？", isPresented: Binding(get: { pendingDelete != nil },
                                                set: { if !$0 { pendingDelete = nil } })) {
            Button("取消", role: .cancel) { pendingDelete = nil }
            Button("删除", role: .destructive) {
                if let note = pendingDelete { delete(note) }
                pendingDelete = nil
            }
        } message: {
            Text("删除后文字与图片将无法恢复。")
        }
        .toolError($error)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("随记")
                .font(.largeTitle.bold())
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            if !notes.isEmpty {
                Text(L("共 \(notes.count) 篇", "\(notes.count) notes"))
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            }
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 2)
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

    private var emptyState: some View {
        EmptyTravelState(icon: "square.and.pencil",
                         message: L("还没有随记", "No notes yet"),
                         actionTitle: L("写随记", "New Note"),
                         actionIcon: "plus") { adding = true }
            .padding(.top, 8)
    }

    private func delete(_ note: TravelNote) {
        context.delete(note)
        do { try context.commitToolChange() } catch { self.error = L("未能删除随记。", "Couldn't delete note.") }
    }
}

private struct NoteCard: View {
    let note: TravelNote

    var body: some View {
        let images = note.images
        let progress = note.checklistProgress
        let excerpt = note.displayExcerpt
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(note.displayTitle)
                    .font(.headline)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(note.updated.travelText("M月d日 HH:mm", in: .current))
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            }
            if !excerpt.isEmpty {
                Text(excerpt)
                    .font(.subheadline)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            if !images.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(images.prefix(4).enumerated()), id: \.offset) { index, data in
                        NoteThumbnail(data: data, side: 62, cornerRadius: 12)
                            .overlay {
                                if index == 3 && images.count > 4 {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.black.opacity(0.42))
                                    Text(verbatim: "+\(images.count - 4)")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                            }
                    }
                }
                .accessibilityLabel(L("\(images.count) 张随记图片", "\(images.count) note photos"))
            }
            if progress.total > 0 || !images.isEmpty {
                HStack(spacing: 8) {
                    if progress.total > 0 {
                        badge(icon: "checklist.checked", text: "\(progress.completed)/\(progress.total)",
                              tint: progress.completed == progress.total ? Palette.success : Palette.accent)
                    }
                    if !images.isEmpty {
                        badge(icon: "photo.on.rectangle", text: "\(images.count)", tint: Palette.violet)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect(cornerRadius: 20))
        .travelPanel(radius: 24)
    }

    private func badge(icon: String, text: String, tint: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(tint.opacity(0.12), in: .capsule)
    }
}

private struct NoteThumbnail: View {
    let data: Data
    var side: CGFloat
    var cornerRadius: CGFloat = 14
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Palette.muted.opacity(0.12)
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .task(id: Self.fingerprint(data)) {
            image = Self.thumbnail(data, maxPixel: Int(side * 3))
        }
    }

    static func fingerprint(_ data: Data) -> Int {
        var hasher = Hasher()
        hasher.combine(data.count)
        if !data.isEmpty {
            let step = max(1, data.count / 32)
            var offset = 0
            while offset < data.count {
                hasher.combine(data[data.startIndex + offset])
                offset += step
            }
        }
        return hasher.finalize()
    }

    static func thumbnail(_ data: Data, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(maxPixel, 64)
              ] as CFDictionary) else { return UIImage(data: data) }
        return UIImage(cgImage: image)
    }
}

private struct NotePhotoPreview: View {
    @Environment(\.dismiss) private var dismiss
    let images: [Data]
    var onDelete: ((Int) -> Void)?
    @State private var selection: Int
    @State private var confirmingDelete = false

    private var pageTitle: String {
        images.isEmpty ? "" : "\(selection + 1) / \(images.count)"
    }

    init(images: [Data], initialIndex: Int, onDelete: ((Int) -> Void)? = nil) {
        self.images = images
        self.onDelete = onDelete
        _selection = State(initialValue: min(max(0, initialIndex), max(0, images.count - 1)))
    }

    var body: some View {
        let _ = LanguageManager.shared.current
        NavigationStack {
            TabView(selection: $selection) {
                ForEach(Array(images.enumerated()), id: \.offset) { index, data in
                    NoteZoomablePhoto(data: data)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: images.count > 1 ? .automatic : .never))
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle(Text(verbatim: pageTitle))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if onDelete != nil && !images.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button(role: .destructive) { confirmingDelete = true } label: {
                            Image(systemName: "trash")
                        }
                        .accessibilityLabel(L("删除这张图片", "Delete This Photo"))
                    }
                }
            }
            .alert("删除这张图片？", isPresented: $confirmingDelete) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    onDelete?(selection)
                    dismiss()
                }
            }
        }
    }
}

private struct NoteZoomablePhoto: View {
    let data: Data
    @State private var image: UIImage?
    @State private var zoom: CGFloat = 1
    @GestureState private var magnification: CGFloat = 1

    var body: some View {
        GeometryReader { proxy in
            let scale = min(max(zoom * magnification, 1), 4)
            ScrollView(scale > 1.01 ? [.horizontal, .vertical] : []) {
                Group {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: max(proxy.size.width - 24, 1) * scale,
                       height: max(proxy.size.height - 24, 1) * scale)
                .padding(12)
                .contentShape(.rect)
                .onTapGesture(count: 2) {
                    withAnimation(.smooth(duration: 0.25)) { zoom = zoom > 1 ? 1 : 2 }
                }
            }
            .scrollIndicators(.hidden)
            .simultaneousGesture(MagnifyGesture()
                .updating($magnification) { value, state, _ in state = value.magnification }
                .onEnded { value in zoom = min(max(zoom * value.magnification, 1), 4) })
        }
        .task { image = UIImage(data: data) }
        .accessibilityLabel(L("随记图片", "Note Photo"))
    }
}

private struct NoteEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let note: TravelNote?
    @State private var editor: RichTextModel
    @State private var images: [Data]
    @State private var pickedImages: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var imagesChanged = false
    @State private var showFormatPanel = false
    @State private var showingCamera = false
    @State private var cameraIssue: CameraPermission.Issue?
    @State private var preview: NotePhotoSelection?
    @State private var error: String?
    private let openedAt = Date.now

    private static let photoLimit = 16

    init(note: TravelNote?) {
        self.note = note
        _editor = State(initialValue: RichTextModel(data: note?.richTextData ?? Data(),
                                                   fallback: note?.text ?? ""))
        _images = State(initialValue: note?.images ?? [])
    }

    private var canAddPhoto: Bool { images.count < Self.photoLimit }

    var body: some View {
        let _ = LanguageManager.shared.current
        NavigationStack {
            ZStack(alignment: .topLeading) {
                RichTextEditor(model: editor, autoFocus: note == nil)
                    .accessibilityLabel(L("随记正文", "Note Body"))
                if editor.isEmpty {
                    placeholder
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { metadataBar }
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomDock }
            .background { TravelBackground() }
            .navigationTitle(LocalizedStringKey(note == nil ? "写随记" : "编辑随记"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled((editor.isEmpty && images.isEmpty) || importing)
                }
            }
            .toolError($error)
            .onChange(of: pickedImages) { _, items in
                guard !items.isEmpty else { return }
                Task { await importImages(items) }
            }
            .sheet(item: $preview) { selection in
                NotePhotoPreview(images: images, initialIndex: selection.index) { index in
                    removeImage(at: index)
                }
            }
            .nativeCameraCapture(isPresented: $showingCamera, issue: $cameraIssue) { image in
                appendCaptured(image)
            }
        }
        .interactiveDismissDisabled(editor.hasEdits || imagesChanged)
    }

    // MARK: Header & placeholder

    private var metadataBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                metaPill(icon: "clock", text: (note?.updated ?? openedAt).travelText("M月d日 HH:mm", in: .current))
                metaPill(icon: "character.cursor.ibeam",
                         text: L("\(editor.characterCount) 字", "\(editor.characterCount) chars"))
                if editor.checklistTotal > 0 {
                    metaPill(icon: "checklist.checked",
                             text: "\(editor.checklistCompleted)/\(editor.checklistTotal)",
                             tint: editor.checklistCompleted == editor.checklistTotal ? Palette.success : Palette.accent)
                }
                if !images.isEmpty {
                    metaPill(icon: "photo.on.rectangle", text: "\(images.count)", tint: Palette.violet)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
    }

    private func metaPill(icon: String, text: String, tint: Color = Palette.muted) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("记下此刻的旅途见闻…")
                .font(.system(size: 17, weight: .semibold))
            Text("可插入待办清单、表格、照片，或点 Aa 调整文字样式。")
                .font(.subheadline)
        }
        .foregroundStyle(Palette.muted.opacity(0.7))
        .padding(.top, 12)
        .padding(.horizontal, 21)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Bottom dock

    private var bottomDock: some View {
        VStack(spacing: 8) {
            if importing {
                ProgressView(L("正在读取图片", "Loading photos..."))
                    .font(.caption)
            }
            if !images.isEmpty {
                attachmentStrip
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            if showFormatPanel {
                formatPanel
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            primaryBar
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: showFormatPanel)
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: images.count)
    }

    private var primaryBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                Button {
                    showFormatPanel.toggle()
                } label: {
                    Text(verbatim: "Aa")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .frame(width: 36, height: 36)
                        .foregroundStyle(showFormatPanel ? Color.white : Palette.ink)
                        .background {
                            if showFormatPanel {
                                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Palette.accent)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("文本格式", "Text Format"))
                .accessibilityAddTraits(showFormatPanel ? .isSelected : [])

                toolButton("checklist", title: L("待办清单", "Checklist"),
                           active: editor.activeListKind == .checklist) { editor.toggleList(.checklist) }
                listMenu
                toolButton("camera", title: L("现场拍摄", "Take Photo"), enabled: canAddPhoto && !importing) {
                    requestCamera()
                }
                PhotosPicker(selection: $pickedImages,
                             maxSelectionCount: max(1, Self.photoLimit - images.count),
                             matching: .images) {
                    toolGlyph("photo.on.rectangle.angled", active: false, enabled: canAddPhoto && !importing)
                }
                .buttonStyle(.plain)
                .disabled(!canAddPhoto || importing)
                .accessibilityLabel(L("从相册添加", "Add from Library"))
                insertMenu

                Rectangle()
                    .fill(Palette.edge)
                    .frame(width: 1, height: 22)
                    .padding(.horizontal, 3)

                toolButton("arrow.uturn.backward", title: L("撤销", "Undo"), enabled: editor.canUndo) { editor.undo() }
                toolButton("arrow.uturn.forward", title: L("重做", "Redo"), enabled: editor.canRedo) { editor.redo() }
                if editor.isEditing {
                    toolButton("keyboard.chevron.compact.down", title: L("收起键盘", "Hide Keyboard")) {
                        editor.dismissKeyboard()
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        }
        .scrollIndicators(.hidden)
        .glassEffect(.regular, in: .capsule)
    }

    private var listMenu: some View {
        Menu {
            Button { editor.toggleList(.bullet) } label: { Label("项目符号列表", systemImage: "list.bullet") }
            Button { editor.toggleList(.numbered) } label: { Label("编号列表", systemImage: "list.number") }
            Button { editor.toggleList(.checklist) } label: { Label("待办清单", systemImage: "checklist") }
            Divider()
            Button { editor.applyBlockStyle(.quote) } label: { Label("引用块", systemImage: "text.quote") }
            Button { editor.applyBlockStyle(.body) } label: { Label("恢复正文", systemImage: "text.alignleft") }
        } label: {
            toolGlyph(editor.activeListKind == .numbered ? "list.number" : "list.bullet",
                      active: editor.activeListKind == .bullet || editor.activeListKind == .numbered)
        }
        .accessibilityLabel(L("列表与引用", "Lists & Quote"))
    }

    private var insertMenu: some View {
        Menu {
            Section(L("插入表格", "Insert Table")) {
                ForEach(RichTablePreset.allCases) { preset in
                    Button { editor.insertTable(preset) } label: {
                        Label(preset.label, systemImage: "tablecells")
                    }
                }
            }
            Button { editor.insertDivider() } label: { Label("插入分割线", systemImage: "minus") }
            Button { editor.insertTimestamp() } label: { Label("插入当前时间", systemImage: "clock") }
        } label: {
            toolGlyph("plus.square.on.square", active: false)
        }
        .accessibilityLabel(L("插入", "Insert"))
    }

    private func toolGlyph(_ icon: String, active: Bool, enabled: Bool = true) -> some View {
        Image(systemName: icon)
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 33, height: 36)
            .foregroundStyle(active ? Color.white : (enabled ? Palette.ink : Palette.muted.opacity(0.45)))
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Palette.accent)
                }
            }
            .contentShape(.rect)
    }

    private func toolButton(_ icon: String, title: String, active: Bool = false, enabled: Bool = true,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            toolGlyph(icon, active: active, enabled: enabled)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: Format panel

    private var formatPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("文本格式")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Palette.ink)
                Spacer()
                Button { showFormatPanel = false } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Palette.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("关闭", "Close"))
            }

            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(RichBlockStyle.allCases) { style in
                        let active = editor.activeBlockStyle == style
                        Button { editor.applyBlockStyle(style) } label: {
                            Text(style.label)
                                .font(style.previewFont)
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .foregroundStyle(active ? Color.white : Palette.ink)
                                .background(active ? Palette.accent : Palette.muted.opacity(0.12), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)

            HStack(spacing: 10) {
                segmentGroup {
                    formatToggle("bold", title: L("粗体", "Bold"), active: editor.isBold) { editor.toggleBold() }
                    formatToggle("italic", title: L("斜体", "Italic"), active: editor.isItalic) { editor.toggleItalic() }
                    formatToggle("underline", title: L("下划线", "Underline"), active: editor.isUnderline) { editor.toggleUnderline() }
                    formatToggle("strikethrough", title: L("删除线", "Strikethrough"), active: editor.isStrikethrough) {
                        editor.toggleStrikethrough()
                    }
                }
                Spacer(minLength: 0)
                segmentGroup {
                    ForEach(RichAlignment.allCases) { alignment in
                        formatToggle(alignment.icon, title: alignment.label,
                                     active: editor.activeAlignment == alignment) { editor.applyAlignment(alignment) }
                    }
                }
            }

            HStack(spacing: 8) {
                ForEach(RichHighlight.allCases) { highlight in
                    highlightSwatch(highlight)
                }
                Spacer(minLength: 4)
                segmentGroup {
                    formatToggle("list.bullet", title: L("项目符号列表", "Bulleted List"),
                                 active: editor.activeListKind == .bullet) { editor.toggleList(.bullet) }
                    formatToggle("list.number", title: L("编号列表", "Numbered List"),
                                 active: editor.activeListKind == .numbered) { editor.toggleList(.numbered) }
                    formatToggle("checklist", title: L("待办清单", "Checklist"),
                                 active: editor.activeListKind == .checklist) { editor.toggleList(.checklist) }
                }
            }
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    private func segmentGroup<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 2) { content() }
            .padding(3)
            .background(Palette.muted.opacity(0.12), in: .rect(cornerRadius: 12, style: .continuous))
    }

    private func formatToggle(_ icon: String, title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 32, height: 30)
                .foregroundStyle(active ? Color.white : Palette.ink)
                .background {
                    if active {
                        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.accent)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func highlightSwatch(_ highlight: RichHighlight) -> some View {
        let active = editor.activeHighlight == highlight
        return Button { editor.applyHighlight(highlight) } label: {
            ZStack {
                if highlight == .none {
                    Circle().strokeBorder(Palette.muted.opacity(0.6), lineWidth: 1.5)
                    Image(systemName: "nosign")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                } else {
                    Circle().fill(highlight.swatch.opacity(0.55))
                }
                if active {
                    Circle()
                        .strokeBorder(Palette.ink, lineWidth: 2)
                        .padding(-3)
                }
            }
            .frame(width: 24, height: 24)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(highlight.label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: Attachments

    private var attachmentStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(Array(images.enumerated()), id: \.offset) { index, data in
                    Button { preview = NotePhotoSelection(index: index) } label: {
                        NoteThumbnail(data: data, side: 68, cornerRadius: 14)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("查看第 \(index + 1) 张图片", "View photo \(index + 1)"))
                    .overlay(alignment: .topTrailing) {
                        Button { removeImage(at: index) } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Palette.ink)
                                .frame(width: 22, height: 22)
                                .glassEffect(.regular, in: .circle)
                        }
                        .buttonStyle(.plain)
                        .padding(4)
                        .accessibilityLabel(L("移除图片", "Remove Photo"))
                    }
                }
                if canAddPhoto {
                    Button { requestCamera() } label: {
                        addTile("camera", title: L("拍照", "Camera"))
                    }
                    .buttonStyle(.plain)
                    .disabled(importing)
                    PhotosPicker(selection: $pickedImages,
                                 maxSelectionCount: max(1, Self.photoLimit - images.count),
                                 matching: .images) {
                        addTile("photo", title: L("相册", "Library"))
                    }
                    .buttonStyle(.plain)
                    .disabled(importing)
                }
            }
            .padding(10)
        }
        .scrollIndicators(.hidden)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    private func addTile(_ icon: String, title: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
            Text(title)
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(Palette.accent)
        .frame(width: 68, height: 68)
        .background(Palette.accent.opacity(0.10), in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Palette.accent.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
    }

    // MARK: Actions

    private func requestCamera() {
        guard canAddPhoto else {
            error = L("每篇随记最多添加 16 张图片。", "Up to 16 photos per note.")
            return
        }
        editor.dismissKeyboard()
        CameraPermission.requestAndPresent(
            onReady: { showingCamera = true },
            onIssue: { cameraIssue = $0 }
        )
    }

    private func appendCaptured(_ image: UIImage) {
        guard canAddPhoto else {
            error = L("每篇随记最多添加 16 张图片。", "Up to 16 photos per note.")
            return
        }
        guard let saved = ImportedPhoto.optimizedData(image, maximumSize: 1800, preserveDetail: false) else {
            error = L("无法读取拍摄的照片，请重试。", "Couldn't process the captured photo. Please try again.")
            return
        }
        images.append(saved)
        imagesChanged = true
    }

    private func removeImage(at index: Int) {
        guard images.indices.contains(index) else { return }
        images.remove(at: index)
        imagesChanged = true
    }

    private func save() {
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

    @MainActor
    private func importImages(_ items: [PhotosPickerItem]) async {
        importing = true
        defer {
            importing = false
            pickedImages = []
        }
        let remaining = max(0, Self.photoLimit - images.count)
        guard remaining > 0 else {
            error = L("每篇随记最多添加 16 张图片。", "Up to 16 photos per note.")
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
                imagesChanged = true
            } catch {
                failures += 1
            }
        }
        if items.count > remaining || failures > 0 {
            error = L("部分图片无法加入，请确认每篇随记不超过 16 张。", "Some photos couldn't be added (limit 16 per note).")
        }
    }
}

// MARK: - Rich text vocabulary

private enum RichListKind: String, CaseIterable, Identifiable {
    case none, checklist, bullet, numbered

    var id: String { rawValue }
}

private enum RichListPrefix {
    static let uncheckedGlyph = "☐"
    static let checkedGlyph = "☑"
    static let unchecked = "☐ "
    static let checked = "☑ "
    static let bullet = "• "
    static let hangingIndent: CGFloat = 22

    static func numberedLength(of line: String) -> Int? {
        var digits = 0
        for character in line {
            guard character.isASCII, character.isNumber else { break }
            digits += 1
        }
        guard digits > 0, digits <= 4 else { return nil }
        return line.dropFirst(digits).hasPrefix(". ") ? digits + 2 : nil
    }

    static func number(of line: String) -> Int? {
        guard let length = numberedLength(of: line) else { return nil }
        return Int(line.prefix(length - 2))
    }

    static func kind(of line: String) -> RichListKind {
        if line.hasPrefix(unchecked) || line.hasPrefix(checked) { return .checklist }
        if line.hasPrefix(bullet) { return .bullet }
        if numberedLength(of: line) != nil { return .numbered }
        return .none
    }

    /// Prefix length in UTF-16 units (every marker glyph is a single BMP scalar).
    static func prefixLength(of line: String) -> Int {
        switch kind(of: line) {
        case .checklist, .bullet: return 2
        case .numbered: return numberedLength(of: line) ?? 0
        case .none: return 0
        }
    }

    static func strip(_ line: String) -> String {
        let length = prefixLength(of: line)
        guard length > 0 else { return line }
        return (line as NSString).substring(from: length)
    }

    static func isDivider(_ line: String) -> Bool {
        let remainder = line.filter { character in character != "─" && character != "\t" && character != " " }
        return remainder.isEmpty && line.contains("─")
    }
}

private enum RichBlockStyle: String, CaseIterable, Identifiable {
    case title, heading, subheading, body, quote, code

    var id: String { rawValue }

    var label: String {
        switch self {
        case .title: L("大标题", "Title")
        case .heading: L("标题", "Heading")
        case .subheading: L("副标题", "Subheading")
        case .body: L("正文", "Body")
        case .quote: L("引用", "Quote")
        case .code: L("等宽", "Mono")
        }
    }

    var font: UIFont {
        switch self {
        case .title: UIFont.systemFont(ofSize: 26, weight: .bold)
        case .heading: UIFont.systemFont(ofSize: 21, weight: .semibold)
        case .subheading: UIFont.systemFont(ofSize: 18, weight: .semibold)
        case .body: UIFont.systemFont(ofSize: 16.5, weight: .regular)
        case .quote: UIFont.italicSystemFont(ofSize: 16)
        case .code: UIFont.monospacedSystemFont(ofSize: 14.5, weight: .regular)
        }
    }

    var previewFont: Font {
        switch self {
        case .title: .system(size: 17, weight: .bold)
        case .heading: .system(size: 15.5, weight: .semibold)
        case .subheading: .system(size: 14.5, weight: .semibold)
        case .body: .system(size: 14, weight: .regular)
        case .quote: .system(size: 14).italic()
        case .code: .system(size: 13.5, design: .monospaced)
        }
    }

    var foreground: UIColor {
        self == .quote ? UIColor(Palette.muted) : UIColor(Palette.ink)
    }

    var blockTint: UIColor? {
        switch self {
        case .quote: UIColor(Palette.accent).withAlphaComponent(0.08)
        case .code: UIColor(Palette.muted).withAlphaComponent(0.12)
        default: nil
        }
    }

    func paragraphStyle(list: Bool = false) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        switch self {
        case .title:
            style.lineSpacing = 4
            style.paragraphSpacing = 8
        case .heading:
            style.lineSpacing = 4
            style.paragraphSpacing = 6
        case .subheading:
            style.lineSpacing = 4
            style.paragraphSpacing = 5
        case .body, .quote:
            style.lineSpacing = 5
            style.paragraphSpacing = 5
        case .code:
            style.lineSpacing = 3
            style.paragraphSpacing = 3
        }
        let indent: CGFloat = self == .quote ? 16 : 0
        style.firstLineHeadIndent = indent
        style.headIndent = indent + (list ? RichListPrefix.hangingIndent : 0)
        return style
    }

    func attributes(list: Bool = false) -> [NSAttributedString.Key: Any] {
        var result: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: foreground,
            .paragraphStyle: paragraphStyle(list: list)
        ]
        if let tint = blockTint { result[.backgroundColor] = tint }
        return result
    }

    static func detect(font: UIFont, paragraph: NSParagraphStyle?) -> RichBlockStyle {
        let traits = font.fontDescriptor.symbolicTraits
        if traits.contains(.traitMonoSpace) || font.fontName.lowercased().contains("mono") { return .code }
        if traits.contains(.traitItalic), (paragraph?.firstLineHeadIndent ?? 0) >= 12 { return .quote }
        let size = font.pointSize
        if size >= 24 { return .title }
        if size >= 19.5 { return .heading }
        if size >= 17.5 && traits.contains(.traitBold) { return .subheading }
        return .body
    }
}

private enum RichHighlight: String, CaseIterable, Identifiable {
    case none, accent, amber, aqua, success, violet

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: L("无高亮", "No Highlight")
        case .accent: L("主题色高亮", "Accent Highlight")
        case .amber: L("琥珀高亮", "Amber Highlight")
        case .aqua: L("湖蓝高亮", "Aqua Highlight")
        case .success: L("薄荷高亮", "Mint Highlight")
        case .violet: L("紫罗兰高亮", "Violet Highlight")
        }
    }

    var swatch: Color {
        switch self {
        case .none: Palette.muted
        case .accent: Palette.accent
        case .amber: Palette.amber
        case .aqua: Palette.aqua
        case .success: Palette.success
        case .violet: Palette.violet
        }
    }

    var uiColor: UIColor? {
        self == .none ? nil : UIColor(swatch).withAlphaComponent(0.30)
    }

    static func matching(_ color: UIColor?) -> RichHighlight {
        guard let color else { return .none }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha), alpha >= 0.2 else { return .none }
        var best = RichHighlight.none
        var bestDistance: CGFloat = 0.12
        for option in allCases {
            guard let candidate = option.uiColor else { continue }
            var cRed: CGFloat = 0, cGreen: CGFloat = 0, cBlue: CGFloat = 0, cAlpha: CGFloat = 0
            guard candidate.getRed(&cRed, green: &cGreen, blue: &cBlue, alpha: &cAlpha) else { continue }
            let distance = abs(red - cRed) + abs(green - cGreen) + abs(blue - cBlue)
            if distance < bestDistance {
                best = option
                bestDistance = distance
            }
        }
        return best
    }
}

private enum RichAlignment: Int, CaseIterable, Identifiable {
    case left, center, right

    var id: Int { rawValue }

    init(_ alignment: NSTextAlignment) {
        switch alignment {
        case .center: self = .center
        case .right: self = .right
        default: self = .left
        }
    }

    var textAlignment: NSTextAlignment {
        switch self {
        case .left: .natural
        case .center: .center
        case .right: .right
        }
    }

    var icon: String {
        switch self {
        case .left: "text.alignleft"
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        }
    }

    var label: String {
        switch self {
        case .left: L("左对齐", "Align Left")
        case .center: L("居中", "Align Center")
        case .right: L("右对齐", "Align Right")
        }
    }
}

private enum RichTablePreset: String, CaseIterable, Identifiable {
    case twoByThree, threeByThree, threeByFour

    var id: String { rawValue }

    var columns: Int {
        switch self {
        case .twoByThree: 2
        case .threeByThree, .threeByFour: 3
        }
    }

    var rows: Int {
        switch self {
        case .twoByThree, .threeByThree: 3
        case .threeByFour: 4
        }
    }

    var label: String {
        L("\(columns) 列 × \(rows) 行", "\(columns) cols × \(rows) rows")
    }
}

private enum RichTextStyler {
    /// Line range without its trailing newline.
    static func contentRange(of lineRange: NSRange, in source: NSString) -> NSRange {
        var length = lineRange.length
        if length > 0, NSMaxRange(lineRange) <= source.length,
           source.character(at: NSMaxRange(lineRange) - 1) == 10 {
            length -= 1
        }
        return NSRange(location: lineRange.location, length: length)
    }

    static func prefixAttributed(_ prefix: String, kind: RichListKind,
                                 base: [NSAttributedString.Key: Any]) -> NSAttributedString {
        var clean = base
        clean.removeValue(forKey: .strikethroughStyle)
        let result = NSMutableAttributedString(string: prefix, attributes: clean)
        let markerLength = (prefix as NSString).length - 1
        if markerLength > 0 {
            let checked = kind == .checklist && prefix.hasPrefix(RichListPrefix.checked)
            result.addAttribute(.foregroundColor, value: UIColor(checked ? Palette.success : Palette.accent),
                                range: NSRange(location: 0, length: markerLength))
        }
        return result
    }

    static func applyListAppearance(to text: NSMutableAttributedString, lineRange: NSRange) {
        let source = text.string as NSString
        guard lineRange.length > 0, NSMaxRange(lineRange) <= source.length else { return }
        let content = contentRange(of: lineRange, in: source)
        guard content.length > 0 else { return }
        let line = source.substring(with: content)
        let kind = RichListPrefix.kind(of: line)
        let prefixLength = RichListPrefix.prefixLength(of: line)
        guard kind != .none, prefixLength > 1, prefixLength <= content.length else { return }
        let checked = line.hasPrefix(RichListPrefix.checked)
        text.removeAttribute(.strikethroughStyle, range: NSRange(location: content.location, length: prefixLength))
        text.addAttribute(.foregroundColor, value: UIColor(checked ? Palette.success : Palette.accent),
                          range: NSRange(location: content.location, length: prefixLength - 1))
        guard kind == .checklist else { return }
        let bodyLength = content.length - prefixLength
        guard bodyLength > 0 else { return }
        let body = NSRange(location: content.location + prefixLength, length: bodyLength)
        if checked {
            text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: body)
            text.addAttribute(.foregroundColor, value: UIColor(Palette.muted), range: body)
        } else {
            text.removeAttribute(.strikethroughStyle, range: body)
            text.addAttribute(.foregroundColor, value: UIColor(Palette.ink), range: body)
        }
    }

    static func applyListAppearanceToAllLines(_ text: NSMutableAttributedString) {
        let source = text.string as NSString
        var location = 0
        while location < source.length {
            let line = source.lineRange(for: NSRange(location: location, length: 0))
            applyListAppearance(to: text, lineRange: line)
            guard NSMaxRange(line) > location else { break }
            location = NSMaxRange(line)
        }
    }
}

// MARK: - Rich text editor (UIKit bridge)

private struct RichTextEditor: UIViewRepresentable {
    let model: RichTextModel
    var autoFocus = false

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.tintColor = UIColor(Palette.accent)
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 16, bottom: 28, right: 16)
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.allowsEditingTextAttributes = true
        textView.typingAttributes = RichBlockStyle.body.attributes()
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        textView.addGestureRecognizer(tap)
        model.attach(to: textView)
        if autoFocus && model.isEmpty {
            Task { @MainActor [weak textView] in
                try? await Task.sleep(nanoseconds: 450_000_000)
                textView?.becomeFirstResponder()
            }
        }
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        context.coordinator.model = model
        textView.tintColor = UIColor(Palette.accent)
        if model.textView !== textView {
            model.attach(to: textView)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var model: RichTextModel

        init(model: RichTextModel) {
            self.model = model
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard text == "\n", range.length == 0, textView.markedTextRange == nil else { return true }
            return model.handleReturn(in: textView, at: range.location)
        }

        func textViewDidChange(_ textView: UITextView) {
            model.hasEdits = true
            model.syncState(from: textView)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard textView.markedTextRange == nil else { return }
            model.syncState(from: textView)
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            model.isEditing = true
            model.syncState(from: textView)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            model.isEditing = false
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        /// Tapping directly on a ☐ / ☑ glyph toggles the checklist item.
        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, let textView = recognizer.view as? UITextView else { return }
            let point = recognizer.location(in: textView)
            let source = textView.textStorage.string as NSString
            guard source.length > 0, let position = textView.closestPosition(to: point) else { return }
            let offset = min(max(0, textView.offset(from: textView.beginningOfDocument, to: position)), source.length)
            let lineRange = source.lineRange(for: NSRange(location: offset, length: 0))
            guard lineRange.length >= 2, NSMaxRange(lineRange) <= source.length else { return }
            let marker = source.substring(with: NSRange(location: lineRange.location, length: 2))
            guard marker == RichListPrefix.unchecked || marker == RichListPrefix.checked else { return }
            guard let start = textView.position(from: textView.beginningOfDocument, offset: lineRange.location),
                  let end = textView.position(from: start, offset: 1),
                  let glyphRange = textView.textRange(from: start, to: end) else { return }
            let glyphRect = textView.firstRect(for: glyphRange).insetBy(dx: -12, dy: -8)
            guard glyphRect.contains(point) else { return }
            model.toggleCheckbox(lineRange: lineRange)
        }
    }
}

// MARK: - Rich text model

@MainActor
@Observable
private final class RichTextModel {
    @ObservationIgnored weak var textView: UITextView?
    @ObservationIgnored private var initialText: NSAttributedString

    var plainText: String
    var isBold = false
    var isItalic = false
    var isUnderline = false
    var isStrikethrough = false
    var activeBlockStyle: RichBlockStyle = .body
    var activeListKind: RichListKind = .none
    var activeHighlight: RichHighlight = .none
    var activeAlignment: RichAlignment = .left
    var canUndo = false
    var canRedo = false
    var isEditing = false
    var hasEdits = false
    var characterCount = 0
    var checklistCompleted = 0
    var checklistTotal = 0

    var isEmpty: Bool { plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    init(data: Data, fallback: String) {
        let document = RichTextCodec.decode(data, fallback: fallback)
        initialText = document
        plainText = document.string
        let counts = Self.counts(for: document.string)
        characterCount = counts.characters
        checklistCompleted = counts.completed
        checklistTotal = counts.total
    }

    func attach(to textView: UITextView) {
        self.textView = textView
        if textView.textStorage.length == 0 && initialText.length > 0 {
            textView.attributedText = initialText
        }
        if textView.textStorage.length == 0 {
            textView.typingAttributes = RichBlockStyle.body.attributes()
        }
        syncState(from: textView)
    }

    func currentAttributedText() -> NSAttributedString {
        guard let textView else { return initialText }
        return NSAttributedString(attributedString: textView.textStorage)
    }

    // MARK: State

    func syncState(from textView: UITextView) {
        let text = textView.textStorage.string
        plainText = text
        let counts = Self.counts(for: text)
        characterCount = counts.characters
        checklistCompleted = counts.completed
        checklistTotal = counts.total
        canUndo = textView.undoManager?.canUndo ?? false
        canRedo = textView.undoManager?.canRedo ?? false

        let attributes = currentAttributes(in: textView)
        let font = attributes[.font] as? UIFont ?? RichBlockStyle.body.font
        let traits = font.fontDescriptor.symbolicTraits
        let paragraph = attributes[.paragraphStyle] as? NSParagraphStyle
        isBold = traits.contains(.traitBold)
        isItalic = traits.contains(.traitItalic)
        isUnderline = ((attributes[.underlineStyle] as? Int) ?? 0) != 0
        isStrikethrough = ((attributes[.strikethroughStyle] as? Int) ?? 0) != 0
        activeHighlight = RichHighlight.matching(attributes[.backgroundColor] as? UIColor)
        activeAlignment = RichAlignment(paragraph?.alignment ?? .natural)
        activeBlockStyle = RichBlockStyle.detect(font: font, paragraph: paragraph)

        let source = text as NSString
        let location = min(textView.selectedRange.location, source.length)
        let lineRange = source.lineRange(for: NSRange(location: location, length: 0))
        let line = source.substring(with: RichTextStyler.contentRange(of: lineRange, in: source))
        activeListKind = RichListPrefix.kind(of: line)
    }

    private static func counts(for text: String) -> (characters: Int, completed: Int, total: Int) {
        var characters = 0
        for character in text where !character.isWhitespace { characters += 1 }
        var completed = 0
        var total = 0
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix(RichListPrefix.checked) {
                completed += 1
                total += 1
                characters -= 1
            } else if line.hasPrefix(RichListPrefix.unchecked) {
                total += 1
                characters -= 1
            }
        }
        return (max(0, characters), completed, total)
    }

    private func currentAttributes(in textView: UITextView) -> [NSAttributedString.Key: Any] {
        let range = textView.selectedRange
        let storage = textView.textStorage
        if range.length > 0, range.location < storage.length {
            return storage.attributes(at: range.location, effectiveRange: nil)
        }
        return textView.typingAttributes
    }

    // MARK: Inline styles

    func toggleBold() { toggleTrait(.traitBold) }

    func toggleItalic() { toggleTrait(.traitItalic) }

    func toggleUnderline() { toggleLineAttribute(.underlineStyle) }

    func toggleStrikethrough() { toggleLineAttribute(.strikethroughStyle) }

    private func toggleTrait(_ trait: UIFontDescriptor.SymbolicTraits) {
        guard let textView else { return }
        let range = clamped(textView.selectedRange, length: textView.textStorage.length)
        if range.length == 0 {
            let font = textView.typingAttributes[.font] as? UIFont ?? RichBlockStyle.body.font
            let enable = !font.fontDescriptor.symbolicTraits.contains(trait)
            textView.typingAttributes[.font] = Self.font(font, setting: trait, enabled: enable)
            finish(textView)
            return
        }
        let first = textView.textStorage.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont
            ?? RichBlockStyle.body.font
        let enable = !first.fontDescriptor.symbolicTraits.contains(trait)
        performEdit(textView) { storage in
            storage.enumerateAttribute(.font, in: range) { value, subrange, _ in
                let font = value as? UIFont ?? RichBlockStyle.body.font
                storage.addAttribute(.font, value: Self.font(font, setting: trait, enabled: enable), range: subrange)
            }
        }
        textView.selectedRange = range
        finish(textView)
    }

    private func toggleLineAttribute(_ key: NSAttributedString.Key) {
        guard let textView else { return }
        let range = clamped(textView.selectedRange, length: textView.textStorage.length)
        if range.length == 0 {
            let current = (textView.typingAttributes[key] as? Int) ?? 0
            textView.typingAttributes[key] = current == 0 ? NSUnderlineStyle.single.rawValue : nil
            finish(textView)
            return
        }
        let current = (textView.textStorage.attribute(key, at: range.location, effectiveRange: nil) as? Int) ?? 0
        performEdit(textView) { storage in
            if current == 0 {
                storage.addAttribute(key, value: NSUnderlineStyle.single.rawValue, range: range)
            } else {
                storage.removeAttribute(key, range: range)
            }
        }
        textView.selectedRange = range
        finish(textView)
    }

    func applyHighlight(_ highlight: RichHighlight) {
        guard let textView else { return }
        let range = clamped(textView.selectedRange, length: textView.textStorage.length)
        if range.length == 0 {
            textView.typingAttributes[.backgroundColor] = highlight.uiColor
            finish(textView)
            return
        }
        performEdit(textView) { storage in
            if let color = highlight.uiColor {
                storage.addAttribute(.backgroundColor, value: color, range: range)
            } else {
                storage.removeAttribute(.backgroundColor, range: range)
            }
        }
        textView.selectedRange = range
        finish(textView)
    }

    // MARK: Paragraph styles

    func applyAlignment(_ alignment: RichAlignment) {
        guard let textView else { return }
        let selection = textView.selectedRange
        let ranges = paragraphRanges(in: textView)
        performEdit(textView) { storage in
            for range in ranges where range.length > 0 {
                let existing = storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
                let style = (existing?.mutableCopy() as? NSMutableParagraphStyle) ?? RichBlockStyle.body.paragraphStyle()
                style.alignment = alignment.textAlignment
                storage.addAttribute(.paragraphStyle, value: style, range: range)
            }
        }
        textView.selectedRange = clamped(selection, length: textView.textStorage.length)
        let typingExisting = textView.typingAttributes[.paragraphStyle] as? NSParagraphStyle
        let typingStyle = (typingExisting?.mutableCopy() as? NSMutableParagraphStyle) ?? RichBlockStyle.body.paragraphStyle()
        typingStyle.alignment = alignment.textAlignment
        textView.typingAttributes[.paragraphStyle] = typingStyle
        finish(textView)
    }

    func applyBlockStyle(_ style: RichBlockStyle) {
        guard let textView else { return }
        let selection = textView.selectedRange
        let ranges = paragraphRanges(in: textView)
        let source = textView.textStorage.string as NSString
        let lines = ranges.map { range in source.substring(with: range) }
        var cursorLineIsList = false
        performEdit(textView) { storage in
            for (index, range) in ranges.enumerated() where range.length > 0 {
                let isList = RichListPrefix.kind(of: lines[index]) != .none
                if isList { cursorLineIsList = true }
                let existing = storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
                storage.enumerateAttribute(.backgroundColor, in: range) { value, subrange, _ in
                    if let color = value as? UIColor, color.cgColor.alpha < 0.2 {
                        storage.removeAttribute(.backgroundColor, range: subrange)
                    }
                }
                let attributes = style.attributes(list: isList)
                if let existing, let paragraph = attributes[.paragraphStyle] as? NSMutableParagraphStyle {
                    paragraph.alignment = existing.alignment
                }
                storage.addAttributes(attributes, range: range)
                RichTextStyler.applyListAppearance(to: storage, lineRange: range)
            }
        }
        textView.selectedRange = clamped(selection, length: textView.textStorage.length)
        textView.typingAttributes = style.attributes(list: cursorLineIsList || activeListKind != .none)
        finish(textView)
    }

    func toggleList(_ kind: RichListKind) {
        guard let textView, kind != .none else { return }
        let source = textView.textStorage.string as NSString
        let selection = clamped(textView.selectedRange, length: source.length)
        let ranges = paragraphRanges(in: textView)
        guard let firstRange = ranges.first else { return }
        let lines = ranges.map { range in source.substring(with: range) }
        let removing = lines.allSatisfy { line in RichListPrefix.kind(of: line) == kind }

        var startNumber = 1
        if !removing, kind == .numbered, firstRange.location > 0 {
            let previous = source.lineRange(for: NSRange(location: firstRange.location - 1, length: 0))
            if let number = RichListPrefix.number(of: source.substring(with: previous)) { startNumber = number + 1 }
        }
        var newPrefixes: [String] = []
        for index in ranges.indices {
            switch kind {
            case .checklist: newPrefixes.append(RichListPrefix.unchecked)
            case .bullet: newPrefixes.append(RichListPrefix.bullet)
            case .numbered: newPrefixes.append("\(startNumber + index). ")
            case .none: newPrefixes.append("")
            }
        }

        var deltas = Array(repeating: 0, count: ranges.count)
        let fallbackAttributes = textView.typingAttributes
        performEdit(textView) { storage in
            for index in ranges.indices.reversed() {
                let range = ranges[index]
                let line = lines[index]
                let oldPrefix = RichListPrefix.prefixLength(of: line)
                let wasChecklist = RichListPrefix.kind(of: line) == .checklist
                let contentStart = range.location + oldPrefix
                var base: [NSAttributedString.Key: Any]
                if contentStart < NSMaxRange(range), contentStart < storage.length {
                    base = storage.attributes(at: contentStart, effectiveRange: nil)
                } else if range.length > 0, range.location < storage.length {
                    base = storage.attributes(at: range.location, effectiveRange: nil)
                } else {
                    base = fallbackAttributes
                }
                base.removeValue(forKey: .strikethroughStyle)
                let baseFont = base[.font] as? UIFont ?? RichBlockStyle.body.font
                base[.foregroundColor] = RichBlockStyle.detect(font: baseFont,
                                                               paragraph: base[.paragraphStyle] as? NSParagraphStyle).foreground

                if oldPrefix > 0 {
                    storage.deleteCharacters(in: NSRange(location: range.location, length: oldPrefix))
                }
                var inserted = 0
                if !removing {
                    let prefix = RichTextStyler.prefixAttributed(newPrefixes[index], kind: kind, base: base)
                    storage.insert(prefix, at: range.location)
                    inserted = prefix.length
                }
                deltas[index] = inserted - oldPrefix
                let newLength = range.length + deltas[index]
                guard newLength > 0 else { continue }
                let lineRange = NSRange(location: range.location, length: newLength)
                let existing = storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
                let paragraph = (existing?.mutableCopy() as? NSMutableParagraphStyle) ?? RichBlockStyle.body.paragraphStyle()
                paragraph.headIndent = paragraph.firstLineHeadIndent + (removing ? 0 : RichListPrefix.hangingIndent)
                storage.addAttribute(.paragraphStyle, value: paragraph, range: lineRange)
                if removing {
                    let content = RichTextStyler.contentRange(of: lineRange, in: storage.string as NSString)
                    if wasChecklist, content.length > 0 {
                        storage.removeAttribute(.strikethroughStyle, range: content)
                        if let color = base[.foregroundColor] {
                            storage.addAttribute(.foregroundColor, value: color, range: content)
                        }
                    }
                } else {
                    RichTextStyler.applyListAppearance(to: storage, lineRange: lineRange)
                }
            }
        }

        let length = textView.textStorage.length
        if selection.length == 0 {
            let firstPrefixLength = removing ? 0 : (newPrefixes.first.map { ($0 as NSString).length } ?? 0)
            let location = max(firstRange.location + firstPrefixLength, selection.location + (deltas.first ?? 0))
            textView.selectedRange = NSRange(location: min(location, length), length: 0)
        } else {
            let total = deltas.reduce(0, +)
            let end = (ranges.last.map { NSMaxRange($0) } ?? firstRange.location) + total
            textView.selectedRange = clamped(NSRange(location: firstRange.location,
                                                     length: max(0, end - firstRange.location)), length: length)
        }
        var typing = textView.typingAttributes
        typing.removeValue(forKey: .strikethroughStyle)
        let typingFont = typing[.font] as? UIFont ?? RichBlockStyle.body.font
        typing[.foregroundColor] = RichBlockStyle.detect(font: typingFont,
                                                         paragraph: typing[.paragraphStyle] as? NSParagraphStyle).foreground
        textView.typingAttributes = typing
        finish(textView)
    }

    func toggleCheckbox(lineRange: NSRange) {
        guard let textView else { return }
        let storage = textView.textStorage
        guard lineRange.length >= 2, NSMaxRange(lineRange) <= storage.length else { return }
        let marker = (storage.string as NSString).substring(with: NSRange(location: lineRange.location, length: 2))
        let nowChecked: Bool
        if marker == RichListPrefix.unchecked {
            nowChecked = true
        } else if marker == RichListPrefix.checked {
            nowChecked = false
        } else {
            return
        }
        let selection = textView.selectedRange
        performEdit(textView) { storage in
            let attributes = storage.attributes(at: lineRange.location, effectiveRange: nil)
            let glyph = nowChecked ? RichListPrefix.checkedGlyph : RichListPrefix.uncheckedGlyph
            storage.replaceCharacters(in: NSRange(location: lineRange.location, length: 1),
                                      with: NSAttributedString(string: glyph, attributes: attributes))
            RichTextStyler.applyListAppearance(to: storage, lineRange: lineRange)
        }
        textView.selectedRange = clamped(selection, length: storage.length)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        finish(textView)
    }

    // MARK: Return key behaviour

    /// Continues checklists / bullets / numbers on Return, exits a list on an empty item,
    /// and drops back to body text after a heading. Returns false when the edit was handled here.
    func handleReturn(in textView: UITextView, at location: Int) -> Bool {
        let storage = textView.textStorage
        let source = storage.string as NSString
        let safeLocation = min(location, source.length)
        let lineRange = source.lineRange(for: NSRange(location: safeLocation, length: 0))
        let content = RichTextStyler.contentRange(of: lineRange, in: source)
        let line = source.substring(with: content)
        let kind = RichListPrefix.kind(of: line)
        let prefixLength = RichListPrefix.prefixLength(of: line)

        if kind != .none, safeLocation >= lineRange.location + prefixLength {
            let itemText = (line as NSString).substring(from: prefixLength).trimmingCharacters(in: .whitespaces)
            if itemText.isEmpty {
                performEdit(textView) { storage in
                    storage.deleteCharacters(in: NSRange(location: lineRange.location, length: prefixLength))
                    let remaining = lineRange.length - prefixLength
                    if remaining > 0,
                       let current = storage.attribute(.paragraphStyle, at: lineRange.location, effectiveRange: nil) as? NSParagraphStyle,
                       let paragraph = current.mutableCopy() as? NSMutableParagraphStyle {
                        paragraph.headIndent = paragraph.firstLineHeadIndent
                        storage.addAttribute(.paragraphStyle, value: paragraph,
                                             range: NSRange(location: lineRange.location, length: remaining))
                    }
                }
                textView.selectedRange = NSRange(location: lineRange.location, length: 0)
                textView.typingAttributes = RichBlockStyle.body.attributes()
                finish(textView, scroll: true)
                return false
            }

            let nextPrefix: String
            switch kind {
            case .checklist: nextPrefix = RichListPrefix.unchecked
            case .bullet: nextPrefix = RichListPrefix.bullet
            case .numbered: nextPrefix = "\((RichListPrefix.number(of: line) ?? 0) + 1). "
            case .none: nextPrefix = ""
            }
            var base = textView.typingAttributes
            base.removeValue(forKey: .strikethroughStyle)
            let paragraph = storage.attribute(.paragraphStyle, at: lineRange.location, effectiveRange: nil) as? NSParagraphStyle
            if let paragraph { base[.paragraphStyle] = paragraph }
            let font = base[.font] as? UIFont ?? RichBlockStyle.body.font
            base[.foregroundColor] = RichBlockStyle.detect(font: font, paragraph: paragraph).foreground
            let insertion = NSMutableAttributedString(string: "\n", attributes: base)
            insertion.append(RichTextStyler.prefixAttributed(nextPrefix, kind: kind, base: base))
            performEdit(textView) { storage in
                storage.insert(insertion, at: safeLocation)
                let updated = storage.string as NSString
                let newLine = updated.lineRange(for: NSRange(location: min(safeLocation + 1, updated.length), length: 0))
                RichTextStyler.applyListAppearance(to: storage, lineRange: newLine)
            }
            textView.selectedRange = NSRange(location: min(safeLocation + insertion.length, storage.length), length: 0)
            textView.typingAttributes = base
            finish(textView, scroll: true)
            return false
        }

        guard safeLocation == NSMaxRange(content), content.length > 0 else { return true }
        let attributes = textView.typingAttributes
        let font = attributes[.font] as? UIFont ?? RichBlockStyle.body.font
        let style = RichBlockStyle.detect(font: font, paragraph: attributes[.paragraphStyle] as? NSParagraphStyle)
        guard [RichBlockStyle.title, .heading, .subheading].contains(style) else { return true }
        performEdit(textView) { storage in
            storage.insert(NSAttributedString(string: "\n", attributes: attributes), at: safeLocation)
        }
        textView.selectedRange = NSRange(location: min(safeLocation + 1, storage.length), length: 0)
        textView.typingAttributes = RichBlockStyle.body.attributes()
        finish(textView, scroll: true)
        return false
    }

    // MARK: Inserts

    func insertDivider() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.paragraphSpacing = 6
        paragraph.paragraphSpacingBefore = 6
        let divider = NSAttributedString(string: String(repeating: "─", count: 16), attributes: [
            .font: UIFont.systemFont(ofSize: 13, weight: .regular),
            .foregroundColor: UIColor(Palette.muted).withAlphaComponent(0.6),
            .paragraphStyle: paragraph
        ])
        insertBlock(divider)
    }

    func insertTable(_ preset: RichTablePreset) {
        let columnWidth: CGFloat = preset.columns >= 3 ? 104 : 150
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        paragraph.paragraphSpacing = 2
        paragraph.tabStops = (1..<preset.columns).map { index in
            NSTextTab(textAlignment: .left, location: CGFloat(index) * columnWidth)
        }
        paragraph.defaultTabInterval = columnWidth

        let header = (1...preset.columns).map { index in L("栏目 \(index)", "Column \(index)") }.joined(separator: "\t")
        let rule = Array(repeating: "────────", count: preset.columns).joined(separator: "\t")
        let cellText = L("内容", "Text")
        let row = Array(repeating: cellText, count: preset.columns).joined(separator: "\t")

        let table = NSMutableAttributedString()
        table.append(NSAttributedString(string: header + "\n", attributes: [
            .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: UIColor(Palette.accent),
            .backgroundColor: UIColor(Palette.accent).withAlphaComponent(0.10),
            .paragraphStyle: paragraph
        ]))
        table.append(NSAttributedString(string: rule + "\n", attributes: [
            .font: UIFont.systemFont(ofSize: 11, weight: .regular),
            .foregroundColor: UIColor(Palette.muted).withAlphaComponent(0.6),
            .paragraphStyle: paragraph
        ]))
        for rowIndex in 0..<preset.rows {
            let isLast = rowIndex == preset.rows - 1
            table.append(NSAttributedString(string: row + (isLast ? "" : "\n"), attributes: [
                .font: UIFont.systemFont(ofSize: 15, weight: .regular),
                .foregroundColor: UIColor(Palette.ink),
                .paragraphStyle: paragraph
            ]))
        }
        let firstCell = (header as NSString).length + 1 + (rule as NSString).length + 1
        insertBlock(table, selectOffset: firstCell, selectLength: (cellText as NSString).length)
    }

    func insertTimestamp() {
        guard let textView else { return }
        let storage = textView.textStorage
        let range = clamped(textView.selectedRange, length: storage.length)
        let original = textView.typingAttributes
        var stampAttributes = original
        stampAttributes.removeValue(forKey: .strikethroughStyle)
        stampAttributes[.foregroundColor] = UIColor(Palette.accent)
        let font = original[.font] as? UIFont ?? RichBlockStyle.body.font
        stampAttributes[.font] = Self.font(font, setting: .traitBold, enabled: true)
        let stamp = Date.now.travelText("yyyy年M月d日 HH:mm", in: .current)
        let insertion = NSMutableAttributedString(string: stamp, attributes: stampAttributes)
        insertion.append(NSAttributedString(string: " ", attributes: original))
        performEdit(textView) { storage in
            storage.replaceCharacters(in: range, with: insertion)
        }
        textView.selectedRange = NSRange(location: min(range.location + insertion.length, storage.length), length: 0)
        textView.typingAttributes = original
        finish(textView, scroll: true)
    }

    private func insertBlock(_ block: NSAttributedString, selectOffset: Int? = nil, selectLength: Int = 0) {
        guard let textView else { return }
        let storage = textView.textStorage
        let range = clamped(textView.selectedRange, length: storage.length)
        let source = storage.string as NSString
        let bodyAttributes = RichBlockStyle.body.attributes()
        let content = NSMutableAttributedString()
        if range.location > 0, source.character(at: range.location - 1) != 10 {
            content.append(NSAttributedString(string: "\n", attributes: bodyAttributes))
        }
        let leading = content.length
        content.append(block)
        let end = NSMaxRange(range)
        let appendsTrailingNewline = end >= source.length || source.character(at: end) != 10
        if appendsTrailingNewline {
            content.append(NSAttributedString(string: "\n", attributes: bodyAttributes))
        }
        performEdit(textView) { storage in
            storage.replaceCharacters(in: range, with: content)
        }
        let caret: NSRange
        if let selectOffset {
            caret = NSRange(location: range.location + leading + selectOffset, length: selectLength)
        } else {
            caret = NSRange(location: range.location + content.length + (appendsTrailingNewline ? 0 : 1), length: 0)
        }
        textView.selectedRange = clamped(caret, length: storage.length)
        if selectOffset == nil {
            textView.typingAttributes = bodyAttributes
        }
        finish(textView, scroll: true)
    }

    // MARK: Undo / keyboard

    func undo() {
        guard let textView, let manager = textView.undoManager, manager.canUndo else { return }
        manager.undo()
        hasEdits = true
        finish(textView)
    }

    func redo() {
        guard let textView, let manager = textView.undoManager, manager.canRedo else { return }
        manager.redo()
        hasEdits = true
        finish(textView)
    }

    func dismissKeyboard() {
        textView?.resignFirstResponder()
    }

    // MARK: Helpers

    /// Applies a programmatic edit and registers a snapshot so it can be undone / redone.
    private func performEdit(_ textView: UITextView, _ body: (NSTextStorage) -> Void) {
        let snapshot = NSAttributedString(attributedString: textView.textStorage)
        let selection = textView.selectedRange
        textView.textStorage.beginEditing()
        body(textView.textStorage)
        textView.textStorage.endEditing()
        registerUndo(on: textView, snapshot: snapshot, selection: selection)
        hasEdits = true
    }

    private func registerUndo(on textView: UITextView, snapshot: NSAttributedString, selection: NSRange) {
        guard let manager = textView.undoManager else { return }
        manager.registerUndo(withTarget: textView) { [weak self] view in
            MainActor.assumeIsolated {
                self?.restore(snapshot, selection: selection, in: view)
            }
        }
    }

    private func restore(_ snapshot: NSAttributedString, selection: NSRange, in textView: UITextView) {
        let current = NSAttributedString(attributedString: textView.textStorage)
        let currentSelection = textView.selectedRange
        textView.textStorage.setAttributedString(snapshot)
        textView.selectedRange = clamped(selection, length: textView.textStorage.length)
        registerUndo(on: textView, snapshot: current, selection: currentSelection)
        hasEdits = true
        syncState(from: textView)
    }

    private func finish(_ textView: UITextView, scroll: Bool = false) {
        syncState(from: textView)
        if scroll {
            textView.scrollRangeToVisible(textView.selectedRange)
        }
    }

    private func clamped(_ range: NSRange, length: Int) -> NSRange {
        let location = min(max(0, range.location), length)
        return NSRange(location: location, length: max(0, min(range.length, length - location)))
    }

    private func paragraphRanges(in textView: UITextView) -> [NSRange] {
        let source = textView.textStorage.string as NSString
        let selection = clamped(textView.selectedRange, length: source.length)
        let whole = source.lineRange(for: selection)
        var result: [NSRange] = []
        var cursor = whole.location
        repeat {
            let line = source.lineRange(for: NSRange(location: cursor, length: 0))
            result.append(line)
            if NSMaxRange(line) <= cursor { break }
            cursor = NSMaxRange(line)
        } while cursor < NSMaxRange(whole)
        return result
    }

    private static func font(_ font: UIFont, setting trait: UIFontDescriptor.SymbolicTraits, enabled: Bool) -> UIFont {
        var traits = font.fontDescriptor.symbolicTraits
        if enabled { traits.insert(trait) } else { traits.remove(trait) }
        guard let descriptor = font.fontDescriptor.withSymbolicTraits(traits) else { return font }
        return UIFont(descriptor: descriptor, size: font.pointSize)
    }
}

// MARK: - Rich text storage

/// Notes are stored as RTF (dark-mode safe after normalisation). Notes saved by
/// earlier builds as HTML are still decoded and upgraded transparently on next save.
@MainActor
private enum RichTextCodec {
    private static let rtfSignature = Data([0x7B, 0x5C, 0x72, 0x74, 0x66])

    static func decode(_ data: Data, fallback: String) -> NSAttributedString {
        if !data.isEmpty {
            let isRTF = data.starts(with: rtfSignature)
            let options: [NSAttributedString.DocumentReadingOptionKey: Any] = isRTF
                ? [.documentType: NSAttributedString.DocumentType.rtf]
                : [.documentType: NSAttributedString.DocumentType.html,
                   .characterEncoding: String.Encoding.utf8.rawValue]
            if let decoded = try? NSAttributedString(data: data, options: options, documentAttributes: nil) {
                return normalize(decoded)
            }
        }
        return NSAttributedString(string: fallback, attributes: RichBlockStyle.body.attributes())
    }

    static func encode(_ attributed: NSAttributedString) -> Data {
        let range = NSRange(location: 0, length: attributed.length)
        guard range.length > 0 else { return Data() }
        return (try? attributed.data(from: range, documentAttributes: [
            .documentType: NSAttributedString.DocumentType.rtf
        ])) ?? Data()
    }

    /// Restores adaptive colours and system fonts that RTF / HTML round-trips bake in.
    private static func normalize(_ source: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: source)
        while result.length > 0 {
            let last = (result.string as NSString).character(at: result.length - 1)
            guard last == 10 || last == 13 || last == 0x2028 || last == 0x2029 else { break }
            result.deleteCharacters(in: NSRange(location: result.length - 1, length: 1))
        }
        let full = NSRange(location: 0, length: result.length)
        guard full.length > 0 else { return result }

        let ink = UIColor(Palette.ink)
        result.enumerateAttribute(.foregroundColor, in: full) { value, range, _ in
            guard let color = value as? UIColor else {
                result.addAttribute(.foregroundColor, value: ink, range: range)
                return
            }
            if isMonochromeExtreme(color) {
                result.addAttribute(.foregroundColor, value: ink, range: range)
            }
        }
        result.enumerateAttribute(.backgroundColor, in: full) { value, range, _ in
            guard let color = value as? UIColor else { return }
            let alpha = color.cgColor.alpha
            if alpha < 0.05 || isMonochromeExtreme(color) {
                result.removeAttribute(.backgroundColor, range: range)
            } else if alpha > 0.45 {
                result.addAttribute(.backgroundColor, value: color.withAlphaComponent(0.28), range: range)
            }
        }
        result.enumerateAttribute(.font, in: full) { value, range, _ in
            result.addAttribute(.font, value: normalizedFont(value as? UIFont), range: range)
        }
        RichTextStyler.applyListAppearanceToAllLines(result)
        return result
    }

    private static func isMonochromeExtreme(_ color: UIColor) -> Bool {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        if color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            let darkest = max(red, green, blue) < 0.16
            let lightest = min(red, green, blue) > 0.88
            return darkest || lightest
        }
        var white: CGFloat = 0
        if color.getWhite(&white, alpha: &alpha) {
            return white < 0.16 || white > 0.88
        }
        return false
    }

    private static func normalizedFont(_ font: UIFont?) -> UIFont {
        guard let font else { return RichBlockStyle.body.font }
        let traits = font.fontDescriptor.symbolicTraits
        let name = (font.fontName + " " + font.familyName).lowercased()
        let size = font.pointSize < 11 ? RichBlockStyle.body.font.pointSize : min(font.pointSize, 40)
        let isMono = traits.contains(.traitMonoSpace) || name.contains("mono")
            || name.contains("courier") || name.contains("menlo")
        let isBold = traits.contains(.traitBold)
        let isItalic = traits.contains(.traitItalic)
        var base: UIFont
        if isMono {
            base = UIFont.monospacedSystemFont(ofSize: size, weight: isBold ? .semibold : .regular)
        } else {
            let weight: UIFont.Weight = isBold ? (size >= 24 ? .bold : .semibold) : .regular
            base = UIFont.systemFont(ofSize: size, weight: weight)
        }
        if isItalic,
           let descriptor = base.fontDescriptor.withSymbolicTraits(base.fontDescriptor.symbolicTraits.union(.traitItalic)) {
            base = UIFont(descriptor: descriptor, size: size)
        }
        return base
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
                    EmptyTravelState(icon: "magnifyingglass",
                                     message: L("没有匹配的票券或证件", "No matching cards or passes"),
                                     actionTitle: L("清除搜索", "Clear Search"),
                                     actionIcon: "xmark") { query = "" }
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
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(WalletGroupingMode.allCases) { mode in
                        let active = grouping == mode
                        Button {
                            withAnimation(motion) { groupingRaw = mode.rawValue }
                        } label: {
                            Label(mode.label, systemImage: mode.icon)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(active ? Palette.accent : Palette.ink)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(
                            active
                                ? .regular.tint(Palette.accent.opacity(isDark ? 0.42 : 0.22)).interactive()
                                : .regular.interactive(),
                            in: .capsule
                        )
                    }
                }
            }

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
        EmptyTravelState(icon: "wallet.pass.fill",
                         message: L("卡包里还没有票券或证件", "No cards or passes yet"),
                         actionTitle: L("添加卡片", "Add Card"),
                         actionIcon: "plus") {
            openAddSheet(categoryID: selectedCategoryFilter)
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

        return EmptyTravelState(icon: "tray",
                                message: L("「\(title)」还没有卡片", "No cards in \"\(title)\""),
                                actionTitle: L("添加卡片", "Add Card"),
                                actionIcon: "plus") {
            openAddSheet(categoryID: selectedCategory)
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
            if grouping == .content {
                if let selected = selectedCategoryFilter, selected != categoryID {
                    selectedCategoryFilter = categoryID
                }
                _ = expandedDeckIDs.insert("cat-\(categoryID)")
            } else {
                let targetScope: WalletTripScope = draft.tripID.map { .trip($0) } ?? .general
                if let selected = selectedTripFilter, selected != targetScope {
                    selectedTripFilter = nil
                }
                _ = expandedDeckIDs.insert(targetScope.id)
            }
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


            TicketRule().padding(.horizontal, 16)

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
        .clipShape(.rect(cornerRadius: 25))
        .ticketPanel()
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
                                    Label(card.isPDF ? pdfLabel(for: card.attachmentData) : L("查看原图", "View Full Image"),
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
        return L("查看 PDF（共 \(count) 页）", "View PDF (\(count) pages)")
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
    @State private var showingCamera = false
    @State private var cameraIssue: CameraPermission.Issue?
    @State private var cropRequest: ImageCropRequest?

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
        !busy && !name.trimmed.isEmpty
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
                        Button {
                            CameraPermission.requestAndPresent(
                                onReady: { showingCamera = true },
                                onIssue: { cameraIssue = $0 }
                            )
                        } label: {
                            Label("现场拍摄照片", systemImage: "camera")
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
                    }
                    .disabled(busy)
                }

                Section("卡片信息") {
                    FormInputField(title: "卡片名称", text: $name)
                    if !isStopTicket {
                        FormInputField(title: "副标题或有效期（选填）", text: $subtitle)
                    }
                    FormInputField(
                        title: "证件号 / 订单号 / 取票码（选填）",
                        text: $referenceCode,
                        autocapitalization: .characters,
                        disableAutocorrection: true
                    )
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
                    FormInputField(title: "入场说明、窗口位置或注意事项（选填）", promptOnly: true, text: $note, axis: .vertical, lineLimit: 2...6)
                }

                if editingCard != nil {
                    Section {
                        Button("移除这张卡片", role: .destructive) {
                            confirmingDelete = true
                        }
                    }
                }
            }
            .onChange(of: photo) { _, picked in
                guard let picked else { return }
                busy = true
                Task { @MainActor in
                    defer { busy = false; self.photo = nil }
                    do {
                        guard let bytes = try await picked.loadTransferable(type: Data.self),
                              let uiImage = UIImage(data: bytes) else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                        cropRequest = ImageCropRequest(image: uiImage, style: .card(aspectRatio: 4.0 / 3.0))
                    } catch {
                        self.error = L("无法读取所选照片。", "Couldn't load the selected photo.")
                    }
                }
            }
            .toolError($error)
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
        }
        .nativeCameraCapture(isPresented: $showingCamera, issue: $cameraIssue) { image in
            cropRequest = ImageCropRequest(image: image, style: .card(aspectRatio: 4.0 / 3.0))
        }
        .fullScreenCover(item: $cropRequest) { request in
            ImageCropperSheet(
                image: request.image,
                style: request.style,
                onCancel: { cropRequest = nil },
                onComplete: { cropped in
                    cropRequest = nil
                    if let compressed = ImportedPhoto.optimizedData(cropped, maximumSize: 2800, preserveDetail: true) {
                        data = compressed
                        isPDF = false
                        if name.trimmed.isEmpty { name = L("旅行凭证", "Travel Pass") }
                    } else {
                        error = L("无法读取裁剪后的照片。", "Couldn't process the cropped photo.")
                    }
                }
            )
        }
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

    private func save() {
        if let editingCard {
            switch editingCard.source {
            case .document(let doc):
                let draft = WalletDocumentDraft(
                    name: name, subtitle: subtitle, referenceCode: referenceCode, note: note,
                    categoryID: categoryID, tripID: tripID, toneOverride: toneOverride,
                    isPinned: isPinned, data: data, isPDF: isPDF
                )
                if onUpdateDocument(doc, draft) {
                    dismiss()
                } else {
                    error = L("未能更新卡片，请重试。", "Couldn't update card. Please try again.")
                }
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
                if onUpdateStopTicket((ticketTripID, stopID, ticket.id), ticket) {
                    dismiss()
                } else {
                    error = L("未能更新行程票券，请重试。", "Couldn't update trip ticket. Please try again.")
                }
            }
        } else {
            let draft = WalletDocumentDraft(
                name: name, subtitle: subtitle, referenceCode: referenceCode, note: note,
                categoryID: categoryID, tripID: tripID, toneOverride: toneOverride,
                isPinned: isPinned, data: data, isPDF: isPDF
            )
            if onSaveDocument(draft) {
                dismiss()
            } else {
                error = L("未能保存卡片，请重试。", "Couldn't save card. Please try again.")
            }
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
                    FormInputField(title: "分类名称", text: $name)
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
        let active = list.filter { !$0.isArchived }.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            switch (lhs.listPosition, rhs.listPosition) {
            case (let lPos?, let rPos?) where lPos != rPos: return lPos < rPos
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
            if let lPin = lhs.pinnedAt, let rPin = rhs.pinnedAt, lPin != rPin { return lPin > rPin }
            return lhs.updatedAt > rhs.updatedAt
        }
        let archived = list.filter(\.isArchived).sorted { lhs, rhs in
            switch (lhs.listPosition, rhs.listPosition) {
            case (let lPos?, let rPos?) where lPos != rPos: return lPos < rPos
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
            let lArch = lhs.archivedAt ?? lhs.updatedAt
            let rArch = rhs.archivedAt ?? rhs.updatedAt
            if lArch != rArch { return lArch > rArch }
            return lhs.updatedAt > rhs.updatedAt
        }
        return active + archived
    }

    var activeBooks: [TravelLedgerBook] {
        books.filter { !$0.isArchived }
    }

    var archivedBooks: [TravelLedgerBook] {
        books.filter(\.isArchived)
    }

    func book(linkedTo tripID: UUID) -> TravelLedgerBook? {
        books.first { $0.linkedTripID == tripID && !$0.isArchived }
            ?? books.first { $0.linkedTripID == tripID }
    }

    @discardableResult
    func createLinkedBook(for trip: Trip) -> TravelLedgerBook {
        if let existing = book(linkedTo: trip.id) { return existing }
        let newBook = TravelLedgerBook(
            name: trip.title.trimmed.isEmpty ? trip.destination : trip.title,
            subtitle: trip.destination,
            linkedTripID: trip.id
        )
        books.append(newBook)
        persist()
        return newBook
    }

    func ensureCollaborators(_ collaborators: [TripCollaborationMeta.Collaborator], in tripID: UUID) {
        guard let idx = books.firstIndex(where: { $0.linkedTripID == tripID }) else { return }
        var changed = false
        for person in collaborators where person.role == "edit" || person.role == "view" {
            let trimmed = person.username.trimmed
            guard !trimmed.isEmpty else { continue }
            if !books[idx].members.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                let tone = WalletCardTone.allCases[books[idx].members.count % WalletCardTone.allCases.count]
                books[idx].members.append(LedgerMember(name: trimmed, isSelf: false, colorTone: tone))
                changed = true
            }
        }
        if changed {
            books[idx].updatedAt = Date()
            persist()
        }
    }

    func applySyncedBook(_ synced: TravelLedgerBook) {
        if let idx = books.firstIndex(where: { $0.id == synced.id || ($0.linkedTripID != nil && $0.linkedTripID == synced.linkedTripID) }) {
            books[idx] = synced
        } else {
            books.append(synced)
        }
        persist()
    }

    func removeLinkedBook(for tripID: UUID) {
        let before = books.count
        books.removeAll { $0.linkedTripID == tripID }
        if books.count != before { persist() }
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
        CompanionStore.shared.syncLinkedLedgerIfShared(tripID: updated.linkedTripID)
    }

    @discardableResult
    func deleteBook(_ id: UUID) -> Bool {
        let removed = books.first { $0.id == id }
        let countBefore = books.count
        books.removeAll { $0.id == id }
        guard books.count != countBefore else { return false }
        persist()
        CompanionStore.shared.syncLinkedLedgerIfShared(tripID: removed?.linkedTripID, cleared: true)
        return true
    }

    @discardableResult
    func togglePin(_ id: UUID) -> Bool {
        guard let idx = books.firstIndex(where: { $0.id == id }), !books[idx].isArchived else { return false }
        books[idx].isPinned.toggle()
        books[idx].pinnedAt = books[idx].isPinned ? .now : nil
        books[idx].listPosition = nil
        persist()
        return true
    }

    @discardableResult
    func archiveBook(_ id: UUID) -> Bool {
        guard let idx = books.firstIndex(where: { $0.id == id }), !books[idx].isArchived else { return false }
        let linkedID = books[idx].linkedTripID
        for index in books.indices where books[index].isArchived {
            if let pos = books[index].listPosition { books[index].listPosition = pos + 1 }
        }
        books[idx].archivedAt = .now
        books[idx].isPinned = false
        books[idx].pinnedAt = nil
        books[idx].listPosition = 0
        books[idx].updatedAt = .now
        persist()
        CompanionStore.shared.syncLinkedLedgerIfShared(tripID: linkedID, cleared: true)
        return true
    }

    @discardableResult
    func restoreBook(_ id: UUID) -> Bool {
        guard let idx = books.firstIndex(where: { $0.id == id }), books[idx].isArchived else { return false }
        let linkedID = books[idx].linkedTripID
        for index in books.indices where !books[index].isArchived {
            if let pos = books[index].listPosition { books[index].listPosition = pos + 1 }
        }
        books[idx].archivedAt = nil
        books[idx].listPosition = 0
        books[idx].updatedAt = .now
        persist()
        CompanionStore.shared.syncLinkedLedgerIfShared(tripID: linkedID)
        return true
    }

    @discardableResult
    func reorderBooks(_ orderedIDs: [UUID], in group: TravelLedgerBook.ListGroup) -> Bool {
        let rank = Dictionary(uniqueKeysWithValues: orderedIDs.enumerated().map { ($0.element, $0.offset) })
        var changed = false
        for index in books.indices where books[index].listGroup == group {
            if let pos = rank[books[index].id], books[index].listPosition != pos {
                books[index].listPosition = pos
                changed = true
            }
        }
        guard changed else { return false }
        persist()
        return true
    }

    func addEntry(_ entry: LedgerEntry, to bookID: UUID) {
        guard let idx = books.firstIndex(where: { $0.id == bookID }) else { return }
        books[idx].entries.insert(entry, at: 0)
        books[idx].updatedAt = .now
        let linkedID = books[idx].linkedTripID
        persist()
        CompanionStore.shared.syncLinkedLedgerIfShared(tripID: linkedID)
    }

    func updateEntry(_ entry: LedgerEntry, in bookID: UUID) {
        guard let bIdx = books.firstIndex(where: { $0.id == bookID }),
              let eIdx = books[bIdx].entries.firstIndex(where: { $0.id == entry.id }) else { return }
        books[bIdx].entries[eIdx] = entry
        books[bIdx].updatedAt = .now
        let linkedID = books[bIdx].linkedTripID
        persist()
        CompanionStore.shared.syncLinkedLedgerIfShared(tripID: linkedID)
    }

    func deleteEntry(_ entryID: UUID, from bookID: UUID) {
        guard let bIdx = books.firstIndex(where: { $0.id == bookID }) else { return }
        books[bIdx].entries.removeAll { $0.id == entryID }
        books[bIdx].updatedAt = .now
        let linkedID = books[bIdx].linkedTripID
        persist()
        CompanionStore.shared.syncLinkedLedgerIfShared(tripID: linkedID)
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

private enum LedgerLibraryRow: Identifiable {
    case overview
    case empty
    case activeBook(TravelLedgerBook)
    case archiveShelf
    case archivedBook(TravelLedgerBook)

    var id: String {
        switch self {
        case .overview: "overview"
        case .empty: "empty"
        case .activeBook(let book), .archivedBook(let book): "book-\(book.id.uuidString)"
        case .archiveShelf: "archiveShelf"
        }
    }

    var book: TravelLedgerBook? {
        switch self {
        case .activeBook(let book), .archivedBook(let book): book
        case .overview, .empty, .archiveShelf: nil
        }
    }
}

private struct ExpensePage: View {
    @Environment(TripStore.self) private var tripStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \TravelExpense.added, order: .reverse) private var legacyExpenses: [TravelExpense]
    @AppStorage(TravelHomeCurrency.storageKey) private var homeCurrency = TravelHomeCurrency.defaultCode

    @State private var ledgerStore = TravelLedgerStore.shared
    @State private var showInHomeCurrency = false
    @State private var archiveExpanded = false
    @State private var openedBookID: UUID?
    @State private var creatingBook = false
    @State private var editingBook: TravelLedgerBook?
    @State private var pendingDeleteBook: TravelLedgerBook?
    @State private var shrinkingBookID: UUID?
    @State private var hiddenBookID: UUID?

    private var isDark: Bool { colorScheme == .dark }
    private var cachedRates: [String: Double] { TravelYahooRateBridge.cachedPairs() }
    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.36) }
    private var busy: Bool { shrinkingBookID != nil || hiddenBookID != nil }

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
        let active = ledgerStore.activeBooks
        let archived = ledgerStore.archivedBooks
        let rows = rowsForDisplay(active: active, archived: archived)

        return List {
            ForEach(rows) { entry in
                switch entry {
                case .overview:
                    overviewBanner(language: lang)
                        .listRowInsets(EdgeInsets(top: 12, leading: 18, bottom: 8, trailing: 18))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .moveDisabled(true)
                        .frame(maxWidth: 640)
                        .frame(maxWidth: .infinity)
                case .empty:
                    emptyShelf(language: lang)
                        .listRowInsets(EdgeInsets(top: 6, leading: 18, bottom: 12, trailing: 18))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .moveDisabled(true)
                        .frame(maxWidth: 640)
                        .frame(maxWidth: .infinity)
                case .activeBook(let book):
                    bookRow(book, activeCount: active.count, archivedCount: archived.count, language: lang)
                case .archiveShelf:
                    archiveShelf(archived, showsDivider: !active.isEmpty, language: lang)
                        .listRowInsets(EdgeInsets(top: active.isEmpty ? 6 : 16, leading: 18, bottom: 10, trailing: 18))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .moveDisabled(true)
                case .archivedBook(let book):
                    bookRow(book, activeCount: active.count, archivedCount: archived.count, language: lang)
                }
            }
            .onMove { offsets, destination in
                moveRows(rows, from: offsets, to: destination)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .contentMargins(.bottom, 24, for: .scrollContent)
        .animation(motion, value: rows.map(\.id))
        .background { TravelBackground() }
        .navigationTitle(LocalizedStringKey(L("旅行账本", "Travel Ledger", language: lang)))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openedBookID) { id in
            LedgerBookDetailPage(bookID: id)
        }
        .onChange(of: archived.isEmpty) { _, isEmpty in
            if isEmpty {
                withAnimation(motion) { archiveExpanded = false }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if VouserAccountStore.shared.canCreateLedgerBook(currentTotalCount: ledgerStore.books.count) {
                        creatingBook = true
                    } else {
                        VouserAccountStore.shared.presentMembershipGate(
                            L("非会员仅可拥有 1 本旅行账本，升级 Vouser Pro 解锁多账本与未来协作功能。",
                              "Free users can keep 1 travel ledger. Upgrade to Pro for unlimited ledgers and collaboration.")
                        )
                    }
                } label: {
                    Image(systemName: "plus")
                        .fontWeight(.semibold)
                }
                .accessibilityLabel(L("新建账本", "New Book", language: lang))
            }
        }
        .sheet(isPresented: $creatingBook) {
            LedgerBookEditorSheet(book: nil, trips: tripStore.trips, defaultHomeCurrency: homeCurrency) { created in
                withAnimation(motion) { ledgerStore.saveBook(created) }
            }
        }
        .sheet(item: $editingBook) { book in
            LedgerBookEditorSheet(book: book, trips: tripStore.trips, defaultHomeCurrency: homeCurrency) { updated in
                withAnimation(motion) { ledgerStore.saveBook(updated) }
            }
        }
        .alert(L("删除账本「\(pendingDeleteBook?.name ?? "")」？", "Delete Book \"\(pendingDeleteBook?.name ?? "")\"?", language: lang),
               isPresented: Binding(
                get: { pendingDeleteBook != nil },
                set: { if !$0 { pendingDeleteBook = nil } }
               ),
               presenting: pendingDeleteBook) { book in
            Button("取消", role: .cancel) {}
            Button("删除账本", role: .destructive) { animateDeletion(book) }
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

    private func rowsForDisplay(active: [TravelLedgerBook], archived: [TravelLedgerBook]) -> [LedgerLibraryRow] {
        var rows: [LedgerLibraryRow] = [.overview]
        if active.isEmpty && archived.isEmpty {
            rows.append(.empty)
        } else {
            rows.append(contentsOf: active.map(LedgerLibraryRow.activeBook))
        }
        if !archived.isEmpty {
            rows.append(.archiveShelf)
            if archiveExpanded {
                rows.append(contentsOf: archived.map(LedgerLibraryRow.archivedBook))
            }
        }
        return rows
    }

    private func bookRow(_ book: TravelLedgerBook, activeCount: Int, archivedCount: Int,
                         language: TravelFormatLanguage) -> some View {
        let isArchived = book.isArchived
        let groupCount = isArchived ? archivedCount : activeCount
        let pinTitle = book.isPinned ? L("取消置顶", "Unpin", language: language) : L("置顶", "Pin", language: language)
        let pinIcon = book.isPinned ? "pin.slash" : "pin"

        return Button {
            if !busy { openedBookID = book.id }
        } label: {
            LedgerBookRowCard(
                book: book,
                linkedTrip: book.linkedTripID.flatMap { tripStore.trip($0) },
                displayCurrency: showInHomeCurrency ? homeCurrency : book.defaultCurrency,
                homeCurrency: homeCurrency,
                cachedRates: cachedRates,
                language: language
            )
            .contentShape(.rect(cornerRadius: 24))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .scaleEffect(x: 1, y: shrinkingBookID == book.id ? 0.009 : 1)
        .opacity(hiddenBookID == book.id ? 0 : 1)
        .allowsHitTesting(!busy)
        .contentShape(.dragPreview, .rect(cornerRadius: 24))
        .moveDisabled(busy || groupCount < 2)
        .listRowInsets(EdgeInsets(top: 6, leading: 18, bottom: 6, trailing: 18))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if isArchived {
                Button(L("恢复", "Restore", language: language), systemImage: "arrow.counterclockwise") {
                    withAnimation(motion) { _ = ledgerStore.restoreBook(book.id) }
                }
                .tint(Palette.accent)
            } else {
                Button(L("归档", "Archive", language: language), systemImage: "archivebox") {
                    withAnimation(motion) { _ = ledgerStore.archiveBook(book.id) }
                }
                .tint(Palette.aqua)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(L("删除", "Delete", language: language), systemImage: "trash") {
                if !busy { pendingDeleteBook = book }
            }
            .tint(.red)
            if !isArchived {
                Button(pinTitle, systemImage: pinIcon) {
                    withAnimation(motion) { _ = ledgerStore.togglePin(book.id) }
                }
                .tint(Palette.accent)
                Button(L("编辑", "Edit", language: language), systemImage: "pencil") {
                    editingBook = book
                }
                .tint(Palette.violet)
            }
        }
    }

    private func archiveShelf(_ archived: [TravelLedgerBook], showsDivider: Bool,
                              language: TravelFormatLanguage) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if showsDivider {
                Divider().overlay(Palette.edge)
            }
            Button {
                guard !busy else { return }
                withAnimation(motion) { archiveExpanded.toggle() }
            } label: {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("已归档账本")
                                .font(.title3.bold())
                                .foregroundStyle(Palette.ink)
                            Text(L("\(archived.count) 本已归档", "\(archived.count) archived", language: language))
                                .font(.subheadline)
                                .foregroundStyle(Palette.muted)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.accent)
                            .rotationEffect(.degrees(archiveExpanded ? 180 : 0))
                            .frame(width: 38, height: 38)
                            .background(Palette.panel, in: Circle())
                    }
                    if !archiveExpanded && !archived.isEmpty {
                        archiveStack(archived, language: language)
                            .transition(.offset(y: -10).combined(with: .opacity))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .accessibilityLabel(L("已归档账本，\(archived.count) 本已归档", "Archived ledgers, \(archived.count) archived", language: language))
            .accessibilityValue(archiveExpanded ? L("已展开", "Expanded", language: language) : L("已折叠", "Collapsed", language: language))
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }

    private func archiveStack(_ archived: [TravelLedgerBook], language: TravelFormatLanguage) -> some View {
        let visible = Array(archived.prefix(3))
        let spacing: CGFloat = 15
        let cardHeight: CGFloat = 158
        return ZStack(alignment: .top) {
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, book in
                LedgerBookRowCard(
                    book: book,
                    linkedTrip: book.linkedTripID.flatMap { tripStore.trip($0) },
                    displayCurrency: showInHomeCurrency ? homeCurrency : book.defaultCurrency,
                    homeCurrency: homeCurrency,
                    cachedRates: cachedRates,
                    language: language
                )
                .scaleEffect(1 - CGFloat(index) * 0.045, anchor: .top)
                .offset(y: CGFloat(visible.count - 1 - index) * spacing)
                .shadow(color: Palette.ink.opacity(0.14), radius: 8, x: 0, y: 4)
                .zIndex(Double(visible.count - index))
            }
        }
        .frame(height: cardHeight + CGFloat(max(0, visible.count - 1)) * spacing, alignment: .top)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func moveRows(_ rows: [LedgerLibraryRow], from offsets: IndexSet, to destination: Int) {
        guard !busy, let firstIndex = offsets.first, rows.indices.contains(firstIndex),
              let group = rows[firstIndex].book?.listGroup,
              offsets.allSatisfy({ rows.indices.contains($0) && rows[$0].book?.listGroup == group }),
              (0...rows.count).contains(destination) else { return }

        var proposed = rows
        proposed.move(fromOffsets: offsets, toOffset: destination)
        let beforeIDs = rows.compactMap(\.book).filter { $0.listGroup == group }.map(\.id)
        let afterIDs = proposed.compactMap(\.book).filter { $0.listGroup == group }.map(\.id)
        guard beforeIDs != afterIDs else { return }
        withoutListAnimation {
            _ = ledgerStore.reorderBooks(afterIDs, in: group)
        }
    }

    private func animateDeletion(_ book: TravelLedgerBook) {
        guard !busy else { return }
        if reduceMotion {
            _ = ledgerStore.deleteBook(book.id)
            return
        }
        withAnimation(.easeInOut(duration: 0.22)) { shrinkingBookID = book.id }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            withAnimation(.easeOut(duration: 0.18)) { hiddenBookID = book.id }
            try? await Task.sleep(for: .milliseconds(180))
            let removed = withAnimation(motion) { ledgerStore.deleteBook(book.id) }
            if removed { try? await Task.sleep(for: .milliseconds(360)) }
            withoutListAnimation {
                shrinkingBookID = nil
                hiddenBookID = nil
            }
        }
    }

    private func withoutListAnimation<Result>(_ change: () -> Result) -> Result {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        return withTransaction(transaction, change)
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
        EmptyTravelState(
            icon: "book.closed.fill",
            message: L("还没有旅行账本", "No trip books yet", language: language),
            actionTitle: L("新建旅行账本", "New Trip Book", language: language),
            actionIcon: "plus"
        ) {
            creatingBook = true
        }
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
                            if book.isArchived {
                                Label("已归档", systemImage: "archivebox.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(.ultraThinMaterial, in: .capsule)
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
        .clipShape(.rect(cornerRadius: 28))
        .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(.white.opacity(0.32)) }
        .travelPanel(radius: 28)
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

private struct LedgerReceiptPreview: Identifiable {
    let id = UUID()
    let images: [Data]
    let initialIndex: Int
}

struct LedgerBookDetailPage: View {
    @Environment(TripStore.self) private var tripStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(TravelHomeCurrency.storageKey) private var homeCurrency = TravelHomeCurrency.defaultCode
    @AppStorage("profileName") private var profileName = ""

    let bookID: UUID

    @State private var ledgerStore = TravelLedgerStore.shared
    @State private var selectedTab: LedgerBookTab = .entries
    @State private var showInHomeCurrency = false
    @State private var selectedCategory: ExpenseCategory? = nil
    @State private var searchText = ""
    @State private var addingEntry = false
    @State private var editingEntry: LedgerEntry?
    @State private var editingBook = false
    @State private var showingCollabSheet = false
    @State private var confirmingDeleteBook = false
    @State private var newMemberName = ""
    @State private var copiedSettlementToast = false
    @State private var receiptPreview: LedgerReceiptPreview?

    private var isDark: Bool { colorScheme == .dark }
    private var cachedRates: [String: Double] { TravelYahooRateBridge.cachedPairs() }

    private var book: TravelLedgerBook? { ledgerStore.book(for: bookID) }

    var body: some View {
        let lang = LanguageManager.shared.current
        let _ = profileName
        Group {
            if let book {
                detailContent(for: book, language: lang)
            } else {
                ContentUnavailableView(
                    L("账本不存在", "Book Not Found", language: lang),
                    systemImage: "book.closed"
                )
            }
        }
        .background { TravelBackground() }
        .navigationTitle(book?.name ?? L("旅行账本", "Travel Ledger", language: lang))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let book, (book.linkedTripID.flatMap { tripStore.trip($0)?.canEdit } ?? true) {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(L("编辑账本设置", "Edit Book Settings", language: lang), systemImage: "slider.horizontal.3") {
                            editingBook = true
                        }
                        Button(L("分享与协作", "Share & Collaborate", language: lang), systemImage: "person.2.badge.gearshape") {
                            if book.linkedTripID.flatMap({ tripStore.trip($0) }) != nil {
                                showingCollabSheet = true
                            } else if !VouserAccountStore.shared.isMember {
                                VouserAccountStore.shared.presentMembershipGate(
                                    L("账本多人协作功能为会员专属，升级 Vouser Pro 优先体验。",
                                      "Ledger collaboration requires Vouser Pro.")
                                )
                            }
                        }
                        if !book.isArchived {
                            Button(book.isPinned ? L("取消置顶", "Unpin", language: lang) : L("置顶账本", "Pin Book", language: lang),
                                   systemImage: book.isPinned ? "pin.slash" : "pin") {
                                ledgerStore.togglePin(book.id)
                            }
                            Button(L("归档账本", "Archive Book", language: lang), systemImage: "archivebox") {
                                ledgerStore.archiveBook(book.id)
                                dismiss()
                            }
                        } else {
                            Button(L("恢复账本", "Restore Book", language: lang), systemImage: "arrow.counterclockwise") {
                                ledgerStore.restoreBook(book.id)
                            }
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
        .sheet(isPresented: $showingCollabSheet) {
            if let book, let linkedTrip = book.linkedTripID.flatMap({ tripStore.trip($0) }) {
                TripCollaborationManageSheet(trip: linkedTrip)
            }
        }
        .sheet(isPresented: $editingBook) {
            if let book {
                LedgerBookEditorSheet(book: book, trips: tripStore.trips, defaultHomeCurrency: homeCurrency) { updated in
                    ledgerStore.saveBook(updated)
                }
            }
        }
        .fullScreenCover(item: $receiptPreview) { preview in
            NotePhotoPreview(images: preview.images, initialIndex: preview.initialIndex)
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
            if book.linkedTripID.flatMap({ tripStore.trip($0)?.canEdit }) ?? true {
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
        .clipShape(.rect(cornerRadius: 28))
        .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(.white.opacity(0.32)) }
        .travelPanel(radius: 28)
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
                    message: L("还没有消费明细", "No expenses yet", language: language),
                    actionTitle: L("记一笔", "Add Expense", language: language),
                    actionIcon: "plus"
                ) {
                    addingEntry = true
                }
            } else {
                let grouped = groupByDay(filtered)
                ForEach(grouped, id: \.day) { section in
                    let daySum = section.items.reduce(0.0) {
                        $0 + TravelExchangeRates.convert($1.totalAmount, from: $1.currency, to: displayCurrency, cachedPairs: cachedRates)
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

                        VStack(spacing: 10) {
                            ForEach(section.items) { entry in
                                entryRow(entry, in: book, displayCurrency: displayCurrency, language: language)
                            }
                        }
                    }
                }
            }
        }
    }

    private func entryRow(_ entry: LedgerEntry, in book: TravelLedgerBook,
                          displayCurrency: String, language: TravelFormatLanguage) -> some View {
        let converted = TravelExchangeRates.convert(entry.totalAmount, from: entry.currency, to: displayCurrency, cachedPairs: cachedRates)
        let payerName = book.members.first(where: { $0.id == entry.resolvedPayerID(in: book.members) })?.displayName(language: language)
            ?? LedgerMember.selfDisplayName(language: language)
        let participantIDs = entry.splitMode == .payerOnly
            ? [entry.resolvedPayerID(in: book.members)].compactMap { $0 }
            : entry.resolvedParticipants(in: book.members)
        let memberLookup = Dictionary(uniqueKeysWithValues: book.members.map { ($0.id, $0.displayName(language: language)) })
        let participantNames = participantIDs.compactMap { memberLookup[$0] }
        let participantsText = participantNames.isEmpty ? payerName : participantNames.joined(separator: L("、", ", ", language: language))
        let timeText = entry.date.travelText("HH:mm", in: .current, language: language)

        return VStack(alignment: .leading, spacing: 10) {
            Button {
                editingEntry = entry
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: entry.category.icon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(entry.category.tone.color)
                        .frame(width: 38, height: 38)
                        .background(entry.category.tone.color.opacity(isDark ? 0.22 : 0.12), in: .rect(cornerRadius: 12))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)

                        HStack(spacing: 4) {
                            Text(entry.category.label)
                            Text("·")
                            Text(L("参与成员：\(participantsText)", "Members: \(participantsText)", language: language))
                        }
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)

                        HStack(spacing: 6) {
                            Text(timeText)
                            if let tax = entry.taxAmount, tax > 0 {
                                Text("·")
                                Text(L("含税 +\(TravelCurrencyFormat.format(tax, currency: entry.currency, language: language))",
                                       "Tax +\(TravelCurrencyFormat.format(tax, currency: entry.currency, language: language))",
                                       language: language))
                            }
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(TravelCurrencyFormat.format(converted, currency: displayCurrency, language: language))
                            .font(.subheadline.monospacedDigit().weight(.bold))
                            .foregroundStyle(Palette.ink)

                        if displayCurrency != entry.currency {
                            Text(TravelCurrencyFormat.format(entry.totalAmount, currency: entry.currency, language: language))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Palette.muted)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if let receipts = entry.receiptImages, !receipts.isEmpty {
                let visibleCount = min(receipts.count, 4)
                HStack(spacing: 6) {
                    ForEach(0..<visibleCount, id: \.self) { index in
                        Button {
                            receiptPreview = LedgerReceiptPreview(images: receipts, initialIndex: index)
                        } label: {
                            ZStack {
                                NoteThumbnail(data: receipts[index], side: 42, cornerRadius: 8)
                                if index == 3 && receipts.count > 4 {
                                    Color.black.opacity(0.48)
                                    Text("+\(receipts.count - 3)")
                                        .font(.caption2.monospacedDigit().weight(.bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(width: 42, height: 42)
                            .clipShape(.rect(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(Palette.edge)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 50)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .travelPanel(radius: 18)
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
            TravelExchangeRates.convert($0.totalAmount, from: $0.currency, to: displayCurrency, cachedPairs: cachedRates)
        }.max() ?? 0

        if book.entries.isEmpty {
            EmptyTravelState(
                icon: "chart.bar.xaxis",
                message: L("记入消费后显示统计图表", "Add expenses to see analytics", language: language),
                actionTitle: L("记一笔", "Add Expense", language: language),
                actionIcon: "plus"
            ) {
                addingEntry = true
            }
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
                    FloatingLabelField(title: L("同伴姓名", "Companion Name", language: language), text: $newMemberName)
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
                    let memberTitle = balance.member.displayName(language: language)
                    HStack(spacing: 12) {
                        Circle()
                            .fill(balance.member.colorTone.color.opacity(0.18))
                            .frame(width: 36, height: 36)
                            .overlay {
                                Text(String(memberTitle.prefix(1)))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(balance.member.colorTone.color)
                            }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(memberTitle)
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
                            Text(transfer.fromMember.displayName(language: language))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.amber)
                            Image(systemName: "arrow.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Palette.muted)
                            Text(transfer.toMember.displayName(language: language))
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
        let language = LanguageManager.shared.current
        return book.entries
            .filter { entry in
                if let selectedCategory, entry.category != selectedCategory { return false }
                if !needle.isEmpty {
                    let payer = book.members.first(where: { $0.id == entry.resolvedPayerID(in: book.members) })?.displayName(language: language) ?? ""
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
            "\(item.fromMember.displayName(language: language)) → \(item.toMember.displayName(language: language)): \(TravelCurrencyFormat.format(item.amount, currency: currency, language: language))"
        }
        return ([book.name] + lines).joined(separator: "\n")
    }
}

private struct LedgerEntryEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("profileName") private var profileName = ""

    let book: TravelLedgerBook
    let linkedTrip: Trip?
    let entry: LedgerEntry?
    let homeCurrency: String
    var onSave: (LedgerEntry) -> Void

    @State private var title: String
    @State private var amountText: String
    @State private var taxText: String
    @State private var currency: String
    @State private var category: ExpenseCategory
    @State private var date: Date
    @State private var paidByID: UUID
    @State private var splitMode: ExpenseSplitMode
    @State private var selectedParticipants: Set<UUID>
    @State private var customShares: [UUID: String]
    @State private var linkedStopID: UUID?
    @State private var note: String
    @State private var receiptImages: [Data]
    @State private var pickedReceiptPhotos: [PhotosPickerItem] = []
    @State private var showingCamera = false
    @State private var cameraIssue: CameraPermission.Issue?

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
        _taxText = State(initialValue: entry?.taxAmount.flatMap { $0 > 0 ? String(format: "%.2f", $0).replacingOccurrences(of: ".00", with: "") : nil } ?? "")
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
        _receiptImages = State(initialValue: entry?.receiptImages ?? [])
    }

    private var parsedAmount: Double? {
        let normalized = amountText.replacingOccurrences(of: ",", with: ".").trimmed
        guard let value = Double(normalized), value > 0 else { return nil }
        return value
    }

    private var parsedTax: Double {
        let normalized = taxText.replacingOccurrences(of: ",", with: ".").trimmed
        guard let value = Double(normalized), value > 0 else { return 0 }
        return value
    }

    private var parsedTotal: Double? {
        parsedAmount.map { $0 + parsedTax }
    }

    var body: some View {
        let lang = LanguageManager.shared.current
        let _ = profileName
        NavigationStack {
            Form {
                Section("消费信息") {
                    FormInputField(title: "用途名称", text: $title)
                    HStack(spacing: 10) {
                        FormInputField(title: "金额", text: $amountText, keyboard: .decimalPad)
                        currencyPicker("币种", selection: $currency)
                            .labelsHidden()
                    }
                    FormInputField(title: "税费（选填，同币种）", text: $taxText, keyboard: .decimalPad)
                    if let total = parsedTotal {
                        if parsedTax > 0 {
                            LabeledContent("含税合计") {
                                Text(TravelCurrencyFormat.format(total, currency: currency, language: lang))
                                    .monospacedDigit()
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Palette.ink)
                            }
                        }
                        if currency != homeCurrency {
                            let approx = TravelExchangeRates.convert(total, from: currency, to: homeCurrency,
                                                                     cachedPairs: TravelYahooRateBridge.cachedPairs())
                            LabeledContent("约合母币种") {
                                Text("≈ \(TravelCurrencyFormat.format(approx, currency: homeCurrency, language: lang))")
                                    .monospacedDigit()
                                    .foregroundStyle(Palette.accent)
                            }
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
                            Text(member.displayName(language: lang)).tag(member.id)
                        }
                    }
                    Picker("分摊方式", selection: $splitMode) {
                        ForEach(ExpenseSplitMode.allCases) { mode in
                            Label(mode.label, systemImage: mode.icon).tag(mode)
                        }
                    }

                    if splitMode == .equal {
                        ForEach(book.members) { member in
                            Toggle(member.displayName(language: lang), isOn: Binding(
                                get: { selectedParticipants.contains(member.id) },
                                set: { included in
                                    if included { selectedParticipants.insert(member.id) }
                                    else if selectedParticipants.count > 1 { selectedParticipants.remove(member.id) }
                                }
                            ))
                        }
                    } else if splitMode == .custom {
                        ForEach(book.members) { member in
                            FormInputField(
                                title: L("\(member.displayName(language: lang)) · 分摊金额", "\(member.displayName(language: lang)) · Share", language: lang),
                                text: Binding(
                                    get: { customShares[member.id] ?? "" },
                                    set: { customShares[member.id] = $0 }
                                ),
                                keyboard: .decimalPad
                            )
                        }
                    }
                }

                Section("备注") {
                    FormInputField(title: "补充说明（选填）", promptOnly: true, text: $note, axis: .vertical, lineLimit: 2...4)
                }

                Section("票据凭证（选填）") {
                    PhotosPicker(selection: $pickedReceiptPhotos,
                                 maxSelectionCount: max(1, 6 - receiptImages.count),
                                 matching: .images) {
                        Label("从相册添加票据", systemImage: "photo.on.rectangle.angled")
                    }
                    .disabled(receiptImages.count >= 6)

                    Button {
                        CameraPermission.requestAndPresent(
                            onReady: { showingCamera = true },
                            onIssue: { cameraIssue = $0 }
                        )
                    } label: {
                        Label("现场拍摄票据", systemImage: "camera")
                    }
                    .disabled(receiptImages.count >= 6)

                    if !receiptImages.isEmpty {
                        ScrollView(.horizontal) {
                            HStack(spacing: 10) {
                                ForEach(Array(receiptImages.enumerated()), id: \.offset) { index, data in
                                    NoteThumbnail(data: data, side: 56, cornerRadius: 10)
                                        .overlay(alignment: .topTrailing) {
                                            Button {
                                                receiptImages.remove(at: index)
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 9, weight: .bold))
                                                    .foregroundStyle(.white)
                                                    .frame(width: 18, height: 18)
                                                    .background(Color.black.opacity(0.6), in: .circle)
                                            }
                                            .buttonStyle(.plain)
                                            .padding(3)
                                        }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .scrollIndicators(.hidden)
                    }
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
                            taxAmount: parsedTax > 0 ? parsedTax : nil,
                            currency: currency,
                            category: category,
                            date: date,
                            paidByMemberID: paidByID,
                            participantMemberIDs: Array(selectedParticipants),
                            customShares: splitMode == .custom ? parsedCustom : nil,
                            splitMode: splitMode,
                            note: note.trimmed,
                            receiptImages: receiptImages.isEmpty ? nil : receiptImages,
                            linkedStopID: linkedStopID,
                            createdAt: entry?.createdAt ?? .now
                        )
                        onSave(saved)
                        dismiss()
                    }
                    .disabled(title.trimmed.isEmpty || parsedAmount == nil)
                }
            }
            .onChange(of: pickedReceiptPhotos) { _, items in
                guard !items.isEmpty else { return }
                Task { @MainActor in
                    for item in items {
                        guard receiptImages.count < 6 else { break }
                        if let raw = try? await item.loadTransferable(type: Data.self),
                           let compressed = ImportedPhoto.optimizedData(raw, maximumSize: 1600, preserveDetail: true) {
                            receiptImages.append(compressed)
                        }
                    }
                    pickedReceiptPhotos = []
                }
            }
            .nativeCameraCapture(isPresented: $showingCamera, issue: $cameraIssue) { image in
                guard receiptImages.count < 6 else { return }
                if let compressed = ImportedPhoto.optimizedData(image, maximumSize: 1600, preserveDetail: true) {
                    receiptImages.append(compressed)
                }
            }
        }
    }
}

private struct LedgerBookEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("profileName") private var profileName = ""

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
    @State private var showingCamera = false
    @State private var cameraIssue: CameraPermission.Issue?
    @State private var coverCropRequest: ImageCropRequest?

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
        let lang = LanguageManager.shared.current
        let _ = profileName
        NavigationStack {
            Form {
                Section("基本信息") {
                    FormInputField(title: "账本名称", text: $name)
                    FormInputField(title: "副标题或备注（选填）", text: $subtitle)
                    currencyPicker("账本默认币种", selection: $defaultCurrency)
                    FormInputField(title: "预算总额（选填，按账本币种）", text: $budgetText, keyboard: .decimalPad)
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
                    Button {
                        CameraPermission.requestAndPresent(
                            onReady: { showingCamera = true },
                            onIssue: { cameraIssue = $0 }
                        )
                    } label: {
                        Label(LocalizedStringKey(coverImage == nil ? "现场拍摄封面" : "重新拍摄封面"), systemImage: "camera")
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
                            Text(member.displayName(language: lang))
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

                    HStack(spacing: 10) {
                        FormInputField(title: "新增成员名称", text: $newMemberName)
                        Button("添加") {
                            let trimmed = newMemberName.trimmed
                            guard !trimmed.isEmpty else { return }
                            let tones: [WalletCardTone] = [.aqua, .violet, .amber, .success, .accent]
                            members.append(LedgerMember(name: trimmed, colorTone: tones[members.count % tones.count]))
                            newMemberName = ""
                        }
                        .buttonStyle(.borderless)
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
                            archivedAt: book?.archivedAt,
                            listPosition: book?.listPosition,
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
                defer { self.photoPickerItem = nil }
                if let data = try? await photoPickerItem.loadTransferable(type: Data.self),
                   let uiImage = UIImage(data: data) {
                    coverCropRequest = ImageCropRequest(image: uiImage, style: .card(aspectRatio: 16.0 / 10.0))
                }
            }
            .nativeCameraCapture(isPresented: $showingCamera, issue: $cameraIssue) { image in
                coverCropRequest = ImageCropRequest(image: image, style: .card(aspectRatio: 16.0 / 10.0))
            }
            .fullScreenCover(item: $coverCropRequest) { request in
                ImageCropperSheet(
                    image: request.image,
                    style: request.style,
                    onCancel: { coverCropRequest = nil },
                    onComplete: { cropped in
                        coverCropRequest = nil
                        if let compressed = ImportedPhoto.optimizedData(cropped, maximumSize: 1200, preserveDetail: false) {
                            coverImage = compressed
                        }
                    }
                )
            }
        }
    }
}

