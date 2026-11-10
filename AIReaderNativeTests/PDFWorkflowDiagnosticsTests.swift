import XCTest
import PDFKit
import UIKit
import ReaderCore

/// Optional device-sourced fixture lives only in the test app's Documents directory.
/// The private PDF and its extracted text must never be checked into the repository.
final class PDFWorkflowDiagnosticsTests: XCTestCase {
    private func fixtureDirectory() throws -> URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PDFDiagnosticSource", isDirectory: true)
        guard FileManager.default.fileExists(atPath: url.appendingPathComponent("original.pdf").path) else {
            throw XCTSkip("Copy a diagnostic PDF and document.json into Documents/PDFDiagnosticSource first")
        }
        return url
    }

    func testActualPDFExtractionMatchesImportedPageRecords() async throws {
        let directory = try fixtureDirectory()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let record = try decoder.decode(ReaderDocument.self, from: Data(contentsOf: directory.appendingPathComponent("document.json")))
        let start = Date()
        let pdf = try XCTUnwrap(PDFDocument(url: directory.appendingPathComponent("original.pdf")))
        XCTAssertFalse(pdf.isLocked)
        XCTAssertEqual(pdf.pageCount, record.pageTexts.count)
        let opened = Date()
        var extracted: [String] = []
        for index in 0..<pdf.pageCount {
            try autoreleasepool {
                let page = try XCTUnwrap(pdf.page(at: index))
                let text = page.string ?? ""
                XCTAssertEqual(text, record.pageTexts[index], "Imported text mismatch at page \(index + 1)")
                extracted.append(text)
            }
        }
        let text = extracted.enumerated().compactMap { index, pageText -> String? in
            let body = pageText.trimmingCharacters(in: .whitespacesAndNewlines)
            return body.isEmpty ? nil : "[第\(index + 1)页]\n\(body)"
        }.joined(separator: "\n\n")
        XCTAssertEqual(text, record.text)
        let paragraphs = record.paragraphs
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PDFDiagnostics-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try LibraryRepository(root: root)
        let imported = try await repository.importDocument(sourceURL: directory.appendingPathComponent("original.pdf"), text: text, kind: .pdf, pageTexts: extracted)
        try await repository.setPosition(id: imported.id, position: ReadingPosition(pageIndex: pdf.pageCount - 1, progress: 1))
        let restored = try LibraryRepository(root: root)
        let snapshot = await restored.snapshot()
        let saved = try XCTUnwrap(snapshot.documents.first)
        XCTAssertEqual(saved.pageTexts, record.pageTexts)
        XCTAssertEqual(saved.position.pageIndex, pdf.pageCount - 1)
        print("PDF_DIAGNOSTIC extraction pages=\(pdf.pageCount) paragraphs=\(paragraphs.count) characters=\(text.count) open_s=\(opened.timeIntervalSince(start)) extraction_and_repository_s=\(Date().timeIntervalSince(opened))")
    }

    @MainActor
    func testActualPDFKitRendersEveryPageAndNavigatesFirstMiddleLast() throws {
        let directory = try fixtureDirectory()
        let pdf = try XCTUnwrap(PDFDocument(url: directory.appendingPathComponent("original.pdf")))
        let start = Date()
        for index in 0..<pdf.pageCount {
            try autoreleasepool {
                let page = try XCTUnwrap(pdf.page(at: index))
                let bounds = page.bounds(for: .mediaBox)
                XCTAssertGreaterThan(bounds.width, 0)
                XCTAssertGreaterThan(bounds.height, 0)
                let image = page.thumbnail(of: CGSize(width: 180, height: 250), for: .mediaBox)
                XCTAssertNotNil(image.cgImage, "No bitmap at page \(index + 1)")
                if [0, pdf.pageCount / 2, pdf.pageCount - 1].contains(index) {
                    let attachment = XCTAttachment(image: image)
                    attachment.name = "PDF-native-page-\(index + 1)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 430, height: 932))
        let controller = UIViewController()
        window.rootViewController = controller
        let view = PDFView(frame: window.bounds)
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        controller.view.addSubview(view)
        window.isHidden = false
        defer { view.document = nil; window.isHidden = true }
        view.document = pdf
        view.layoutIfNeeded()
        for index in [0, pdf.pageCount / 2, pdf.pageCount - 1, 0] {
            view.go(to: try XCTUnwrap(pdf.page(at: index)))
            view.layoutIfNeeded()
            XCTAssertEqual(pdf.index(for: try XCTUnwrap(view.currentPage)), index)
        }
        print("PDF_DIAGNOSTIC rendering pages=\(pdf.pageCount) render_and_navigation_s=\(Date().timeIntervalSince(start))")
    }
}
