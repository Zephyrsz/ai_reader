import XCTest
@testable import ReaderCore

final class PDFTextIndexTests: XCTestCase {
    func testOffsetsMatchImportedTextIncludingHeadersAndBlankPages() {
        let pages = [" \n", " 一。\r\n 二。 \n", "", "三。", "\n"]
        let index = PDFTextIndex(pageTexts: pages)
        var document = ReaderDocument(title: "PDF", text: pages.enumerated().compactMap { page, text in
            let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return body.isEmpty ? nil : "[第\(page + 1)页]\n\(body)"
        }.joined(separator: "\n\n"), kind: .pdf)
        document.pageTexts = pages
        XCTAssertEqual(index.paragraphCount, document.paragraphs.count)
        XCTAssertEqual(index.paragraphRange(on: 0), 0..<0)
        XCTAssertEqual(index.paragraphRange(on: 1), 1..<3)
        XCTAssertEqual(index.paragraphRange(on: 2), 3..<3)
        XCTAssertEqual(index.paragraphRange(on: 3), 4..<5)
        XCTAssertEqual(index.page(forParagraph: 0), 1) // page header
        XCTAssertEqual(index.page(forParagraph: 2), 1)
        XCTAssertEqual(index.page(forParagraph: 3), 3) // next header
        XCTAssertEqual(index.page(forParagraph: 4), 3)
        XCTAssertNil(index.page(forParagraph: 5))
        XCTAssertEqual(index.firstBodyParagraph(on: 0), 1) // skip empty page
        XCTAssertEqual(index.firstBodyParagraph(on: 2), 4)
        XCTAssertNil(index.firstBodyParagraph(on: 4)) // don't restart at the beginning
        XCTAssertEqual(index.paragraphRange(on: -1), 0..<0)
    }

    func testReadingStartPrefersCurrentParagraphWithinPage() {
        let index = PDFTextIndex(pageTexts: ["一。\n二。", "", "三。"])
        XCTAssertEqual(index.readingParagraph(on: 0, preferred: 2), 2)
        XCTAssertEqual(index.readingParagraph(on: 0, preferred: 4), 1)
        XCTAssertEqual(index.readingParagraph(on: 1, preferred: 2), 4)
        XCTAssertNil(index.readingParagraph(on: 3, preferred: 2))
    }

    func testEmptyAndUnicodePages() {
        let empty = PDFTextIndex(pageTexts: ["", " \n"])
        XCTAssertEqual(empty.paragraphCount, 0)
        XCTAssertNil(empty.firstBodyParagraph(on: 0))
        XCTAssertNil(empty.page(forParagraph: 0))
        let index = PDFTextIndex(pageTexts: ["👨‍👩‍👧‍👦。\u{2028}次。", "続き。"])
        XCTAssertEqual(index.paragraphRange(on: 0), 1..<3)
        XCTAssertEqual(index.paragraphRange(on: 1), 4..<5)
    }
}
