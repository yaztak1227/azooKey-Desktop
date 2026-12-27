import Foundation

/// Shift単独の再打と、Shiftを使った大文字・記号・ショートカットを区別する。
public struct ShiftTapTracker {
    private var pending = false

    public init() {}

    public mutating func keyDown() { pending = false }

    public mutating func flagsChanged(keyCode: UInt16, modifiers: KeyEventCore.ModifierFlag) -> Bool {
        let tapped = pending && modifiers.isEmpty && (keyCode == 56 || keyCode == 60)
        pending = (keyCode == 56 || keyCode == 60) && modifiers == [.shift]
        return tapped
    }
}

public struct ATOKInputContext {
    public var shiftEnglishEnabled: Bool
    public var typingEnglish: Bool
    public var spaceInsertsBlank: Bool
    public var postConversion: Bool

    public init(shiftEnglishEnabled: Bool = false, typingEnglish: Bool = false,
                spaceInsertsBlank: Bool = false, postConversion: Bool = false) {
        self.shiftEnglishEnabled = shiftEnglishEnabled
        self.typingEnglish = typingEnglish
        self.spaceInsertsBlank = spaceInsertsBlank
        self.postConversion = postConversion
    }

    func action(for event: KeyEventCore, _ action: UserAction, state: InputState) -> (ClientAction, ClientActionCallback)? {
        let converting = state == .previewing || state == .selecting
        guard converting || state == .composing || state == .none else { return nil }
        let flags = event.modifierFlags
        let english = state == .composing && typingEnglish
        if shiftEnglishEnabled, let text = event.characters, text.count == 1,
           let scalar = text.unicodeScalars.first, (33...126).contains(scalar.value),
           flags.isSubset(of: [.shift]) {
            let startsEnglish = flags == [.shift] && ((65...90).contains(scalar.value) || (97...122).contains(scalar.value))
            if startsEnglish || english {
                return (.appendTemporaryEnglish(text), .transition(.composing))
            }
        }
        guard state != .none else { return nil }
        if case .space = action {
            if english && (flags.isEmpty || flags == [.option]) {
                return spaceInsertsBlank && flags.isEmpty
                    ? (.appendTemporaryEnglish(" "), .fallthrough)
                    : (.postConvert(.ten, showChoices: true), .fallthrough)
            }
            if state == .selecting && (flags == [.option] || flags == [.option, .shift]) {
                return (.selectCandidatePage(flags.contains(.shift) ? -1 : 1), .fallthrough)
            }
        }
        guard !flags.contains(.option) else { return nil }
        switch action {
        case .function(let function):
            return (.postConvert(function, showChoices: false), .fallthrough)
        case .escape where converting, .backspace where converting:
            return (.cancelConversion, .transition(.composing))
        case .unknown where converting && event.keyCode == 0x47 && flags.isEmpty:
            return (.cancelConversion, .transition(.composing))
        case .unknown where converting && flags == [.control, .shift] && event.charactersIgnoringModifiers?.lowercased() == "j":
            return (.cancelConversion, .transition(.composing))
        case .enter where postConversion:
            return (.commitMarkedText, .transition(.none))
        case .かな where english:
            return (.endTemporaryEnglish, .fallthrough)
        case .navigation(.up) where state == .previewing:
            return (.enterPreviousCandidateMode, .transition(.selecting))
        case .space where state == .previewing && flags == [.shift]:
            return (.enterPreviousCandidateMode, .transition(.selecting))
        default:
            return nil
        }
    }
}

enum ATOKLetterCase {
    static func variants(_ input: String) -> [String] {
        let lower = input.lowercased()
        let initial = lower.prefix(1).uppercased() + lower.dropFirst()
        let words = lower.split(separator: "-", omittingEmptySubsequences: false).map {
            $0.prefix(1).uppercased() + $0.dropFirst()
        }.joined(separator: "-")
        var seen = Set<String>()
        return [lower, input.uppercased(), initial, words, input].filter { seen.insert($0).inserted }
    }
}
