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
    let query: String
    @Binding var textProgress: Double
    @Binding var currentParagraph: Int
    @Binding var targetParagraph: Int?
    @Binding var showingBookmarks: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if paragraphs.isEmpty { ContentUnavailableView("没有可提取的文字", systemImage: "doc.text.magnifyingglass", description: Text("此 PDF 仍可在原文模式查看。扫描页不提供本地 OCR。")) }
                else {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(paragraphOffset..<(paragraphOffset + paragraphs.count), id: \.self) { index in
                            let localIndex = index - paragraphOffset
                            let paragraph = paragraphs[localIndex]
                            Text(highlightedParagraph(paragraph, index: index, document: document))
                                .font(.system(size: CGFloat(store.preferences.fontSize) * bodyScale, weight: .regular, design: .serif))
                                .lineSpacing(CGFloat(store.preferences.lineSpacing))
                                .foregroundStyle(AppTheme.text)
                                .textSelection(.enabled)
                                .accessibilityIdentifier(localIndex == 0 ? "reader.text" : "reader.paragraph.\(index)")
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
            let match = query.isEmpty ? nil : paragraphs.firstIndex { $0.range(of: query, options: .caseInsensitive) != nil }
            let index = match.map { paragraphOffset + $0 } ?? (document.kind == .pdf ? currentParagraph : document.position.paragraphIndex)
            // A new page already carries the query, so onChange alone cannot
            // reveal a match below the fold. Wait for the new scroll layout.
            await Task.yield()
            guard !Task.isCancelled else { return }
            scrollTarget = index
            currentParagraph = index
        }
        .overlay(alignment: .bottomTrailing) {
            if !document.bookmarks.isEmpty { Button { showingBookmarks = true } label: { Image(systemName: "bookmark.fill").padding(12).background(AppTheme.surface, in: Circle()) }.padding(16).accessibilityLabel("书签与目录") }
        }
        .onChange(of: query) { _, value in
            guard !value.isEmpty, let paragraph = paragraphs.firstIndex(where: { $0.range(of: value, options: .caseInsensitive) != nil }) else { return }
            withAnimation { scrollTarget = paragraphOffset + paragraph }
        }
        .onChange(of: store.playback.paragraphIndex) { _, index in
            guard store.preferences.followSpeech, store.playback.documentID == document.id,
                  (paragraphOffset..<(paragraphOffset + paragraphs.count)).contains(index) else { return }
            withAnimation { scrollTarget = index }
            currentParagraph = index
        }
        .onChange(of: targetParagraph) { _, index in
            guard let index else { return }
            withAnimation { scrollTarget = index }
            targetParagraph = nil
        }
    }

    @State private var scrollTarget: Int?
    @State private var visibleHeight: CGFloat = 500

    private func highlightedParagraph(_ paragraph: String, index: Int, document: ReaderDocument) -> AttributedString {
        var text = AttributedString(paragraph)
        guard store.preferences.followSpeech, store.playback.documentID == document.id,
              let sentence = store.playback.highlightedSentence, sentence.paragraphIndex == index,
              sentence.sentenceRange.upperBound <= text.characters.count else { return text }
        let start = text.characters.index(text.startIndex, offsetBy: sentence.sentenceRange.lowerBound)
        let end = text.characters.index(text.startIndex, offsetBy: sentence.sentenceRange.upperBound)
        text[start..<end][AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = Color(red: 0.80, green: 0.91, blue: 1.0).opacity(0.9)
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
