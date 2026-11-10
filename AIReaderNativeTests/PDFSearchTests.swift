import XCTest
import PDFKit
import UIKit
@testable import AIReader

@MainActor
final class PDFSearchTests: XCTestCase {
    func testSearchReturnsFirstPageAndFinalCountAndCancelsPreviousQuery() async throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        let data = renderer.pdfData { context in
            for text in ["Alpha Alpha", "Beta"] {
                context.beginPage()
                (text as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 20)])
            }
        }
        let document = try XCTUnwrap(PDFDocument(data: data))
        let search = PDFSearchSession()
        var emptyFinished = false
        search.search("", in: document) { count, _, done in
            XCTAssertEqual(count, 0)
            emptyFinished = done
        }
        XCTAssertTrue(emptyFinished)
        let finished = expectation(description: "Asynchronous search completed")
        var firstPage: Int?
        var finalCount = 0
        search.search("Alpha", in: document) { count, first, done in
            if let page = first?.pages.first { firstPage = document.index(for: page) }
            if done { finalCount = count; finished.fulfill() }
        }
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertEqual(firstPage, 0)
        XCTAssertEqual(finalCount, 2)
        var staleCallbacks = 0
        search.search("Alpha", in: document) { _, _, _ in staleCallbacks += 1 }
        search.cancel()
        let countAtCancellation = staleCallbacks
        let replacement = expectation(description: "Replacement query completed")
        search.search("Beta", in: document) { count, first, done in
            if let page = first?.pages.first { firstPage = document.index(for: page) }
            if done { finalCount = count; replacement.fulfill() }
        }
        await fulfillment(of: [replacement], timeout: 5)
        XCTAssertEqual(staleCallbacks, countAtCancellation)
        XCTAssertEqual(firstPage, 1)
        XCTAssertEqual(finalCount, 1)
        search.cancel()
    }
}
