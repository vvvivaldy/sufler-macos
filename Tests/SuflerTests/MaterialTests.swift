import AppKit
import PDFKit
import XCTest

@testable import Sufler

final class MaterialTests: XCTestCase {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }

    func testTextAndOffice() throws {
        let phrase = "Пилот стартует в понедельник."
        for ext in ["md", "txt", "csv", "tsv", "markdown"] {
            let url = dir.appendingPathComponent("Тест." + ext)
            try phrase.write(to: url, atomically: true, encoding: .utf8)
            XCTAssertEqual(try DocumentReader.read(url).text, phrase)
        }
        let attributed = NSAttributedString(string: phrase)
        for (type, ext) in [(NSAttributedString.DocumentType.rtf, "rtf"), (.officeOpenXML, "docx")] {
            let url = dir.appendingPathComponent("План команды." + ext)
            let data = try attributed.data(
                from: NSRange(location: 0, length: attributed.length), documentAttributes: [.documentType: type])
            try data.write(to: url)
            XCTAssertEqual(try DocumentReader.read(url).text, phrase)
        }
    }

    func testPresentation() throws {
        let folder = dir.appendingPathComponent("ppt/slides")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for i in [1, 10, 2] {
            let xml =
                #"<a:p xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:r><a:t>Слайд \#(i)</a:t></a:r></a:p>"#
            try xml.write(to: folder.appendingPathComponent("slide\(i).xml"), atomically: true, encoding: .utf8)
        }
        let zip = Process()
        zip.currentDirectoryURL = dir
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", "-r", "slides.pptx", "ppt"]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        let doc = try DocumentReader.read(dir.appendingPathComponent("slides.pptx"))
        XCTAssertEqual(doc.text.compactSpaces, "Слайд 1 Слайд 2 Слайд 10")
    }

    func testPDF() throws {
        let path = dir.appendingPathComponent("План.pdf")
        var rect = CGRect(x: 0, y: 0, width: 500, height: 300)
        let ctx = try XCTUnwrap(CGContext(path as CFURL, mediaBox: &rect, nil))
        ctx.beginPDFPage(nil)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: "Пилот начнётся 17 июля.", attributes: [.font: NSFont.systemFont(ofSize: 16)]))
        ctx.textPosition = CGPoint(x: 25, y: 120)
        CTLineDraw(line, ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        XCTAssertTrue(try DocumentReader.read(path).text.contains("17 июля"))
    }

    func testLongText() {
        let text = String(repeating: "Контекст. ", count: 5000) + "Контрольное значение Аметист стоит 3800 рублей."
        let index = MaterialIndex([Material(name: "План", text: text)])
        XCTAssertTrue(index.search("Сколько стоит Аметист?").first?.text.contains("3800") == true)
        XCTAssertLessThanOrEqual(index.search("Контекст").count, 4)
        XCTAssertTrue(index.search("Беспозвоночные").isEmpty)
    }
}
