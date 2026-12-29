@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@MainActor
struct AutoWordLearningTests {
    private let reading = "まじゅつしき"
    private let surface = "魔術四季"

    @Test(arguments: [false, true])
    func confirmedSplitBecomesAUserDictionaryCandidate(_ atok: Bool) throws {
        try withProfile(atok: atok) { directory in
            let manager = makeManager(in: directory)
            #expect(try learnedCandidates(for: reading, in: manager, atok: atok).isEmpty)
            if atok {
                try selectATOKSplit(reading, left: "まじゅつ", first: "魔術", rest: "四季", in: manager)
                #expect(try AutoLearnedUserDictionary.entries(in: directory).isEmpty)
                #expect(manager.commitMarkedText(inputState: .selecting, deferATOKLearning: true) == surface)
            } else {
                manager.insertAtCursorPosition(reading, inputStyle: .direct)
                manager.editSegment(count: -2)
                try select("魔術", in: manager)
                let prefix = try #require(manager.firstClauseToCommit(in: .selecting))
                manager.prefixCandidateCommited(prefix, leftSideContext: "")
                #expect(manager.convertTarget == "しき")
                #expect(try AutoLearnedUserDictionary.entries(in: directory).isEmpty)
                try select("四季", in: manager)
                #expect(manager.commitMarkedText(inputState: .selecting) == "四季")
            }
            manager.deactivate()

            let entries = try AutoLearnedUserDictionary.entries(in: directory)
            #expect(entries.map(\.reading) == ["マジュツシキ"])
            #expect(entries.map(\.surface) == [surface])

            let reopened = makeManager(in: directory)
            #expect(try learnedCandidates(for: reading, in: reopened, atok: atok) == [surface])

            try AutoLearnedUserDictionary.forget(reading: reading, surface: surface, in: directory)
            #expect(try AutoLearnedUserDictionary.entries(in: directory).isEmpty)
            #expect(try learnedCandidates(for: reading, in: reopened, atok: atok).isEmpty)
        }
    }

    @Test func sameReadingKeepsMultipleWordsAndDeletesOnlyTheRequestedOne() throws {
        try withProfile { directory in
            let manager = makeManager(in: directory)
            let alternate = "魔術士気"
            for (suffix, word) in [("四季", surface), ("士気", alternate)] {
                try selectATOKSplit(reading, left: "まじゅつ", first: "魔術", rest: suffix, in: manager)
                #expect(manager.commitMarkedText(inputState: .selecting) == word)
            }
            manager.deactivate()

            let reopened = makeManager(in: directory)
            #expect(try Set(learnedCandidates(for: reading, in: reopened, atok: true)) == [surface, alternate])
            try AutoLearnedUserDictionary.forget(reading: reading, surface: alternate, in: directory)
            #expect(try AutoLearnedUserDictionary.entries(in: directory).map(\.surface) == [surface])
            #expect(try learnedCandidates(for: reading, in: reopened, atok: true) == [surface])
        }
    }

    @Test func savedDictionaryCanBeReadAndEditedInANewProfile() throws {
        try withProfile { directory in
            let manager = makeManager(in: directory)
            try selectATOKSplit(reading, left: "まじゅつ", first: "魔術", rest: "四季", in: manager)
            #expect(manager.commitMarkedText(inputState: .selecting) == surface)

            let copy = directory.appendingPathComponent("reopened-profile", isDirectory: true)
            let filename = "auto-learned-user-dictionary.json"
            try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: false)
            defer { try? PhraseConnectionLearning.reset(in: copy) }
            try FileManager.default.copyItem(at: directory.appendingPathComponent(filename),
                                             to: copy.appendingPathComponent(filename))

            let reopened = makeManager(in: copy)
            #expect(try learnedCandidates(for: reading, in: reopened, atok: true) == [surface])
            try AutoLearnedUserDictionary.forget(reading: reading, surface: surface, in: copy)
            #expect(try AutoLearnedUserDictionary.entries(in: copy).isEmpty)
            #expect(try learnedCandidates(for: reading, in: reopened, atok: true).isEmpty)
            #expect(try AutoLearnedUserDictionary.entries(in: directory).map(\.surface) == [surface])
        }
    }

    @Test func kanjiAndKatakanaCompoundIsRegistered() throws {
        try withProfile { directory in
            let reading = "まじゅつるーぷ"
            let word = "魔術ループ"
            let manager = makeManager(in: directory)
            try selectATOKSplit(reading, left: "まじゅつ", first: "魔術", rest: "ループ", in: manager)
            #expect(manager.commitMarkedText(inputState: .selecting) == word)
            #expect(try AutoLearnedUserDictionary.entries(in: directory).map(\.surface) == [word])
            #expect(try learnedCandidates(for: reading, in: makeManager(in: directory), atok: true) == [word])
            let next = makeManager(in: directory)
            next.insertAtCursorPosition(reading + "を", inputStyle: .direct)
            next.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: true)
            #expect(candidates(in: next).first?.text == word + "を")
            #expect(next.commitMarkedText(inputState: .selecting) == word + "を")
            #expect(try AutoLearnedUserDictionary.entries(in: directory).map(\.surface) == [word])
        }
    }

    @Test func cancelledSplitDoesNotRegisterAWord() throws {
        try withProfile { directory in
            let manager = makeManager(in: directory)
            try selectATOKSplit(reading, left: "まじゅつ", first: "魔術", rest: "四季", in: manager)
            manager.cancelConversion()
            #expect(manager.convertTarget == reading)
            manager.stopComposition()

            // The existing phrase history can learn from these subsequent ordinary commits.
            for (partReading, partSurface) in [("まじゅつ", "魔術"), ("しき", "四季")] {
                manager.insertAtCursorPosition(partReading, inputStyle: .direct)
                manager.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: true)
                try select(partSurface, in: manager)
                #expect(manager.commitMarkedText(inputState: .selecting) == partSurface)
            }
            manager.deactivate()

            #expect(try AutoLearnedUserDictionary.entries(in: directory).isEmpty)
            #expect(try learnedCandidates(for: reading, in: makeManager(in: directory), atok: true).isEmpty)
        }
    }

    @Test func undoingATOKCommitRemovesItsNewWord() throws {
        try withProfile { directory in
            let manager = makeManager(in: directory)
            try selectATOKSplit(reading, left: "まじゅつ", first: "魔術", rest: "四季", in: manager)
            let commit = try #require(manager.atokCommit(in: .selecting))
            #expect(manager.commitMarkedText(inputState: .selecting, deferATOKLearning: true) == surface)
            _ = manager.restoreATOKCommit(commit, showChoices: false)
            manager.flushPendingATOKLearning()
            #expect(manager.convertTarget == reading)
            #expect(try AutoLearnedUserDictionary.entries(in: directory).isEmpty)
        }
    }

    @Test(arguments: [Config.Learning.Value.onlyOutput, .nothing])
    func learningModesThatDoNotSaveHistoryDoNotRegisterAWord(_ mode: Config.Learning.Value) throws {
        try withProfile(learning: mode) { directory in
            let manager = makeManager(in: directory)
            try selectATOKSplit(reading, left: "まじゅつ", first: "魔術", rest: "四季", in: manager)
            #expect(manager.commitMarkedText(inputState: .selecting) == surface)
            #expect(try AutoLearnedUserDictionary.entries(in: directory).isEmpty)
        }
    }

    @Test func committingWithoutLearningDoesNotRegisterAWord() throws {
        try withProfile { directory in
            let manager = makeManager(in: directory)
            try selectATOKSplit(reading, left: "まじゅつ", first: "魔術", rest: "四季", in: manager)
            #expect(manager.commitMarkedText(inputState: .selecting, learn: false) == surface)
            #expect(try AutoLearnedUserDictionary.entries(in: directory).isEmpty)
        }
    }

    @Test func existingManualEntryIsNotDuplicatedOrModified() throws {
        try withProfile { directory in
            let defaults = Config.userDefaults
            let domain = UserDefaults.argumentDomain
            var settings = defaults.volatileDomain(forName: domain)
            let manual = Config.UserDictionary.Value(items: [
                .init(word: surface, reading: reading, hint: "手動登録の注釈")
            ])
            settings[Config.UserDictionary.key] = try JSONEncoder().encode(manual)
            defaults.setVolatileDomain(settings, forName: domain)
            let manager = makeManager(in: directory)
            try selectATOKSplit(reading, left: "まじゅつ", first: "魔術", rest: "四季", in: manager)
            #expect(manager.commitMarkedText(inputState: .selecting) == surface)
            #expect(try AutoLearnedUserDictionary.entries(in: directory).isEmpty)
            #expect(Config.UserDictionary().value.items.map(\.word) == [surface])
            #expect(Config.UserDictionary().value.items.first?.hint == "手動登録の注釈")
        }
    }

    @Test func editedSentenceIsNotRegisteredAsAWord() throws {
        try withProfile { directory in
            let manager = makeManager(in: directory)
            try selectATOKSplit("かんじをかく", left: "かんじを", first: "漢字を", rest: "書く", in: manager)
            #expect(manager.commitMarkedText(inputState: .selecting) == "漢字を書く")
            #expect(try AutoLearnedUserDictionary.entries(in: directory).isEmpty)
        }
    }

    private func selectATOKSplit(_ reading: String, left: String, first: String, rest: String,
                                 in manager: SegmentsManager) throws {
        manager.insertAtCursorPosition(reading, inputStyle: .direct)
        manager.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: true)
        let leftLength = try #require(manager.previewCandidate).rubyCount
        if leftLength == left.count {
            // Move an existing boundary so this exercises explicit clause editing.
            manager.editSegment(count: -1, atok: true)
        }
        let focusedLength = try #require(manager.previewCandidate).rubyCount
        manager.editSegment(count: left.count - focusedLength, atok: true)
        try select(first, in: manager)
        #expect(manager.moveClause(1))

        manager.enterCandidateSelection(from: .previewing, inputStyle: .direct, atok: true)
        let restLength = reading.count - left.count
        let currentLength = try #require(manager.previewCandidate).rubyCount
        if currentLength != restLength {
            manager.editSegment(count: restLength - currentLength, atok: true)
        }
        try select(rest, in: manager)
    }

    private func select(_ surface: String, in manager: SegmentsManager) throws {
        let candidates = candidates(in: manager)
        let index = try #require(candidates.firstIndex { $0.text == surface }, "Missing candidate \(surface)")
        manager.requestSelectingRow(index)
    }

    private func learnedCandidates(for reading: String, in manager: SegmentsManager, atok: Bool) throws -> [String] {
        manager.insertAtCursorPosition(reading, inputStyle: .direct)
        defer { manager.stopComposition() }
        manager.enterCandidateSelection(from: .composing, inputStyle: .direct, atok: atok)
        let candidates = candidates(in: manager)
        try #require(!candidates.isEmpty)
        return candidates.filter { candidate in
            candidate.data.count == 1
                && candidate.data[0].metadata.contains(.isFromUserDictionary)
        }.map(\.text)
    }

    private func candidates(in manager: SegmentsManager) -> [Candidate] {
        if case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) {
            return candidates
        }
        return []
    }

    private func makeManager(in directory: URL) -> SegmentsManager {
        SegmentsManager(kanaKanjiConverter: .withDefaultDictionary(), applicationDirectoryURL: directory,
                        containerURL: nil, context: .init(useZenzai: false))
    }

    private func withProfile(atok: Bool = true, learning: Config.Learning.Value = .inputAndOutput,
                             _ run: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? PhraseConnectionLearning.reset(in: directory)
            try? FileManager.default.removeItem(at: directory)
        }

        let defaults = Config.userDefaults
        let domain = UserDefaults.argumentDomain
        let previous = defaults.volatileDomain(forName: domain)
        var settings = previous
        settings[Config.KeyOperationStyle.key] = (atok ? Config.KeyOperationStyle.Value.atok : .standard).rawValue
        settings[Config.Learning.key] = try JSONEncoder().encode(learning)
        settings[Config.UserDictionary.key] = try JSONEncoder().encode(Config.UserDictionary.Value(items: []))
        settings[Config.SystemUserDictionary.key] = try JSONEncoder().encode(Config.SystemUserDictionary.Value(items: []))
        settings[Config.LearnPhraseConnections.key] = true
        settings[Config.ATOKPreferLearnedSpelling.key] = true
        settings[Config.LiveConversion.key] = false
        settings[Config.ATOKPrediction.key] = false
        defaults.setVolatileDomain(settings, forName: domain)
        defer { defaults.setVolatileDomain(previous, forName: domain) }

        try run(directory)
    }
}
