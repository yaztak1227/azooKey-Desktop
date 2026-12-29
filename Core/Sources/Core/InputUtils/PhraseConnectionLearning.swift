import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// An explicitly edited conversion can teach a connection between separately committed clauses.
/// Partial or cancelled input lives only in memory; the file contains completed connections only.
@MainActor
final class PhraseConnectionLearning {
    struct Part: Codable, Equatable {
        let reading: String
        let surface: String
    }

    struct Entry: Codable, Equatable {
        let reading: String
        let parts: [Part]

        var surface: String { parts.map(\.surface).joined() }

        func candidate(composingCount: ComposingCount) -> Candidate {
            let value: PValue = -8
            let mid = MIDData.一般.mid
            var candidate = Candidate(
                text: surface, value: value, composingCount: composingCount, lastMid: mid,
                data: parts.map {
                    DicdataElement(word: $0.surface, ruby: $0.reading,
                                   cid: CIDData.一般名詞.cid, mid: mid, value: value)
                }
            )
            candidate.isLearningTarget = false
            return candidate
        }
    }

    private struct Pending {
        let reading: String
        let sourceID: String
        let startedAt: Date
        var parts: [Part] = []
        var confirmedReading = ""
        var hasExplicitBoundaryEdit = false
    }

    private static let fileName = "phrase-connections.json"
    private static let limit = 64
    private static let maximumParts = 6
    private static let editingWindow: TimeInterval = 30
    private static var pendingByDirectory: [URL: Pending] = [:]
    private static var cache: [URL: [Entry]] = [:]

    private let directory: URL
    private let now: () -> Date
    private(set) var completedExplicitEntry: Entry?
    private var pending: Pending? {
        get { Self.pendingByDirectory[directory] }
        set { Self.pendingByDirectory[directory] = newValue }
    }
    private var cachedEntries: [Entry]? {
        get { Self.cache[directory] }
        set { Self.cache[directory] = newValue }
    }

    init(directory: URL, now: @escaping () -> Date = Date.init) {
        self.directory = directory.standardizedFileURL
        self.now = now
    }

    /// Call only after an explicit conversion edit or cancellation of that conversion.
    func beginEditedConversion(reading: String, sourceID: String, explicitBoundaryEdit: Bool = false) {
        guard !sourceID.isEmpty, let reading = Self.validReading(reading, minimum: 2) else {
            pending = nil
            return
        }
        if var current = pending, current.sourceID == sourceID,
           now().timeIntervalSince(current.startedAt) <= Self.editingWindow {
            if current.parts.isEmpty && current.reading.hasPrefix(reading) {
                current.hasExplicitBoundaryEdit = current.hasExplicitBoundaryEdit || explicitBoundaryEdit
                pending = current
                return
            }
            if !current.parts.isEmpty && current.reading == current.confirmedReading + reading {
                current.hasExplicitBoundaryEdit = current.hasExplicitBoundaryEdit || explicitBoundaryEdit
                pending = current
                return
            }
        }
        pending = Pending(reading: reading, sourceID: sourceID, startedAt: now(),
                          hasExplicitBoundaryEdit: explicitBoundaryEdit)
    }

    /// Cancellation keeps the original reading so a subsequent split conversion can complete it.
    func cancel(sourceID: String) {
        guard pending?.sourceID == sourceID else { return }
        // Once a clause has been committed, cancellation breaks the sequence.
        if pending?.parts.isEmpty == false {
            pending = nil
        } else {
            pending?.hasExplicitBoundaryEdit = false
        }
    }

    func reset(sourceID: String) {
        if pending?.sourceID == sourceID { pending = nil }
    }

    func hasPending(sourceID: String) -> Bool {
        guard let current = pending else { return false }
        let elapsed = now().timeIntervalSince(current.startedAt)
        guard elapsed >= 0, elapsed <= Self.editingWindow else {
            pending = nil
            return false
        }
        guard current.sourceID == sourceID else {
            pending = nil
            return false
        }
        return true
    }

    /// Returns true only when a complete connection was saved successfully.
    @discardableResult
    func confirm(reading: String, surface: String, sourceID: String, learningEnabled: Bool) -> Bool {
        completedExplicitEntry = nil
        guard var current = pending else { return false }
        guard current.sourceID == sourceID,
              learningEnabled,
              now().timeIntervalSince(current.startedAt) >= 0,
              now().timeIntervalSince(current.startedAt) <= Self.editingWindow,
              current.parts.count < Self.maximumParts,
              let partReading = Self.validReading(reading, minimum: 1),
              Self.validSurface(surface)
        else {
            pending = nil
            return false
        }

        let combinedReading = current.confirmedReading + partReading
        guard current.reading.hasPrefix(combinedReading) else {
            pending = nil
            return false
        }
        current.parts.append(Part(reading: partReading, surface: surface))
        current.confirmedReading = combinedReading
        guard combinedReading == current.reading else {
            pending = current
            return false
        }
        pending = nil
        guard current.parts.count >= 2,
              current.parts.contains(where: { $0.surface.contains(where: ATOKReconversion.isKanji) }),
              current.parts.map(\.surface).joined().count <= 48 else { return false }
        let entry = Entry(reading: current.reading, parts: current.parts)
        let saved = record(entry)
        if saved && current.hasExplicitBoundaryEdit { completedExplicitEntry = entry }
        return saved
    }

    func takeCompletedExplicitEntry() -> Entry? {
        defer { completedExplicitEntry = nil }
        return completedExplicitEntry
    }

    func candidate(for reading: String) -> Entry? {
        guard let key = Self.validReading(reading, minimum: 2) else { return nil }
        return entries().first { $0.reading == key }
    }

    @discardableResult
    func forget(reading: String) -> Bool {
        guard let key = Self.validReading(reading, minimum: 2) else { return false }
        if pending?.reading == key { pending = nil }
        let previous = entries()
        let remaining = previous.filter { $0.reading != key }
        guard remaining.count != previous.count else { return false }
        do {
            try Self.store(remaining, in: directory)
            cachedEntries = remaining
            return true
        } catch { return false }
    }

    func resetLearning() throws {
        pending = nil
        try Self.reset(in: directory)
        cachedEntries = []
    }

    static func storedEntries(in directory: URL) throws -> [Entry] {
        do {
            return try JSONDecoder().decode([Entry].self, from: Data(contentsOf: fileURL(in: directory)))
                .filter(isValidEntry)
                .prefix(limit)
                .map { $0 }
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    static func forget(reading: String, in directory: URL) throws {
        guard let key = validReading(reading, minimum: 2) else { return }
        if pendingByDirectory[directory.standardizedFileURL]?.reading == key {
            pendingByDirectory[directory.standardizedFileURL] = nil
        }
        let remaining = try storedEntries(in: directory).filter { $0.reading != key }
        try store(remaining, in: directory)
        cache[directory.standardizedFileURL] = remaining
    }

    static func reset(in directory: URL) throws {
        pendingByDirectory[directory.standardizedFileURL] = nil
        cache[directory.standardizedFileURL] = nil
        do { try FileManager.default.removeItem(at: fileURL(in: directory)) }
        catch CocoaError.fileNoSuchFile { }
    }

    private func entries() -> [Entry] {
        if let cachedEntries { return cachedEntries }
        let loaded = (try? Self.storedEntries(in: directory)) ?? []
        cachedEntries = loaded
        return loaded
    }

    private func record(_ entry: Entry) -> Bool {
        let updated = [entry] + Array(entries().filter { $0.reading != entry.reading }.prefix(Self.limit - 1))
        do {
            try Self.store(updated, in: directory)
            cachedEntries = updated
            return true
        } catch { return false }
    }

    private static func store(_ entries: [Entry], in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(Array(entries.prefix(limit))).write(to: fileURL(in: directory), options: .atomic)
    }

    private static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent(fileName)
    }

    private static func validReading(_ reading: String, minimum: Int) -> String? {
        let normalized = reading.toKatakana()
        guard (minimum...32).contains(normalized.count),
              normalized.allSatisfy(ATOKReconversion.isKana) else { return nil }
        return normalized
    }

    private static func validSurface(_ surface: String) -> Bool {
        !surface.isEmpty && surface.count <= 32 &&
        !surface.contains(where: {
            $0.isWhitespace || $0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        })
    }

    private static func isValidEntry(_ entry: Entry) -> Bool {
        guard (2...maximumParts).contains(entry.parts.count),
              entry.surface.count <= 48,
              entry.parts.contains(where: { $0.surface.contains(where: ATOKReconversion.isKanji) }),
              validReading(entry.reading, minimum: 2) == entry.reading else { return false }
        return entry.parts.allSatisfy {
            validReading($0.reading, minimum: 1) == $0.reading && validSurface($0.surface)
        } && entry.parts.map(\.reading).joined() == entry.reading
    }
}
