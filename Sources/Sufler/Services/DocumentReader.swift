import AppKit
import Foundation
import PDFKit

enum DocumentReader {
    static let extensions = ["pdf", "txt", "md", "markdown", "csv", "tsv", "rtf", "docx", "pptx"]
    static let limit = 2_000_000

    static func read(_ url: URL) throws -> Material {
        let ext = url.pathExtension.lowercased()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, (info.fileSize ?? 0) <= 64 * 1024 * 1024 else {
            throw Issue("Выберите отдельный файл до 64 МБ.")
        }
        let raw: String
        switch ext {
        case "pdf":
            guard let pdf = PDFDocument(url: url), !pdf.isLocked else {
                throw Issue("PDF повреждён или защищён паролем.")
            }
            var pages = ""
            for i in 0..<pdf.pageCount {
                if let s = pdf.page(at: i)?.string { pages += s + "\n\n" }
                if pages.utf8.count > limit * 4 { throw Issue("Разделите PDF на несколько файлов.") }
            }
            raw = pages
        case "docx", "pptx":
            let files: [String]
            if ext == "pptx" {
                let listing = try unzip(["-Z1", url.path])
                files = String(decoding: listing, as: UTF8.self).components(separatedBy: "\n")
                    .filter { $0.range(of: #"^ppt/slides/slide[0-9]+\.xml$"#, options: .regularExpression) != nil }
                    .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                guard files.count <= 350 else { throw Issue("В одной презентации должно быть не больше 350 слайдов.") }
            } else {
                files = ["word/document.xml"]
            }
            var content = ""
            for file in files {
                let xml = try unzip(["-p", url.path, file])
                let doc = OfficeText()
                let parser = XMLParser(data: xml)
                parser.delegate = doc
                parser.shouldResolveExternalEntities = false
                guard parser.parse() else { throw Issue("Не удалось прочитать структуру документа.") }
                content += doc.text + "\n\n"
                guard content.utf8.count <= limit * 4 else { throw Issue("Документ слишком большой.") }
            }
            raw = content
        case "rtf":
            raw = try NSAttributedString(
                data: Data(contentsOf: url), options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
            ).string
        case "txt", "md", "markdown", "csv", "tsv":
            let data = try Data(contentsOf: url)
            guard
                let text = String(data: data, encoding: .utf8)
                    ?? ((data.starts(with: [255, 254]) || data.starts(with: [254, 255]))
                        ? String(data: data, encoding: .utf16) : String(data: data, encoding: .windowsCP1251))
            else {
                throw Issue("Сохраните текст в кодировке UTF-8.")
            }
            raw = text
        default: throw Issue("Формат .\(ext) не поддерживается.")
        }
        let text = raw.clean
        guard !text.isEmpty else { throw Issue("Текст не найден. Для скана сначала выполните OCR.") }
        guard text.count <= limit else { throw Issue("Разделите документ на файлы до 2 млн символов.") }
        return Material(name: url.lastPathComponent, text: text)
    }

    private static func unzip(_ args: [String]) throws -> Data {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = args
        process.standardOutput = pipe
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        let handle = pipe.fileHandleForReading
        defer { try? handle.close() }
        var result = Data()
        while let part = try handle.read(upToCount: 65536), !part.isEmpty {
            result.append(part)
            if result.count > 25_000_000 {
                process.terminate()
                throw Issue("Слишком большой документ внутри архива.")
            }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Issue("Не удалось открыть документ Office.") }
        return result
    }
}

private final class OfficeText: NSObject, XMLParserDelegate {
    var text = ""
    var reading = false
    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String]
    ) {
        if ["w:t", "a:t"].contains(name) { reading = true }
        if ["w:tab", "w:br", "a:br"].contains(name) { text.append(" ") }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { if reading { text += string } }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if ["w:t", "a:t"].contains(name) { reading = false }
        if ["w:p", "a:p"].contains(name) { text.append("\n") }
    }
}
