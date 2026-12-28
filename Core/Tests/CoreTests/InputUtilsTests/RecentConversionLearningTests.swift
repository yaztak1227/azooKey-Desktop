@testable import Core
import Foundation
import Testing

@MainActor
private func withRecentConversionDirectory(_ body: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try body(directory)
}

@MainActor
@Test func recentConversionMatchesLatestSurfaceForNormalizedReading() throws {
    try withRecentConversionDirectory { directory in
        let learning = RecentConversionLearning(directory: directory)
        let candidates = ["漢字", "幹事", "感じ"]
        #expect(learning.record(reading: "かんじ", surface: "幹事"))
        #expect(learning.preferredIndex(for: "カンジ", surfaces: candidates) == 1)
        #expect(learning.preferredIndex(for: "かんじ", surfaces: ["漢字", "感じ"]) == nil)
        #expect(learning.record(reading: "カンジ", surface: "感じ"))
        #expect(learning.preferredIndex(for: "かんじ", surfaces: candidates) == 2)
        #expect(!learning.forget(reading: "かんじ", surface: "幹事"))
        #expect(learning.preferredIndex(for: "かんじ", surfaces: candidates) == 2)
        #expect(learning.forget(reading: "カンジ", surface: "感じ"))
        #expect(learning.preferredIndex(for: "かんじ", surfaces: candidates) == nil)

        #expect(learning.record(reading: "か\u{3099}", surface: "画"))
        #expect(learning.preferredIndex(for: "ガ", surfaces: ["が", "画"]) == 1)
    }
}

@MainActor
@Test func recentConversionStoresDigestsAndSkipsIdenticalWrites() throws {
    try withRecentConversionDirectory { directory in
        let learning = RecentConversionLearning(directory: directory)
        #expect(learning.record(reading: "かんじ", surface: "幹事"))

        let fileName = "recent-conversions.json"
        let file = directory.appendingPathComponent(fileName)
        let contents = try String(contentsOf: file, encoding: .utf8)
        #expect(!contents.contains("かんじ"))
        #expect(!contents.contains("カンジ"))
        #expect(!contents.contains("幹事"))
        let oldDate = Date(timeIntervalSince1970: 1_000)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: file.path)
        #expect(!learning.record(reading: "カンジ", surface: "幹事"))
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(attributes[.modificationDate] as? Date == oldDate)

        let reloaded = directory.appendingPathComponent("reloaded", isDirectory: true)
        try FileManager.default.createDirectory(at: reloaded, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: reloaded.appendingPathComponent(fileName))
        #expect(RecentConversionLearning(directory: reloaded).preferredIndex(for: "かんじ", surfaces: ["漢字", "幹事"]) == 1)
    }
}

@MainActor
@Test func recentConversionRejectsNonJapaneseAndOversizedInput() throws {
    try withRecentConversionDirectory { directory in
        let learning = RecentConversionLearning(directory: directory)
        for reading in ["", "email", "かんじ1", "かん じ", String(repeating: "か", count: 33)] {
            #expect(!learning.record(reading: reading, surface: "幹事"))
        }
        for surface in ["", "メール@example.com", "１２号", "絵文字😺", "漢\n字", String(repeating: "漢", count: 33)] {
            #expect(!learning.record(reading: "かんじ", surface: surface))
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(files.isEmpty)
    }
}

@MainActor
@Test func recentConversionSharesCacheAndResetsThroughLearningPreferences() throws {
    try withRecentConversionDirectory { directory in
        let writer = RecentConversionLearning(directory: directory)
        let reader = RecentConversionLearning(directory: directory)
        let candidates = ["漢字", "幹事"]
        #expect(reader.preferredIndex(for: "かんじ", surfaces: candidates) == nil)
        #expect(writer.record(reading: "かんじ", surface: "幹事"))
        #expect(reader.preferredIndex(for: "かんじ", surfaces: candidates) == 1)
        try ATOKBackspaceLearning.resetPreferences(in: directory)
        #expect(reader.preferredIndex(for: "かんじ", surfaces: candidates) == nil)
        #expect(writer.preferredIndex(for: "かんじ", surfaces: candidates) == nil)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("recent-conversions.json").path))
    }
}

@MainActor
@Test func recentConversionRetainsTheLatest256Readings() throws {
    try withRecentConversionDirectory { directory in
        let learning = RecentConversionLearning(directory: directory)
        let kana = Array("あいうえおかき")
        func reading(_ index: Int) -> String {
            let base = kana.count
            return String([kana[index / (base * base)], kana[index / base % base], kana[index % base]])
        }
        for index in 0..<256 {
            #expect(learning.record(reading: reading(index), surface: "漢字"))
        }
        #expect(learning.record(reading: reading(0), surface: "漢字"))
        #expect(learning.record(reading: reading(256), surface: "漢字"))
        #expect(learning.preferredIndex(for: reading(0), surfaces: ["漢字"]) == 0)
        #expect(learning.preferredIndex(for: reading(1), surfaces: ["漢字"]) == nil)
        #expect(learning.preferredIndex(for: reading(256), surfaces: ["漢字"]) == 0)
    }
}
