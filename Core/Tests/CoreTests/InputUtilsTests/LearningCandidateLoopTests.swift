@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@MainActor
struct LearningCandidateLoopTests {
    struct Example: Sendable {
        let roman: String
        let reading: String
        let first: String
        let alternative: String
    }

    nonisolated private static let examples = [
        Example(roman: "joshiga", reading: "じょしが", first: "女子が", alternative: "助詞が"),
        Example(roman: "joshiwo", reading: "じょしを", first: "女子を", alternative: "助詞を"),
        Example(roman: "kanji", reading: "かんじ", first: "感じ", alternative: "漢字")
    ]

    @Test(arguments: LearningCandidateLoopTests.examples)
    func confirmedChoiceLeadsTheNextSessionAndCancellationKeepsIt(_ example: Example) throws {
        try withLearning(.inputAndOutput) { directory in
            let original = makeManager(in: directory)
            let initial = try openCandidates(for: example, in: original)
            let choice = initial.first == example.alternative ? example.first : example.alternative
            let cancelledChoice = choice == example.first ? example.alternative : example.first
            try select(choice, from: initial, in: original)
            #expect(original.commitMarkedText(inputState: .selecting, deferATOKLearning: true) == choice)
            #expect(original.isEmpty)
            original.deactivate()

            let next = makeManager(in: directory)
            let learned = try openCandidates(for: example, in: next, expectedPreview: choice)
            #expect(learned.first == choice)
            try select(cancelledChoice, from: learned, in: next)
            next.cancelConversion()
            #expect(next.convertTarget == example.reading)
            let afterCancellation = try openCandidates(for: example, in: next, expectedPreview: choice)
            #expect(afterCancellation.first == choice)
            next.cancelConversion()
            next.stopComposition()

            let isolatedDirectory = directory.appendingPathComponent("another-profile", isDirectory: true)
            try FileManager.default.createDirectory(at: isolatedDirectory, withIntermediateDirectories: false)
            defer { try? RecentConversionLearning(directory: isolatedDirectory).reset() }
            let isolated = makeManager(in: isolatedDirectory)
            let independent = try openCandidates(for: example, in: isolated)
            #expect(independent.first == initial.first)
            #expect(!RecentConversionLearning(directory: isolatedDirectory).hasPreference(for: example.reading))
        }
    }

    @Test(arguments: LearningCandidateLoopTests.examples)
    func disabledLearningDoesNotPromoteAConfirmedAlternative(_ example: Example) throws {
        try withLearning(.nothing) { directory in
            let original = makeManager(in: directory)
            let initial = try openCandidates(for: example, in: original)
            let choice = initial.first == example.alternative ? example.first : example.alternative
            try select(choice, from: initial, in: original)
            #expect(original.commitMarkedText(inputState: .selecting, deferATOKLearning: true) == choice)
            original.deactivate()

            let next = makeManager(in: directory)
            let reopened = try openCandidates(for: example, in: next)
            #expect(reopened.first == initial.first)
            #expect(!RecentConversionLearning(directory: directory).hasPreference(for: example.reading))
        }
    }

    private func openCandidates(for example: Example, in manager: SegmentsManager,
                                expectedPreview: String? = nil) throws -> [String] {
        manager.stopComposition()
        let style = InputStyle.mapped(id: .defaultRomanToKana)
        manager.insertAtCursorPosition(example.roman, inputStyle: style)
        #expect(manager.convertTarget == example.reading)
        manager.insertCompositionSeparator(inputStyle: style, skipUpdate: false)
        manager.beginATOKClauses()
        if let expectedPreview {
            #expect(manager.getCurrentMarkedText(inputState: .previewing).map(\.content).joined() == expectedPreview)
        }
        manager.enterCandidateSelection(from: .previewing, inputStyle: style, atok: true)
        guard case .selecting(let candidates, let row) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
            Issue.record("Missing candidates for \(example.reading)")
            return []
        }
        let texts = candidates.map(\.text)
        #expect(row == 0)
        #expect(texts.filter { $0 == example.first }.count == 1)
        #expect(texts.filter { $0 == example.alternative }.count == 1)
        return texts
    }

    private func select(_ text: String, from candidates: [String], in manager: SegmentsManager) throws {
        let row = try #require(candidates.firstIndex(of: text), "Missing candidate \(text)")
        manager.requestSelectingRow(row)
        #expect(manager.getCurrentMarkedText(inputState: .selecting).map(\.content).joined() == text)
    }

    private func makeManager(in directory: URL) -> SegmentsManager {
        SegmentsManager(kanaKanjiConverter: StandardDictionary.converter(), applicationDirectoryURL: directory,
                        containerURL: nil, context: .init(useZenzai: false))
    }

    private func withLearning(_ learning: Config.Learning.Value, _ run: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            try? RecentConversionLearning(directory: directory).reset()
            try? FileManager.default.removeItem(at: directory)
        }

        let defaults = Config.userDefaults
        let domain = UserDefaults.argumentDomain
        let previous = defaults.volatileDomain(forName: domain)
        var settings = previous
        settings[Config.KeyOperationStyle.key] = Config.KeyOperationStyle.Value.atok.rawValue
        settings[Config.Learning.key] = try JSONEncoder().encode(learning)
        settings[Config.LearnPhraseConnections.key] = false
        settings[Config.ATOKPreferLearnedSpelling.key] = true
        settings[Config.LiveConversion.key] = false
        settings[Config.ATOKPrediction.key] = false
        defaults.setVolatileDomain(settings, forName: domain)
        defer { defaults.setVolatileDomain(previous, forName: domain) }

        try run(directory)
    }
}
