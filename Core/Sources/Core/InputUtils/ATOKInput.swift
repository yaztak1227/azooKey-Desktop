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
    public var hasPredictions: Bool
    public var selectingPrediction: Bool
    public var idleSpace: ATOKSpaceContext?

    public init(shiftEnglishEnabled: Bool = false, typingEnglish: Bool = false,
                spaceInsertsBlank: Bool = false,
                hasPredictions: Bool = false, selectingPrediction: Bool = false, idleSpace: ATOKSpaceContext? = nil) {
        self.shiftEnglishEnabled = shiftEnglishEnabled
        self.typingEnglish = typingEnglish
        self.spaceInsertsBlank = spaceInsertsBlank
        self.hasPredictions = hasPredictions
        self.selectingPrediction = selectingPrediction
        self.idleSpace = idleSpace
    }

    private func actionIsUnknown(_ action: UserAction) -> Bool {
        if case .unknown = action { return true }
        return false
    }

    func action(for event: KeyEventCore, _ action: UserAction, state: InputState) -> (ClientAction, ClientActionCallback)? {
        let converting = state == .previewing || state == .selecting
        guard converting || state == .composing || state == .none else { return nil }
        let flags = event.modifierFlags
        let english = state == .composing && typingEnglish
        if state == .none, flags.isSubset(of: [.shift]), let idleSpace, case .space(let legacyWidth) = action {
            let shifted = flags.contains(.shift)
            let fullWidth = idleSpace.prefersFullWidth(legacyWidth: legacyWidth, shifted: shifted)
            if shifted && idleSpace.width == .learned {
                return (.insertAndLearnATOKSpace(fullWidth: fullWidth), .fallthrough)
            }
            return (.insertWithoutMarkedText(fullWidth ? "　" : " "), .fallthrough)
        }
        if shiftEnglishEnabled, let text = event.characters, text.count == 1,
           let scalar = text.unicodeScalars.first, (33...126).contains(scalar.value),
           flags.isSubset(of: [.shift]) {
            let startsEnglish = flags == [.shift] && ((65...90).contains(scalar.value) || (97...122).contains(scalar.value))
            if startsEnglish || english {
                return (.appendTemporaryEnglish(text), .transition(.composing))
            }
        }
        let key = event.charactersIgnoringModifiers?.lowercased()
        if state == .none, flags == [.control], event.keyCode == 51 {
            return (.undoCommit, .fallthrough)
        }
        if state == .none, flags == [.control, .shift], key == "y" || event.keyCode == 16 && key == nil {
            return (.reconvert, .fallthrough)
        }
        if state == .none, flags == [.control, .shift], key == "e", case .unknown = action {
            return (.editDictionary, .fallthrough)
        }
        guard state != .none else { return nil }
        if state == .composing && !english && hasPredictions {
            if case .tab = action, flags.isSubset(of: [.shift]) {
                return (.selectPrediction(last: flags.contains(.shift), commit: false), .transition(.selecting))
            }
            if event.keyCode == 125 && flags.isEmpty {
                return (.selectPrediction(last: false, commit: false), .transition(.selecting))
            }
            if case .enter = action, flags == [.shift] {
                return (.selectPrediction(last: false, commit: true), .transition(.none))
            }
            // Control＋Return は UserAction が未定義のときだけ処理する。
            if flags == [.control], event.keyCode == 36 || event.keyCode == 76, actionIsUnknown(action) {
                return (.selectPrediction(last: false, commit: true), .transition(.none))
            }
        }
        if converting {
            if !selectingPrediction && (event.keyCode == 123 || event.keyCode == 124) {
                let forward = event.keyCode == 124
                if flags == [.shift] { return (.moveClause(forward ? 1 : -1), .fallthrough) }
                if flags == [.control] || flags == [.option] {
                    return (.moveClause(forward ? .max : .min), .fallthrough)
                }
            }
            if case .enter = action, !flags.contains(.option), !selectingPrediction {
                return (.commitMarkedText, .transition(.none))
            }
            // 推測候補の選択中だけは ↓ も次候補へ進む。通常の変換中は部分確定。
            if selectingPrediction {
                if case .tab = action, flags.isSubset(of: [.shift]) {
                    return (flags.contains(.shift) ? .selectPrevCandidate : .selectNextCandidate, .fallthrough)
                }
                if case .navigation(.down) = action, flags.isEmpty {
                    return (.selectNextCandidate, .fallthrough)
                }
            }
            if case .navigation(.down) = action, flags.isEmpty || (flags == [.control] && key == "n") {
                return (.submitFirstClause, .basedOnSubmitCandidate(ifIsEmpty: .none, ifIsNotEmpty: .previewing))
            }
            if flags == [.control, .shift], event.keyCode == 0x74 || event.keyCode == 0x79 {
                return (.scrollDictionaryComment(event.keyCode == 0x74 ? -1 : 1), .fallthrough)
            }
            if (key == "w" && (flags == [.control] || flags == [.control, .shift]) && actionIsUnknown(action))
                || (event.keyCode == 0x77 && flags.isSubset(of: [.shift])) {
                return (.showDictionaryComment(close: flags.contains(.shift)), .fallthrough)
            }
            if flags == [.control] || flags == [.option] {
                if event.keyCode == 125 {
                    return state == .selecting ? (.selectNextCandidate, .fallthrough) : (.enterCandidateSelectionMode, .transition(.selecting))
                }
                if event.keyCode == 126 {
                    return state == .selecting ? (.selectPrevCandidate, .fallthrough) : (.enterPreviousCandidateMode, .transition(.selecting))
                }
            }
        }
        if case .enter = action, flags == [.option] {
            return (.commitWithoutLearning, .transition(.none))
        }
        if state == .composing {
            if case .editSegment(let delta) = action {
                return (.moveReadingCursor(delta), .fallthrough)
            }
            if flags == [.control] || flags == [.option] {
                if event.keyCode == 123 { return (.moveReadingCursor(.min), .fallthrough) }
                if event.keyCode == 124 { return (.moveReadingCursor(.max), .fallthrough) }
            }
            if (event.keyCode == 0x75 && flags.isEmpty) || (key == "g" && flags == [.control] && actionIsUnknown(action)) {
                return (.deleteForward, .basedOnBackspace(ifIsEmpty: .none, ifIsNotEmpty: .composing))
            }
        }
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
