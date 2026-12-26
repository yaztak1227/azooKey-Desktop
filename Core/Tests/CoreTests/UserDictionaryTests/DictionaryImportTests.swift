@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

struct DictionaryImportTests {
    private let alpha = ImportedWord(reading: "あ", word: "亜")
    private let beta = ImportedWord(reading: "い", word: "伊")
    private let supported: Set<Character> = ["ア", "イ"]

    @Test func csvAndDuplicates() throws {
        let data = Data("単語,読み,ヒント\r\n亜,あ,\"a,\"\"b\"\"\"\r\n亜,ア,\r\n伊,い,\n\n別,い,\n誤,ゑ,\n足りない\n".utf8)
        let file = try DictionaryFile(data: data, encoding: .auto, csv: true)
        let mapping = DictionaryFile.Mapping(first: file.records[0].fields)
        let rows = try ImportedDictionary.check(file.rows(mapping), existing: [beta], supported: supported)
        #expect(rows.count == 6)
        #expect(rows.first?.entry.hint == "a,\"b\"")
        #expect(rows[1].duplicate && rows[2].duplicate)
        #expect(rows[3].id == 6 && rows[3].issue == nil)
        #expect(rows[4].issue != nil && rows[5].issue != nil)
    }

    @Test func encodingAndErrors() throws {
        let source = "あ\t亜\t品詞\t分類\r\nい\t伊\t\t"
        for (encoding, bytes) in [(DictionaryFile.Encoding.auto, String.Encoding.utf16), (.sjis, .shiftJIS), (.utf8, .utf8)] {
            let data = try #require(source.data(using: bytes))
            let parsed = try DictionaryFile(data: data, encoding: encoding, csv: false)
            #expect(parsed.records.last?.fields == ["い", "伊", "", ""])
            #expect(try parsed.rows(.init()).first?.entry == alpha)
        }
        for data in [Data("あ,\"未閉鎖".utf8), Data([255]), Data(repeating: 1, count: DictionaryFile.byteLimit + 1)] {
            #expect(throws: DictionaryImportError.self) { try DictionaryFile(data: data, encoding: .auto, csv: true) }
        }
        let file = try DictionaryFile(data: Data("あ,\"亜\n亜\"".utf8), encoding: .auto, csv: true)
        #expect(try ImportedDictionary.check(file.rows(.init()), existing: [], supported: supported)[0].issue != nil)
    }

    @Test func separateImportsAndRollback() throws {
        var value = ImportedDictionary()
        _ = try value.apply(.append([alpha]), existing: [], supported: supported)
        let rows = try value.apply(.replaceKotonoha([alpha, beta, beta]), existing: [], supported: supported)
        #expect(rows.filter(\.duplicate).count == 2)
        #expect(value.kotonoha == [beta])
        #expect(throws: DictionaryImportError.self) {
            try value.apply(.replaceKotonoha([]), existing: [], supported: supported)
        }
        #expect(throws: DictionaryImportError.self) {
            try value.apply(.append([alpha]), existing: [], supported: supported)
        }
        #expect(value.files == [alpha] && value.kotonoha == [beta])
        _ = try value.apply(.undo, existing: [], supported: supported)
        #expect(value.files.isEmpty && value.kotonoha == [beta])
        _ = try value.apply(.replaceKotonoha([alpha]), existing: [], supported: supported)
        #expect(value.kotonoha == [alpha])
    }

    @Test func largeSnapshot() throws {
        var value = ImportedDictionary()
        let words = (0..<50_000).map { ImportedWord(reading: "あ", word: "単語\($0)") }
        _ = try value.apply(.replaceKotonoha(words), existing: [], supported: supported)
        #expect(value.kotonoha.count == 50_000)
        #expect(throws: DictionaryImportError.self) {
            try value.apply(.replaceKotonoha(words + [alpha]), existing: [], supported: supported)
        }
        #expect(throws: DictionaryImportError.self) {
            try value.apply(.append(Array(words.prefix(10_001))), existing: [], supported: supported)
        }
        #expect(value.files.isEmpty && value.kotonoha.count == 50_000)
    }

    @Test func atomicPublishAndBuildFailure() throws {
        let memory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: memory) }
        let dir = CompiledUserDictionaryStore.directoryURL(memoryDirectoryURL: memory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let chars = memory.appendingPathComponent("chars")
        try "\0アイ".write(to: chars, atomically: true, encoding: .utf8)
        var value = ImportedDictionary()
        _ = try value.apply(.append([alpha]), existing: [], supported: supported)
        let items = [DicdataElement(word: "亜", ruby: "ア", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -5)]
        try CompiledUserDictionaryStore.rebuild(entries: items, directoryURL: dir, charIDFileURL: chars, imported: value)
        try FileManager.default.removeItem(at: chars)
        #expect(throws: (any Error).self) {
            try CompiledUserDictionaryStore.rebuild(entries: items, directoryURL: dir, charIDFileURL: chars, imported: .init())
        }
        #expect(try CompiledUserDictionaryStore.imported(memoryDirectoryURL: memory).files == [alpha])
        #expect(CompiledUserDictionaryStore.hasCompiledDictionary(at: dir))
    }
}
