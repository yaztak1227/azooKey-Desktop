import Foundation

extension Config {
    public enum ATOKAlphanumericWidth: String, Codable, CaseIterable, Sendable {
        case halfWidth
        case fullWidth
        case learned

        func isFullWidth(learned: Bool?) -> Bool {
            switch self {
            case .halfWidth: false
            case .fullWidth: true
            case .learned: learned ?? false
            }
        }
    }

    public struct ATOKLetterWidth: ConfigItem {
        public init() {}
        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.atokLetterWidth"
        public var value: ATOKAlphanumericWidth {
            get { ATOKAlphanumericWidth(rawValue: Config.string(forKey: Self.key) ?? "") ?? .learned }
            nonmutating set { Config.set(newValue.rawValue, forKey: Self.key) }
        }
    }

    public struct ATOKDigitWidth: ConfigItem {
        public init() {}
        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.atokDigitWidth"
        public var value: ATOKAlphanumericWidth {
            get { ATOKAlphanumericWidth(rawValue: Config.string(forKey: Self.key) ?? "") ?? .learned }
            nonmutating set { Config.set(newValue.rawValue, forKey: Self.key) }
        }
    }

    public struct ATOKSymbolWidth: ConfigItem {
        public enum Value: String, Codable, CaseIterable, Sendable {
            case legacy
            case halfWidth
            case fullWidth
            case learned
        }

        public init() {}
        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.atokSymbolWidth"
        public var value: Value {
            get { Value(rawValue: Config.string(forKey: Self.key) ?? "") ?? .legacy }
            nonmutating set { Config.set(newValue.rawValue, forKey: Self.key) }
        }
    }

    public struct ATOKSymbolOverrides: ConfigItem {
        public enum Rule: String, Codable, Sendable {
            case inherit, contextual, japanese, halfDot, halfWidth, fullWidth, learned
        }
        public typealias Value = [String: Rule]
        public init() {}
        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.atokSymbolOverrides"
        public var value: Value {
            get {
                let rules = Config.object(forKey: Self.key) as? [String: String] ?? [:]
                return rules.compactMapValues(Rule.init(rawValue:))
            }
            nonmutating set {
                Config.set(newValue.filter { $0.value != .inherit }.mapValues { $0.rawValue }, forKey: Self.key)
            }
        }
    }

    public struct ATOKTripleDot: ConfigItem {
        public enum Value: String, Codable, Sendable {
            case unchanged, halfDots, ellipsis
        }
        public init() {}
        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.atokTripleDot"
        public var value: Value {
            get { Value(rawValue: Config.string(forKey: Self.key) ?? "") ?? .unchanged }
            nonmutating set { Config.set(newValue.rawValue, forKey: Self.key) }
        }
    }

    public struct ATOKPunctuation: ConfigItem {
        public enum Value: String, Codable, CaseIterable, Sendable {
            case legacy
            case contextual
            case halfWidth
            case japanese
        }

        public init() {}
        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.atokPunctuation"
        public var value: Value {
            get { Value(rawValue: Config.string(forKey: Self.key) ?? "") ?? .legacy }
            nonmutating set { Config.set(newValue.rawValue, forKey: Self.key) }
        }
    }

    public struct ATOKSpaceWidth: ConfigItem {
        public enum Value: String, Codable, CaseIterable, Sendable {
            case legacy
            case halfWidth
            case fullWidth
            case learned
            case contextual
        }

        public init() {}
        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.atokSpaceWidth"
        public var value: Value {
            get { Value(rawValue: Config.string(forKey: Self.key) ?? "") ?? .legacy }
            nonmutating set { Config.set(newValue.rawValue, forKey: Self.key) }
        }
    }

    public struct ATOKArrowConversion: BoolConfigItem {
        public init() {}
        static let `default` = true
        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.atokArrowConversion"
    }

    public struct ATOKPreferLearnedSpelling: BoolConfigItem {
        public init() {}
        static let `default` = true
        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.atokPreferLearnedSpelling"
    }
}
