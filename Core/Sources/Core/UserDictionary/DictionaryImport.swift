import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

public struct DictionaryImportError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ reason: String) { self.errorDescription = reason }
}

public struct ImportedWord: Codable, Sendable, Equatable {
    public var reading: String
    public var word: String
    public var hint: String?
    public var details: String?

    public init(reading: String, word: String, hint: String? = nil, details: String? = nil) {
        self.reading = reading
        self.word = word
        self.hint = hint
        self.details = details
    }

    // 連携側で details がオブジェクトの場合も Markdown 本文だけを取り出して保存する。
    private struct MarkdownFields: Decodable {
        var markdown: String?
        var md: String?
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        reading = try values.decode(String.self, forKey: .reading)
        word = try values.decode(String.self, forKey: .word)
        hint = try values.decodeIfPresent(String.self, forKey: .hint)
        if let fields = try? values.decode(MarkdownFields.self, forKey: .details) {
            details = fields.markdown ?? fields.md
        } else {
            details = try values.decodeIfPresent(String.self, forKey: .details)
        }
    }

    var key: Key { Key(reading: reading.trimmingCharacters(in: .whitespaces).toKatakana(), word: word) }
    struct Key: Hashable { var reading: String; var word: String }
}

public struct DictionaryFile: Sendable {
    public static let byteLimit = 5 * 1024 * 1024
    public static let linkByteLimit = 10 * 1024 * 1024
    public struct Record: Sendable {
        public let line: Int
        public let fields: [String]
    }
    public let records: [Record]

    public enum Encoding: String, CaseIterable, Sendable {
        case auto = "自動 (BOM / UTF-8)"
        case utf8 = "UTF-8"
        case sjis = "Shift_JIS"
        case little = "UTF-16LE"
        case big = "UTF-16BE"

        var encoding: String.Encoding {
            switch self {
            case .utf8, .auto: .utf8
            case .sjis: .shiftJIS
            case .little: .utf16LittleEndian
            case .big: .utf16BigEndian
            }
        }
    }

    public init(data: Data, encoding: Encoding, csv: Bool) throws {
        guard data.count <= Self.byteLimit else { throw DictionaryImportError("ファイルは5 MiBまでです。") }
        let marks: [([UInt8], Encoding)] = [([239, 187, 191], .utf8), ([255, 254], .little), ([254, 255], .big)]
        let mark = marks.first { data.starts(with: $0.0) }
        let selected = encoding == .auto ? mark?.1 ?? .utf8 : encoding
        guard mark == nil || mark?.1 == selected,
              let text = String(data: data.dropFirst(mark?.0.count ?? 0), encoding: selected.encoding),
              !text.contains("\0") else {
            throw DictionaryImportError("文字コードを確認してください。Shift_JIS などを選び直せます。")
        }
        records = try Self.parse(text, separator: csv ? "," : "\t")
    }

    private static func parse(_ text: String, separator: Character) throws -> [Record] {
        var result = [Record]()
        var line = 1
        var start = 1
        var fields = [String]()
        var field = ""
        var quoted = false
        var closed = false
        func finishField() throws {
            guard fields.count < 64 else { throw DictionaryImportError("\(start)行目が64列を超えています。") }
            fields.append(field)
            field = ""
            closed = false
        }
        func finishRow() throws {
            if !fields.isEmpty || !field.isEmpty || closed {
                try finishField()
                guard result.count < 10_001 else { throw DictionaryImportError("1万件以内に分割してください。") }
                result.append(.init(line: start, fields: fields))
                fields = []
            }
        }
        for char in text {
            let newline = char == "\n" || char == "\r" || char == "\r\n"
            if quoted {
                if char == "\"" {
                    quoted = false
                    closed = true
                } else {
                    field.append(char)
                    if newline { line += 1 }
                }
            } else if char == separator {
                try finishField()
            } else if newline {
                try finishRow()
                line += 1
                start = line
            } else if char == "\"", closed || field.isEmpty {
                if closed { field.append(char) }
                closed = false
                quoted = true
            } else if closed || char == "\"" {
                throw DictionaryImportError("\(start)行目の引用符または区切り文字を確認してください。")
            } else {
                field.append(char)
            }
        }
        guard !quoted else { throw DictionaryImportError("\(start)行目の引用符が閉じていません。") }
        try finishRow()
        guard !result.isEmpty else { throw DictionaryImportError("データがありません。") }
        return result
    }

    public struct Mapping: Sendable, Equatable {
        public var header = false
        public var reading = 0
        public var word = 1
        public var hint = -1
        public var details = -1

        public init() {}
        public init(first: [String]) {
            let names = first.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
            func unique(_ labels: [String]) -> Int? {
                let hits = names.indices.filter { labels.contains(names[$0]) }
                return hits.count == 1 ? hits.first : nil
            }
            if let r = unique(["読み", "よみ", "reading"]), let w = unique(["単語", "表記", "word"]) {
                header = true
                reading = r
                word = w
                details = unique(["詳細", "詳細（markdown）", "details", "md", "markdown"]) ?? -1
                hint = unique(["コメント", "単語コメント", "注釈", "備考", "comment", "ヒント", "hint"]) ?? -1
            }
        }
    }

    public func rows(_ mapping: Mapping) throws -> [ImportRow] {
        let width = records[0].fields.count
        let indices = [mapping.reading, mapping.word] + [mapping.hint, mapping.details].filter { $0 != -1 }
        guard indices.allSatisfy((0..<width).contains), Set(indices).count == indices.count else {
            throw DictionaryImportError("読み・単語・コメント・詳細には異なる列を指定してください。")
        }
        guard records.count - (mapping.header ? 1 : 0) <= 10_000 else {
            throw DictionaryImportError("1万件以内に分割してください。")
        }
        return records.dropFirst(mapping.header ? 1 : 0).map { record in
            let fields = record.fields
            guard fields.count == width else {
                return ImportRow(id: record.line, entry: .init(reading: "", word: ""), issue: "列数が異なります")
            }
            let hint = mapping.hint == -1 ? nil : fields[mapping.hint]
            let details = mapping.details == -1 ? nil : fields[mapping.details]
            return ImportRow(id: record.line, entry: .init(reading: fields[mapping.reading], word: fields[mapping.word], hint: hint, details: details))
        }
    }
}

public struct ImportRow: Identifiable, Sendable {
    public let id: Int
    public internal(set) var entry: ImportedWord
    public internal(set) var issue: String?
    public internal(set) var duplicate = false
}

public struct ImportedDictionary: Codable, Sendable {
    public private(set) var files: [ImportedWord] = []
    public private(set) var kotonoha: [ImportedWord] = []
    public private(set) var lastBatch = 0

    public init() {}

    public enum Change: Sendable {
        case append([ImportedWord])
        case replaceKotonoha([ImportedWord])
        case undo
    }

    static func check(_ rows: [ImportRow], existing: [ImportedWord], supported: Set<Character>) -> [ImportRow] {
        let prior = Set(existing.map(\.key))
        var seen = [ImportedWord.Key: Int]()
        return rows.map { original in
            var row = original
            guard row.issue == nil else { return row }
            row.entry.reading = row.entry.reading.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping
            if row.entry.hint == "" { row.entry.hint = nil }
            if row.entry.details == "" { row.entry.details = nil }
            let item = row.entry
            if item.reading.isEmpty || item.word.trimmingCharacters(in: .whitespaces).isEmpty {
                row.issue = "読み・単語が必要です"
            } else if item.reading.utf8.count > 384 || item.word.utf8.count > 1024 || (item.hint?.utf8.count ?? 0) > 4096 {
                row.issue = "文字数が多すぎます"
            } else if let details = item.details, details.utf8.count > 32768 || details.contains("\0") {
                row.issue = "詳細は32 KiB以内で、NUL文字を除いてください"
            } else if [item.reading, item.word, item.hint ?? ""].contains(where: {
                $0.rangeOfCharacter(from: .controlCharacters.union(.newlines)) != nil
            }) {
                row.issue = "改行・制御文字を含みます"
            } else if let bad = item.key.reading.first(where: { !supported.contains($0) }) {
                row.issue = "読みの「\(bad)」は未対応です"
            } else if prior.contains(item.key) {
                row.issue = "登録済み"
                row.duplicate = true
            } else if let line = seen[item.key] {
                row.issue = "\(line)行目と重複"
                row.duplicate = true
            } else {
                seen[item.key] = row.id
            }
            return row
        }
    }

    mutating func apply(_ change: Change, existing: [ImportedWord], supported: Set<Character>) throws -> [ImportRow] {
        if case .undo = change {
            guard lastBatch > 0, lastBatch <= files.count else { throw DictionaryImportError("取り消せる登録がありません。") }
            files.removeLast(lastBatch)
            lastBatch = 0
            return []
        }
        let entries: [ImportedWord]
        switch change {
        case .append(let words), .replaceKotonoha(let words): entries = words
        case .undo: return []
        }
        guard (1...50_000).contains(entries.count) else { throw DictionaryImportError("1〜50,000件を指定してください。") }
        let input = entries.enumerated().map { ImportRow(id: $0.offset + 1, entry: $0.element) }
        let rows = Self.check(input, existing: existing + files, supported: supported)
        let valid = rows.filter { $0.issue == nil }.map(\.entry)
        guard !valid.isEmpty else { throw DictionaryImportError("登録可能な単語がありません。辞書を維持しました。") }
        if case .append = change {
            guard valid.count == entries.count, files.count + valid.count <= 10_000 else {
                throw DictionaryImportError("登録済みの単語または件数を確認し、再度プレビューしてください。")
            }
            files += valid
            lastBatch = valid.count
        } else {
            kotonoha = valid
        }
        return rows
    }
}
