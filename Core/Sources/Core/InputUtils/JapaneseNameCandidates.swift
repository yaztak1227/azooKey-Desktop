import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

enum JapaneseNameCandidates {
    private static let entriesByReading: [String: [DicdataElement]] = {
        guard let directory = Bundle.module.resourceURL?.appendingPathComponent("JapaneseNames", isDirectory: true) else {
            return [:]
        }
        var entries: [String: [DicdataElement]] = [:]
        for file in ["姓", "名"] {
            let url = directory.appendingPathComponent("ことのは帳・日本人名・\(file).txt")
            guard let contents = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for line in contents.split(whereSeparator: \.isNewline) {
                let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
                guard fields.count == 4, !fields[0].isEmpty, !fields[1].isEmpty, fields[2] == "人名" else { continue }
                let roles: [Role] = switch fields[3] {
                case "姓": [.surname]
                case "名": [.givenName]
                case "姓・名": [.surname, .givenName]
                default: []
                }
                let ruby = String(fields[0]).toKatakana()
                let word = String(fields[1])
                entries[ruby, default: []].append(contentsOf: roles.map { $0.entry(word: word, ruby: ruby) })
            }
        }
        return entries
    }()

    private enum Role {
        case surname, givenName

        func entry(word: String, ruby: String) -> DicdataElement {
            let (cid, mid, value): (CIDData, MIDData, PValue) = switch self {
            case .surname: (.人名姓, .人名姓, -12)
            case .givenName: (.人名名, .人名名, -13)
            }
            return .init(word: word, ruby: ruby, cid: cid.cid, mid: mid.mid, value: value)
        }
    }

    static func entries(for reading: String) -> [DicdataElement] {
        let ruby = reading.toKatakana()
        guard !ruby.isEmpty, ruby.unicodeScalars.allSatisfy({ (0x30A1...0x30FA).contains($0.value) }) else { return [] }
        return entriesByReading[ruby] ?? []
    }

    /// N-bestで落ちた同音異字だけを、変換器の候補順を保ったまま補う。
    static func appending(to candidates: [Candidate], reading: String, composingCount: ComposingCount) -> [Candidate] {
        let entries = entries(for: reading)
        guard !entries.isEmpty else { return candidates }
        var seen = Set(candidates.map(\.text))
        return candidates + entries.compactMap { entry in
            guard seen.insert(entry.word).inserted else { return nil }
            return Candidate(text: entry.word, value: entry.value(), composingCount: composingCount,
                             lastMid: entry.mid, data: [entry])
        }
    }
}
