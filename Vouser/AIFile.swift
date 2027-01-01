import Foundation
import ImageIO
import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Vision

struct AIFile: Identifiable {
    let id = UUID()
    let name: String
    var text: String

    static let maxBytes = 20 * 1024 * 1024

    static let supportedExtensions: Set<String> = [
        "pdf",
        "jpg", "jpeg", "png", "heic", "heif", "webp", "gif",
        "txt", "md", "markdown", "rtf", "json", "csv", "tsv",
        "html", "htm", "xml", "yaml", "yml", "log"
    ]

    static let supportedUTTypes: [UTType] = [
        .pdf, .image, .text, .plainText, .utf8PlainText,
        .rtf, .json, .commaSeparatedText, .html, .xml
    ]

    static func isSupported(filename: String, type: UTType?) -> Bool {
        let ext = (filename as NSString).pathExtension.lowercased()
        if !ext.isEmpty && supportedExtensions.contains(ext) {
            return true
        }
        if let type {
            if supportedUTTypes.contains(where: { type.conforms(to: $0) }) {
                return true
            }
            if let prefExt = type.preferredFilenameExtension?.lowercased(),
               supportedExtensions.contains(prefExt) {
                return true
            }
        }
        return false
    }

    static func isImage(filename: String, type: UTType?) -> Bool {
        let ext = (filename as NSString).pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "heic", "heif", "webp", "gif"].contains(ext) {
            return true
        }
        return type?.conforms(to: .image) == true
    }

    static func preferredMIMEType(for filename: String, type: UTType? = nil) -> String {
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "pdf": return "application/pdf"
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "heic": return "image/heic"
        case "heif": return "image/heif"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "md", "markdown": return "text/markdown"
        case "txt", "log": return "text/plain"
        case "csv": return "text/csv"
        case "tsv": return "text/tab-separated-values"
        case "json": return "application/json"
        case "rtf": return "application/rtf"
        case "html", "htm": return "text/html"
        case "xml": return "application/xml"
        case "yaml", "yml": return "text/yaml"
        default:
            return type?.preferredMIMEType ?? "application/octet-stream"
        }
    }

    static func unsupportedMessage(for filename: String) -> String {
        let ext = (filename as NSString).pathExtension.lowercased()
        if ext.isEmpty {
            return L("无法识别文件格式（缺少扩展名）。支持 PDF、图片或常见文本文件（TXT/MD/CSV/JSON/RTF/HTML/XML）。",
                     "Unrecognized file format (missing extension). Supported: PDF, images, or text files (TXT/MD/CSV/JSON/RTF/HTML/XML).")
        }
        return L("不支持的文件格式：.\(ext)。当前仅支持 PDF、图片或常见文本文件（TXT/MD/CSV/JSON/RTF/HTML/XML，≤20 MB）。",
                 "Unsupported file format: .\(ext). Supported: PDF, images, or text files (TXT/MD/CSV/JSON/RTF/HTML/XML, ≤20 MB).")
    }

    /// Safely coordinates and copies a picked URL into the app's temp directory off the main thread.
    static func copyToTemp(_ url: URL, preferredName: String? = nil) async throws -> (url: URL, name: String) {
        let displayName: String = {
            let raw = (preferredName?.trimmed.isEmpty == false ? preferredName!.trimmed : url.lastPathComponent)
            return raw.isEmpty ? "file" : raw
        }()
        return try await Task.detached(priority: .userInitiated) { () throws -> (url: URL, name: String) in
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }

            let ext = (displayName as NSString).pathExtension
            let fallbackExt = url.pathExtension
            let finalExt = ext.isEmpty ? fallbackExt : ext
            let tempCopy = FileManager.default.temporaryDirectory
                .appending(path: "vouser-import-\(UUID().uuidString)" + (finalExt.isEmpty ? "" : ".\(finalExt)"))

            var coordError: NSError?
            var copyError: Error?
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordError) { readURL in
                do {
                    let info = try? readURL.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
                    if info?.isDirectory == true {
                        copyError = AIProblem(L("暂不支持直接导入文件夹。", "Folders are not supported."))
                        return
                    }
                    if let status = info?.ubiquitousItemDownloadingStatus, status == .notDownloaded {
                        try? FileManager.default.startDownloadingUbiquitousItem(at: readURL)
                        copyError = AIProblem(L("该文件仍在 iCloud 同步中，请等待下载/上传完成，或先保存到「我的 iPhone」后再选。",
                                                "This file is still syncing in iCloud. Wait for sync to finish or save it to On My iPhone first."))
                        return
                    }
                    if let size = info?.fileSize, size > Self.maxBytes {
                        copyError = AIProblem(L("请选择不超过 20 MB 的文件。", "Choose a file up to 20 MB."))
                        return
                    }
                    if FileManager.default.fileExists(atPath: tempCopy.path) {
                        try FileManager.default.removeItem(at: tempCopy)
                    }
                    try FileManager.default.copyItem(at: readURL, to: tempCopy)
                } catch {
                    copyError = error
                }
            }
            if let err = copyError ?? coordError {
                // Fallback direct copy for local sandbox copies returned by UIDocumentPicker(asCopy: true).
                if let directErr = copyError as? AIProblem {
                    try? FileManager.default.removeItem(at: tempCopy)
                    throw directErr
                }
                do {
                    if FileManager.default.fileExists(atPath: tempCopy.path) {
                        try FileManager.default.removeItem(at: tempCopy)
                    }
                    try FileManager.default.copyItem(at: url, to: tempCopy)
                } catch {
                    try? FileManager.default.removeItem(at: tempCopy)
                    let ns = err as NSError
                    throw AIProblem(L("无法读取所选文件（\(ns.domain) \(ns.code)）：\(ns.localizedDescription)",
                                      "Could not read selected file (\(ns.domain) \(ns.code)): \(ns.localizedDescription)"))
                }
            }
            guard FileManager.default.fileExists(atPath: tempCopy.path) else {
                throw AIProblem(L("无法读取所选文件，请确认文件已下载到本机。", "Could not read selected file. Make sure it is downloaded locally."))
            }
            let copiedName = finalExt.isEmpty ? displayName : (ext.isEmpty ? "\(displayName).\(finalExt)" : displayName)
            return (tempCopy, copiedName)
        }.value
    }

    static func read(_ url: URL, displayName: String? = nil) async throws -> Self {
        let copied = try await copyToTemp(url, preferredName: displayName)
        defer { try? FileManager.default.removeItem(at: copied.url) }
        let info = try? copied.url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
        if let size = info?.fileSize, size > Self.maxBytes {
            throw AIProblem(L("请选择不超过 20 MB 的文件。", "Choose a file up to 20 MB."))
        }
        let data = try Data(contentsOf: copied.url)
        let type = UTType(filenameExtension: (copied.name as NSString).pathExtension) ?? info?.contentType
        return try await extract(data, type: type, name: copied.name)
    }

    static func extract(_ data: Data, type: UTType?, name: String) async throws -> Self {
        guard !data.isEmpty else {
            throw AIProblem(L("文件内容为空。", "File is empty."))
        }
        guard data.count <= Self.maxBytes else {
            throw AIProblem(L("请选择不超过 20 MB 的文件。", "Choose a file up to 20 MB."))
        }
        guard isSupported(filename: name, type: type) else {
            throw AIProblem(unsupportedMessage(for: name))
        }
        let ext = (name as NSString).pathExtension.lowercased()
        let isPDF = ext == "pdf" || type?.conforms(to: .pdf) == true
        let isImg = isImage(filename: name, type: type)
        var text = ""
        if isPDF {
            guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount <= 40 else {
                throw AIProblem(L("请选择未加密且不超过 40 页的 PDF。", "Choose an unlocked PDF of up to 40 pages."))
            }
            for index in 0..<pdf.pageCount {
                try Task.checkCancellation()
                guard let page = pdf.page(at: index) else { continue }
                let line = try autoreleasepool { () throws -> String in
                    if let value = page.string?.trimmed, !value.isEmpty { return value }
                    let image = page.thumbnail(of: CGSize(width: 1800, height: 1800), for: .mediaBox)
                    guard let cg = image.cgImage else { return "" }
                    return try recognize(cg)
                }
                text += line + "\n"
            }
        } else if isImg {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3000
            ]
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw AIProblem(L("无法打开图片。", "Could not open image."))
            }
            text = try recognize(image)
        } else {
            text = decodeText(data)
        }
        guard !text.trimmed.isEmpty else {
            throw AIProblem(L("未识别到文字，请使用清晰图片、PDF 或文本文件。", "No text found. Try a clear image, PDF or text file."))
        }
        guard text.count <= 60000 else {
            throw AIProblem(L("文字超过 6 万字，请分段导入。", "Split the document into sections under 60,000 characters."))
        }
        return Self(name: name, text: text.trimmed)
    }

    private static func decodeText(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        let gbEncoding = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gbEncoding)) { return gb }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    private static func recognize(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP"]
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

/// Native document picker using `asCopy: true` so iOS materializes/downloads files into our sandbox
/// before returning the URL (fixes iCloud Drive, WeChat, QQ and third-party FileProvider selection bugs).
struct NativeDocumentPicker: UIViewControllerRepresentable {
    var contentTypes: [UTType] = [.item]
    var onPick: (URL) -> Void
    var onCancel: (() -> Void)?

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: NativeDocumentPicker

        init(_ parent: NativeDocumentPicker) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else {
                parent.onCancel?()
                return
            }
            parent.onPick(url)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel?()
        }
    }
}

/// Safe drag-and-drop file loader accepting files dragged from Files app, Photos, Safari, etc.
enum DropFileLoader {
    static let acceptedTypes: [UTType] = [
        .fileURL, .pdf, .image, .plainText, .text, .utf8PlainText,
        .rtf, .json, .commaSeparatedText, .html, .xml, .data, .content, .item
    ]

    static func load(
        _ providers: [NSItemProvider],
        onFile: @escaping @MainActor (URL, String) -> Void,
        onImage: @escaping @MainActor (UIImage) -> Void,
        onError: @escaping @MainActor (String) -> Void
    ) -> Bool {
        guard let provider = providers.first else { return false }
        let preferredType: String? = {
            let ids = provider.registeredTypeIdentifiers
            if ids.contains(UTType.fileURL.identifier) { return UTType.fileURL.identifier }
            let fileCandidate = ids.first { id in
                guard let ut = UTType(id) else { return false }
                return !ut.conforms(to: .folder) && (ut.conforms(to: .pdf) || ut.conforms(to: .image) || ut.conforms(to: .text) || ut.conforms(to: .data) || ut.conforms(to: .content))
            }
            return fileCandidate ?? ids.first { id in
                guard let ut = UTType(id) else { return false }
                return !ut.conforms(to: .folder)
            }
        }()

        if let typeID = preferredType {
            provider.loadFileRepresentation(forTypeIdentifier: typeID) { tempURL, err in
                if let tempURL {
                    let info = try? tempURL.resourceValues(forKeys: [.isDirectoryKey])
                    if info?.isDirectory == true {
                        Task { @MainActor in
                            onError(L("暂不支持直接拖入文件夹。", "Folders cannot be dropped directly."))
                        }
                        return
                    }
                    let ut = UTType(typeID)
                    var displayName = (provider.suggestedName?.trimmed.isEmpty == false ? provider.suggestedName!.trimmed : tempURL.lastPathComponent)
                    let curExt = (displayName as NSString).pathExtension
                    if curExt.isEmpty {
                        let fallbackExt = !tempURL.pathExtension.isEmpty ? tempURL.pathExtension : (ut?.preferredFilenameExtension ?? "")
                        if !fallbackExt.isEmpty {
                            displayName += ".\(fallbackExt)"
                        }
                    }
                    let finalExt = (displayName as NSString).pathExtension
                    let copyURL = FileManager.default.temporaryDirectory
                        .appending(path: "vouser-drop-\(UUID().uuidString)" + (finalExt.isEmpty ? "" : ".\(finalExt)"))
                    do {
                        if FileManager.default.fileExists(atPath: copyURL.path) {
                            try FileManager.default.removeItem(at: copyURL)
                        }
                        try FileManager.default.copyItem(at: tempURL, to: copyURL)
                        Task { @MainActor in
                            onFile(copyURL, displayName)
                        }
                    } catch {
                        Task { @MainActor in
                            onError(L("无法读取拖入的文件：\(error.localizedDescription)", "Could not read dropped file: \(error.localizedDescription)"))
                        }
                    }
                    return
                }
                if provider.canLoadObject(ofClass: UIImage.self) {
                    provider.loadObject(ofClass: UIImage.self) { object, _ in
                        if let image = object as? UIImage {
                            Task { @MainActor in onImage(image) }
                        } else {
                            Task { @MainActor in onError(err?.localizedDescription ?? L("无法读取拖入的文件。", "Could not read dropped file.")) }
                        }
                    }
                    return
                }
                Task { @MainActor in
                    onError(err?.localizedDescription ?? L("无法读取拖入的文件。", "Could not read dropped file."))
                }
            }
            return true
        }

        if provider.canLoadObject(ofClass: UIImage.self) {
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                if let image = object as? UIImage {
                    Task { @MainActor in onImage(image) }
                } else {
                    Task { @MainActor in onError(L("无法读取拖入的图片。", "Could not read dropped image.")) }
                }
            }
            return true
        }
        return false
    }
}
