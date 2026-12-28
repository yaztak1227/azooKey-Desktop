import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

public enum CompiledUserDictionaryStore {
    enum BuildError: Error {
        case missingCharIDFile
    }

    public static func directoryURL(memoryDirectoryURL: URL) -> URL {
        memoryDirectoryURL.appendingPathComponent("UserDictionary", isDirectory: true)
    }

    private static let lock = NSLock()

    private static func load(_ directory: URL) throws -> ImportedDictionary {
        let url = directory.appendingPathComponent("imported.json")
        do {
            return try JSONDecoder().decode(ImportedDictionary.self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return ImportedDictionary()
        }
    }

    public static func imported(memoryDirectoryURL: URL) throws -> ImportedDictionary {
        try load(directoryURL(memoryDirectoryURL: memoryDirectoryURL))
    }

    private static func existingWords() throws -> [ImportedWord] {
        func read<T: ConfigItem>(_ item: T) throws -> T.Value {
            guard let raw = Config.object(forKey: T.key) else { return item.value }
            guard let data = raw as? Data else { throw DictionaryImportError("既存辞書を読み取れません。") }
            return try JSONDecoder().decode(T.Value.self, from: data)
        }
        let manual = try read(Config.UserDictionary()).items
        let system = try read(Config.SystemUserDictionary()).items
        return (manual + system).map { ImportedWord(reading: $0.reading, word: $0.word, hint: $0.nonNullHint, details: $0.details) }
    }

    public static func comments(memoryDirectoryURL: URL) throws -> DictionaryComments {
        let stored = try imported(memoryDirectoryURL: memoryDirectoryURL)
        return DictionaryComments(try existingWords() + stored.files + stored.kotonoha)
    }

    private static func supported() throws -> Set<Character> {
        guard let url = defaultCharIDFileURL() else { throw DictionaryImportError("変換用の文字表が見つかりません。") }
        return Set(try String(contentsOf: url, encoding: .utf8))
    }

    public static func preview(_ rows: [ImportRow], memoryDirectoryURL: URL) throws -> [ImportRow] {
        let stored = try imported(memoryDirectoryURL: memoryDirectoryURL)
        return try ImportedDictionary.check(rows, existing: existingWords() + stored.files, supported: supported())
    }

    public static func exportCurrentDictionaries(memoryDirectoryURL: URL) throws {
        _ = try update(memoryDirectoryURL: memoryDirectoryURL, change: nil)
    }

    public static func update(memoryDirectoryURL: URL, change: ImportedDictionary.Change?) throws -> [ImportRow] {
        lock.lock()
        defer { lock.unlock() }
        let url = directoryURL(memoryDirectoryURL: memoryDirectoryURL)
        var stored = try load(url)
        let existing = try existingWords()
        let rows = try change.map { try stored.apply($0, existing: existing, supported: supported()) } ?? []
        var keys = Set((existing + stored.files).map(\.key))
        let extra = stored.kotonoha.filter { keys.insert($0.key).inserted }
        let words = existing + stored.files + extra
        let entries = words.map { item in
            DicdataElement(word: item.word, ruby: item.reading.toKatakana(), cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -5)
        }
        try rebuild(entries: entries, directoryURL: url, imported: stored)
        return rows
    }

    public static func hasExportedDictionary(memoryDirectoryURL: URL) -> Bool {
        Self.hasCompiledDictionary(at: Self.directoryURL(memoryDirectoryURL: memoryDirectoryURL))
    }

    static func hasCompiledDictionary(at directoryURL: URL) -> Bool {
        ["user.louds", "user.loudschars2", "user0.loudstxt3"].allSatisfy {
            FileManager.default.fileExists(atPath: directoryURL.appendingPathComponent($0, isDirectory: false).path)
        }
    }

    static func rebuild(entries: [DicdataElement], directoryURL: URL, charIDFileURL: URL? = nil, imported: ImportedDictionary? = nil) throws {
        let fileManager = FileManager.default
        let parentURL = directoryURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parentURL, withIntermediateDirectories: true)

        let temporaryURL = parentURL.appendingPathComponent(
            "\(directoryURL.lastPathComponent).building-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(at: temporaryURL, withIntermediateDirectories: true)

        do {
            if !entries.isEmpty {
                guard let charIDFileURL = charIDFileURL ?? Self.defaultCharIDFileURL() else {
                    throw BuildError.missingCharIDFile
                }
                let supportedCharacters = Set(try String(contentsOf: charIDFileURL, encoding: .utf8))
                let indexableEntries = entries.filter {
                    !$0.ruby.isEmpty && $0.ruby.allSatisfy(supportedCharacters.contains)
                }
                if !indexableEntries.isEmpty {
                    try DictionaryBuilder.exportDictionary(
                        entries: indexableEntries,
                        to: temporaryURL,
                        baseName: "user",
                        shardByFirstCharacter: false,
                        charIDFileURL: charIDFileURL
                    )
                }
            }

            if let imported {
                try JSONEncoder().encode(imported).write(to: temporaryURL.appendingPathComponent("imported.json"))
            }
            if fileManager.fileExists(atPath: directoryURL.path) {
                #if os(macOS)
                // Publish source entries and compiled shards in one atomic filesystem operation.
                guard renamex_np(temporaryURL.path, directoryURL.path, UInt32(RENAME_SWAP)) == 0 else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                try? fileManager.removeItem(at: temporaryURL)
                #else
                _ = try fileManager.replaceItemAt(directoryURL, withItemAt: temporaryURL)
                #endif
            } else {
                try fileManager.moveItem(at: temporaryURL, to: directoryURL)
            }
        } catch {
            try? fileManager.removeItem(at: temporaryURL)
            throw error
        }
    }

    static func defaultCharIDFileURL() -> URL? {
        if let directory = StandardDictionary.directory {
            return directory.appendingPathComponent("louds/charID.chid")
        }
        _ = DicdataStore.withDefaultDictionary(preloadDictionary: false)
        let fileManager = FileManager.default
        var resourceURLs = (Bundle.allBundles + Bundle.allFrameworks).compactMap(\.resourceURL)

        if let mainResourceURL = Bundle.main.resourceURL,
           let enumerator = fileManager.enumerator(
            at: mainResourceURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
           ) {
            for case let url as URL in enumerator where url.pathExtension == "bundle" {
                if let bundle = Bundle(url: url), let resourceURL = bundle.resourceURL {
                    resourceURLs.append(resourceURL)
                } else {
                    resourceURLs.append(url.appendingPathComponent("Contents/Resources", isDirectory: true))
                }
            }
        }

        return resourceURLs.lazy
            .map {
                $0.appendingPathComponent("Dictionary/louds/charID.chid", isDirectory: false)
            }
            .first {
                fileManager.fileExists(atPath: $0.path)
            }
    }
}
