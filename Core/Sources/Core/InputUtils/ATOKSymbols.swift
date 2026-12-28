import Foundation
import KanaKanjiConverterModule

public struct ATOKSymbolContext {
    public var width: Config.ATOKSymbolWidth.Value
    public var punctuation: Config.ATOKPunctuation.Value
    public var readingBeforeCursor: String
    public var committedBeforeCursor: String
    public var learnedWidths: [String: Bool]
    public var overrides: Config.ATOKSymbolOverrides.Value

    public init(width: Config.ATOKSymbolWidth.Value, punctuation: Config.ATOKPunctuation.Value,
                readingBeforeCursor: String = "", committedBeforeCursor: String = "", learnedWidths: [String: Bool] = [:],
                overrides: Config.ATOKSymbolOverrides.Value = [:]) {
        self.width = width
        self.punctuation = punctuation
        self.readingBeforeCursor = readingBeforeCursor
        self.committedBeforeCursor = committedBeforeCursor
        self.learnedWidths = learnedWidths
        self.overrides = overrides
    }

    static func isLatinContext(in text: String) -> Bool? {
        for character in text.reversed().prefix(while: { !$0.isNewline }) {
            if ATOKAlphanumeric.kind(of: character) != nil { return true }
            if ATOKReconversion.isKanji(character) || ATOKReconversion.isKana(character) { return false }
        }
        return nil
    }

    static func isASCIISymbol(_ character: Character) -> Bool {
        guard let ascii = character.asciiValue else { return false }
        return (33...47).contains(ascii) || (58...64).contains(ascii) || (91...96).contains(ascii) || (123...126).contains(ascii)
    }

    func intention(for character: Character, invertPunctuation: Bool) -> Character? {
        let rule = overrides[String(character)] ?? .inherit
        let text = readingBeforeCursor.isEmpty ? committedBeforeCursor : readingBeforeCursor
        if character == "/" {
            switch rule {
            case .contextual:
                // 連続したスラッシュや URL の :// を中点に変えない。
                if let last = text.last, ATOKAlphanumeric.kind(of: last) != nil || last == "/" {
                    return "/"
                }
                if text.last == ":", text.dropLast().last.flatMap(ATOKAlphanumeric.kind) != nil { return "/" }
                return "・"
            case .japanese: return "・"
            case .halfDot: return "･"
            default: break
            }
        }
        if character == "," || character == "." {
            let punctuation: Config.ATOKPunctuation.Value
            switch rule {
            case .japanese: punctuation = .japanese
            case .contextual: punctuation = .contextual
            case .halfWidth: punctuation = .halfWidth
            case .fullWidth:
                return invertPunctuation ? (character == "," ? "、" : "。") : Self.fullWidth(character)
            default: punctuation = self.punctuation
            }
            guard punctuation != .legacy else { return nil }
            let halfWidth = punctuation == .halfWidth || (punctuation == .contextual && Self.isLatinContext(in: text) == true)
            if halfWidth != invertPunctuation { return character }
            return character == "," ? "、" : "。"
        }
        guard Self.isASCIISymbol(character) || character == "¥" else { return nil }
        if character == "-", let last = readingBeforeCursor.last, ATOKReconversion.isKana(last) { return "ー" }
        let effectiveWidth: Config.ATOKSymbolWidth.Value = switch rule {
        case .halfWidth: .halfWidth
        case .fullWidth: .fullWidth
        case .learned: .learned
        default: width
        }
        switch effectiveWidth {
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

enum ATOKAlphanumeric: String {
    case digit = "decimalDigits"
    case letter = "latinLetters"

    private static let widthOffset: UInt32 = 0xFEE0

    private static func asciiScalar(_ character: Character) -> UInt32? {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else { return nil }
        if (0xFF01...0xFF5E).contains(scalar.value) { return scalar.value - widthOffset }
        return scalar.value
    }

    static func kind(of character: Character) -> Self? {
        guard let scalar = asciiScalar(character) else { return nil }
        switch scalar {
        case 48...57: return .digit
        case 65...90, 97...122: return .letter
        default: return nil
        }
    }

    static func render(_ character: Character, fullWidth: Bool) -> Character {
        guard kind(of: character) != nil, let ascii = asciiScalar(character),
              let scalar = Unicode.Scalar(ascii + (fullWidth ? widthOffset : 0)) else { return character }
        return Character(scalar)
    }

    /// 大小だけを変更し、入力中の英数字や記号の幅を保つ。
    static func preserveWidth(in original: String, for variant: String) -> String {
        String(zip(original, variant).map { before, after in
            guard kind(of: before) == .letter else { return before }
            return render(after, fullWidth: before.asciiValue == nil)
        })
    }

    static func digitPiece(_ piece: InputPiece, fullWidth: Bool) -> InputPiece {
        let digit: Character
        switch piece {
        case .character(let value): digit = value
        case .key(_, let value, let modifiers) where modifiers.isEmpty: digit = value
        default: return piece
        }
        guard kind(of: digit) == .digit else { return piece }
        let intention = render(digit, fullWidth: fullWidth)
        return intention == digit ? piece : .key(intention: intention, input: digit, modifiers: [])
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

/// スラッシュ由来の中点だけを一つの入力表で扱い、F10 用の元キーを残す。
enum ATOKMiddleDotInput {
    @MainActor static let halfDots = style(named: "halfDots", output: "･･･")
    @MainActor private static let ellipsis = style(named: "ellipsis", output: "…")

    @MainActor private static func style(named id: String, output: String) -> InputStyle {
        let name = "azooKeyMac.atok.\(id)"
        let table = InputTable(baseMapping: [
            Array(repeating: .piece(.character("・")), count: 3): output.map { .character($0) }
        ])
        InputStyleManager.registerInputStyle(table: table, for: name)
        return .mapped(id: .tableName(name))
    }

    @MainActor static func style(for piece: InputPiece, rule: Config.ATOKTripleDot.Value) -> InputStyle? {
        guard case .key("・", "/", _) = piece else { return nil }
        switch rule {
        case .unchanged: return nil
        case .halfDots: return halfDots
        case .ellipsis: return ellipsis
        }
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
            if let kind = ATOKAlphanumeric.kind(of: character) {
                result[kind.rawValue] = fullWidth
            } else if (ATOKSymbolContext.isASCIISymbol(character) || character == "¥") && character != "," && character != "." {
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
