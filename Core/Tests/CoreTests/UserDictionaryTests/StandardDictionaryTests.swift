#if AZOOKEY_ISOLATED_TESTS
@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

/// Exercise the native dictionary without the candidate-list supplement.
@MainActor
@Test func namesSurviveUserDictionaryReplacementAndUndo() throws {
    let root = try #require(StandardDictionary.directory)
    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("louds/charID.chid").path))
    let memory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: memory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: memory) }
    let users = CompiledUserDictionaryStore.directoryURL(memoryDirectoryURL: memory)
    let converter = StandardDictionary.converter()
    let options = ConvertRequestOptions(
        requireJapanesePrediction: .disabled, requireEnglishPrediction: .disabled,
        keyboardLanguage: .ja_JP, learningType: .nothing, memoryDirectoryURL: memory,
        sharedContainerURL: users, textReplacer: .withDefaultEmojiDictionary(),
        specialCandidateProviders: nil, metadata: nil
    )
    func candidates(_ reading: String) -> [Candidate] {
        var input = ComposingText()
        input.insertAtCursorPosition(reading, inputStyle: .direct)
        defer { converter.stopComposition() }
        return converter.requestCandidates(input, options: options).mainResults
    }
    func checkStandard() {
        let matches = candidates("あきさわ").filter { $0.text == "秋澤" }
        #expect(matches.contains { $0.data.count == 1 && $0.data[0].lcid == CIDData.人名姓.cid
            && !$0.data[0].metadata.contains(.isFromUserDictionary) })
        #expect(candidates("かんじ").prefix(3).contains { $0.text == "漢字" })
        for (reading, word) in [
            ("へいるーぷ", "閉ループ"), ("かいるーぷ", "開ループ"),
            ("へいるーぷせいぎょ", "閉ループ制御"),
            ("かいるーぷせいぎょ", "開ループ制御")
        ] {
            #expect(candidates(reading).contains { $0.text == word && $0.data.count == 1
                && $0.data[0].lcid == CIDData.一般名詞.cid
                && !$0.data[0].metadata.contains(.isFromUserDictionary) })
        }
    }
    checkStandard()

    let surname = (reading: "たかはし", word: "髙橋")
    let givenName = (reading: "ゆうき", word: "優希")
    let combined = candidates(surname.reading + givenName.reading)
    #expect(!combined.contains {
        $0.text == surname.word + givenName.word && $0.data.count == 1 && $0.data[0].lcid == CIDData.人名一般.cid
    })

    let file = ImportedWord(reading: "ゆうき", word: "手動テスト")
    let link = ImportedWord(reading: "れんけいご", word: "連携テスト")
    let steps: [(ImportedDictionary.Change, files: [ImportedWord], kotonoha: [ImportedWord])] = [
        (.append([file]), [file], []),
        (.replaceKotonoha([link]), [file], [link]),
        (.undo, [], [link])
    ]
    for (change, files, kotonoha) in steps {
        _ = try CompiledUserDictionaryStore.update(memoryDirectoryURL: memory, change: change)
        converter.updateUserDictionaryURL(users, forceReload: true)
        checkStandard()
        let stored = try CompiledUserDictionaryStore.imported(memoryDirectoryURL: memory)
        #expect(stored.files == files)
        #expect(stored.kotonoha == kotonoha)
        let fileCandidates = candidates(file.reading)
        if files.isEmpty {
            #expect(!fileCandidates.contains { $0.text == file.word })
        } else {
            #expect(fileCandidates.prefix(3).contains { $0.text == file.word })
        }
        let hasLinkCandidate = candidates(link.reading).contains { $0.text == link.word }
        #expect(hasLinkCandidate == !kotonoha.isEmpty)
    }
    try CompiledUserDictionaryStore.exportCurrentDictionaries(memoryDirectoryURL: memory)
    converter.updateUserDictionaryURL(users, forceReload: true)
    checkStandard()
    #expect(try CompiledUserDictionaryStore.imported(memoryDirectoryURL: memory).kotonoha == [link])
    #expect(candidates(link.reading).contains { $0.text == link.word })
}

/// Verify the raw control terms and the complete candidate list for supplemental compounds.
@MainActor
@Test func technicalTermsAreInCompiledStandardDictionary() throws {
    let root = try #require(StandardDictionary.directory)
    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("louds/charID.chid").path))
    let converter = StandardDictionary.converter()
    let memory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: memory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: memory) }
    let options = ConvertRequestOptions(
        requireJapanesePrediction: .disabled, requireEnglishPrediction: .disabled,
        keyboardLanguage: .ja_JP, learningType: .nothing, memoryDirectoryURL: memory,
        sharedContainerURL: CompiledUserDictionaryStore.directoryURL(memoryDirectoryURL: memory),
        textReplacer: .withDefaultEmojiDictionary(), specialCandidateProviders: nil, metadata: nil
    )
    let rows = try ["control_terms", "compounds"].flatMap { resource -> [(Substring, Bool)] in
        let url = try #require(Bundle.module.url(forResource: resource, withExtension: "tsv",
                                                 subdirectory: "TechnicalTerms"))
        let entries = try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline).dropFirst()
        #expect(entries.count >= (resource == "control_terms" ? 22 : 119))
        return entries.map { ($0, resource == "compounds") }
    }
    for (row, supplemental) in rows {
        let columns = row.split(separator: "\t").map(String.init)
        try #require(columns.count == 2)
        let (reading, word) = (columns[0], columns[1])
        var input = ComposingText()
        input.insertAtCursorPosition(reading, inputStyle: .direct)
        let raw = converter.requestCandidates(input, options: options).mainResults
        let candidates = supplemental ? TechnicalTermCandidates.enriched(
            raw, reading: reading, composingCount: .surfaceCount(reading.count),
            learnedPrefixes: [], remainderCandidates: { _ in [] }
        ) : raw
        let matches = candidates.filter { $0.text == word }
        if supplemental { #expect(matches.count == 1, "\(reading) → \(word)") }
        #expect(matches.contains { $0.data.count == 1 && $0.data[0].lcid == CIDData.一般名詞.cid
            && !$0.data[0].metadata.contains(.isFromUserDictionary) }, "\(reading) → \(word)")
        converter.stopComposition()
    }
}

/// Optional post-install check. Only compiled user shards from a disposable
/// snapshot are read. Neither the live settings nor the learning store is used.
@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["AZOOKEY_VERIFY_USER_SNAPSHOT"] != nil))
func standardNamesAfterDictionarySync() throws {
    let path = try #require(ProcessInfo.processInfo.environment["AZOOKEY_VERIFY_USER_SNAPSHOT"])
    let snapshot = URL(fileURLWithPath: path, isDirectory: true)
    let memory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: memory) }
    let users = CompiledUserDictionaryStore.directoryURL(memoryDirectoryURL: memory)
    try FileManager.default.createDirectory(at: users, withIntermediateDirectories: true)
    for file in try FileManager.default.contentsOfDirectory(at: snapshot, includingPropertiesForKeys: nil)
        where file.lastPathComponent.hasPrefix("user") && ["louds", "loudschars2", "loudstxt3"].contains(file.pathExtension) {
        try FileManager.default.copyItem(at: file, to: users.appendingPathComponent(file.lastPathComponent))
    }
    #expect(CompiledUserDictionaryStore.hasExportedDictionary(memoryDirectoryURL: memory))
    let converter = StandardDictionary.converter()
    let manager = SegmentsManager(kanaKanjiConverter: converter, applicationDirectoryURL: memory,
                                  containerURL: nil, context: .init(useZenzai: false))
    manager.reloadUserDictionary()
    for (reading, words) in [
        ("さいとう", ["斉藤", "斎藤", "齊藤", "齋藤"]), ("たかはし", ["高橋", "髙橋"]),
        ("わたなべ", ["渡辺", "渡邊", "渡邉"]), ("たかなし", ["小鳥遊"]),
        ("ゆうき", ["優希", "祐樹", "勇輝"]), ("あずーきー", ["azooKey"])
    ] {
        manager.insertAtCursorPosition(reading, inputStyle: .direct)
        manager.enterCandidateSelection(from: .composing, inputStyle: .direct)
        guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
            Issue.record("No candidates for \(reading)")
            return
        }
        for word in words {
            #expect(candidates.filter { $0.text == word }.count == 1)
        }
        manager.stopComposition()
    }
}
#endif
