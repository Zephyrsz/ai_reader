import XCTest
import SwiftUI
import PDFKit
import ReaderCore
@testable import AIReader

@MainActor
final class PDFOriginalViewTests: XCTestCase {
    func testSpeechHighlightUsesExactRepeatedOccurrenceAndSpansPDFLines() throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        let data = renderer.pdfData { context in
            context.beginPage()
            for (line, text) in ["Repeat!", "A continuous", "sentence!", "Repeat!"].enumerated() {
                (text as NSString).draw(at: CGPoint(x: 40, y: 80 + line * 50), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
        }
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let raw = try XCTUnwrap(page.string)
        var document = ReaderDocument(title: "PDF", text: "[第1页]\n" + raw, kind: .pdf)
        document.pageTexts = [raw]
        let index = PDFTextIndex(pageTexts: document.pageTexts)
        let segments = JapaneseSpeechSegmenter.segments(document: document)
        XCTAssertEqual(segments.map(\.text), ["Repeat!", "A continuous sentence!", "Repeat!"])
        let first = try XCTUnwrap(PDFSpeechHighlight.selections(for: segments[0], in: pdf, index: index).first)
        let last = try XCTUnwrap(PDFSpeechHighlight.selections(for: segments[2], in: pdf, index: index).first)
        XCTAssertEqual(first.string, last.string)
        XCTAssertNotEqual(first.bounds(for: page), last.bounds(for: page), "Repeated text must not highlight its first occurrence again")
        let acrossLines = PDFSpeechHighlight.selections(for: segments[1], in: pdf, index: index)
        XCTAssertEqual(acrossLines.map { $0.string ?? "" }, ["A continuous", "sentence!"])
        XCTAssertTrue(acrossLines.allSatisfy { $0.color != nil })
    }

    func testTextRangeRevealScrollsToSentenceBelowViewport() async throws {
        let text = String(repeating: "本文を読みます。\n", count: 70) + "ここが現在の読み上げ位置です。"
        let attributed = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 22)])
        let range = (text as NSString).range(of: "ここが現在の読み上げ位置です。")
        let content = ScrollView {
            ReaderParagraphText(text: attributed, identifier: "range-reveal", reveal: ReaderTextReveal(range: range, token: "locate-1"))
        }
        let controller = UIHostingController(rootView: content)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 500))
        window.rootViewController = controller; window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        controller.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        func textView(in view: UIView) -> UITextView? {
            if let text = view as? UITextView { return text }
            return view.subviews.lazy.compactMap { textView(in: $0) }.first
        }
        let view = try XCTUnwrap(textView(in: controller.view))
        let glyphs = view.layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let bounds = view.layoutManager.boundingRect(forGlyphRange: glyphs, in: view.textContainer)
        let visible = view.convert(bounds, to: window)
        XCTAssertGreaterThan(visible.minY, 0)
        XCTAssertLessThan(visible.maxY, window.bounds.height, "Reveal the current sentence, not just the beginning of its merged paragraph")
    }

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
