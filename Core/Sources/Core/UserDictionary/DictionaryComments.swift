import Foundation
import KanaKanjiConverterModule

/// 辞書の更新時に一度構築し、変換時には読みと表記の組で参照する。
public struct DictionaryComments: Sendable {
    private var values: [ImportedWord.Key: CandidatePresentationContext] = [:]

    public init(_ words: [ImportedWord] = []) {
        for word in words {
            let hint = word.hint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let details = word.details?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !hint.isEmpty || !details.isEmpty else { continue }
            let key = word.key
            if values[key] == nil {
                values[key] = .init(dictionaryComment: hint.isEmpty ? nil : hint, details: details.isEmpty ? nil : details)
            }
        }
    }

    public func context(for candidate: Candidate) -> CandidatePresentationContext? {
        guard !values.isEmpty, !candidate.data.isEmpty else { return nil }
        let reading = candidate.data.map(\.ruby).joined().toKatakana()
        if let exact = values[.init(reading: reading, word: candidate.text)] { return exact }
        guard candidate.data.count > 1, candidate.data.map(\.word).joined() == candidate.text else { return nil }
        var seen = Set<ImportedWord.Key>()
        var notes: [String] = []
        var sections: [String] = []
        for part in candidate.data {
            let key = ImportedWord.Key(reading: part.ruby.toKatakana(), word: part.word)
            guard let info = values[key], seen.insert(key).inserted else { continue }
            if let hint = info.dictionaryComment { notes.append("\(part.word)　\(hint)") }
            if let details = info.details { sections.append("# \(part.word)\n\(details)") }
        }
        guard !seen.isEmpty else { return nil }
        return .init(dictionaryComment: notes.isEmpty ? nil : notes.joined(separator: "\n"),
                     details: sections.isEmpty ? nil : sections.joined(separator: "\n\n"))
    }
}
