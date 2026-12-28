import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// SwiftPM builds this read-only tree from the pinned dictionary for the app and package tests.
public enum StandardDictionary {
    public static let directory: URL? = {
        #if AZOOKEY_ISOLATED_TESTS
        // Let the standalone test runner open a signed build's read-only resources.
        if let path = ProcessInfo.processInfo.environment["AZOOKEY_VERIFY_STANDARD_DICTIONARY"] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        #endif
        guard let url = Bundle.module.resourceURL?.appendingPathComponent("StandardDictionary"),
              FileManager.default.fileExists(atPath: url.appendingPathComponent("louds/charID.chid").path)
        else { return nil }
        return url
    }()

    public static func converter() -> KanaKanjiConverter {
        guard let directory else { return .withDefaultDictionary() }
        return KanaKanjiConverter(dictionaryURL: directory)
    }

    public static var licenses: URL? {
        Bundle.module.resourceURL?.appendingPathComponent("JapaneseNames/出典とライセンス")
    }
}
