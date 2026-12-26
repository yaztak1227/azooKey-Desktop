public enum ShiftEnglishInputResolver {
    public static func resolve(
        characters: String?,
        modifierFlags: KeyEventCore.ModifierFlag,
        inputLanguage: InputLanguage,
        inputState: InputState
    ) -> String? {
        guard inputLanguage == .japanese, modifierFlags == [.shift] else { return nil }
        switch inputState {
        case .none, .composing, .previewing, .selecting: break
        case .attachDiacritic, .replaceSuggestion, .unicodeInput: return nil
        }
        guard let characters, !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({ (0x20...0x7E).contains($0.value) }) else {
            return nil
        }
        return characters
    }
}
