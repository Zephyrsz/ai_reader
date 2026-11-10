import XCTest
import SwiftUI
import PDFKit
@testable import AIReader

@MainActor
final class PDFOriginalViewTests: XCTestCase {
    func testSavedPageSurvivesInitialSwiftUILayout() async throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        let data = renderer.pdfData { context in
            for number in 1...3 {
                context.beginPage()
                ("Page \(number)" as NSString).draw(at: CGPoint(x: 40, y: 80), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
        }
        let document = try XCTUnwrap(PDFDocument(data: data))
        var page = 1
        var view: PDFView?
        let root = PDFOriginalView(document: document, pdfView: Binding(get: { view }, set: { view = $0 }),
                                   pageIndex: Binding(get: { page }, set: { page = $0 })) { page = $0 }
        let controller = UIHostingController(rootView: root)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        controller.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        let pdfView = try XCTUnwrap(view)
        XCTAssertEqual(page, 1, "Initial PDFView layout must not overwrite the saved page with page zero")
        XCTAssertEqual(document.index(for: try XCTUnwrap(pdfView.currentPage)), 1)
    }
}
