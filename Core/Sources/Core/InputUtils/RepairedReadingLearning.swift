import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// A cancelled whole reading can be associated with a later, explicitly repaired surface.
/// Only a verified reading and its final spelling are persisted.
@MainActor
final class RepairedReadingLearning {
    struct Entry: Codable, Equatable {
        let reading: String
        let surface: String

        func candidate(composingCount: ComposingCount) -> Candidate {
            let value: PValue = -8
            let mid = MIDData.一般.mid
            var result = Candidate(text: surface, value: value, composingCount: composingCount,
                                   lastMid: mid, data: [DicdataElement(word: surface, ruby: reading,
                                       cid: CIDData.一般名詞.cid, mid: mid, value: value)])
            result.isLearningTarget = false
            return result
        }
    }

    private static let fileName = "repaired-readings.json"
    private static let limit = 64
    private static var cache: [URL: [Entry]] = [:]
    private static var generations: [URL: Int] = [:]
    private let directory: URL
    var generation: Int { Self.generations[directory, default: 0] }

    init(directory: URL) { self.directory = directory.standardizedFileURL }

    func candidate(for reading: String) -> Entry? {
        guard let key = Self.validReading(reading) else { return nil }
        return entries().first { $0.reading == key }
    }

    @discardableResult
    func record(reading: String, surface: String) -> Bool {
        guard let key = Self.validReading(reading), Self.validSurface(surface) else { return false }
        let updated = [Entry(reading: key, surface: surface)]
            + Array(entries().filter { $0.reading != key }.prefix(Self.limit - 1))
        do {
            try Self.store(updated, in: directory)
            Self.cache[directory] = updated
            return true
        } catch { return false }
    }

    @discardableResult
    func forget(reading: String, surface: String) -> Bool {
        guard let key = Self.validReading(reading) else { return false }
        let previous = entries()
        let updated = previous.filter { $0.reading != key || $0.surface != surface }
        guard updated.count != previous.count else { return false }
        do {
            try Self.store(updated, in: directory)
            Self.cache[directory] = updated
            return true
        } catch { return false }
    }

    func reset() throws {
        Self.cache[directory] = nil
        Self.generations[directory, default: 0] += 1
        do { try FileManager.default.removeItem(at: Self.fileURL(in: directory)) }
        catch CocoaError.fileNoSuchFile { }
    }

    private func entries() -> [Entry] {
        if let cached = Self.cache[directory] { return cached }
        let loaded = (try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: Self.fileURL(in: directory))))?
            .filter { Self.validReading($0.reading) == $0.reading && Self.validSurface($0.surface) } ?? []
        let limited = Array(loaded.prefix(Self.limit))
        Self.cache[directory] = limited
        return limited
    }

    private static func store(_ entries: [Entry], in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(to: fileURL(in: directory), options: .atomic)
    }

    private static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName)
    }

    static func validReading(_ reading: String) -> String? {
        let key = reading.toKatakana()
        guard (2...32).contains(key.count), key.allSatisfy(ATOKReconversion.isKana) else { return nil }
        return key
    }

    private static func validSurface(_ surface: String) -> Bool {
        (2...32).contains(surface.count) && surface.contains(where: ATOKReconversion.isKanji)
            && surface.allSatisfy { ATOKReconversion.isKana($0) || ATOKReconversion.isKanji($0) }
    }
}
