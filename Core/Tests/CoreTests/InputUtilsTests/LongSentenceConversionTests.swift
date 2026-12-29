@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

@MainActor
struct LongSentenceConversionTests {
    private struct Sentence {
        let id: String
        let category: String
        let input: String
        let expected: String
        let words: [String]
        let readings: [String]
        let starts: [Int]
        let minimum: String

        // Compare at the specified reading, not just anywhere in the sentence.
        // A phrase may cover several dictionary entries or part of one.
        func hits(_ data: [DicdataElement]) -> Int {
            var count = 0
            for i in words.indices {
                let start = starts[i]
                let end = start + readings[i].count
                var position = 0
                var left = 0
                var right = 0
                var span = ""
                for item in data {
                    let next = position + item.ruby.count
                    if next > start && position < end {
                        if span.isEmpty { left = position }
                        span += item.word
                        right = next
                    }
                    if next >= end { break }
                    position = next
                }
                guard left <= start && right >= end else { continue }
                let word = words[i]
                if left == start && right == end ? span == word :
                    left == start ? span.hasPrefix(word) :
                    right == end ? span.hasSuffix(word) : span.contains(word) {
                    count += 1
                }
            }
            return count
        }
    }

    private func load() throws -> [Sentence] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/LongSentences.tsv")
        let rows = try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline)
        return try rows.dropFirst().map { row in
            let f = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            try #require(f.count == 8, "\(row)")
            try #require(["全文", "重点", "選択", "確定"].contains(f[7]), "\(row)")
            return Sentence(id: f[0], category: f[1], input: f[2], expected: f[3],
                            words: f[4].components(separatedBy: "／"), readings: f[5].components(separatedBy: "／"),
                            starts: f[6].components(separatedBy: "／").compactMap(Int.init), minimum: f[7])
        }
    }

    @Test func validatesLongSentenceCorpus() throws {
        let rows = try load()
        #expect(rows.count == 1000)
        #expect(Set(rows.map(\.id)).count == rows.count)
        #expect(Set(rows.map(\.input)).count == rows.count)
        #expect(Set(rows.map(\.expected)).count == rows.count)
        let groups = Dictionary(grouping: rows, by: \.category)
        #expect(groups.count == 20 && groups.values.allSatisfy { $0.count == 50 })
        for row in rows {
            #expect(row.input.count >= 30 && row.input.hasSuffix("。") && row.expected.hasSuffix("。"), "\(row.id)")
            #expect(row.input.allSatisfy { ("ぁ"..."ゖ").contains($0) || "ー、。「」！？・".contains($0) }, "\(row.id)")
            try #require(row.words.count == row.readings.count && row.starts.count == row.words.count)
            var rest = row.expected[...]
            var end = 0
            for i in row.words.indices {
                let range = try #require(rest.range(of: row.words[i]), "\(row.id)")
                rest = rest[range.upperBound...]
                let start = row.starts[i]
                try #require(start >= end && !row.readings[i].isEmpty && !row.words[i].isEmpty, "\(row.id)")
                #expect(row.input.dropFirst(start).hasPrefix(row.readings[i]), "\(row.id)")
                end = start + row.readings[i].count
            }
        }
    }

    private func convert(_ row: Sentence, in manager: SegmentsManager) throws -> (String, String, String, Bool, Bool) {
        manager.insertAtCursorPosition(row.input, inputStyle: .direct)
        manager.insertCompositionSeparator(inputStyle: .direct)
        manager.beginATOKClauses()
        manager.requestSetCandidateWindowState(visible: false)
        let preview = manager.getCurrentMarkedText(inputState: .previewing).map(\.content).joined()
        var parts = [Candidate]()
        repeat {
            let part = try #require(manager.previewCandidate, "\(row.id)")
            parts.append(part)
        } while manager.moveClause(1)
        _ = manager.moveClause(.min)
        let data = parts.flatMap(\.data)
        if ProcessInfo.processInfo.environment["AZOOKEY_LONG_TRACE"] == "1" {
            let tokens = data.map { "\($0.word)/\($0.ruby)/\($0.lcid)" }.joined(separator: " ")
            print("Tokens \(row.id) \(tokens)")
        }
        let split = parts.map(\.text).joined(separator: "｜")
        let aligned = data.map(\.ruby).joined().toKatakana() == row.input.toKatakana()
            && parts.map(\.text).joined() == preview
        var hits = aligned ? row.hits(data) : 0
        let initialHit = hits == row.words.count
        var state = InputState.previewing
        var offset = 0
        for index in parts.indices where hits < row.words.count && aligned {
            let length = parts[index].data.map(\.ruby).joined().count
            if index > 0 {
                try #require(manager.moveClause(1), "\(row.id)")
                state = .previewing
            }
            defer { offset += length }
            guard row.starts.indices.contains(where: {
                row.starts[$0] < offset + length && row.starts[$0] + row.readings[$0].count > offset
            }) else { continue }
            manager.enterCandidateSelection(from: .previewing, inputStyle: .direct, atok: true)
            state = .selecting
            guard case .selecting(let choices, _) = manager.getCurrentCandidateWindow(inputState: state) else {
                Issue.record("No choices for \(row.id)")
                continue
            }
            let prefix = parts.prefix(index).flatMap(\.data)
            let suffix = parts.dropFirst(index + 1).flatMap(\.data)
            let rangeReading = String(row.input.dropFirst(offset).prefix(length))
            var best: Int?
            for (rank, choice) in choices.enumerated() {
                guard ATOKClauses.isAligned(choice, with: rangeReading) else { continue }
                let score = row.hits(prefix + choice.data + suffix)
                if score > hits {
                    best = rank
                    hits = score
                    if hits == row.words.count { break }
                }
            }
            if let best {
                manager.requestSelectingRow(best)
                parts[index] = choices[best]
            }
        }
        let shown = manager.getCurrentMarkedText(inputState: state).map(\.content).joined()
        let committed = manager.commitMarkedText(inputState: state, learn: false)
        #expect(!preview.isEmpty && committed == shown && manager.isEmpty, "\(row.id) \(shown) → \(committed)")
        #expect(parts.map(\.text).joined() == committed, "\(row.id)")
        return (preview, committed, split, initialHit, hits == row.words.count)
    }

    @Test func convertsLongSentences() throws {
        let sentences = try load()
        let env = ProcessInfo.processInfo.environment
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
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
                                      applicationDirectoryURL: dir, containerURL: nil, context: .init(useZenzai: false))
        var exact = 0
        var focus = 0
        var reached = 0
        var report = "ID\t全文一致\t重点一致\t選択可能\t初回変換\t確定結果\t文節\n"
        for sentence in sentences {
            let (preview, committed, parts, hit, found) = try convert(sentence, in: manager)
            let full = preview == sentence.expected
            if env["AZOOKEY_LONG_STRICT"] == "1" || sentence.minimum == "全文" {
                #expect(preview == sentence.expected, "\(sentence.id) \(parts)")
            }
            if sentence.minimum == "全文" || sentence.minimum == "重点" {
                #expect(hit, "\(sentence.id) 重点 \(sentence.words) / \(parts)")
            }
            if sentence.minimum != "確定" {
                #expect(found, "\(sentence.id) 選択 \(sentence.words) / \(committed)")
            }
            if full { exact += 1 }
            if hit { focus += 1 }
            if found { reached += 1 }
            report += "\(sentence.id)\t\(full ? 1 : 0)\t\(hit ? 1 : 0)\t\(found ? 1 : 0)\t\(preview)\t\(committed)\t\(parts)\n"
        }
        print("Long sentences: total=\(sentences.count) exact=\(exact) focus=\(focus) reachable=\(reached)")
        if let path = env["AZOOKEY_LONG_REPORT"] {
            try report.write(toFile: path, atomically: true, encoding: .utf8)
        }
        try checkContextPairs(in: manager)
    }

    // 1,000文とは別に、標準辞書の語分割から確定までを通す。ここでの結果は集計に加算しない。
    private func checkContextPairs(in manager: SegmentsManager) throws {
        let probes = [
            ("ふぇりーのにゅうこうよていをきく。", "入港予定"),
            ("げんこうのにゅうこうじこくをしらせる。", "入稿時刻"),
            ("りとうへのこうろをしらべる。", "離島"),
            ("ぎいんがりとうをひょうめいした。", "離党"),
            ("ひまわりをかびんにいれる。", "花瓶"),
            ("おとにかびんなねこがいる。", "過敏"),
            ("かがみがすがたをうつす。", "映す"),
            ("かめらでけしきをうつす。", "写す"),
            ("しょるいをとなりのへやにうつす。", "移す"),
            ("しろいかみをいちまいずつくばった。", "一枚ずつ"),
            ("よるのうちにはくまいをたいた。", "炊いた"),
            ("さかなをやいた。", "焼いた"),
            ("なべのゆがわいてきた。", "沸いて"),
            ("おんせんからおゆがわいている。", "湧いて"),
            ("としょかんのししょにたずねた。", "司書に尋ね"),
            ("しやくしょのししょにたずねた。", "支所に尋ね"),
            ("せいかつのほしょうについてはなす。", "保障"),
            ("ひんしつのほしょうをもとめる。", "保証"),
            ("にわのはちになえをうえた。", "鉢に苗"),
        ]
        for (input, focus) in probes {
            manager.insertAtCursorPosition(input, inputStyle: .direct)
            manager.insertCompositionSeparator(inputStyle: .direct)
            manager.beginATOKClauses()
            manager.requestSetCandidateWindowState(visible: false)
            let preview = manager.getCurrentMarkedText(inputState: .previewing).map(\.content).joined()
            try #require(manager.previewCandidate != nil)
            let committed = manager.commitMarkedText(inputState: .previewing, learn: false)
            #expect(preview.contains(focus), "\(input) → \(preview) ｜ \(focus)")
            #expect(committed == preview && manager.isEmpty)
        }
    }
}
