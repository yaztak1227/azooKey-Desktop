import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// Short compounds assembled by an explicit clause-boundary edit.
/// These entries are kept apart from manually registered and imported dictionaries.
@MainActor
public enum AutoLearnedUserDictionary {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public let reading: String
        public let surface: String

        public var id: String { reading + "\u{0}" + surface }

        public init(reading: String, surface: String) {
            self.reading = reading.toKatakana()
            self.surface = surface
        }

        func candidate(composingCount: ComposingCount) -> Candidate {
            let value: PValue = -7
            let mid = MIDData.一般.mid
            return Candidate(text: surface, value: value, composingCount: composingCount, lastMid: mid,
                             data: [DicdataElement(word: surface, ruby: reading,
                                                   cid: CIDData.一般名詞.cid, mid: mid, value: value,
                                                   metadata: .isFromUserDictionary)],
                             isLearningTarget: false)
        }
    }

    private static let fileName = "auto-learned-user-dictionary.json"
    private static let limit = 128
    private static var cache: [URL: [Entry]] = [:]

    public static func entries(in memoryDirectoryURL: URL) throws -> [Entry] {
        let directory = memoryDirectoryURL.standardizedFileURL
        if let cached = cache[directory] { return cached }
        do {
            let loaded = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: fileURL(in: directory)))
                .filter(isValid)
                .prefix(limit)
                .map { $0 }
            cache[directory] = loaded
            return loaded
        } catch CocoaError.fileReadNoSuchFile {
            cache[directory] = []
            return []
        }
    }

    public static func forget(reading: String, surface: String, in memoryDirectoryURL: URL) throws {
        let key = reading.toKatakana()
        let previous = try entries(in: memoryDirectoryURL)
        let remaining = previous.filter { $0.reading != key || $0.surface != surface }
        guard remaining.count != previous.count else { return }
        try store(remaining, in: memoryDirectoryURL)
        if try PhraseConnectionLearning.storedEntries(in: memoryDirectoryURL).contains(where: {
            $0.reading == key && $0.surface == surface
        }) {
            try PhraseConnectionLearning.forget(reading: key, in: memoryDirectoryURL)
        }
    }

    public static func reset(in memoryDirectoryURL: URL) throws {
        let saved = try entries(in: memoryDirectoryURL)
        do { try FileManager.default.removeItem(at: fileURL(in: memoryDirectoryURL)) }
        catch CocoaError.fileNoSuchFile { }
        cache[memoryDirectoryURL.standardizedFileURL] = []
        let connections = try PhraseConnectionLearning.storedEntries(in: memoryDirectoryURL)
        for entry in saved where connections.contains(where: { $0.reading == entry.reading && $0.surface == entry.surface }) {
            try PhraseConnectionLearning.forget(reading: entry.reading, in: memoryDirectoryURL)
        }
    }

    static func candidates(for reading: String, in memoryDirectoryURL: URL) -> [Entry] {
        let key = reading.toKatakana()
        return ((try? entries(in: memoryDirectoryURL)) ?? []).filter { $0.reading == key }
    }

    /// Exact matches are ranked separately. These heads can be followed by a particle.
    static func prefixes(of reading: String, in directory: URL) -> [Entry] {
        guard reading.count > 3, let words = try? entries(in: directory), !words.isEmpty else { return [] }
        let key = reading.toKatakana()
        return words.filter { key != $0.reading && key.hasPrefix($0.reading) }
            .sorted { $0.reading.count > $1.reading.count }
    }

    /// Returns true only for a newly stored entry.
    @discardableResult
    static func record(_ entry: PhraseConnectionLearning.Entry, in memoryDirectoryURL: URL) throws -> Bool {
        let word = Entry(reading: entry.reading, surface: entry.surface)
        guard isValid(word), (2...3).contains(entry.parts.count),
              entry.parts.allSatisfy({ part in
                  part.surface.allSatisfy { ATOKReconversion.isKanji($0) || isKatakana($0) }
                      && (part.surface.contains(where: ATOKReconversion.isKanji) || part.surface.count >= 2)
              }) else { return false }
        let previous = try entries(in: memoryDirectoryURL)
        guard !previous.contains(word) else { return false }
        try store([word] + Array(previous.prefix(limit - 1)), in: memoryDirectoryURL)
        return true
    }

    private static func isKatakana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x30A0...0x30FF).contains($0.value) }
    }

    private static func isValid(_ entry: Entry) -> Bool {
        (3...16).contains(entry.reading.count) && (2...16).contains(entry.surface.count)
            && entry.reading.allSatisfy(ATOKReconversion.isKana)
            && entry.reading == entry.reading.toKatakana()
            && entry.surface.contains(where: ATOKReconversion.isKanji)
            && entry.surface.allSatisfy { ATOKReconversion.isKanji($0) || isKatakana($0) }
    }

    private static func store(_ entries: [Entry], in directory: URL) throws {
        let directory = directory.standardizedFileURL
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(Array(entries.prefix(limit)))
            .write(to: fileURL(in: directory), options: .atomic)
        cache[directory] = Array(entries.prefix(limit))
    }

    private static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName)
    }
}
