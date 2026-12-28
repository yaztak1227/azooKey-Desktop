import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// 再変換する範囲は入力先と同じ UTF-16 単位で扱う。本文は保存しない。
public enum ATOKReconversion {
    public static let limit = 256

    public static func hasMarkedText(in range: NSRange) -> Bool {
        range.location != NSNotFound && range.length > 0
    }

    public static func canUndo(_ text: String, range: NSRange, selection: NSRange, actual: String?) -> Bool {
        guard !text.isEmpty, range.location >= 0, range.length == text.utf16.count,
              range.location < NSNotFound - range.length, selection.length == 0,
              selection.location == NSMaxRange(range), let actual else { return false }
        return text.utf16.elementsEqual(actual.utf16)
    }

    static func isKanji(_ character: Character) -> Bool {
        character.unicodeScalars.first?.properties.isIdeographic == true || character == "々"
    }

    static func isKana(_ character: Character) -> Bool {
        ("ぁ"..."ゖ").contains(character) || ("ァ"..."ヺ").contains(character) || character == "ー"
    }

    static func isJapaneseText(_ text: String) -> Bool {
        text.contains(where: { isKanji($0) || isKana($0) })
            && text.allSatisfy { isKanji($0) || isKana($0) || "、。！？".contains($0) }
    }

    #if os(macOS)
    private static func tokenizer(_ text: String) -> CFStringTokenizer {
        CFStringTokenizerCreate(nil, text as CFString, CFRange(location: 0, length: text.utf16.count),
                                kCFStringTokenizerUnitWord, Locale(identifier: "ja") as CFLocale)
    }

    /// 挿入点のある単語を優先し、単語末尾なら直前の語を使う。
    public static func wordRange(in text: String, cursor: Int) -> NSRange? {
        guard (0...text.utf16.count).contains(cursor) else { return nil }
        let tokenizer = tokenizer(text)
        var previous: NSRange?
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let token = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if token.location > cursor { break }
            let range = NSRange(location: token.location, length: token.length)
            let word = (text as NSString).substring(with: range)
            guard word.contains(where: { isKanji($0) || isKana($0) }) else { continue }
            if NSLocationInRange(cursor, range) { return range }
            if NSMaxRange(range) == cursor { previous = range }
        }
        return previous
    }
    #endif

    /// かなは原文を維持する。漢字だけを含む語や送り仮名付きの語は macOS の日本語辞書で読む。
    static func reading(for text: String) -> String? {
        guard text.utf16.count <= limit, text.contains(where: { isKanji($0) || isKana($0) }),
              text.allSatisfy({ isKanji($0) || isKana($0) || "、。！？・･ 　".contains($0)
                  || ATOKAlphanumeric.kind(of: $0) != nil }) else { return nil }
        guard text.contains(where: isKanji) else { return text.toHiragana() }
        #if os(macOS)
        let tokenizer = tokenizer(text)
        var result = ""
        var offset = 0
        let source = text as NSString
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let token = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            result += source.substring(with: NSRange(location: offset, length: token.location - offset)).toHiragana()
            let word = source.substring(with: NSRange(location: token.location, length: token.length))
            offset = token.location + token.length
            if !word.contains(where: isKanji) {
                result += word.toHiragana()
                continue
            }
            guard let latin = CFStringTokenizerCopyCurrentTokenAttribute(
                tokenizer, kCFStringTokenizerAttributeLatinTranscription
            ) as? String, let kana = latin.applyingTransform(.latinToHiragana, reverse: false),
                  !kana.isEmpty, kana.allSatisfy(isKana) else { return nil }
            result += kana
        }
        result += source.substring(from: offset).toHiragana()
        guard !result.contains(where: isKanji), result.utf16.count <= limit else { return nil }
        return result
        #else
        return nil
        #endif
    }
}
