import Foundation

/// Maps page-local text to the persisted import format: one [第N页] header
/// followed by trimmed, nonempty paragraphs for each nonempty PDF page.
/// Only integer ranges are retained; PDF text is not duplicated in this index.
public struct PDFTextIndex: Sendable {
    private let bodies: [Range<Int>]
    public let paragraphCount: Int

    public init(pageTexts: [String]) {
        var offset = 0
        bodies = pageTexts.map { text in
            let count = Self.paragraphs(in: text).count
            guard count > 0 else { return offset..<offset }
            offset += 1 // Imported page heading occupies a global paragraph.
            let start = offset
            offset += count
            return start..<offset
        }
        paragraphCount = offset
    }

    public static func paragraphs(in text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public func paragraphRange(on page: Int) -> Range<Int> {
        bodies.indices.contains(page) ? bodies[page] : 0..<0
    }

    public func page(forParagraph paragraph: Int) -> Int? {
        guard paragraph >= 0, paragraph < paragraphCount else { return nil }
        return bodies.firstIndex { !$0.isEmpty && paragraph >= $0.lowerBound - 1 && paragraph < $0.upperBound }
    }

    /// Prefer a visible/restored body paragraph on this page; otherwise start
    /// at its first body paragraph or advance past blank pages.
    public func readingParagraph(on page: Int, preferred: Int) -> Int? {
        let range = paragraphRange(on: page)
        return range.contains(preferred) ? preferred : firstBodyParagraph(on: page)
    }

    /// Blank pages advance to the next readable page. Trailing blank pages
    /// return nil so a new playback session cannot accidentally restart the book.
    public func firstBodyParagraph(on page: Int) -> Int? {
        guard bodies.indices.contains(page) else { return nil }
        return bodies[page...].first(where: { !$0.isEmpty })?.lowerBound
    }
}
