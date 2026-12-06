import Foundation

public enum SpeechVoice: UInt32, Codable, CaseIterable, Identifiable, Sendable {
    case metan = 0, tsumugi = 8, himari = 14, whiteCUL = 24
    case cn0202 = 100
    public static let allCases: [Self] = [.cn0202]
    public var id: UInt32 { rawValue }
    public var name: String { "cn0202 中文" }
    public var style: String { "普通话" }
    public var credit: String { "ESPnet · cn0202" }
}

public enum SpeechError: Error, LocalizedError, Equatable {
    case unsupportedLanguage, invalidText, invalidRate, busy, invalidAudio, segmentTooLong
    case resource(String), native(String)
    public var errorDescription: String? {
        switch self {
        case .unsupportedLanguage: return "本机语音目前支持简体中文（zh-CN）。此资料仍可正常阅读。"
        case .invalidText: return "朗读文本为空、过长或包含不支持的控制字符。"
        case .invalidRate: return "语速必须在 0.5–2.0 倍之间。"
        case .busy: return "语音正在准备，请稍后重试。"
        case .invalidAudio: return "本机语音输出无效，请重试。"
        case .segmentTooLong: return "这句话的预计音频过长，请在标点或停顿处拆分后重试。"
        case .resource(let message): return "语音资源不可用：\(message)"
        case .native(let message): return "本机语音合成失败：\(message)"
        }
    }
}

public struct SpeechRequest: Codable, Equatable, Sendable {
    public let text: String
    public let language: String
    public let voice: SpeechVoice
    public let rate: Double
    public init(text: String, language: String, voice: SpeechVoice, rate: Double) throws {
        guard language == "zh-CN" else { throw SpeechError.unsupportedLanguage }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 500, !trimmed.contains("\0") else { throw SpeechError.invalidText }
        guard rate.isFinite, (0.5...2).contains(rate) else { throw SpeechError.invalidRate }
        self.text = trimmed; self.language = language; self.voice = voice; self.rate = rate
    }
}

/// A character range in an original, persisted paragraph.
public struct SpeechTextRange: Equatable, Sendable {
    public let paragraphIndex: Int
    public let range: Range<Int>
}

/// Reflows PDF extraction lines without changing persisted paragraph IDs.
public struct ReadingTextBlock: Equatable, Sendable {
    public struct Source: Equatable, Sendable {
        public let paragraphIndex: Int
        public let range: Range<Int>
    }
    public let text: String
    public let sources: [Source]

    public static func blocks(paragraphs: [String], paragraphOffset: Int = 0, joinSoftLines: Bool = true) -> [Self] {
        let terminals: Set<Character> = ["。", "！", "？", "!", "?"]
        let closers: Set<Character> = ["」", "』", "）", ")", "】", "”", "\"", "’"]
        var blocks: [Self] = []
        var text = "", sources: [Source] = [], count = 0
        func flush() {
            guard !sources.isEmpty else { return }
            blocks.append(Self(text: text, sources: sources))
            text = ""; sources = []; count = 0
        }
        func isLatinWord(_ character: Character?) -> Bool {
            guard let character, character.isASCII else { return false }
            return character.isLetter || character.isNumber
        }
        for (index, paragraph) in paragraphs.enumerated() {
            guard !paragraph.isEmpty else { flush(); continue }
            // A space is needed between Latin words, but would break Japanese words.
            if isLatinWord(text.last), isLatinWord(paragraph.first) { text += " "; count += 1 }
            let start = count
            text += paragraph; count += paragraph.count
            sources.append(Source(paragraphIndex: paragraphOffset + index, range: start..<count))
            let ending = paragraph.last { !($0.isWhitespace || closers.contains($0)) }
            if !joinSoftLines || ending.map({ terminals.contains($0) }) == true { flush() }
        }
        flush()
        return blocks
    }

    public func sourceRanges(in range: Range<Int>) -> [SpeechTextRange] {
        // Binary search keeps long, unpunctuated PDFs linear in the number of chunks.
        var low = 0, high = sources.count
        while low < high {
            let middle = (low + high) / 2
            if sources[middle].range.upperBound <= range.lowerBound { low = middle + 1 }
            else { high = middle }
        }
        var result: [SpeechTextRange] = []
        while low < sources.count, sources[low].range.lowerBound < range.upperBound {
            let source = sources[low]
            let start = max(range.lowerBound, source.range.lowerBound) - source.range.lowerBound
            let end = min(range.upperBound, source.range.upperBound) - source.range.lowerBound
            if start < end { result.append(SpeechTextRange(paragraphIndex: source.paragraphIndex, range: start..<end)) }
            low += 1
        }
        return result
    }
}

public struct SpeechSegment: Equatable, Sendable, Identifiable {
    public let id: Int
    public let text: String
    public let paragraphIndex: Int
    /// First source range, retained for single-paragraph callers.
    public let sentenceRange: Range<Int>
    /// All parts of the sentence, including continuation lines in a PDF.
    public let sourceRanges: [SpeechTextRange]
    /// Actual synthesized chunk, used to resume within a long sentence.
    public let chunkRanges: [SpeechTextRange]
}

public enum SpeechSegmenter {
    /// The model emits at most about 29 seconds per request and slow rates
    /// stretch every character, so slow playback needs shorter requests.
    public static func maximumCharacters(forRate rate: Double) -> Int {
        guard rate.isFinite, rate < 0.82 else { return 90 }
        return max(24, Int(110 * rate))
    }

    /// Splits the first request of a session at clause breaks into parts that
    /// roughly double in length. Audio starts after the short first part, and
    /// each later part is ready before the previous one finishes playing as
    /// long as synthesis runs at least twice as fast as playback.
    public static func leadParts(_ text: String, firstPart: Int = 12) -> [String] {
        let breaks: Set<Character> = ["、", "，", ",", "；", ";", "：", ":"]
        let chars = Array(text)
        var parts: [String] = []
        var start = 0, target = max(4, firstPart)
        while chars.count - start > target + 6 {
            var end = start + target
            while end < chars.count, !breaks.contains(chars[end - 1]) { end += 1 }
            // Keep a remainder worth its own request.
            guard chars.count - end >= 6 else { break }
            parts.append(String(chars[start..<end]))
            start = end; target *= 2
        }
        parts.append(String(chars[start...]))
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// After re-segmenting with another limit, resume at the request that
    /// contains the start of the one that was being read.
    public static func index(in segments: [SpeechSegment], resuming old: SpeechSegment) -> Int {
        guard let origin = old.chunkRanges.first else { return 0 }
        let after = segments.firstIndex { segment in
            guard let start = segment.chunkRanges.first else { return false }
            return start.paragraphIndex > origin.paragraphIndex
                || (start.paragraphIndex == origin.paragraphIndex && start.range.lowerBound > origin.range.lowerBound)
        } ?? segments.count
        return max(0, after - 1)
    }

    public static func segments(document: ReaderDocument, maximumCharacters: Int = 90) -> [SpeechSegment] {
        guard document.kind == .pdf, !document.pageTexts.isEmpty else {
            return segments(paragraphs: document.paragraphs, maximumCharacters: maximumCharacters)
        }
        let index = PDFTextIndex(pageTexts: document.pageTexts)
        let blocks = document.pageTexts.enumerated().flatMap { page, text in
            ReadingTextBlock.blocks(paragraphs: PDFTextIndex.paragraphs(in: text),
                                    paragraphOffset: index.paragraphRange(on: page).lowerBound)
        }
        // Imported [第N页] headings are metadata, never spoken. Pages remain
        // independent so a saved page always starts on that page.
        return segments(blocks: blocks, maximumCharacters: maximumCharacters)
    }

    public static func segments(paragraphs: [String], maximumCharacters: Int = 90) -> [SpeechSegment] {
        segments(blocks: ReadingTextBlock.blocks(paragraphs: paragraphs), maximumCharacters: maximumCharacters)
    }

    private static func segments(blocks: [ReadingTextBlock], maximumCharacters: Int) -> [SpeechSegment] {
        let limit = max(8, maximumCharacters)
        let terminals: Set<Character> = ["。", "！", "？", "!", "?"]
        let closers: Set<Character> = ["」", "』", "）", ")", "】", "”", "\"", "’"]
        let breaks: Set<Character> = ["、", "，", ",", " ", "\t", "；", ";"]
        var result: [SpeechSegment] = []
        for block in blocks {
            let chars = Array(block.text)
            var start = 0, sentenceEnd = 0
            var sentenceRange = 0..<0
            var sources: [SpeechTextRange] = []
            while start < chars.count {
                if start >= sentenceEnd {
                    sentenceEnd = start
                    while sentenceEnd < chars.count {
                        let char = chars[sentenceEnd]
                        sentenceEnd += 1
                        if terminals.contains(char) {
                            while sentenceEnd < chars.count && (closers.contains(chars[sentenceEnd]) || terminals.contains(chars[sentenceEnd])) { sentenceEnd += 1 }
                            break
                        }
                    }
                    var first = start, last = sentenceEnd
                    while first < last && chars[first].isWhitespace { first += 1 }
                    while last > first && chars[last - 1].isWhitespace { last -= 1 }
                    sentenceRange = first..<last
                    sources = block.sourceRanges(in: sentenceRange)
                }
                var end = start
                var lastBreak: Int?
                while end < sentenceEnd {
                    let char = chars[end]
                    end += 1
                    if breaks.contains(char) { lastBreak = end }
                    if terminals.contains(char) {
                        while end < sentenceEnd && end - start < limit && (closers.contains(chars[end]) || terminals.contains(chars[end])) { end += 1 }
                        break
                    }
                    if end - start >= limit {
                        if let candidate = lastBreak, candidate - start >= limit / 2 { end = candidate }
                        break
                    }
                }
                let text = String(chars[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                let chunk = block.sourceRanges(in: start..<end)
                if !text.isEmpty, let first = sources.first, let origin = chunk.first {
                    result.append(SpeechSegment(id: result.count, text: text, paragraphIndex: origin.paragraphIndex,
                                                sentenceRange: first.range, sourceRanges: sources, chunkRanges: chunk))
                }
                start = end
            }
        }
        return result
    }
}
