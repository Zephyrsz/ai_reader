import Foundation

/// Phone IDs exported using the checkpoint's pypinyin frontend and vocabulary.
public struct MandarinFrontend: Decodable, Sendable {
    private let characters: [String: [Int]]
    private let phrases: [String: [Int]]

    public func tokens(for text: String) throws -> [Int] {
        let normalized = text.precomposedStringWithCompatibilityMapping
        let punctuation: [Character: Int] = ["。": 182, ".": 182, "!": 186, "?": 188,
                                             ",": 187, "、": 187, ";": 187, ":": 187, "…": 187, "—": 187, "-": 187]
        let digits = Array("零一二三四五六七八九")
        let expanded = normalized.reduce(into: "") { result, character in
            if let number = character.wholeNumberValue, (0...9).contains(number) { result.append(digits[number]) }
            else { result.append(character) }
        }
        var ids: [Int] = []
        var hasChinese = false
        var cursor = expanded.startIndex
        while cursor < expanded.endIndex {
            let character = expanded[cursor]
            if characters[String(character)] != nil {
                hasChinese = true
                let available = expanded[cursor...].prefix(16)
                var match = available.endIndex
                while match > cursor {
                    if let phones = phrases[String(expanded[cursor..<match])] {
                        ids.append(contentsOf: phones)
                        break
                    }
                    expanded.formIndex(before: &match)
                }
                if match > cursor { cursor = match; continue }
                ids.append(contentsOf: characters[String(character)] ?? [])
            } else if let phone = punctuation[character] {
                if ids.last != phone { ids.append(phone) }
            }
            expanded.formIndex(after: &cursor)
        }
        guard hasChinese, !ids.isEmpty else { throw SpeechError.invalidText }
        guard ids.count <= 512 else { throw SpeechError.segmentTooLong }
        return ids
    }
}
