import SwiftUI
import ReaderCore

/// PDF callers supply only the current page. Paragraph IDs remain compatible
/// with existing speech, bookmarks and persisted reading positions.
@MainActor
struct ReaderTextContent: View {
    @Environment(AppStore.self) private var store
    @ScaledMetric(relativeTo: .body) private var bodyScale = 1.0
    let document: ReaderDocument
    let paragraphs: [String]
    var paragraphOffset = 0
    /// Supplied for whole-text documents so scrolling and speech updates do
    /// not rebuild every block of a long text.
    var precomputedBlocks: [ReadingTextBlock]? = nil
    let query: String
    @Binding var textProgress: Double
    @Binding var currentParagraph: Int
    @Binding var targetParagraph: Int?
    @Binding var showingBookmarks: Bool

    private var blocks: [ReadingTextBlock] {
        precomputedBlocks ?? ReadingTextBlock.blocks(paragraphs: paragraphs, paragraphOffset: paragraphOffset, joinSoftLines: document.kind == .pdf)
    }

    private func blockID(containing paragraph: Int) -> Int {
        blocks.first { $0.sources.contains { $0.paragraphIndex == paragraph } }?.sources.first?.paragraphIndex ?? paragraph
    }

    var body: some View {
        let blocks = blocks
        let searchBlock = query.isEmpty ? nil : blocks.first { $0.text.range(of: query, options: .caseInsensitive) != nil }?.sources.first?.paragraphIndex
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if paragraphs.isEmpty { ContentUnavailableView("没有可提取的文字", systemImage: "doc.text.magnifyingglass", description: Text("此 PDF 仍可在原文模式查看。扫描页不提供本地 OCR。")) }
                else {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(blocks.indices, id: \.self) { blockIndex in
                            let block = blocks[blockIndex]
                            let index = block.sources.first?.paragraphIndex ?? paragraphOffset
                            ReaderParagraphText(text: attributedBlock(block), identifier: blockIndex == 0 ? "reader.text" : "reader.paragraph.\(index)", reveal: reveal(in: block, searchBlock: searchBlock))
                                .background(ParagraphFrameReporter(index: index))
                                .id(index)
                        }
                    }
                    .scrollTargetLayout()
                    .frame(maxWidth: 680, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .background(GeometryReader { geometry in Color.clear.preference(key: ContentMetricsKey.self, value: ContentMetrics(top: geometry.frame(in: .named("readerScroll")).minY, height: geometry.size.height)) })
                }
            }
            .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 28)
        }
        .coordinateSpace(name: "readerScroll")
        .scrollPosition(id: $scrollTarget, anchor: .top)
        .background(GeometryReader { geometry in Color.clear.preference(key: ViewportHeightKey.self, value: geometry.size.height) })
        .onPreferenceChange(ContentMetricsKey.self) { metrics in
            guard document.kind != .pdf else { return }
            if metrics.height <= visibleHeight { textProgress = 1 }
            else { textProgress = min(max(-metrics.top / (metrics.height - visibleHeight), 0), 1) }
        }
        .onPreferenceChange(ParagraphFramesKey.self) { frames in
            guard let firstVisible = frames.filter({ $0.value <= 0 }).max(by: { $0.value < $1.value })?.key
                    ?? frames.min(by: { $0.value < $1.value })?.key else { return }
            currentParagraph = firstVisible
        }
        .onPreferenceChange(ViewportHeightKey.self) { height in
            visibleHeight = height
        }
        .task(id: paragraphs.isEmpty) {
            guard !paragraphs.isEmpty else { return }
            let match = query.isEmpty ? nil : blocks.first { $0.text.range(of: query, options: .caseInsensitive) != nil }?.sources.first?.paragraphIndex
            let index = match ?? (document.kind == .pdf ? currentParagraph : document.position.paragraphIndex)
            // A new page already carries the query, so onChange alone cannot
            // reveal a match below the fold. Wait for the new scroll layout.
            await Task.yield()
            guard !Task.isCancelled else { return }
            scrollTarget = blockID(containing: index)
            currentParagraph = index
        }
        .overlay(alignment: .bottomTrailing) {
            if !document.bookmarks.isEmpty { Button { showingBookmarks = true } label: { Image(systemName: "bookmark.fill").padding(12).background(AppTheme.surface, in: Circle()) }.padding(16).accessibilityLabel("书签与目录") }
        }
        .onChange(of: query) { _, value in
            guard !value.isEmpty, let block = blocks.first(where: { $0.text.range(of: value, options: .caseInsensitive) != nil }) else { return }
            revealParagraph = nil
            scrollTarget = block.sources.first?.paragraphIndex
        }
        .onChange(of: store.playback.highlightedSegmentIndex) { _, _ in
            guard let index = store.playback.highlightedSentence?.paragraphIndex else { return }
            guard store.preferences.followSpeech, store.playback.documentID == document.id,
                  (paragraphOffset..<(paragraphOffset + paragraphs.count)).contains(index) else { return }
            revealParagraph = nil
            scrollTarget = blockID(containing: index)
            currentParagraph = index
        }
        .onChange(of: targetParagraph) { _, index in
            guard let index else { return }
            revealParagraph = index
            revealRequest += 1
            scrollTarget = blockID(containing: index)
            targetParagraph = nil
        }
    }

    @State private var scrollTarget: Int?
    @State private var visibleHeight: CGFloat = 500
    @State private var revealParagraph: Int?
    @State private var revealRequest = 0

    private func reveal(in block: ReadingTextBlock, searchBlock: Int?) -> ReaderTextReveal? {
        var range: Range<Int>?
        var token = ""
        if !query.isEmpty {
            guard block.sources.first?.paragraphIndex == searchBlock,
                  let match = block.text.range(of: query, options: .caseInsensitive) else { return nil }
            return ReaderTextReveal(range: NSRange(match, in: block.text), token: "query-\(query)")
        }
        let sentence = store.playback.documentID == document.id ? store.playback.highlightedSentence : nil
        if let paragraph = revealParagraph {
            guard let source = block.sources.first(where: { $0.paragraphIndex == paragraph }) else { return nil }
            range = source.range
            // Locating ongoing speech should reveal the actual 90-character
            // chunk, even when it occurs deep inside an original paragraph.
            if let chunk = sentence?.chunkRanges.first, chunk.paragraphIndex == paragraph {
                range = (source.range.lowerBound + chunk.range.lowerBound)..<(source.range.lowerBound + chunk.range.upperBound)
            }
            token = "locate-\(revealRequest)"
        } else if store.preferences.followSpeech, let chunk = sentence?.chunkRanges.first,
                  let source = block.sources.first(where: { $0.paragraphIndex == chunk.paragraphIndex }) {
            range = (source.range.lowerBound + chunk.range.lowerBound)..<(source.range.lowerBound + chunk.range.upperBound)
            token = "speech-\(store.playback.highlightedSegmentIndex ?? -1)"
        }
        guard let range, range.lowerBound >= 0, range.upperBound <= block.text.count else { return nil }
        let start = block.text.index(block.text.startIndex, offsetBy: range.lowerBound)
        let end = block.text.index(block.text.startIndex, offsetBy: range.upperBound)
        return ReaderTextReveal(range: NSRange(start..<end, in: block.text), token: token)
    }

    private func attributedBlock(_ block: ReadingTextBlock) -> NSAttributedString {
        let descriptor = UIFont.systemFont(ofSize: CGFloat(store.preferences.fontSize) * bodyScale).fontDescriptor.withDesign(.serif)
        let font = descriptor.map { UIFont(descriptor: $0, size: CGFloat(store.preferences.fontSize) * bodyScale) }
            ?? UIFont.systemFont(ofSize: CGFloat(store.preferences.fontSize) * bodyScale)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = CGFloat(store.preferences.lineSpacing)
        let text = NSMutableAttributedString(string: block.text, attributes: [.font: font, .foregroundColor: UIColor(AppTheme.text), .paragraphStyle: paragraph])
        if !query.isEmpty {
            let nsText = block.text as NSString
            var remaining = NSRange(location: 0, length: nsText.length)
            while remaining.length > 0 {
                let match = nsText.range(of: query, options: .caseInsensitive, range: remaining)
                guard match.location != NSNotFound else { break }
                text.addAttribute(.backgroundColor, value: UIColor.systemYellow.withAlphaComponent(0.3), range: match)
                remaining = NSRange(location: NSMaxRange(match), length: nsText.length - NSMaxRange(match))
            }
        }
        guard store.playback.documentID == document.id, let sentence = store.playback.highlightedSentence else { return text }
        for source in sentence.sourceRanges {
            guard let origin = block.sources.first(where: { $0.paragraphIndex == source.paragraphIndex }) else { continue }
            let range = (origin.range.lowerBound + source.range.lowerBound)..<(origin.range.lowerBound + source.range.upperBound)
            guard range.lowerBound >= 0, range.upperBound <= block.text.count else { continue }
            let start = block.text.index(block.text.startIndex, offsetBy: range.lowerBound)
            let end = block.text.index(block.text.startIndex, offsetBy: range.upperBound)
            text.addAttributes([.backgroundColor: UIColor.systemBlue.withAlphaComponent(0.22)], range: NSRange(start..<end, in: block.text))
        }
        return text
    }

}

private struct ContentMetrics: Equatable {
    var top: CGFloat
    var height: CGFloat
}

private struct ParagraphFrameReporter: View {
    let index: Int
    var body: some View {
        GeometryReader { geometry in
            Color.clear.preference(key: ParagraphFramesKey.self, value: [index: geometry.frame(in: .named("readerScroll")).minY])
        }
    }
}
private struct ContentMetricsKey: PreferenceKey {
    static var defaultValue = ContentMetrics(top: 0, height: 0)
    static func reduce(value: inout ContentMetrics, nextValue: () -> ContentMetrics) { value = nextValue() }
}
private struct ParagraphFramesKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) { value.merge(nextValue(), uniquingKeysWith: { $1 }) }
}
private struct ViewportHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// UIKit renders selection-style backgrounds on every wrapped line; SwiftUI
/// Text does not reliably draw an attributed background on supported iOS versions.
struct ReaderParagraphText: UIViewRepresentable {
    let text: NSAttributedString
    let identifier: String
    var reveal: ReaderTextReveal? = nil

    func makeUIView(context: Context) -> RevealingReaderTextView {
        let view = RevealingReaderTextView()
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: RevealingReaderTextView, context: Context) {
        if !view.attributedText.isEqual(to: text) { view.attributedText = text }
        view.accessibilityIdentifier = identifier
        view.accessibilityLabel = text.string
        view.reveal = reveal
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: RevealingReaderTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        return uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }
}

struct ReaderTextReveal: Equatable {
    let range: NSRange
    let token: String
}

final class RevealingReaderTextView: UITextView {
    var reveal: ReaderTextReveal? {
        didSet {
            if reveal == nil { lastReveal = nil }
            if reveal != oldValue { setNeedsLayout() }
        }
    }
    private var lastReveal: ReaderTextReveal?
    private var revealScheduled = false

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let request = reveal, request != lastReveal, !revealScheduled, window != nil else { return }
        revealScheduled = true
        // Wait for SwiftUI to finish sizing the paragraph and placing its
        // scroll anchor before revealing a character rect inside it.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.revealScheduled = false
            guard self.reveal == request, NSMaxRange(request.range) <= self.textStorage.length else { return }
            var parent = self.superview
            while let ancestor = parent {
                if let scroll = ancestor as? UIScrollView, scroll.isScrollEnabled {
                    self.layoutManager.ensureLayout(for: self.textContainer)
                    let glyphs = self.layoutManager.glyphRange(forCharacterRange: request.range, actualCharacterRange: nil)
                    let bounds = self.layoutManager.boundingRect(forGlyphRange: glyphs, in: self.textContainer)
                    self.lastReveal = request
                    scroll.scrollRectToVisible(self.convert(bounds.insetBy(dx: 0, dy: -12), to: scroll), animated: false)
                    break
                }
                parent = ancestor.superview
            }
        }
    }
}
