import XCTest
import UIKit

final class PDFWorkflowDiagnosticsTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["AI_READER_TEST_LIBRARY"] = "UITests-PDFDiagnostics"
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
    }

    func testContinuousPDFSpeechHighlightsTextAndLocatesOriginalPage() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("Continuous-Reading-\(UUID()).pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        try renderer.writePDF(to: source) { context in
            for number in 1...2 {
                context.beginPage()
                let lines = number == 1 ? ["今天我们把原本换行的", "一段中文连在一起", "完整地朗读出来。", "然后自然地朗读下一句。"] : ["这是第二页的正文。"]
                for (line, text) in lines.enumerated() {
                    (text as NSString).draw(at: CGPoint(x: 40, y: 80 + line * 42), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
                }
            }
        }
        defer { try? FileManager.default.removeItem(at: source) }
        app.open(source)
        XCTAssertTrue(app.buttons["开始导入"].waitForExistence(timeout: 5))
        app.buttons["开始导入"].tap()
        XCTAssertTrue(app.buttons["import.confirm"].waitForExistence(timeout: 10))
        app.buttons["import.confirm"].tap()
        XCTAssertTrue(app.buttons["import.openImported"].waitForExistence(timeout: 10))
        app.buttons["import.openImported"].tap()
        let play = app.buttons["reader.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        app.segmentedControls.buttons["文本"].tap()
        let text = app.textViews["reader.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertEqual(text.value as? String, "今天我们把原本换行的一段中文连在一起完整地朗读出来。")
        play.tap()
        let status = app.staticTexts["reader.speechStatus"]
        let playing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "正在朗读"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 90), .completed)
        play.tap()
        XCTAssertEqual(status.label, "已暂停")
        XCTAssertEqual(app.buttons["reader.currentPosition"].label, "当前阅读位置")
        for (name, showOriginal) in [("Continuous-text-selection-highlight", false), ("Continuous-PDF-selection-highlight", true)] {
            if showOriginal { app.buttons["reader.currentPosition"].tap() }
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertTrue(app.segmentedControls.buttons["原文"].isSelected)
        app.buttons["下一页"].tap()
        XCTAssertEqual(app.textFields["页"].value as? String, "2")
        app.buttons["reader.currentPosition"].tap()
        XCTAssertEqual(app.textFields["页"].value as? String, "1")
        app.buttons["reader.appearance"].tap()
        let follow = app.switches["appearance.followSpeech"]
        XCTAssertTrue(follow.waitForExistence(timeout: 5))
        if !follow.isHittable { app.swipeUp() }
        if follow.value as? String == "1" {
            follow.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        }
        let followingOff = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "0"), object: follow)
        XCTAssertEqual(XCTWaiter.wait(for: [followingOff], timeout: 5), .completed)
        app.buttons["appearance.done"].tap()
        app.buttons["reader.currentPosition"].tap()
        app.segmentedControls.buttons["文本"].tap()
        app.buttons["下一页"].tap()
        app.segmentedControls.buttons["原文"].tap()
        XCTAssertEqual(app.textFields["页"].value as? String, "2", "A consumed locate request must not override manual navigation when following is off")
        app.buttons["reader.currentPosition"].tap()
        XCTAssertEqual(app.textFields["页"].value as? String, "1")
        app.buttons["reader.stop"].tap()
        XCTAssertFalse(app.buttons["reader.currentPosition"].exists)
    }

    func testActualImportedPDFOpensFromLibrary() throws {
        app.tabBars.buttons["文件库"].tap()
        let row = app.buttons.containing(.staticText, identifier: "PDF Diagnostic Fixture").firstMatch
        guard row.waitForExistence(timeout: 5) else { throw XCTSkip("Seed UITests-PDFDiagnostics with the private diagnostic record before running") }
        let start = Date()
        row.tap()
        XCTAssertTrue(app.segmentedControls.buttons["原文"].waitForExistence(timeout: 15), "Reader must respond after opening the imported PDF")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "PDF-actual-default-reader"
        attachment.lifetime = .keepAlways
        add(attachment)
        print("PDF_DIAGNOSTIC actual_default_reader_s=\(Date().timeIntervalSince(start))")
        XCTAssertTrue(app.segmentedControls.buttons["原文"].isSelected, "PDF must open directly in PDFKit")
        XCTAssertTrue(app.textFields["页"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["页"].value as? String, "1")
        app.segmentedControls.buttons["文本"].tap()
        XCTAssertTrue(app.staticTexts["没有可提取的文字"].waitForExistence(timeout: 5))
        app.segmentedControls.buttons["原文"].tap()
        app.buttons["页面"].tap()
        app.buttons["第 2 页"].tap()
        XCTAssertEqual(app.textFields["页"].value as? String, "2")
        app.segmentedControls.buttons["文本"].tap()
        XCTAssertTrue(app.textViews["reader.text"].waitForExistence(timeout: 5))
        XCTAssertLessThan(app.staticTexts.count, 180, "Text mode must expose only one PDF page")
        app.buttons["reader.back"].tap()
        row.tap()
        XCTAssertTrue(app.textFields["页"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["页"].value as? String, "2")
        XCTAssertTrue(app.segmentedControls.buttons["原文"].isSelected)
    }

    func testSmallPDFOriginalNavigationAndTextPageIsolation() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent("PDF-Page-Isolation-\(UUID()).pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        try renderer.writePDF(to: source) { context in
            for page in 1...3 {
                context.beginPage()
                ("PDF-PAGE-\(page)-BODY" as NSString).draw(at: CGPoint(x: 50, y: 80), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
                if page == 1 {
                    for line in 1...25 {
                        ("Context line \(line)" as NSString).draw(at: CGPoint(x: 50, y: 100 + line * 22), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
                    }
                    ("PDF-PAGE-1-SEARCH-END" as NSString).draw(at: CGPoint(x: 50, y: 720), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
                }
            }
        }
        defer { try? FileManager.default.removeItem(at: source) }
        app.open(source)
        XCTAssertTrue(app.buttons["开始导入"].waitForExistence(timeout: 5))
        app.buttons["开始导入"].tap()
        XCTAssertTrue(app.buttons["import.confirm"].waitForExistence(timeout: 10))
        app.buttons["import.confirm"].tap()
        XCTAssertTrue(app.buttons["import.openImported"].waitForExistence(timeout: 10))
        app.buttons["import.openImported"].tap()
        XCTAssertTrue(app.segmentedControls.buttons["原文"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.segmentedControls.buttons["原文"].isSelected)
        let pageField = app.textFields["页"]
        XCTAssertTrue(pageField.waitForExistence(timeout: 5))
        XCTAssertEqual(pageField.value as? String, "1")
        app.buttons["页面"].tap()
        app.buttons["第 2 页"].tap()
        XCTAssertEqual(pageField.value as? String, "2")
        app.buttons["页面"].tap()
        app.buttons["第 3 页"].tap()
        XCTAssertEqual(pageField.value as? String, "3")
        app.buttons["上一页"].tap()
        XCTAssertEqual(pageField.value as? String, "2")
        app.segmentedControls.buttons["文本"].tap()
        XCTAssertTrue(app.staticTexts["第 2 / 3 页"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textViews["PDF-PAGE-2-BODY"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "PDF-page-2-text-isolation"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertFalse(app.textViews.containing(NSPredicate(format: "label CONTAINS %@", "PDF-PAGE-1-BODY")).firstMatch.exists, "Text mode labels page 2 but still builds page 1; current text content is not paginated")
        XCTAssertFalse(app.textViews["PDF-PAGE-3-BODY"].exists, "Text mode must not build every PDF page at once")
        app.buttons["下一页"].tap()
        XCTAssertTrue(app.textViews["PDF-PAGE-3-BODY"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["下一页"].isEnabled)
        app.buttons["reader.find"].tap()
        app.textFields["reader.searchField"].tap()
        app.textFields["reader.searchField"].typeText("PDF-PAGE-1-SEARCH-END")
        XCTAssertTrue(app.staticTexts["第 1 / 3 页"].waitForExistence(timeout: 10))
        let matchVisible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: app.textViews.containing(NSPredicate(format: "label CONTAINS %@", "PDF-PAGE-1-SEARCH-END")).firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [matchVisible], timeout: 5), .completed, "Cross-page search must scroll the matched paragraph into view")
        let searchAttachment = XCTAttachment(screenshot: app.screenshot())
        searchAttachment.name = "PDF-cross-page-search-visible"
        searchAttachment.lifetime = .keepAlways
        add(searchAttachment)
        app.buttons["清除查找"].tap()
        app.buttons["reader.find"].tap()
        app.buttons["更多操作"].tap()
        app.buttons["添加书签"].tap()
        app.buttons["更多操作"].tap()
        app.buttons["目录与书签"].tap()
        XCTAssertTrue(app.staticTexts["书签"].waitForExistence(timeout: 5))
        let bookmarkExcerpt = String((["PDF-PAGE-1-BODY"] + (1...25).map { "Context line \($0)" }).joined(separator: "\n").prefix(120))
        XCTAssertTrue(app.staticTexts[bookmarkExcerpt].waitForExistence(timeout: 5))
        app.navigationBars["目录与书签"].buttons["完成"].tap()
    }
}
