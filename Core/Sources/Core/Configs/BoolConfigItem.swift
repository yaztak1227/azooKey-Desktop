import Foundation

protocol BoolConfigItem: ConfigItem<Bool> {
    static var `default`: Bool { get }
}

extension BoolConfigItem {
    public var value: Bool {
        get {
            if let value = Config.object(forKey: Self.key) {
                value as? Bool ?? Self.default
            } else {
                Self.default
            }
        }
        nonmutating set {
            Config.set(newValue, forKey: Self.key)
        }
    }
}

extension Config {
    /// 候補とページの両端で反対側へ移動する。
    public struct CycleCandidates: BoolConfigItem {
        public init() {}
        static let `default` = true
        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.cycleCandidates"
    }

    /// デバッグウィンドウにd/Dで遷移する設定
    public struct DebugWindow: BoolConfigItem {
        public init() {}
        static let `default` = false
        public static let key: String = "dev.ensan.inputmethod.azooKeyMac.preference.debug.enableDebugWindow"
    }
    public struct ATOKPrediction: BoolConfigItem {
        public init() {}
        static let `default` = true
        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.atokPrediction"
    }

    /// 予測入力のデバッグ機能を有効化する設定
    public struct DebugPredictiveTyping: BoolConfigItem {
        public init() {}
        static let `default` = false
        public static let key: String = "dev.ensan.inputmethod.azooKeyMac.preference.debug.predictiveTyping"
    }
    /// 入力訂正のデバッグ機能を有効化する設定
    public struct DebugTypoCorrection: BoolConfigItem {
        public init() {}
        static let `default` = false
        public static let key: String = "dev.ensan.inputmethod.azooKeyMac.preference.debug.typoCorrection"
    }
    /// ライブ変換を有効化する設定
    public struct LiveConversion: BoolConfigItem {
        public init() {}
        static let `default` = true
        public static let key: String = "dev.ensan.inputmethod.azooKeyMac.preference.enableLiveConversion"
    }
    /// 分けて確定した変換を、元の読みの候補として覚える設定
    public struct LearnPhraseConnections: BoolConfigItem {
        public init() {}
        static let `default` = true
        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.learnPhraseConnections"
    }
    /// 円マークの代わりにバックスラッシュを入力する設定
    public struct TypeBackSlash: BoolConfigItem {
        public init() {}
        static let `default` = false
        public static let key: String = "dev.ensan.inputmethod.azooKeyMac.preference.typeBackSlash"
    }
    /// 「　」の代わりに「 」を入力する設定
    public struct TypeHalfSpace: BoolConfigItem {
        public init() {}
        static let `default` = false
        public static let key: String = "dev.ensan.inputmethod.azooKeyMac.preference.typeHalfSpace"
    }
    /// Optionキー押下時に直接全角英数を入力する設定
    public struct OptionDirectFullWidthInput: BoolConfigItem {
        public init() {}
        static let `default` = false
        public static let key: String = "dev.ensan.inputmethod.azooKeyMac.preference.optionDirectFullWidthInput"
    }
    public struct ShowDictionaryComments: BoolConfigItem {
        public init() {}
        static let `default` = true
        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.showDictionaryComments"
    }

    public struct EnglishSpaceInsertsBlank: BoolConfigItem {
        public init() {}
        static let `default` = false
        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.englishSpaceInsertsBlank"
    }
    /// 標準ではShift中の直接入力、ATOK風ではShift＋英字で一時英語入力を開始する。
    public struct ShiftTemporaryEnglishInput: BoolConfigItem {
        public init() {}
        static let `default` = false
        public static let key: String = "dev.ensan.inputmethod.azooKeyMac.preference.shiftTemporaryEnglishInput"
    }
    /// AI変換時にコンテキストを含めるかどうか
    public struct IncludeContextInAITransform: BoolConfigItem {
        public init() {}
        static let `default` = true
        public static let key: String = "dev.ensan.inputmethod.azooKeyMac.preference.includeContextInAITransform"
    }
}
