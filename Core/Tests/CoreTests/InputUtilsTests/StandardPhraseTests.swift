@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@MainActor
private func withStandardPhraseManager(_ body: (SegmentsManager) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let defaults = Config.userDefaults
    let domain = UserDefaults.argumentDomain
    let previous = defaults.volatileDomain(forName: domain)
    var settings = previous
    settings[Config.KeyOperationStyle.key] = Config.KeyOperationStyle.Value.atok.rawValue
    settings[Config.Learning.key] = try JSONEncoder().encode(Config.Learning.Value.nothing)
    settings[Config.LearnPhraseConnections.key] = false
    settings[Config.LiveConversion.key] = false
    settings[Config.ATOKPrediction.key] = false
    defaults.setVolatileDomain(settings, forName: domain)
    defer { defaults.setVolatileDomain(previous, forName: domain) }

    let manager = SegmentsManager(kanaKanjiConverter: StandardDictionary.converter(),
                                  applicationDirectoryURL: directory, containerURL: nil,
                                  context: .init(useZenzai: false))
    try body(manager)
}

@MainActor
private func beginStandardPhraseConversion(_ reading: String, in manager: SegmentsManager) {
    manager.insertAtCursorPosition(reading, inputStyle: .direct)
    manager.insertCompositionSeparator(inputStyle: .direct)
    manager.beginATOKClauses()
    manager.requestSetCandidateWindowState(visible: false)
}

@MainActor
private func standardPhraseClauses(in manager: SegmentsManager) throws -> [(reading: String, text: String)] {
    var result: [(reading: String, text: String)] = []
    repeat {
        let candidate = try #require(manager.previewCandidate)
        result.append((candidate.data.map(\.ruby).joined().toHiragana(), candidate.text))
    } while manager.moveClause(1)
    return result
}

@MainActor
@Test func standardPhraseConvertsAloneAsOneInitialClause() throws {
    try withStandardPhraseManager { manager in
        let reading = "あめがあがった"
        beginStandardPhraseConversion(reading, in: manager)
        let first = try #require(manager.previewCandidate)
        #expect(first.text == "雨が上がった")
        #expect(first.data.map(\.ruby).joined() == reading.toKatakana())
        #expect(!manager.moveClause(1))
        #expect(manager.commitMarkedText(inputState: .previewing, learn: false) == "雨が上がった")
        #expect(manager.isEmpty)
    }
}

@MainActor
@Test func standardPhraseStartsLongSentenceAndLeavesFollowingClauseAccessible() throws {
    try withStandardPhraseManager { manager in
        let reading = "あめがあがったので、さんぽにでかけた。"
        beginStandardPhraseConversion(reading, in: manager)
        let first = try #require(manager.previewCandidate)
        #expect(first.text.hasPrefix("雨が上がった"))
        #expect(first.data.map(\.ruby).joined().toHiragana().hasPrefix("あめがあがった"))
        #expect(manager.moveClause(1))
        let following = try #require(manager.previewCandidate)
        #expect(!following.text.isEmpty)
        #expect(manager.focusedClauseOffset >= "雨が上がった".utf16.count)
        #expect(manager.getCurrentMarkedText(inputState: .previewing).map(\.content).joined().hasPrefix("雨が上がった"))
    }
}

@MainActor
@Test func standardPhraseAlsoGroupsAfterEarlierClauses() throws {
    try withStandardPhraseManager { manager in
        let reading = "そらをみたら、あめがあがった。"
        beginStandardPhraseConversion(reading, in: manager)
        let parts = try standardPhraseClauses(in: manager)
        #expect(parts.count > 1)
        #expect(parts.map(\.reading).joined() == reading)
        let phraseRange = try #require(reading.range(of: "あめがあがった"))
        let phraseStart = reading.distance(from: reading.startIndex, to: phraseRange.lowerBound)
        var offset = 0
        var found = false
        for part in parts {
            if offset == phraseStart, part.reading.hasPrefix("あめがあがった") {
                found = part.text.hasPrefix("雨が上がった")
            }
            offset += part.reading.count
        }
        #expect(found, "読みに対する文節境界で『雨が上がった』がまとまること")
    }
}

@MainActor
@Test func standardPhraseDoesNotChangeOrdinaryRainHomophone() throws {
    try withStandardPhraseManager { manager in
        let reading = "あめをかった"
        manager.insertAtCursorPosition(reading, inputStyle: .direct)
        manager.insertCompositionSeparator(inputStyle: .direct)
        let before = try #require(manager.previewCandidate?.text)
        manager.beginATOKClauses()
        manager.requestSetCandidateWindowState(visible: false)
        let parts = try standardPhraseClauses(in: manager)
        #expect(parts.map(\.reading).joined() == reading)
        #expect(parts.map(\.text).joined() == before)
        #expect(!parts.map(\.text).joined().contains("雨が上がった"))
        #expect(manager.commitMarkedText(inputState: .previewing, learn: false) == before)
    }
}

@MainActor
@Test func standardPhraseKeepsManualBoundaryEdit() throws {
    try withStandardPhraseManager { manager in
        let reading = "あめがあがったので、さんぽにでかけた。"
        beginStandardPhraseConversion(reading, in: manager)
        let original = try #require(manager.previewCandidate)
        #expect(original.text.hasPrefix("雨が上がった"))
        let originalLength = original.data.map(\.ruby).joined().count
        #expect(originalLength > 1)

        manager.editSegment(count: -1, atok: true)
        let shortened = try #require(manager.previewCandidate)
        #expect(shortened.data.map(\.ruby).joined().count == originalLength - 1)
        #expect(manager.convertTarget == reading)
        #expect(manager.moveClause(1))
        #expect(manager.moveClause(-1))
        let restoredFocus = try #require(manager.previewCandidate)
        #expect(restoredFocus.data.map(\.ruby).joined().count == originalLength - 1)
        #expect(manager.convertTarget == reading)
    }
}

@Test func standardPhraseProtectsExplicitSpellingsAndBoundaries() throws {
    func part(_ reading: String, _ text: String) -> ATOKClauses.Part {
        .init(reading: reading, choice: ATOKClauses.verbatim(text, reading: reading))
    }
    let start = part("あめが", "飴が")
    let end = part("あがった", "あがった")
    let grouped = StandardPhrases.grouping([start, end])
    #expect(grouped.count == 1)
    #expect(grouped.first?.choice.text == "雨が上がった")
    #expect(grouped.first?.choice.isLearningTarget == false)

    var learned = start
    learned.choice.data[0].metadata.insert(.isLearned)
    var user = end
    user.choice.data[0].metadata.insert(.isFromUserDictionary)
    #expect(StandardPhrases.grouping([learned, end]).map(\.choice.text) == ["飴が", "あがった"])
    #expect(StandardPhrases.grouping([start, user]).map(\.choice.text) == ["飴が", "あがった"])
    let larger = part("おおあめが", "大雨が")
    #expect(StandardPhrases.grouping([larger, end]).count == 2)
}

@Test func standardPhraseInflectionsAndIdiomsUseDistinctReadings() {
    for (reading, text) in [("あめがあがります", "雨が上がります"), ("あめがあがらない", "雨が上がらない"),
                            ("ゆきがふった", "雪が降った"), ("いそがばまわれ", "急がば回れ")] {
        #expect(StandardPhrases.entries[reading] == text)
    }
    #expect(StandardPhrases.entries["あめ"] == nil)
    #expect(StandardPhrases.entries["あめが"] == nil)
}

@Test func standardPhraseRestoresCompoundAcrossSpuriousBoundaries() {
    let parts = [("たけ", "丈"), ("ひご", "庇護"), ("できた", "できた")].map { reading, text in
        ATOKClauses.Part(reading: reading, choice: ATOKClauses.verbatim(text, reading: reading))
    }
    let grouped = StandardPhrases.grouping(parts)
    #expect(grouped.map(\.choice.text) == ["竹ひご", "できた"])
    #expect(grouped.map(\.reading).joined() == parts.map(\.reading).joined())
}
