@testable import Core
import Foundation
import Testing

@MainActor
private func withPhraseDirectory(_ body: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try body(directory)
}

@MainActor
@Test func phraseConnectionLearnsOnlyCompleteMatchingSplit() throws {
    try withPhraseDirectory { directory in
        let learning = PhraseConnectionLearning(directory: directory)
        learning.beginEditedConversion(reading: "まじゅつしき", sourceID: "editor")
        learning.cancel(sourceID: "editor")
        learning.beginEditedConversion(reading: "まじゅつ", sourceID: "editor")
        #expect(!learning.confirm(reading: "まじゅつ", surface: "魔術", sourceID: "editor", learningEnabled: true))
        let partialEntries = try PhraseConnectionLearning.storedEntries(in: directory)
        #expect(partialEntries.isEmpty)
        learning.beginEditedConversion(reading: "しき", sourceID: "editor")
        #expect(learning.confirm(reading: "しき", surface: "式", sourceID: "editor", learningEnabled: true))

        let entry = try #require(learning.candidate(for: "まじゅつしき"))
        #expect(entry.reading == "マジュツシキ")
        #expect(entry.parts == [.init(reading: "マジュツ", surface: "魔術"), .init(reading: "シキ", surface: "式")])
        let candidate = entry.candidate(composingCount: .surfaceCount(6))
        #expect(candidate.text == "魔術式")
        #expect(candidate.data.map(\.ruby) == ["マジュツ", "シキ"])
        #expect(!candidate.isLearningTarget)
        #expect(PhraseConnectionLearning(directory: directory).candidate(for: "マジュツシキ") == entry)
    }
}

@MainActor
@Test func phraseConnectionDiscardsInvalidSequencesWithoutSavingPartialText() throws {
    try withPhraseDirectory { directory in
        let learning = PhraseConnectionLearning(directory: directory)
        learning.beginEditedConversion(reading: "まじゅつしき", sourceID: "editor")
        #expect(!learning.confirm(reading: "まじゅつ", surface: "魔術", sourceID: "editor", learningEnabled: true))
        #expect(!learning.confirm(reading: "しけ", surface: "試験", sourceID: "editor", learningEnabled: true))
        #expect(!learning.confirm(reading: "しき", surface: "式", sourceID: "editor", learningEnabled: true))
        learning.beginEditedConversion(reading: "まじゅつしき", sourceID: "editor")
        #expect(!learning.confirm(reading: "まじゅつ", surface: "魔術", sourceID: "other", learningEnabled: true))
        #expect(!learning.confirm(reading: "まじゅつ", surface: "魔術", sourceID: "editor", learningEnabled: true))
        learning.beginEditedConversion(reading: "まじゅつしき", sourceID: "editor")
        #expect(!learning.confirm(reading: "まじゅつ", surface: "魔術", sourceID: "editor", learningEnabled: false))
        #expect(!learning.confirm(reading: "しき", surface: "式", sourceID: "editor", learningEnabled: true))
        let invalidEntries = try PhraseConnectionLearning.storedEntries(in: directory)
        #expect(invalidEntries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("phrase-connections.json").path))
    }
}

@MainActor
@Test func phraseConnectionExpiresAndResetsAcrossInstances() throws {
    try withPhraseDirectory { directory in
        var time = Date(timeIntervalSince1970: 1_000)
        let first = PhraseConnectionLearning(directory: directory, now: { time })
        let second = PhraseConnectionLearning(directory: directory, now: { time })
        first.beginEditedConversion(reading: "まじゅつしき", sourceID: "first")
        time.addTimeInterval(31)
        #expect(!first.confirm(reading: "まじゅつ", surface: "魔術", sourceID: "first", learningEnabled: true))
        first.beginEditedConversion(reading: "まじゅつしき", sourceID: "first")
        #expect(!first.confirm(reading: "まじゅつ", surface: "魔術", sourceID: "first", learningEnabled: true))
        try PhraseConnectionLearning.reset(in: directory)
        #expect(!second.confirm(reading: "しき", surface: "式", sourceID: "first", learningEnabled: true))
        let resetEntries = try PhraseConnectionLearning.storedEntries(in: directory)
        #expect(resetEntries.isEmpty)
    }
}

@MainActor
@Test func phraseConnectionForgettingAndGlobalResetInvalidateOtherManagers() throws {
    try withPhraseDirectory { directory in
        let first = PhraseConnectionLearning(directory: directory)
        let second = PhraseConnectionLearning(directory: directory)
        #expect(second.candidate(for: "まじゅつしき") == nil)
        first.beginEditedConversion(reading: "まじゅつしき", sourceID: "first")
        #expect(!first.confirm(reading: "まじゅつ", surface: "魔術", sourceID: "first", learningEnabled: true))
        #expect(first.confirm(reading: "しき", surface: "式", sourceID: "first", learningEnabled: true))
        #expect(second.candidate(for: "まじゅつしき") != nil)
        #expect(second.forget(reading: "まじゅつしき"))
        #expect(first.candidate(for: "まじゅつしき") == nil)
        first.beginEditedConversion(reading: "まじゅつしき", sourceID: "first")
        #expect(!first.confirm(reading: "まじゅつ", surface: "魔術", sourceID: "first", learningEnabled: true))
        #expect(first.confirm(reading: "しき", surface: "式", sourceID: "first", learningEnabled: true))
        try PhraseConnectionLearning.reset(in: directory)
        #expect(first.candidate(for: "まじゅつしき") == nil)
        #expect(second.candidate(for: "まじゅつしき") == nil)
    }
}

@MainActor
@Test func phraseConnectionIgnoresOrdinaryAndSingleCommitInput() throws {
    try withPhraseDirectory { directory in
        let learning = PhraseConnectionLearning(directory: directory)
        #expect(!learning.confirm(reading: "まじゅつ", surface: "魔術", sourceID: "editor", learningEnabled: true))
        #expect(!learning.confirm(reading: "しき", surface: "式", sourceID: "editor", learningEnabled: true))
        learning.beginEditedConversion(reading: "まじゅつしき", sourceID: "editor")
        #expect(!learning.confirm(reading: "まじゅつしき", surface: "魔術式", sourceID: "editor", learningEnabled: true))
        #expect(learning.candidate(for: "まじゅつしき") == nil)
        let ordinaryEntries = try PhraseConnectionLearning.storedEntries(in: directory)
        #expect(ordinaryEntries.isEmpty)
    }
}

@MainActor
@Test func phraseConnectionKeepsAtMostSixtyFourLearnedReadings() throws {
    try withPhraseDirectory { directory in
        let learning = PhraseConnectionLearning(directory: directory)
        let kana = Array("あいうえおかきくけこ")
        for index in 0..<70 {
            let reading = String(kana[index / 10]) + String(kana[index % 10])
            learning.beginEditedConversion(reading: reading, sourceID: "editor")
            #expect(!learning.confirm(reading: String(reading.prefix(1)), surface: "魔", sourceID: "editor", learningEnabled: true))
            #expect(learning.confirm(reading: String(reading.suffix(1)), surface: "術", sourceID: "editor", learningEnabled: true))
        }
        let cappedEntries = try PhraseConnectionLearning.storedEntries(in: directory)
        #expect(cappedEntries.count == 64)
        #expect(learning.candidate(for: "ああ") == nil)
        #expect(learning.candidate(for: "きこ") != nil)
    }
}
