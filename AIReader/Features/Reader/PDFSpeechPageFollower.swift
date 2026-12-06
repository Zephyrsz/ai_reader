import SwiftUI
import PDFKit
import ReaderCore

/// Speech updates stay outside the PDF canvas. Highlights are transient
/// selections; no annotations or changes are written to the original PDF.
@MainActor
struct PDFSpeechPageFollower: View {
    @Environment(AppStore.self) private var store
    let document: ReaderDocument
    let index: PDFTextIndex
    @Binding var page: Int
    let pdfView: PDFView?
    let locateRequest: Int
    @State private var handledLocateRequest = 0

    var body: some View {
        Color.clear.frame(height: 0).accessibilityHidden(true)
            .onChange(of: store.playback.highlightedSegmentIndex) { _, _ in update(follow: store.preferences.followSpeech) }
            .onChange(of: store.playback.documentID) { _, _ in update(follow: false) }
            .onChange(of: locateRequest) { _, _ in update(follow: true) }
            .task(id: pdfView.map(ObjectIdentifier.init)) {
                await Task.yield()
                update(follow: store.preferences.followSpeech || locateRequest != handledLocateRequest)
            }
    }

    private func update(follow: Bool) {
        let sentence = store.playback.documentID == document.id ? store.playback.highlightedSentence : nil
        guard let sentence else { pdfView?.highlightedSelections = nil; return }
        if let pdf = pdfView?.document {
            let selections = PDFSpeechHighlight.selections(for: sentence, in: pdf, index: index)
            pdfView?.highlightedSelections = selections
            if follow, let first = selections.first, let pdfView {
                // Scrolling for every sentence makes the page jump and redraw.
                // Move only when the sentence is off screen or was asked for.
                if locateRequest != handledLocateRequest || !PDFSpeechHighlight.isVisible(first, in: pdfView) { pdfView.go(to: first) }
                handledLocateRequest = locateRequest
            }
        }
        if follow, let next = index.page(forParagraph: sentence.paragraphIndex), next != page { page = next }
    }
}

@MainActor
enum PDFSpeechHighlight {
    static func isVisible(_ selection: PDFSelection, in view: PDFView) -> Bool {
        guard let page = selection.pages.first else { return false }
        let rect = view.convert(selection.bounds(for: page), from: page)
        return rect.minY >= view.bounds.minY + 24 && rect.maxY <= view.bounds.maxY - 24
    }

    static func selections(for sentence: SpeechSegment, in pdf: PDFDocument, index: PDFTextIndex) -> [PDFSelection] {
        var selections: [PDFSelection] = []
        // Read only pages touched by this sentence, and map character offsets
        // to PDFKit's UTF-16 offsets. Searching for the text would highlight the
        // wrong occurrence when a word or sentence repeats.
        let pages = Set(sentence.sourceRanges.compactMap { index.page(forParagraph: $0.paragraphIndex) })
        for pageNumber in pages.sorted() {
            guard let page = pdf.page(at: pageNumber), let text = page.string else { continue }
            let lines = text.components(separatedBy: .newlines)
            var offset = 0, paragraph = index.paragraphRange(on: pageNumber).lowerBound
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                defer { offset += line.utf16.count + 1 }
                guard !trimmed.isEmpty else { continue }
                let leading = line.prefix { $0.isWhitespace }.utf16.count
                for source in sentence.sourceRanges where source.paragraphIndex == paragraph {
                    guard source.range.lowerBound >= 0, source.range.upperBound <= trimmed.count else { continue }
                    let start = trimmed.index(trimmed.startIndex, offsetBy: source.range.lowerBound)
                    let end = trimmed.index(trimmed.startIndex, offsetBy: source.range.upperBound)
                    let local = NSRange(start..<end, in: trimmed)
                    if let selection = page.selection(for: NSRange(location: offset + leading + local.location, length: local.length)) {
                        selection.color = UIColor.systemBlue.withAlphaComponent(0.24)
                        selections.append(selection)
                    }
                }
                paragraph += 1
            }
        }
        return selections
    }
}
