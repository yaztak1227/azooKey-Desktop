@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@MainActor
struct SegmentsManagerPhraseConnectionTests {
    private func cancelReading(_ reading: String, in manager: SegmentsManager) {
        manager.insertAtCursorPosition(reading, inputStyle: .direct)
        manager.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: true)
        manager.cancelConversion()
        #expect(manager.convertTarget == reading)
        manager.stopComposition()
    }

    private func convertedCommit(_ reading: String, _ surface: String, in manager: SegmentsManager,
                                 learn: Bool = true) throws -> SegmentsManager.ATOKCommit {
        manager.insertAtCursorPosition(reading, inputStyle: .direct)
        manager.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: true)
        try select(surface, in: manager)
        let saved = try #require(manager.atokCommit(in: .selecting, learn: learn))
        let committed = manager.commitMarkedText(inputState: .selecting, learn: learn, deferATOKLearning: true)
        #expect(committed == surface)
        manager.flushPendingATOKLearning()
        return saved
    }

    @Test(arguments: [false, true])
    func recentChoiceSurvivesCancellationAndNonLearningCommit(_ atok: Bool) throws {
        try withManager(atok: atok, enabled: false) { manager, directory in
            let recent = RecentConversionLearning(directory: directory)
            let choices = ["感じ", "漢字"]
            try commit("kanji", as: "漢字", in: manager, atok: atok)
            #expect(recent.preferredIndex(for: "かんじ", surfaces: choices) == 1)

            manager.insertAtCursorPosition("かんじ", inputStyle: .direct)
            manager.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: atok)
            try select("感じ", in: manager)
            manager.cancelConversion()
            manager.stopComposition()
            try commit("kanji", as: "感じ", in: manager, atok: atok, learn: false)
            #expect(recent.preferredIndex(for: "かんじ", surfaces: choices) == 1)

            try commit("kanji", as: "感じ", in: manager, atok: atok)
            #expect(recent.preferredIndex(for: "かんじ", surfaces: choices) == 0)
            manager.insertAtCursorPosition("かんじ", inputStyle: .direct)
            manager.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: atok)
            try select("感じ", in: manager)
            manager.forgetMemory()
            #expect(recent.preferredIndex(for: "かんじ", surfaces: choices) == nil)
        }
    }

    @Test func undoingACommitPreservesPreviousRecentChoice() throws {
        try withManager(atok: true) { manager, directory in
            let recent = RecentConversionLearning(directory: directory)
            try commit("kanji", as: "漢字", in: manager, atok: true)
            manager.insertAtCursorPosition("かんじ", inputStyle: .direct)
            manager.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: true)
            try select("感じ", in: manager)
            let pending = try #require(manager.atokCommit(in: .selecting))
            #expect(manager.commitMarkedText(inputState: .selecting, deferATOKLearning: true) == "感じ")
            _ = manager.restoreATOKCommit(pending, showChoices: false)
            manager.flushPendingATOKLearning()
            #expect(recent.preferredIndex(for: "かんじ", surfaces: ["感じ", "漢字"]) == 1)
        }
    }

    @Test(arguments: [Config.Learning.Value.onlyOutput, .nothing])
    func recentChoiceRespectsHistoryMode(_ mode: Config.Learning.Value) throws {
        try withManager(atok: true, learning: mode) { manager, directory in
            let recent = RecentConversionLearning(directory: directory)
            // Seed a non-default choice without training the underlying converter.
            manager.insertAtCursorPosition("かんじ", inputStyle: .direct)
            let initial = try #require(manager.previewCandidate).text
            manager.stopComposition()
            let choice = initial == "漢字" ? "感じ" : "漢字"
            #expect(recent.record(reading: "かんじ", surface: choice))
            manager.insertAtCursorPosition("かんじ", inputStyle: .direct)
            #expect(manager.previewCandidate?.text == (mode == .onlyOutput ? choice : initial))
            manager.stopComposition()
            try commit("kanji", as: initial, in: manager, atok: true)
            #expect(recent.preferredIndex(for: "かんじ", surfaces: [initial, choice]) == 1)
            manager.resetLearningData()
            #expect(recent.preferredIndex(for: "かんじ", surfaces: [choice]) == nil)
        }
    }

    @Test(arguments: ["けん", "つるぎ"])
    func differentReadingsCanRepairACancelledConversion(_ reading: String) throws {
        try withManager(atok: true) { manager, directory in
            cancelReading("こっけん", in: manager)
            let first = try convertedCommit("くろい", "黒い", in: manager)
            let last = try convertedCommit(reading, "剣", in: manager)
            #expect(manager.learnRepairedReading(after: [first, last], keeping: "黒剣"))
            let newManager = SegmentsManager(kanaKanjiConverter: StandardDictionary.converter(),
                                             applicationDirectoryURL: directory, containerURL: nil,
                                             context: .init(useZenzai: false))
            newManager.insertAtCursorPosition("こっけん", inputStyle: .direct)
            newManager.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: true)
            #expect(newManager.previewCandidate?.text == "黒剣")
            #expect(newManager.commitMarkedText(inputState: .selecting) == "黒剣")
            newManager.resetLearningData()
            newManager.insertAtCursorPosition("こっけん", inputStyle: .direct)
            #expect(newManager.previewCandidate?.text != "黒剣")
        }
    }

    @Test(arguments: ["ordinary", "disabled", "deactivated", "noLearning", "wrongEdit"])
    func unrelatedEditsDoNotTeachACancelledReading(_ scenario: String) throws {
        try withManager(atok: true, enabled: scenario != "disabled") { manager, _ in
            if scenario != "ordinary" { cancelReading("こっけん", in: manager) }
            let first = try convertedCommit("くろい", "黒い", in: manager, learn: scenario != "noLearning")
            let last = try convertedCommit("けん", "剣", in: manager)
            if scenario == "deactivated" { manager.deactivate() }
            let edited = scenario == "wrongEdit" ? "黒刀" : "黒剣"
            #expect(!manager.learnRepairedReading(after: [first, last], keeping: edited))
            manager.insertAtCursorPosition("こっけん", inputStyle: .direct)
            #expect(manager.previewCandidate?.text != "黒剣")
        }
    }

    @Test func standardPrefixCommitLearnsTheOriginalReading() throws {
        try withManager { manager, directory in
            try commitStandardSplit(in: manager)
            try expectConnection("式", in: directory)

            manager.insertAtCursorPosition("まじゅつしき", inputStyle: .direct)
            #expect(manager.previewCandidate?.text == "魔術式")
            #expect(manager.previewCandidate?.isLearningTarget == false)
        }
    }

    @Test(arguments: [false, true])
    func atokEditedClausesLearnWithFullOrPartialCommit(_ partial: Bool) throws {
        try withManager(atok: true) { manager, directory in
            manager.insertAtCursorPosition("まじゅつしき", inputStyle: .direct)
            #expect(manager.previewCandidate?.text != "魔術四季")
            manager.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: true)
            // The dictionary may already place a boundary after まじゅつ. Move it before choosing the split.
            let initialLength = try #require(manager.previewCandidate).rubyCount
            if initialLength == 4 {
                manager.editSegment(count: -1, atok: true)
            }
            let focusedLength = try #require(manager.previewCandidate).rubyCount
            manager.editSegment(count: 4 - focusedLength, atok: true)
            try select("魔術", in: manager)

            if partial {
                let prefix = try #require(manager.firstClauseToCommit(in: .selecting))
                #expect(prefix.text == "魔術")
                manager.prefixCandidateCommited(prefix, leftSideContext: "")
                #expect(manager.convertTarget == "しき")
                #expect(try PhraseConnectionLearning.storedEntries(in: directory).isEmpty)
            } else {
                #expect(manager.moveClause(1))
            }

            manager.enterCandidateSelection(from: .previewing, inputStyle: .direct, atok: true)
            let suffixLength = try #require(manager.previewCandidate).rubyCount
            if suffixLength < 2 {
                manager.editSegment(count: 2 - suffixLength, atok: true)
            }
            try select("四季", in: manager)
            let committed = manager.commitMarkedText(inputState: .selecting)
            #expect(committed == (partial ? "四季" : "魔術四季"))
            try expectConnection("四季", in: directory)

            manager.insertAtCursorPosition("まじゅつしき", inputStyle: .direct)
            #expect(manager.previewCandidate?.text == "魔術四季")
        }
    }

    @Test(arguments: [false, true])
    func cancelledConversionLearnsFromTwoSeparateCommits(_ atok: Bool) throws {
        try withManager(atok: atok) { manager, directory in
            cancelWholeConversion(in: manager, atok: atok)
            try commit("mazyutu", as: "魔術", in: manager, atok: atok)
            #expect(try PhraseConnectionLearning.storedEntries(in: directory).isEmpty)
            try commit("siki", as: "式", in: manager, atok: atok)
            try expectConnection("式", in: directory)
        }
    }

    @Test func ordinaryAdjacentCommitsDoNotFormAConnection() throws {
        try withManager { manager, directory in
            try commit("mazyutu", as: "魔術", in: manager)
            try commit("siki", as: "式", in: manager)
            #expect(try PhraseConnectionLearning.storedEntries(in: directory).isEmpty)
        }
    }

    @Test func mismatchedReadingDropsTheCancelledConversion() throws {
        try withManager { manager, directory in
            cancelWholeConversion(in: manager)
            try commit("mazyutu", as: "魔術", in: manager)
            try commit("siken", as: "試験", in: manager)
            try commit("siki", as: "式", in: manager)
            #expect(try PhraseConnectionLearning.storedEntries(in: directory).isEmpty)
        }
    }

    @Test func committingWithoutLearningDiscardsTheConnection() throws {
        try withManager { manager, directory in
            cancelWholeConversion(in: manager)
            try commit("mazyutu", as: "魔術", in: manager, learn: false)
            try commit("siki", as: "式", in: manager)
            #expect(try PhraseConnectionLearning.storedEntries(in: directory).isEmpty)
        }
    }

    @Test(arguments: [Config.Learning.Value.onlyOutput, .nothing])
    func historySettingsPreventNewConnections(_ learning: Config.Learning.Value) throws {
        try withManager(learning: learning) { manager, directory in
            try commitStandardSplit(in: manager)
            #expect(try PhraseConnectionLearning.storedEntries(in: directory).isEmpty)
        }
    }

    @Test func disabledSettingPreventsNewConnections() throws {
        try withManager(enabled: false) { manager, directory in
            try commitStandardSplit(in: manager)
            #expect(try PhraseConnectionLearning.storedEntries(in: directory).isEmpty)
        }
    }

    @Test func forgettingTheFocusedClauseRemovesTheLearnedConnection() throws {
        try withManager(atok: true) { manager, directory in
            cancelWholeConversion(in: manager, atok: true)
            try commit("mazyutu", as: "魔術", in: manager, atok: true)
            try commit("siki", as: "四季", in: manager, atok: true)
            try expectConnection("四季", in: directory)
            manager.insertAtCursorPosition("まじゅつしき", inputStyle: .direct)
            manager.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: true)
            try select("魔術", in: manager)
            manager.forgetMemory()
            let remaining = try PhraseConnectionLearning.storedEntries(in: directory)
            #expect(remaining.isEmpty)
        }
    }

    @Test func storedConnectionsRespectLearningModeAndToggle() throws {
        try withManager { manager, directory in
            try commitStandardSplit(in: manager, suffix: "四季")
            let modes: [(Config.Learning.Value, Bool, Bool)] = [
                (.onlyOutput, true, true), (.nothing, true, false), (.inputAndOutput, false, false)
            ]
            let defaults = Config.userDefaults
            var settings = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
            for (mode, enabled, showsConnection) in modes {
                settings[Config.Learning.key] = try JSONEncoder().encode(mode)
                settings[Config.LearnPhraseConnections.key] = enabled
                defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)

                manager.insertAtCursorPosition("まじゅつしき", inputStyle: .direct)
                let candidate = try #require(manager.previewCandidate)
                #expect((candidate.text == "魔術四季" && !candidate.isLearningTarget) == showsConnection)
                manager.stopComposition()
            }
            try expectConnection("四季", in: directory)
        }
    }

    private func commitStandardSplit(in manager: SegmentsManager, suffix: String = "式") throws {
        manager.insertAtCursorPosition("まじゅつしき", inputStyle: .direct)
        manager.editSegment(count: -2)
        try select("魔術", in: manager)
        let prefix = try #require(manager.firstClauseToCommit(in: .selecting))
        #expect(prefix.text == "魔術")
        manager.prefixCandidateCommited(prefix, leftSideContext: "")
        #expect(manager.convertTarget == "しき")
        try select(suffix, in: manager)
        #expect(manager.commitMarkedText(inputState: .selecting) == suffix)
    }

    private func cancelWholeConversion(in manager: SegmentsManager, atok: Bool = false) {
        let style = InputStyle.mapped(id: .defaultRomanToKana)
        manager.insertAtCursorPosition("mazyutusiki", inputStyle: style)
        #expect(manager.convertTarget == "まじゅつしき")
        manager.enterCandidateSelection(from: .composing, inputStyle: style, atok: atok)
        manager.cancelConversion()
        #expect(manager.getCurrentMarkedText(inputState: .composing).map(\.content).joined() == "まじゅつしき")
        manager.stopComposition()
    }

    private func commit(_ input: String, as surface: String, in manager: SegmentsManager,
                        atok: Bool = false, learn: Bool = true) throws {
        let style = InputStyle.mapped(id: .defaultRomanToKana)
        manager.insertAtCursorPosition(input, inputStyle: style)
        manager.enterCandidateSelection(from: .composing, inputStyle: style, atok: atok)
        try select(surface, in: manager)
        #expect(manager.commitMarkedText(inputState: .selecting, learn: learn) == surface)
    }

    private func select(_ surface: String, in manager: SegmentsManager) throws {
        guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
            Issue.record("Expected conversion candidates for \(surface)")
            return
        }
        let index = try #require(candidates.firstIndex { $0.text == surface })
        manager.requestSelectingRow(index)
    }

    private func expectConnection(_ suffix: String, in directory: URL) throws {
        #expect(try PhraseConnectionLearning.storedEntries(in: directory) == [
            .init(reading: "マジュツシキ", parts: [
                .init(reading: "マジュツ", surface: "魔術"),
                .init(reading: "シキ", surface: suffix)
            ])
        ])
    }

    private func withManager(atok: Bool = false, learning: Config.Learning.Value = .inputAndOutput, enabled: Bool = true,
                             _ body: (SegmentsManager, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? PhraseConnectionLearning.reset(in: directory)
            try? FileManager.default.removeItem(at: directory)
        }

        let defaults = Config.userDefaults
        let previous = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var settings = previous
        settings[Config.KeyOperationStyle.key] = (atok ? Config.KeyOperationStyle.Value.atok : .standard).rawValue
        settings[Config.Learning.key] = try JSONEncoder().encode(learning)
        settings[Config.LearnPhraseConnections.key] = enabled
        settings[Config.LiveConversion.key] = false
        settings[Config.ATOKPrediction.key] = false
        defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }

        let manager = SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(), applicationDirectoryURL: directory,
                                      containerURL: nil, context: .init(useZenzai: false))
        try body(manager, directory)
    }
}
