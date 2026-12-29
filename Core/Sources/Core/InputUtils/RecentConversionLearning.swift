import Crypto
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// Stores one recent candidate per normalized reading. The stored digests are used only to match existing candidates.
@MainActor
final class RecentConversionLearning {
    private struct Entry: Codable, Equatable {
        let reading: Data
        let surface: Data
    }

    private static let limit = 256
    private static var cache: [URL: [Entry]] = [:]

    private let directory: URL
    private var fileURL: URL { directory.appendingPathComponent("recent-conversions.json") }

    init(directory: URL) {
        self.directory = directory.standardizedFileURL
    }

    @discardableResult
    func record(reading: String, surface: String) -> Bool {
        guard let reading = Self.normalizedReading(reading),
              let surface = Self.normalizedSurface(surface) else { return false }
        let entry = Entry(reading: Self.readingDigest(reading), surface: Self.surfaceDigest(surface, reading: reading))
        let previous = entries()
        guard previous.first != entry else { return false }
        let retained = previous.filter { $0.reading != entry.reading }.prefix(Self.limit - 1)
        let updated = [entry] + Array(retained)
        return store(updated)
    }

    func hasPreference(for reading: String) -> Bool {
        guard let normalized = Self.normalizedReading(reading) else { return false }
        let key = Self.readingDigest(normalized)
        return entries().contains { $0.reading == key }
    }

    func preferredIndex(for reading: String, surfaces: [String]) -> Int? {
        guard !surfaces.isEmpty, let reading = Self.normalizedReading(reading) else { return nil }
        let key = Self.readingDigest(reading)
        guard let entry = entries().first(where: { $0.reading == key }) else { return nil }
        return surfaces.firstIndex { surface in
            guard let normalized = Self.normalizedSurface(surface) else { return false }
            return Self.surfaceDigest(normalized, reading: reading) == entry.surface
        }
    }

    @discardableResult
    func forget(reading: String, surface: String) -> Bool {
        guard let reading = Self.normalizedReading(reading),
              let surface = Self.normalizedSurface(surface) else { return false }
        let entry = Entry(reading: Self.readingDigest(reading), surface: Self.surfaceDigest(surface, reading: reading))
        let previous = entries()
        let updated = previous.filter { $0 != entry }
        guard updated.count != previous.count else { return false }
        return store(updated)
    }

    func reset() throws {
        do {
            try FileManager.default.removeItem(at: fileURL)
        } catch CocoaError.fileNoSuchFile {
            // Learning may have already been reset.
        }
        Self.cache[directory] = nil
    }

    private func entries() -> [Entry] {
        if let cached = Self.cache[directory] { return cached }
        let loaded = (try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: fileURL))) ?? []
        let limited = Array(loaded.prefix(Self.limit))
        Self.cache[directory] = limited
        return limited
    }

    private func store(_ entries: [Entry]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: fileURL, options: .atomic)
            Self.cache[directory] = entries
            return true
        } catch {
            return false
        }
    }

    private static func normalizedReading(_ reading: String) -> String? {
        let normalized = reading.precomposedStringWithCanonicalMapping.toKatakana()
        guard (1...32).contains(normalized.count),
              normalized.allSatisfy({ $0.unicodeScalars.count == 1 && ATOKReconversion.isKana($0) }) else { return nil }
        return normalized
    }

    private static func normalizedSurface(_ surface: String) -> String? {
        let normalized = surface.precomposedStringWithCanonicalMapping
        guard (1...32).contains(normalized.count), normalized.allSatisfy({ character in
            if character.unicodeScalars.count == 1 {
                return ATOKReconversion.isKana(character) || ATOKReconversion.isKanji(character)
            }
            let scalars = character.unicodeScalars
            return scalars.count == 2 && ATOKReconversion.isKanji(character)
                && scalars.last?.properties.isVariationSelector == true
        }) else { return nil }
        return normalized
    }

    private static func readingDigest(_ reading: String) -> Data {
        Data(SHA256.hash(data: Data("reading:\(reading)".utf8)))
    }

    private static func surfaceDigest(_ surface: String, reading: String) -> Data {
        Data(SHA256.hash(data: Data("surface:\(reading):\(surface)".utf8)))
    }
}
