import Foundation
import KanaKanjiConverterModule

public struct ATOKSymbolContext {
    public var width: Config.ATOKSymbolWidth.Value
    public var punctuation: Config.ATOKPunctuation.Value
    public var readingBeforeCursor: String
    public var committedBeforeCursor: String
    public var learnedWidths: [String: Bool]

    public init(width: Config.ATOKSymbolWidth.Value, punctuation: Config.ATOKPunctuation.Value,
                readingBeforeCursor: String = "", committedBeforeCursor: String = "", learnedWidths: [String: Bool] = [:]) {
        self.width = width
        self.punctuation = punctuation
        self.readingBeforeCursor = readingBeforeCursor
        self.committedBeforeCursor = committedBeforeCursor
        self.learnedWidths = learnedWidths
    }

    private static func isLatinOrNumber(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 48...57, 65...90, 97...122, 0xFF10...0xFF19, 0xFF21...0xFF3A, 0xFF41...0xFF5A: return true
        default: return false
        }
    }

    static func isLatinContext(in text: String) -> Bool? {
        for character in text.reversed().prefix(while: { !$0.isNewline }) {
            if Self.isLatinOrNumber(character) { return true }
            if ATOKReconversion.isKanji(character) || ATOKReconversion.isKana(character) { return false }
        }
        return nil
    }

    static func isASCIISymbol(_ character: Character) -> Bool {
        guard let ascii = character.asciiValue else { return false }
        return (33...47).contains(ascii) || (58...64).contains(ascii) || (91...96).contains(ascii) || (123...126).contains(ascii)
    }

    func intention(for character: Character, invertPunctuation: Bool) -> Character? {
        if character == "," || character == "." {
            guard punctuation != .legacy else { return nil }
            let text = readingBeforeCursor.isEmpty ? committedBeforeCursor : readingBeforeCursor
            let halfWidth = punctuation == .halfWidth || (punctuation == .contextual && Self.isLatinContext(in: text) == true)
            if halfWidth != invertPunctuation { return character }
            return character == "," ? "、" : "。"
        }
        guard Self.isASCIISymbol(character) || character == "¥" else { return nil }
        if character == "-", let last = readingBeforeCursor.last, ATOKReconversion.isKana(last) { return "ー" }
        switch width {
        case .legacy: return nil
        case .halfWidth: return character
        case .fullWidth: return Self.fullWidth(character)
        case .learned:
            guard let fullWidth = learnedWidths[String(character)] else { return nil }
            return fullWidth ? Self.fullWidth(character) : character
        }
    }

    private static func fullWidth(_ character: Character) -> Character {
        if character == "¥" { return "￥" }
        guard let ascii = character.asciiValue, let scalar = Unicode.Scalar(Int(ascii) + 0xFEE0) else { return character }
        return Character(scalar)
    }
}

public struct ATOKSpaceContext {
    let width: Config.ATOKSpaceWidth.Value
    let committedBeforeCursor: String
    let learnedFullWidth: Bool?

    public init(width: Config.ATOKSpaceWidth.Value, committedBeforeCursor: String = "", learnedFullWidth: Bool? = nil) {
        self.width = width
        self.committedBeforeCursor = committedBeforeCursor
        self.learnedFullWidth = learnedFullWidth
    }

    func prefersFullWidth(legacyWidth: Bool, shifted: Bool) -> Bool {
        let fullWidth: Bool? = switch width {
        case .legacy: nil
        case .halfWidth: false
        case .fullWidth: true
        case .learned: learnedFullWidth
        case .contextual: ATOKSymbolContext.isLatinContext(in: committedBeforeCursor).map { !$0 }
        }
        // 従来の UserAction は Shift による反転を適用済み。
        return fullWidth.map { $0 != shifted } ?? legacyWidth
    }
}

enum ATOKArrowInput {
    @MainActor static let style: InputStyle = {
        let name = "azooKeyMac.atokArrow"
        let table = InputTable(baseMapping: [
            [.piece(.character("-")), .piece(.character(">"))]: [.character("→")]
        ])
        InputStyleManager.registerInputStyle(table: table, for: name)
        return .mapped(id: .tableName(name))
    }()
}

@MainActor
enum ATOKSymbolWidthLearning {
    private static var cache: [URL: [String: Bool]] = [:]

    static func choices(in raw: String, fullWidth: Bool) -> [String: Bool] {
        raw.reduce(into: [:]) { result, character in
            if (ATOKSymbolContext.isASCIISymbol(character) || character == "¥") && character != "," && character != "." {
                result[String(character)] = fullWidth
            }
        }
    }

    static func widths(in directory: URL) throws -> [String: Bool] {
        if let widths = cache[directory] { return widths }
        let widths: [String: Bool]
        do {
            widths = try JSONDecoder().decode([String: Bool].self, from: Data(contentsOf: url(in: directory)))
        } catch CocoaError.fileReadNoSuchFile {
            widths = [:]
        }
        cache[directory] = widths
        return widths
    }

    static func record(_ choices: [String: Bool], in directory: URL) throws {
        guard !choices.isEmpty else { return }
        let widths = try widths(in: directory).merging(choices) { _, new in new }
        try JSONEncoder().encode(widths).write(to: url(in: directory), options: .atomic)
        cache[directory] = widths
    }

    static func reset(in directory: URL) throws {
        do {
            try FileManager.default.removeItem(at: url(in: directory))
        } catch CocoaError.fileNoSuchFile {
            // まだ学習していない。
        }
        cache[directory] = nil
    }

    private static func url(in directory: URL) -> URL {
        directory.appendingPathComponent("atok-symbol-widths.json")
    }
}
