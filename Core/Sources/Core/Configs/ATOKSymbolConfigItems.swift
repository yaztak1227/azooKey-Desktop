import Foundation

extension Config {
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
