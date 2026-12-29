import Foundation
import PDFKit
import UIKit
import ImageIO
import UniformTypeIdentifiers
import Vision

struct AIFile: Identifiable {
    let id = UUID()
    let name: String
    var text: String

    static let maxBytes = 20 * 1024 * 1024

    static func read(_ url: URL) async throws -> Self {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let info = try? url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
        if let size = info?.fileSize, size > Self.maxBytes {
            throw AIProblem(L("请选择不超过 20 MB 的文件。", "Choose a file up to 20 MB."))
        }
        let data = try Data(contentsOf: url)
        let type = info?.contentType ?? UTType(filenameExtension: url.pathExtension)
        return try await extract(data, type: type, name: url.lastPathComponent)
    }

    static func extract(_ data: Data, type: UTType?, name: String) async throws -> Self {
        guard data.count <= Self.maxBytes else {
            throw AIProblem(L("请选择不超过 20 MB 的文件。", "Choose a file up to 20 MB."))
        }
        let supported: [UTType] = [.pdf, .image, .text, .plainText, .utf8PlainText, .rtf, .json, .commaSeparatedText, .html, .xml]
        if let type,
           !supported.contains(where: { type.conforms(to: $0) }),
           type.preferredFilenameExtension?.lowercased() != "md" {
            throw AIProblem(L("仅支持常见的 PDF、图片或文本文件（如 TXT、MD、JSON、CSV、RTF、HTML）。",
                              "Only common PDF, image or text files (TXT, MD, JSON, CSV, RTF, HTML) are supported."))
        }
        var text = ""
        if type?.conforms(to: .pdf) == true {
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
        } else if type?.conforms(to: .image) == true {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3000]
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw AIProblem(L("无法打开图片。", "Could not open image."))
            }
            text = try recognize(image)
        } else {
            text = String(data: data, encoding: .utf8) ?? ""
        }
        guard !text.trimmed.isEmpty else { throw AIProblem(L("未识别到文字，请使用清晰图片、PDF 或 UTF-8 文本。", "No text found. Try a clear image, PDF or UTF-8 text.")) }
        guard text.count <= 60000 else { throw AIProblem(L("文字超过 6 万字，请分段导入。", "Split the document into sections under 60,000 characters.")) }
        return Self(name: name, text: text.trimmed)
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
