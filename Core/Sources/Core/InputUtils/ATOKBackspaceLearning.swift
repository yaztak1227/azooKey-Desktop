import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

public enum ATOKBackspaceLearning {
    public enum Direction {
        case backward
        case forward
    }

    /// 各アプリに削除を任せ、キャレットとその周囲を前後で照合する。
    public struct Edit {
        private static let contextLength = 16
        public private(set) var text: String
        private let location: Int
        private var documentLength: Int
        private let before: String
        private let after: String
        private var expectedCaret: Int?

        public init?(text: String, location: Int, documentLength: Int, read: (NSRange) -> String?) {
            guard !text.isEmpty, location >= 0, (0..<NSNotFound).contains(documentLength),
                  location <= documentLength - text.utf16.count else { return nil }
            let end = location + text.utf16.count
            let beforeLength = min(location, Self.contextLength)
            let afterLength = min(documentLength - end, Self.contextLength)
            guard let before = Self.read(read, at: location - beforeLength, length: beforeLength),
                  let after = Self.read(read, at: end, length: afterLength) else { return nil }
            self.text = text
            self.location = location
            self.documentLength = documentLength
            self.before = before
            self.after = after
        }

        public func deleting(_ direction: Direction, selection: NSRange) -> Self? {
            guard let cursor = caretIndex(selection) else { return nil }
            let position: String.Index
            switch direction {
            case .backward:
                guard cursor > text.startIndex else { return nil }
                position = text.index(before: cursor)
            case .forward:
                guard cursor < text.endIndex else { return nil }
                position = cursor
            }
            let removed = text[position]
            guard ATOKReconversion.isKana(removed) || "・･ 　".contains(removed) else { return nil }
            var edit = self
            edit.text.remove(at: position)
            guard !edit.text.isEmpty else { return nil }
            let removedLength = String(removed).utf16.count
            edit.documentLength -= removedLength
            edit.expectedCaret = direction == .backward ? selection.location - removedLength : selection.location
            return edit
        }

        public func inserting(_ inserted: String, selection: NSRange) -> Self? {
            guard let cursor = caretIndex(selection), !inserted.isEmpty, inserted.count <= 8,
                  inserted.allSatisfy({ ATOKReconversion.isKana($0) || "・･ 　".contains($0) }),
                  text.utf16.count + inserted.utf16.count <= ATOKReconversion.limit,
                  documentLength < NSNotFound - inserted.utf16.count else { return nil }
            var edit = self
            edit.text.insert(contentsOf: inserted, at: cursor)
            edit.documentLength += inserted.utf16.count
            edit.expectedCaret = selection.location + inserted.utf16.count
            return edit
        }

        public func acceptingCaretMovement() -> Self {
            var edit = self
            edit.expectedCaret = nil
            return edit
        }

        public func matches(documentLength: Int, selection: NSRange, read: (NSRange) -> String?) -> Bool {
            let end = location + text.utf16.count
            guard documentLength == self.documentLength, caretIndex(selection) != nil else { return false }
            return Self.matches(text, at: location, read: read)
                && Self.matches(before, at: location - before.utf16.count, read: read)
                && Self.matches(after, at: end, read: read)
        }

        private func caretIndex(_ selection: NSRange) -> String.Index? {
            guard selection.length == 0, (location...location + text.utf16.count).contains(selection.location),
                  expectedCaret == nil || expectedCaret == selection.location else { return nil }
            return Range(NSRange(location: selection.location - location, length: 0), in: text)?.lowerBound
        }

        private static func read(_ read: (NSRange) -> String?, at location: Int, length: Int) -> String? {
            length == 0 ? "" : read(NSRange(location: location, length: length))
        }

        private static func matches(_ text: String, at location: Int, read: (NSRange) -> String?) -> Bool {
            guard let actual = Self.read(read, at: location, length: text.utf16.count) else { return false }
            return actual.utf16.elementsEqual(text.utf16)
        }
    }

    struct Entry: Codable, Equatable {
        let reading: String
        let text: String

        func candidate(composingCount: ComposingCount) -> Candidate {
            let value: PValue = -8
            let mid = MIDData.一般.mid
            return Candidate(text: text, value: value, composingCount: composingCount, lastMid: mid,
                             data: [.init(word: text, ruby: reading, cid: CIDData.一般名詞.cid, mid: mid, value: value)])
        }
    }

    /// 削除が形態素の境界に沿う場合は、残った形態素の読みをそのまま使う。
    static func correction(of candidate: Candidate, keeping text: String) -> Entry? {
        guard candidate.isLearningTarget, !text.isEmpty, text.count < candidate.text.count,
              candidate.data.map(\.word).joined() == candidate.text else { return nil }
        if !candidate.text.hasPrefix(text) {
            guard preservesLexicalContext(of: candidate, keeping: text) else { return nil }
            let reading = candidate.data.map(\.ruby).joined().toKatakana()
            let entry = Entry(reading: reading, text: text)
            // 語の途中でかなを落とした表記は、確定時に使った読みで学習する。
            return spellingVariant(entry.candidate(composingCount: .surfaceCount(reading.count)), of: candidate, reading: reading)
        }
        let removed = candidate.text.dropFirst(text.count)
        guard removed.allSatisfy(ATOKReconversion.isKana) else { return nil }
        var data = candidate.data.filter { !$0.word.isEmpty }
        var count = removed.count
        while let last = data.last, count >= last.word.count {
            count -= last.word.count
            data.removeLast()
        }
        guard var last = data.popLast() else { return nil }
        if count > 0 {
            let suffix = String(last.word.suffix(count)).toKatakana()
            last.word.removeLast(count)
            guard last.word.contains(where: ATOKReconversion.isKanji) else { return nil }
            let ruby = last.ruby.toKatakana()
            let trailingKana = String(last.word.reversed().prefix(while: ATOKReconversion.isKana).reversed()).toKatakana()
            if !trailingKana.isEmpty {
                guard ruby.hasSuffix(trailingKana + suffix) else { return nil }
                last.ruby = String(ruby.dropLast(suffix.count))
            } else if ruby.hasSuffix(suffix + suffix) {
                // 独立した末尾のかなが、学習などで直前の語と一つになっている。
                last.ruby = String(ruby.dropLast(suffix.count))
            } else if !ruby.hasSuffix(suffix) {
                return nil
            }
            // 漢字で終わる「切嗣ぐ」のような場合は元の読みを維持する。
        }
        guard last.word.contains(where: ATOKReconversion.isKanji) else { return nil }
        let preceding = last.word.allSatisfy(ATOKReconversion.isKanji)
            ? Array(data.reversed().prefix { $0.word.allSatisfy(ATOKReconversion.isKanji) }.reversed())
            : []
        let words = preceding + [last]
        let reading = words.map(\.ruby).joined().toKatakana()
        guard !reading.isEmpty, reading.allSatisfy(ATOKReconversion.isKana) else { return nil }
        return Entry(reading: reading, text: words.map(\.word).joined())
    }

    private static func preservesLexicalContext(of candidate: Candidate, keeping text: String) -> Bool {
        let particles: Set<String> = ["は", "が", "の", "を", "に", "へ", "と", "で", "も", "から", "まで", "より", "って"]
        var remaining = text[...]
        var hasKanji = false
        var offset = 0
        for item in candidate.data {
            let isParticle = !item.word.contains(where: ATOKReconversion.isKanji)
                && (CIDData.isJoshi(cid: item.lcid) || CIDData.isJoshi(cid: item.rcid) || particles.contains(item.word))
            for character in item.word {
                if character == remaining.first {
                    hasKanji = hasKanji || ATOKReconversion.isKanji(character)
                    remaining = remaining.dropFirst()
                } else {
                    guard hasKanji, ATOKReconversion.isKana(character), !isParticle else { return false }
                    #if os(macOS)
                    if let range = ATOKReconversion.wordRange(in: candidate.text, cursor: offset),
                       particles.contains((candidate.text as NSString).substring(with: range)) { return false }
                    #endif
                }
                offset += String(character).utf16.count
            }
        }
        return remaining.isEmpty
    }

    static func spellingVariant(_ choice: Candidate, of reference: Candidate, reading: String) -> Entry? {
        func normalized(_ ruby: String) -> String { ruby.filter { !"・･".contains($0) }.toKatakana() }
        let ruby = normalized(reading)
        if choice.data.map(\.word).joined() == choice.text, reference.data.map(\.word).joined() == reference.text,
           normalized(choice.data.map(\.ruby).joined()) == ruby, normalized(reference.data.map(\.ruby).joined()) == ruby,
           let entry = specialSpelling(from: reference.text, to: choice.text, reading: ruby) {
            return entry
        }
        guard choice.isLearningTarget, choice.text.count != reference.text.count,
              ATOKClauses.isAligned(choice, with: reading), ATOKClauses.isAligned(reference, with: reading),
              !reading.isEmpty, reading.allSatisfy(ATOKReconversion.isKana) else { return nil }
        let kanji = choice.text.filter(ATOKReconversion.isKanji)
        guard !kanji.isEmpty, kanji == reference.text.filter(ATOKReconversion.isKanji) else { return nil }
        let (longer, shorter) = choice.text.count > reference.text.count
            ? (choice.text, reference.text) : (reference.text, choice.text)
        guard longer.allSatisfy({ ATOKReconversion.isKanji($0) || ATOKReconversion.isKana($0) }) else { return nil }
        var remaining = shorter[...]
        for character in longer {
            if character == remaining.first {
                remaining = remaining.dropFirst()
            } else if !ATOKReconversion.isKana(character) {
                return nil
            }
        }
        guard remaining.isEmpty else { return nil }
        return Entry(reading: reading.toKatakana(), text: choice.text)
    }

    static func specialSpelling(from before: String, to after: String, reading: String) -> Entry? {
        let ruby = reading.toKatakana()
        guard before != after, (2...32).contains(ruby.count), ruby.allSatisfy(ATOKReconversion.isKana) else { return nil }
        let dots = "・･"
        if ruby.count >= 5, before.filter({ !dots.contains($0) }) == ruby, after.filter({ !dots.contains($0) }) == ruby,
           before.split(whereSeparator: { dots.contains($0) }).allSatisfy({ $0.count >= 2 }),
           after.split(whereSeparator: { dots.contains($0) }).allSatisfy({ $0.count >= 2 }),
           [before, after].allSatisfy({ $0.first.map { !dots.contains($0) } == true && $0.last.map { !dots.contains($0) } == true }),
           before.filter({ dots.contains($0) }).count <= 2, after.filter({ dots.contains($0) }).count <= 2 {
            return Entry(reading: ruby, text: after)
        }
        guard before.dropFirst() == after.dropFirst(), !before.dropFirst().isEmpty,
              before.dropFirst().allSatisfy({ ATOKReconversion.isKanji($0) || ATOKReconversion.isKana($0) }),
              let prefix = ["オ": "お", "ゴ": "ご"][String(ruby.prefix(1))],
              let first = before.first, let changed = after.first,
              Set([String(first), String(changed)]) == ["御", prefix] else { return nil }
        return Entry(reading: ruby, text: after)
    }

    private static let maxPreferences = 128
    @MainActor private static var cachedPreferences: [URL: [Entry]] = [:]

    private static func preferencesURL(in directory: URL) -> URL {
        directory.appendingPathComponent("atok-backspace-preferences.json")
    }

    @MainActor
    static func preferences(in directory: URL) throws -> [Entry] {
        if let entries = cachedPreferences[directory] { return entries }
        let entries = try storedPreferences(in: directory)
        cachedPreferences[directory] = entries
        return entries
    }

    static func storedPreferences(in directory: URL) throws -> [Entry] {
        do {
            return try JSONDecoder().decode([Entry].self, from: Data(contentsOf: preferencesURL(in: directory)))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    @MainActor
    static func prefer(_ entry: Entry, in directory: URL) throws {
        let previous = try preferences(in: directory).filter { $0.reading != entry.reading }
        try store([entry] + Array(previous.prefix(maxPreferences - 1)), in: directory)
    }

    @MainActor
    static func forget(_ candidate: Candidate, in directory: URL, whenDifferent: Bool = false) throws {
        let reading = candidate.data.map(\.ruby).joined().toKatakana()
        let entries = try preferences(in: directory)
        let remaining = entries.filter { $0.reading != reading || ($0.text == candidate.text) == whenDifferent }
        if entries.count != remaining.count { try store(remaining, in: directory) }
    }

    @MainActor
    public static func resetPreferences(in directory: URL) throws {
        try ATOKSymbolWidthLearning.reset(in: directory)
        try ATOKCorrectionLearning.reset(in: directory)
        try PhraseConnectionLearning.reset(in: directory)
        try RepairedReadingLearning(directory: directory).reset()
        try RecentConversionLearning(directory: directory).reset()
        let url = preferencesURL(in: directory)
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            // まだ学習していない。
        }
        cachedPreferences[directory] = nil
    }

    @MainActor
    private static func store(_ entries: [Entry], in directory: URL) throws {
        try JSONEncoder().encode(entries).write(to: preferencesURL(in: directory), options: .atomic)
        cachedPreferences[directory] = entries
    }
}
