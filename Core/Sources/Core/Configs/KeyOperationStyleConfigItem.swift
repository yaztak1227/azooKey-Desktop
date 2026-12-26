import Foundation

extension Config {
    public struct KeyOperationStyle: ConfigItem {
        public enum Value: String, Codable, Hashable, Sendable {
            case standard
            case atok
        }

        public init() {}

        public static let key = "dev.ensan.inputmethod.azooKeyMac.preference.keyOperationStyle"

        public var value: Value {
            get {
                Value(rawValue: Config.string(forKey: Self.key) ?? "") ?? .standard
            }
            nonmutating set {
                Config.set(newValue.rawValue, forKey: Self.key)
            }
        }
    }
}
