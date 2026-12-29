#if AZOOKEY_ISOLATED_TESTS
import AppKit
import Core
import InputMethodKit
import XCTest
@testable import azooKeyMac

/// IMK's client API uses slightly different selectors from NSTextInputClient.
/// Keep all text, selection and marked ranges in the actual AppKit editor.
@MainActor private final class TextViewClient: NSObject, @preconcurrency IMKTextInput {
    let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 100))
    func insertText(_ string: Any!, replacementRange: NSRange) {
        guard let string else { return XCTFail("Missing committed text") }
        view.insertText(string, replacementRange: replacementRange)
    }
    func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) {
        guard let string else { return XCTFail("Missing marked text") }
        // azooKey uses .notFound for a caret at the end of the composition.
        // NSTextView expects a UTF-16 offset relative to the marked string.
        // Passing NSNotFound directly moves the caret to the end of the document.
        let length = (string as? NSAttributedString)?.length ?? (string as? NSString)?.length
        guard let length else { return XCTFail("Unexpected marked text type") }
        let selection = selectionRange.location == NSNotFound
            ? NSRange(location: length, length: 0) : selectionRange
        view.setMarkedText(string, selectedRange: selection, replacementRange: replacementRange)
    }
    func selectedRange() -> NSRange { view.selectedRange() }
    func markedRange() -> NSRange { view.markedRange() }
    func length() -> Int { view.string.utf16.count }
    func attributedSubstring(from range: NSRange) -> NSAttributedString! {
        view.attributedSubstring(forProposedRange: range, actualRange: nil)
    }
    func string(from range: NSRange, actualRange: NSRangePointer!) -> String! {
        view.attributedSubstring(forProposedRange: range, actualRange: actualRange)?.string
    }
    func validAttributesForMarkedText() -> [Any]! { view.validAttributesForMarkedText() }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer!) -> NSRect {
        actualRange?.pointee = range
        return .zero
    }
    func attributes(forCharacterIndex index: Int, lineHeightRectangle rect: UnsafeMutablePointer<NSRect>!) -> [AnyHashable: Any]! {
        rect?.pointee = .zero
        return [:]
    }
    func characterIndex(for point: NSPoint, tracking mode: IMKLocationToOffsetMappingMode, inMarkedRange: UnsafeMutablePointer<ObjCBool>!) -> Int {
        inMarkedRange?.pointee = false
        return NSNotFound
    }
    // A commit may request a keyboard layout or input mode. Never forward it to macOS.
    func overrideKeyboard(withKeyboardNamed name: String!) {}
    func selectMode(_ identifier: String!) {}
    func supportsUnicode() -> Bool { true }
    func bundleIdentifier() -> String! { Bundle.main.bundleIdentifier }
    func windowLevel() -> CGWindowLevel { 0 }
    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool { false }
    func uniqueClientIdentifierString() -> String! { "local.text-view" }
}

/// No server, keyboard mode changes or visible panels. Key interpretation,
/// candidate navigation, marking and insertion all go through the app controller.
private final class FieldController: azooKeyMacInputController {
    var field: TextViewClient?
    nonisolated(unsafe) var rendersCandidates = false
    override func client() -> (any IMKTextInput & NSObjectProtocol)! { field }
    override func refreshCandidateWindow() {
        if rendersCandidates { super.refreshCandidateWindow() }
    }
    override func refreshPredictionWindow() {}
}

@MainActor
final class InputFieldTests: XCTestCase {
    private func withField(learning: Config.Learning.Value = .nothing, cycleCandidates: Bool = true,
                           _ run: (FieldController, NSTextView) throws -> Void) throws {
        let defaults = Config.userDefaults
        let directory = AppGroup.memoryDirectoryURL()
        guard Bundle.main.bundleIdentifier == "local.azooKey.tests.azooKeyMac",
              !(NSApp.delegate is AppDelegate), !NSApp.isActive,
              defaults === UserDefaults.standard,
              directory.path.hasPrefix(FileManager.default.temporaryDirectory.path) else {
            return XCTFail("Input field tests require the isolated background host")
        }
        let domain = UserDefaults.argumentDomain
        let previous = defaults.volatileDomain(forName: domain)
        defer { defaults.setVolatileDomain(previous, forName: domain) }
        var settings = previous
        settings[Config.KeyOperationStyle.key] = "atok"
        settings[Config.InputStyle.key] = try JSONEncoder().encode(Config.InputStyle.Value.default)
        settings[Config.Learning.key] = try JSONEncoder().encode(learning)
        settings[Config.LearnPhraseConnections.key] = true
        settings[Config.LiveConversion.key] = false
        settings[Config.CycleCandidates.key] = cycleCandidates
        settings[Config.ATOKSymbolWidth.key] = "halfWidth"
        settings[Config.ATOKSymbolOverrides.key] = ["/": "contextual", "?": "halfWidth"]
        settings[Config.ATOKTripleDot.key] = "halfDots"
        defaults.setVolatileDomain(settings, forName: domain)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let client = TextViewClient()
        client.view.isAutomaticTextReplacementEnabled = false
        client.view.isAutomaticSpellingCorrectionEnabled = false
        let controller = try XCTUnwrap(FieldController(server: nil, delegate: nil, client: nil))
        controller.field = client
        let observers = [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
                XCTFail("The test host took focus: \(name.rawValue)")
            }
        }
        defer { observers.forEach(NotificationCenter.default.removeObserver) }
        try run(controller, client.view)
        XCTAssertNil(client.view.window)
        XCTAssertFalse(NSApp.isActive)
    }

    private func press(_ controller: FieldController, _ code: UInt16, _ characters: String,
                       modifiers: NSEvent.ModifierFlags = [], nativeCommand: Selector? = nil) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: code
        ))
        let field = try XCTUnwrap(controller.field)
        let handled = controller.handle(event, client: field)
        if let nativeCommand {
            XCTAssertFalse(handled, "The editor should handle key \(code)")
            if !handled { field.view.doCommand(by: nativeCommand) }
        } else {
            XCTAssertTrue(handled, "Unhandled key \(code)")
        }
        XCTAssertNil(field.view.window)
        XCTAssertFalse(NSApp.isActive)
        XCTAssertFalse(NSApp.windows.contains { $0.isVisible || $0.isKeyWindow })
        print("Input field: \(code) \(controller.inputState) \(field.view.string) marked=\(field.view.hasMarkedText()) cursor=\(field.selectedRange().location)")
    }

    private func typeKanji(_ controller: FieldController) throws {
        for (code, letter) in zip([40, 0, 45, 38, 34] as [UInt16], "kanji") {
            try press(controller, code, String(letter))
        }
    }

    private func openKanjiCandidates(_ controller: FieldController) throws -> [String] {
        controller.rendersCandidates = true
        try typeKanji(controller)
        try press(controller, 49, " ")
        try press(controller, 49, " ")
        guard case .selecting(let candidates, let selection) = controller.segmentsManager.getCurrentCandidateWindow(inputState: controller.inputState) else {
            return try XCTUnwrap(nil, "かんじの変換候補が表示されていません")
        }
        XCTAssertEqual(selection, 0)
        XCTAssertTrue(candidates.allSatisfy { $0.data.map(\.ruby).joined() == "カンジ" })
        return candidates.map(\.text)
    }

    private func assertCandidatePage(_ controller: FieldController, _ view: NSTextView, candidates: [String], row: Int,
                                     prefix: String = "", suffix: String = "",
                                     file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(controller.inputState, .selecting, file: file, line: line)
        guard candidates.indices.contains(row),
              case .selecting(let current, let selectedRow) = controller.segmentsManager.getCurrentCandidateWindow(inputState: controller.inputState) else {
            return XCTFail("選択中の候補がありません", file: file, line: line)
        }
        XCTAssertEqual(current.map(\.text), candidates, file: file, line: line)
        XCTAssertEqual(selectedRow, row, file: file, line: line)
        XCTAssertEqual(view.string, prefix + candidates[row] + suffix, file: file, line: line)
        XCTAssertEqual(view.markedRange(), NSRange(location: 0, length: view.string.utf16.count), file: file, line: line)

        let first = (row / 10) * 10
        let visibleCandidates = Array(candidates[first..<min(first + 10, candidates.count)])
        let panel = controller.candidatesViewController
        panel.view.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(panel.tableView, file: file, line: line)
        XCTAssertFalse(panel.footerTextField.isHidden, file: file, line: line)
        let pageCount = (candidates.count + 9) / 10
        XCTAssertEqual(panel.footerTextField.stringValue, "\(first / 10 + 1) / \(pageCount) ページ  ·  全 \(candidates.count) 件",
                       file: file, line: line)
        XCTAssertEqual(table.numberOfRows, visibleCandidates.count, file: file, line: line)
        XCTAssertEqual(table.selectedRow, row - first, file: file, line: line)
        let visibleRect = table.visibleRect
        XCTAssertEqual(table.rows(in: visibleRect), NSRange(location: 0, length: visibleCandidates.count), file: file, line: line)
        for (localRow, candidate) in visibleCandidates.enumerated() {
            guard localRow < table.numberOfRows else { break }
            let bounds = table.rect(ofRow: localRow)
            XCTAssertGreaterThanOrEqual(bounds.minY, visibleRect.minY - 0.5, file: file, line: line)
            XCTAssertLessThanOrEqual(bounds.maxY, visibleRect.maxY + 0.5, file: file, line: line)
            let cell = try XCTUnwrap(table.view(atColumn: 0, row: localRow, makeIfNecessary: true) as? CandidateTableCellView,
                                     file: file, line: line)
            XCTAssertEqual(cell.candidateTextField.stringValue, "\((localRow + 1) % 10). \(candidate)", file: file, line: line)
        }
    }

    func testDebugNavigationDoesNotEditOrCommitTheUnderlyingSelection() throws {
        try withField { controller, view in
            let defaults = Config.userDefaults
            var settings = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
            settings[Config.DebugWindow.key] = true
            defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
            let choices = try openKanjiCandidates(controller)
            try press(controller, 49, " ")
            try press(controller, 2, "d")
            let manager = controller.segmentsManager
            XCTAssertTrue(manager.shouldShowDebugCandidateWindow)
            let keys: [(UInt16, String, NSEvent.ModifierFlags)] = [
                (51, "\u{7F}", .control), (49, " ", [.control, .shift]), (102, "", []),
                (51, "\u{7F}", []), (36, "\r", []), (121, "\u{F72D}", [])
            ]
            for (code, text, modifiers) in keys {
                try press(controller, code, text, modifiers: modifiers)
                XCTAssertEqual(view.string, choices[1])
                XCTAssertTrue(view.hasMarkedText())
                XCTAssertTrue(manager.shouldShowDebugCandidateWindow)
            }
            try press(controller, 2, "D", modifiers: .shift)
            XCTAssertFalse(manager.shouldShowDebugCandidateWindow)
            try assertCandidatePage(controller, view, candidates: choices, row: 1)
            try press(controller, 2, "d")
            try press(controller, 53, "\u{1B}")
            XCTAssertFalse(manager.shouldShowDebugCandidateWindow)
            XCTAssertEqual(view.string, "かんじ")
        }
    }

    func testZenzaiRemembersTheSelectedParticlePhrase() throws {
        try withField(learning: .inputAndOutput) { controller, view in
            let directory = AppGroup.memoryDirectoryURL().appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            @MainActor func resetSession() {
                controller.segmentsManager = SegmentsManager(kanaKanjiConverter: StandardDictionary.converter(),
                                                           applicationDirectoryURL: directory, containerURL: nil,
                                                           context: .init(useZenzai: true))
                controller.segmentsManager.delegate = controller
            }
            @MainActor func convert() throws {
                for (code, letter) in zip([38, 31, 1, 4, 34, 5, 0] as [UInt16], "joshiga") {
                    try press(controller, code, String(letter))
                }
                try press(controller, 49, " ")
            }
            resetSession()
            try convert()
            try press(controller, 49, " ")
            let manager = controller.segmentsManager
            guard case .selecting(let choices, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
                return XCTFail("「じょしが」の候補がありません")
            }
            let rank = try XCTUnwrap(choices.firstIndex { $0.text == "助詞が" })
            for _ in 0..<rank { try press(controller, 49, " ") }
            try press(controller, 36, "\r")
            XCTAssertEqual(view.string, "助詞が")
            manager.flushPendingATOKLearning()
            view.string = ""
            resetSession()
            try convert()
            XCTAssertEqual(view.string, "助詞が")
            try press(controller, 49, " ")
            XCTAssertEqual(controller.segmentsManager.selectedCandidate?.text, "助詞が")
        }
    }

    func testZenzaiReusesExplicitCompoundInANewSession() throws {
        try withField(learning: .inputAndOutput) { controller, view in
            let directory = AppGroup.memoryDirectoryURL().appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            @MainActor func startConversion() throws {
                controller.segmentsManager = SegmentsManager(kanaKanjiConverter: StandardDictionary.converter(),
                                                             applicationDirectoryURL: directory, containerURL: nil,
                                                             context: .init(useZenzai: true))
                controller.segmentsManager.delegate = controller
                for (code, key) in zip([46, 0, 38, 32, 17, 32, 1, 4, 34, 40, 34] as [UInt16], "majutushiki") {
                    try press(controller, code, String(key))
                }
                XCTAssertEqual(view.string, "まじゅつしき")
                try press(controller, 49, " ")
            }
            @MainActor func select(_ word: String, length: Int) throws {
                let manager = controller.segmentsManager
                for _ in 0..<6 {
                    let size = try XCTUnwrap(manager.previewCandidate).data.map(\.ruby).joined().count
                    if size == length { break }
                    if size > length { try press(controller, 123, "\u{F702}") }
                    else { try press(controller, 124, "\u{F703}") }
                }
                if controller.inputState == .previewing { try press(controller, 49, " ") }
                guard case .selecting(let choices, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
                    return XCTFail("候補一覧が開きませんでした")
                }
                let index = try XCTUnwrap(choices.firstIndex { $0.text == word }, "\(word) / \(choices.prefix(10).map(\.text))")
                for _ in 0..<index { try press(controller, 49, " ") }
                XCTAssertEqual(manager.selectedCandidate?.text, word)
            }
            try startConversion()
            try select("魔術", length: 4)
            try press(controller, 124, "\u{F703}", modifiers: .shift)
            try select("四季", length: 2)
            try press(controller, 36, "\r")
            XCTAssertEqual(view.string, "魔術四季")
            XCTAssertFalse(view.hasMarkedText())
            controller.segmentsManager.deactivate()
            XCTAssertEqual(try AutoLearnedUserDictionary.entries(in: directory).map(\.surface), ["魔術四季"])
            view.string = ""
            try startConversion()
            XCTAssertEqual(view.string, "魔術四季")
            try press(controller, 49, " ")
            let choice = try XCTUnwrap(controller.segmentsManager.selectedCandidate)
            XCTAssertEqual(choice.text, "魔術四季")
            XCTAssertEqual(choice.data.count, 1)
            try press(controller, 36, "\r")
            XCTAssertEqual(view.string, "魔術四季")
            XCTAssertFalse(view.hasMarkedText())
        }
    }

    func testZenzaiStandardPhraseAsOneClause() throws {
        try withField { controller, view in
            let manager = SegmentsManager(kanaKanjiConverter: StandardDictionary.converter(),
                                          applicationDirectoryURL: AppGroup.memoryDirectoryURL(),
                                          containerURL: AppGroup.containerURL(), context: .init(useZenzai: true))
            controller.segmentsManager = manager
            let keys: [Character: UInt16] = ["a": 0, "m": 46, "e": 14, "g": 5, "t": 17]
            for letter in "amegaagatta" { try press(controller, XCTUnwrap(keys[letter]), String(letter)) }
            XCTAssertEqual(view.string, "あめがあがった")
            try press(controller, 49, " ")
            XCTAssertEqual(view.string, "雨が上がった")
            XCTAssertEqual(manager.previewCandidate?.text, "雨が上がった")
            try press(controller, 49, " ")
            guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
                return XCTFail("雨が上がったの候補一覧が開きません")
            }
            XCTAssertEqual(candidates.first?.text, "雨が上がった")
            XCTAssertEqual(candidates.first?.data.map(\.ruby).joined(), "アメガアガッタ")
            try press(controller, 36, "\r")
            XCTAssertEqual(view.string, "雨が上がった")
            XCTAssertFalse(view.hasMarkedText())
        }
    }

    func testZenzaiCompoundTermChoices() throws {
        let cases = [
            ("heiru-pu", "閉ループ", ""), ("kairu-pu", "開ループ", ""),
            ("heiru-puseigyo", "閉ループ制御", ""), ("kairu-puseigyo", "開ループ制御", ""),
            ("heiru-puwo", "閉ループを", ""), ("kairu-puno", "開ループの", ""),
            ("heiru-puseigyowo", "閉ループ制御を", ""), ("heiru-puwotsukau", "閉ループを", "使う")
        ]
        let codes: [Character: UInt16] = [
            "a": 0, "e": 14, "g": 5, "h": 4, "i": 34, "k": 40, "n": 45, "o": 31, "p": 35,
            "r": 15, "s": 1, "t": 17, "u": 32, "w": 13, "y": 16, "-": 27
        ]
        try withField { controller, view in
            let manager = SegmentsManager(kanaKanjiConverter: StandardDictionary.converter(),
                                          applicationDirectoryURL: AppGroup.memoryDirectoryURL(),
                                          containerURL: AppGroup.containerURL(), context: .init(useZenzai: true))
            controller.segmentsManager = manager
            manager.delegate = controller
            controller.rendersCandidates = true
            for (roman, term, suffix) in cases {
                view.string = ""
                for letter in roman { try press(controller, XCTUnwrap(codes[letter]), String(letter)) }
                let reading = manager.convertTarget
                try press(controller, 49, " ")
                let preview = view.string
                try press(controller, 49, " ")
                guard case .selecting(let candidates, _) = manager.getCurrentCandidateWindow(inputState: .selecting) else {
                    return XCTFail("Missing candidates for \(reading)")
                }
                let matches = candidates.indices.filter { candidates[$0].text == term || candidates[$0].text == term + suffix }
                let top = candidates.prefix(5).map(\.text).joined(separator: "／")
                print("Input field: Compound \(reading) \(preview) \(term) rank=\((matches.first ?? -1) + 1) \(top)")
                let index = try XCTUnwrap(matches.first, "\(reading) → \(term)")
                XCTAssertEqual(matches.count, 1)
                XCTAssertLessThan(index, CandidatePage.size)
                for _ in 0..<index { try press(controller, 49, " ") }
                XCTAssertTrue(view.string.hasPrefix(term))
                let shown = view.string
                try press(controller, 36, "\r")
                XCTAssertEqual(view.string, shown)
                XCTAssertEqual(shown, term + suffix)
                XCTAssertFalse(view.hasMarkedText())
            }
        }
    }

    func testZenzaiParticleChoices() throws {
        let cases = [
            ("joshi", "助詞", ""), ("joshiga", "助詞が", ""), ("joshigaaru", "助詞が", ""),
            ("joshigaarubaai", "助詞が", ""), ("joshiga", "助詞が", "この文には"),
            ("joshiwo", "助詞を", ""), ("joshino", "助詞の", ""), ("joshini", "助詞に", ""),
            ("joshiha", "助詞は", ""), ("joshide", "助詞で", ""), ("joshitoha", "助詞とは", ""),
            ("kanjiga", "漢字が", ""), ("hashiwo", "箸を", ""), ("kishaga", "汽車が", ""),
            ("henkannno", "変換の", ""), ("koushouha", "交渉は", ""),
            ("shikiga", "式が", ""), ("shikiwo", "式を", ""), ("shikini", "式に", ""),
            ("kamiwo", "紙を", ""), ("kamiwo", "髪を", ""), ("kamiga", "髪が", ""),
            ("kamiwokiru", "髪を", ""), ("hashiwotsukau", "箸を", ""), ("hashide", "箸で", ""),
            ("koushouga", "交渉が", ""), ("koukaini", "航海に", ""), ("koukaiwo", "航海を", ""),
            ("joshimo", "助詞も", ""), ("joshito", "助詞と", ""), ("joshihe", "助詞へ", ""),
            ("joshiniha", "助詞には", ""), ("joshideha", "助詞では", ""), ("joshikara", "助詞から", ""),
            ("joshimade", "助詞まで", ""), ("ishiga", "医師が", ""), ("ishiga", "石が", ""),
            ("amega", "飴が", ""), ("hanaga", "鼻が", ""), ("kanjiwo", "漢字を", "")
        ]
        let codes: [Character: UInt16] = [
            "a": 0, "b": 11, "d": 2, "e": 14, "g": 5, "h": 4, "i": 34, "j": 38, "k": 40,
            "m": 46, "n": 45, "o": 31, "r": 15, "s": 1, "t": 17, "u": 32, "w": 13
        ]
        try withField { controller, view in
            let manager = SegmentsManager(kanaKanjiConverter: StandardDictionary.converter(),
                                          applicationDirectoryURL: AppGroup.memoryDirectoryURL(),
                                          containerURL: AppGroup.containerURL(), context: .init(useZenzai: true))
            controller.segmentsManager = manager
            manager.delegate = controller
            controller.rendersCandidates = true
            for (roman, goal, prefix) in cases {
                view.string = prefix
                view.setSelectedRange(NSRange(location: prefix.utf16.count, length: 0))
                for letter in roman { try press(controller, XCTUnwrap(codes[letter]), String(letter)) }
                let reading = manager.convertTarget
                try press(controller, 49, " ")
                let preview = view.string
                try press(controller, 49, " ")
                guard case .selecting(let choices, _) = manager.getCurrentCandidateWindow(inputState: controller.inputState) else {
                    return XCTFail("Missing candidates for \(roman)")
                }
                let rank = choices.firstIndex { $0.text == goal }
                XCTAssertEqual(Set(choices.map(\.text)).count, choices.count, "重複候補 \(reading)")
                XCTAssertNotNil(rank, "\(reading) の候補に \(goal) がありません")
                let top = choices.prefix(10).map(\.text).joined(separator:"／")
                print("Input field: ZP \(reading) \(preview) \(goal) rank=\((rank ?? -1)+1)/\(choices.count) \(top)")
                if let rank {
                    for _ in 0..<rank { try press(controller, 49, " ") }
                    XCTAssertTrue(view.string.hasPrefix(prefix + goal))
                }
                let showing = view.string
                try press(controller, 36, "\r")
                XCTAssertEqual(view.string, showing)
                XCTAssertFalse(view.hasMarkedText())
            }
        }
    }

    func testStandardNamesInEmptyInputMethod() throws {
        let directory = try XCTUnwrap(StandardDictionary.directory)
        let licenses = try XCTUnwrap(StandardDictionary.licenses)
        XCTAssertTrue(FileManager.default.fileExists(atPath: licenses.appendingPathComponent("SudachiDict-LEGAL.txt").path))
        let nameDirectory = licenses.deletingLastPathComponent()
        XCTAssertTrue(directory.path.hasPrefix(nameDirectory.deletingLastPathComponent().path))
        let nameFiles = try FileManager.default.contentsOfDirectory(atPath: nameDirectory.path)
        XCTAssertEqual(Set(nameFiles.filter { $0.hasSuffix(".txt") }), [
            "ことのは帳・日本人名・姓.txt", "ことのは帳・日本人名・名.txt"
        ])
        let memory = AppGroup.memoryDirectoryURL()
        let empty = try CompiledUserDictionaryStore.imported(memoryDirectoryURL: memory)
        XCTAssertTrue(empty.kotonoha.isEmpty && empty.files.isEmpty)
        let cases = [
            ("saitou", "さいとう", ["斉藤", "斎藤", "齊藤", "齋藤"]),
            ("takahashi", "たかはし", ["高橋", "髙橋"]),
            ("watanabe", "わたなべ", ["渡辺", "渡邊", "渡邉"]),
            ("takanashi", "たかなし", ["小鳥遊"]),
            ("yuuki", "ゆうき", ["優希", "祐樹", "勇輝"])
        ]
        let codes: [Character: UInt16] = [
            "a": 0, "s": 1, "h": 4, "k": 40, "i": 34, "u": 32, "e": 14, "o": 31,
            "t": 17, "w": 13, "n": 45, "b": 11, "y": 16
        ]
        for (roman, reading, words) in cases {
            try withField { controller, view in
                for letter in roman { try press(controller, XCTUnwrap(codes[letter]), String(letter)) }
                XCTAssertEqual(view.string, reading)
                try press(controller, 49, " ")
                try press(controller, 49, " ")
                guard case .selecting(let candidates, _) = controller.segmentsManager.getCurrentCandidateWindow(inputState: .selecting) else {
                    return XCTFail("Missing choices for \(reading)")
                }
                let texts = candidates.map(\.text)
                for word in words {
                    XCTAssertEqual(texts.filter { $0 == word }.count, 1, "\(reading) → \(word), \(texts.prefix(15))")
                }
                print("Name lookup: \(reading) \(words.map { texts.firstIndex(of: $0).map { $0 + 1 } ?? 0 })")
                let target = try XCTUnwrap(words.last)
                let index = try XCTUnwrap(texts.firstIndex(of: target))
                for _ in 0..<index { try press(controller, 49, " ") }
                XCTAssertEqual(view.string, target)
                try press(controller, 36, "\r")
                XCTAssertFalse(view.hasMarkedText())
                XCTAssertEqual(view.string, target)
            }
        }
    }

    func testRomanReadingSpaceSelectionAndReturn() throws {
        try withField { controller, view in
            try typeKanji(controller)
            XCTAssertEqual(view.string, "かんじ")
            XCTAssertEqual(view.markedRange(), NSRange(location: 0, length: 3))
            try press(controller, 49, " ")
            XCTAssertEqual(controller.inputState, .previewing)
            XCTAssertTrue(view.hasMarkedText())
            XCTAssertTrue(view.string.unicodeScalars.contains { $0.properties.isIdeographic })
            try press(controller, 49, " ")
            XCTAssertEqual(controller.inputState, .selecting)
            for _ in 0..<10 {
                if view.string == "漢字" { break }
                try press(controller, 49, " ")
            }
            XCTAssertEqual(view.string, "漢字")
            XCTAssertEqual(view.markedRange(), NSRange(location: 0, length: 2))
            try press(controller, 36, "\r")
            XCTAssertEqual(view.string, "漢字")
            XCTAssertFalse(view.hasMarkedText())
            XCTAssertEqual(view.selectedRange(), NSRange(location: 2, length: 0))
            XCTAssertEqual(controller.inputState, .none)
        }
    }

    func testCandidatePagesStopAtEndsAndRestorePositionAfterShortPage() throws {
        try withField(cycleCandidates: false) { controller, view in
            let candidates = try openKanjiCandidates(controller)
            guard candidates.count > 10, candidates.count % 10 != 0 else {
                return XCTFail("かんじの変換候補に端数ページがありません: \(candidates.count) 件")
            }
            let lastRow = candidates.count - 1
            let lastPageStart = (lastRow / 10) * 10

            try press(controller, 49, " ", modifiers: .shift)
            try assertCandidatePage(controller, view, candidates: candidates, row: 0)
            for _ in 0..<9 { try press(controller, 49, " ") }
            try assertCandidatePage(controller, view, candidates: candidates, row: 9)
            try press(controller, 116, "\u{F72C}")
            try assertCandidatePage(controller, view, candidates: candidates, row: 9)
            try press(controller, 49, " ")
            try assertCandidatePage(controller, view, candidates: candidates, row: 10)

            try press(controller, 116, "\u{F72C}")
            try assertCandidatePage(controller, view, candidates: candidates, row: 0)
            for _ in 0..<9 { try press(controller, 49, " ") }
            for first in stride(from: 10, through: lastPageStart, by: 10) {
                try press(controller, 121, "\u{F72D}")
                try assertCandidatePage(controller, view, candidates: candidates, row: min(first + 9, lastRow))
            }
            try press(controller, 121, "\u{F72D}")
            try assertCandidatePage(controller, view, candidates: candidates, row: lastRow)
            try press(controller, 116, "\u{F72C}")
            try assertCandidatePage(controller, view, candidates: candidates, row: lastPageStart - 1)
            try press(controller, 121, "\u{F72D}")
            try press(controller, 49, " ")
            try assertCandidatePage(controller, view, candidates: candidates, row: lastRow)

            try press(controller, 29, "0")
            try assertCandidatePage(controller, view, candidates: candidates, row: lastRow)
            try press(controller, 18, "1")
            XCTAssertEqual(view.string, candidates[lastPageStart])
            XCTAssertFalse(view.hasMarkedText())
            XCTAssertEqual(controller.inputState, .none)
        }
    }

    func testCandidateNavigationCyclesWithoutAddingCharacterStyles() throws {
        try withField { controller, view in
            let candidates = try openKanjiCandidates(controller)
            guard candidates.count > 10 else { return XCTFail("かんじの変換候補が1ページに収まっています") }
            let lastRow = candidates.count - 1
            let lastPageStart = (lastRow / 10) * 10

            try press(controller, 116, "\u{F72C}")
            try assertCandidatePage(controller, view, candidates: candidates, row: lastPageStart)
            try press(controller, 121, "\u{F72D}")
            try assertCandidatePage(controller, view, candidates: candidates, row: 0)
            try press(controller, 49, " ", modifiers: .shift)
            try assertCandidatePage(controller, view, candidates: candidates, row: lastRow)
            try press(controller, 49, " ")
            try assertCandidatePage(controller, view, candidates: candidates, row: 0)

            try press(controller, 49, " ", modifiers: [.control, .shift])
            XCTAssertEqual(controller.candidatesViewController.candidates.first?.displayContext.annotationText, "英数")
            XCTAssertEqual(view.string, "kanji")
            XCTAssertTrue(view.hasMarkedText())
        }
    }

    func testNumberRowAndKeypadZeroCommitTheTenthCandidateOnTheCurrentPage() throws {
        let zeroKeys: [(UInt16, NSEvent.ModifierFlags)] = [(29, []), (82, .numericPad)]
        for (code, modifiers) in zeroKeys {
            try withField { controller, view in
                let candidates = try openKanjiCandidates(controller)
                guard candidates.count >= 20 else { return XCTFail("かんじの変換候補に第2ページの10行目がありません") }
                try press(controller, 49, " ", modifiers: .option)
                try assertCandidatePage(controller, view, candidates: candidates, row: 10)
                try press(controller, code, "0", modifiers: modifiers)
                XCTAssertEqual(view.string, candidates[19])
                XCTAssertFalse(view.hasMarkedText())
                XCTAssertEqual(controller.inputState, .none)
            }
        }
    }

    func testCandidatePagingChangesOnlyTheFocusedClause() throws {
        try withField(cycleCandidates: false) { controller, view in
            controller.rendersCandidates = true
            for _ in 0..<3 { try press(controller, 44, "/") }
            try typeKanji(controller)
            for _ in 0..<3 { try press(controller, 44, "/") }
            try press(controller, 49, " ")
            let entirePreview = view.string
            let prefix = String(entirePreview.prefix(3))
            let suffix = String(entirePreview.suffix(3))
            XCTAssertTrue(prefix.allSatisfy { "・･".contains($0) })
            XCTAssertTrue(suffix.allSatisfy { "・･".contains($0) })
            try press(controller, 124, "\u{F703}", modifiers: .shift)
            XCTAssertEqual(view.string, entirePreview)
            try press(controller, 49, " ")
            guard case .selecting(let candidates, _) = controller.segmentsManager.getCurrentCandidateWindow(inputState: controller.inputState),
                  candidates.count > 10 else {
                return XCTFail("中央の文節に複数ページの候補がありません")
            }
            XCTAssertTrue(candidates.allSatisfy { $0.data.map(\.ruby).joined() == "カンジ" })
            let texts = candidates.map(\.text)
            try assertCandidatePage(controller, view, candidates: texts, row: 0, prefix: prefix, suffix: suffix)
            try press(controller, 121, "\u{F72D}")
            try assertCandidatePage(controller, view, candidates: texts, row: 10, prefix: prefix, suffix: suffix)
            try press(controller, 36, "\r")
            XCTAssertEqual(view.string, prefix + texts[10] + suffix)
            XCTAssertFalse(view.hasMarkedText())
        }
    }

    func testLatestConversionForSameReadingLeadsPreviewAndCandidateList() throws {
        try withField(learning: .inputAndOutput) { controller, view in
            controller.segmentsManager.resetLearningData()
            defer { controller.segmentsManager.resetLearningData() }

            @MainActor func showKanjiCandidates(preferred: String? = nil) throws -> [String] {
                let prefix = view.string
                try typeKanji(controller)
                XCTAssertEqual(view.string, prefix + "かんじ")
                try press(controller, 49, " ")
                XCTAssertEqual(controller.inputState, .previewing)
                if let preferred {
                    XCTAssertEqual(view.string, prefix + preferred)
                    XCTAssertTrue(view.hasMarkedText())
                }

                try press(controller, 49, " ")
                XCTAssertEqual(controller.inputState, .selecting)
                guard case .selecting(let candidates, let selection) = controller.segmentsManager.getCurrentCandidateWindow(inputState: .selecting) else {
                    XCTFail("Missing choices for かんじ")
                    return []
                }
                XCTAssertEqual(selection, 0)
                if let preferred {
                    XCTAssertEqual(candidates.first?.text, preferred)
                    XCTAssertEqual(view.string, prefix + preferred)
                }
                return candidates.map(\.text)
            }

            @MainActor func commitPreview() throws {
                let expected = view.string
                XCTAssertTrue(view.hasMarkedText())
                try press(controller, 36, "\r")
                XCTAssertEqual(view.string, expected)
                XCTAssertFalse(view.hasMarkedText())
                XCTAssertEqual(controller.inputState, .none)
            }

            @MainActor func selectAndCommit(_ spelling: String, from candidates: [String]) throws {
                let index = try XCTUnwrap(candidates.firstIndex(of: spelling), "Missing \(spelling) in \(candidates.prefix(15))")
                for _ in 0..<index { try press(controller, 49, " ") }
                XCTAssertEqual(view.attributedSubstring(forProposedRange: view.markedRange(), actualRange: nil)?.string, spelling)
                try commitPreview()
            }

            @MainActor func commitOtherReading(_ roman: String, codes: [UInt16], reading: String) throws {
                let prefix = view.string
                for (code, letter) in zip(codes, roman) { try press(controller, code, String(letter)) }
                XCTAssertEqual(view.string, prefix + reading)
                try press(controller, 49, " ")
                XCTAssertEqual(controller.inputState, .previewing)
                try commitPreview()
            }

            let initial = try showKanjiCandidates()
            let first = initial.first == "漢字" ? "感じ" : "漢字"
            let replacement = first == "漢字" ? "感じ" : "漢字"
            try selectAndCommit(first, from: initial)
            try commitOtherReading("sushi", codes: [1, 32, 1, 4, 34], reading: "すし")

            let afterFirstCommit = try showKanjiCandidates(preferred: first)
            try selectAndCommit(replacement, from: afterFirstCommit)
            try commitOtherReading("sora", codes: [1, 31, 15, 0], reading: "そら")

            let afterReplacement = try showKanjiCandidates(preferred: replacement)
            try selectAndCommit(replacement, from: afterReplacement)
        }
    }

    func testSeparateCommitsAfterCancelledConversion() throws {
        let codes: [Character: UInt16] = [
            "m": 46, "a": 0, "j": 38, "u": 32, "t": 17, "s": 1, "h": 4, "i": 34, "k": 40
        ]
        func type(_ roman: String, in controller: FieldController) throws {
            for letter in roman {
                try press(controller, XCTUnwrap(codes[letter]), String(letter))
            }
        }
        let first = "majutsu"
        let second = "shiki"
        // Some versions of the base dictionary already rank 魔術式 first.
        // Train a competing spelling, then correct it across two more commits.
        for suffix in ["指揮", "式"] {
            let combined = "魔術" + suffix
            try withField(learning: .inputAndOutput) { controller, view in
                try type(first + second, in: controller)
                XCTAssertEqual(view.string, "まじゅつしき")
                try press(controller, 49, " ")
                XCTAssertEqual(controller.inputState, .previewing)
                if suffix == "式" { XCTAssertEqual(view.string, "魔術指揮") }
                try press(controller, 53, "\u{1b}")
                XCTAssertEqual(view.string, "まじゅつしき")
                if suffix == "式" {
                    for _ in 0..<5 {
                        if view.string == "まじゅつ" { break }
                        try press(controller, 51, "\u{7f}")
                    }
                    XCTAssertEqual(view.string, "まじゅつ")
                } else {
                    try press(controller, 53, "\u{1b}")
                    XCTAssertTrue(view.string.isEmpty)
                    XCTAssertFalse(view.hasMarkedText())
                }
                for (roman, expected) in [(suffix == "式" ? "" : first, "魔術"), (second, combined)] {
                    try type(roman, in: controller)
                    try press(controller, 49, " ")
                    for _ in 0..<30 {
                        if view.string == expected { break }
                        try press(controller, 49, " ")
                    }
                    XCTAssertEqual(view.string, expected)
                    try press(controller, 36, "\r")
                    XCTAssertEqual(view.string, expected)
                    XCTAssertFalse(view.hasMarkedText())
                }
                controller.segmentsManager.deactivate()
            }
            try withField(learning: .onlyOutput) { controller, view in
                try type(first + second, in: controller)
                try press(controller, 49, " ")
                XCTAssertEqual(view.string, combined)
                XCTAssertTrue(view.hasMarkedText())
                try press(controller, 36, "\r")
                XCTAssertEqual(view.string, combined)
                XCTAssertFalse(view.hasMarkedText())
            }
        }
    }

    func testBackspaceRestoresReadingInsideDocument() throws {
        try withField { controller, view in
            let prefix = "前🍎"
            view.string = prefix + "後"
            let start = prefix.utf16.count
            view.setSelectedRange(NSRange(location: start, length: 0))
            try typeKanji(controller)
            try press(controller, 49, " ")
            XCTAssertEqual(controller.inputState, .previewing)
            XCTAssertNotEqual(view.string, prefix + "かんじ後")
            try press(controller, 51, "\u{7f}")
            XCTAssertEqual(controller.inputState, .composing)
            XCTAssertEqual(view.string, prefix + "かんじ後")
            XCTAssertEqual(view.markedRange(), NSRange(location: start, length: 3))
            try press(controller, 36, "\r")
            XCTAssertEqual(view.string, prefix + "かんじ後")
            XCTAssertFalse(view.hasMarkedText())
            XCTAssertEqual(view.selectedRange(), NSRange(location: start + 3, length: 0))
        }
    }

    func testLearnsEditedBlackSwordAfterSeparatelyCommittingKen() throws {
        try verifyLearningAfterEditingBlackSword(original: "kokken", marked: "こっけn", swordInput: "ken", swordMarked: "けn")
    }

    func testLearnsEditedBlackSwordAfterSeparatelyCommittingTsurugi() throws {
        try verifyLearningAfterEditingBlackSword(original: "kokkenn", marked: "こっけん", swordInput: "tsurugi", swordMarked: "つるぎ")
    }

    private func verifyLearningAfterEditingBlackSword(original: String, marked: String, swordInput: String, swordMarked: String) throws {
        let codes: [Character: UInt16] = [
            "e": 14, "g": 5, "i": 34, "k": 40, "n": 45, "o": 31, "r": 15, "s": 1, "t": 17, "u": 32
        ]
        try withField(learning: .inputAndOutput) { controller, view in
            // withField guards the background host and its process-specific temporary memory directory.
            controller.segmentsManager.resetLearningData()
            defer { controller.segmentsManager.resetLearningData() }

            @MainActor func type(_ roman: String) throws {
                for letter in roman {
                    try press(controller, XCTUnwrap(codes[letter]), String(letter))
                }
            }

            @MainActor func convertAndCommit(_ roman: String, composing: String, committed: String) throws {
                try type(roman)
                XCTAssertEqual(view.string, composing)
                try press(controller, 49, " ")
                if view.string != committed {
                    try press(controller, 49, " ")
                    guard case .selecting(let candidates, _) = controller.segmentsManager.getCurrentCandidateWindow(inputState: .selecting) else {
                        return XCTFail("Missing choices for \(composing)")
                    }
                    for _ in candidates {
                        if view.string == committed { break }
                        try press(controller, 49, " ")
                    }
                }
                XCTAssertEqual(view.string, committed)
                XCTAssertTrue(view.hasMarkedText())
                try press(controller, 36, "\r")
                XCTAssertEqual(view.string, committed)
                XCTAssertFalse(view.hasMarkedText())
                XCTAssertEqual(controller.inputState, .none)
            }

            try type(original)
            XCTAssertEqual(view.string, marked)
            try press(controller, 49, " ")
            XCTAssertEqual(controller.inputState, .previewing)
            XCTAssertNotEqual(view.string, "黒剣")
            try press(controller, 51, "\u{7f}")
            XCTAssertEqual(controller.inputState, .composing)
            XCTAssertEqual(view.string, marked)
            XCTAssertEqual(view.markedRange(), NSRange(location: 0, length: 4))
            for _ in original {
                if view.string.isEmpty { break }
                try press(controller, 51, "\u{7f}")
            }
            XCTAssertEqual(view.string, "")
            XCTAssertFalse(view.hasMarkedText())

            try convertAndCommit("kuroi", composing: "くろい", committed: "黒い")
            XCTAssertEqual(view.selectedRange(), NSRange(location: 2, length: 0))
            try convertAndCommit(swordInput, composing: "黒い" + swordMarked, committed: "黒い剣")
            XCTAssertEqual(view.selectedRange(), NSRange(location: 3, length: 0))

            try press(controller, 123, "\u{F702}", nativeCommand: #selector(NSResponder.moveLeft(_:)))
            XCTAssertEqual(view.selectedRange(), NSRange(location: 2, length: 0))
            try press(controller, 51, "\u{7f}", nativeCommand: #selector(NSResponder.deleteBackward(_:)))
            XCTAssertEqual(view.string, "黒剣")
            XCTAssertEqual(view.selectedRange(), NSRange(location: 1, length: 0))
            XCTAssertFalse(view.hasMarkedText())
            try press(controller, 124, "\u{F703}", nativeCommand: #selector(NSResponder.moveRight(_:)))
            XCTAssertEqual(view.selectedRange(), NSRange(location: 2, length: 0))

            try type(original)
            XCTAssertEqual(view.string, "黒剣" + marked)
            XCTAssertEqual(view.markedRange(), NSRange(location: 2, length: 4))
            try press(controller, 49, " ")
            XCTAssertEqual(controller.inputState, .previewing)
            XCTAssertEqual(view.string, "黒剣黒剣")
            XCTAssertEqual(view.markedRange(), NSRange(location: 2, length: 2))
            try press(controller, 49, " ")
            XCTAssertEqual(controller.inputState, .selecting)
            guard case .selecting(let candidates, let selection) = controller.segmentsManager.getCurrentCandidateWindow(inputState: .selecting) else {
                return XCTFail("Missing choices for the learned reading")
            }
            XCTAssertEqual(candidates.first?.text, "黒剣")
            XCTAssertEqual(selection, 0)
            XCTAssertEqual(view.string, "黒剣黒剣")
            XCTAssertEqual(view.markedRange(), NSRange(location: 2, length: 2))
            try press(controller, 36, "\r")
            XCTAssertEqual(view.string, "黒剣黒剣")
            XCTAssertFalse(view.hasMarkedText())
            XCTAssertEqual(view.selectedRange(), NSRange(location: 4, length: 0))
            XCTAssertEqual(controller.inputState, .none)
        }
    }

    func testMiddleDotsChangeWidthTogether() throws {
        try withField { controller, view in
            for _ in 0..<3 { try press(controller, 44, "/") }
            XCTAssertEqual(view.string, "･･･")
            try press(controller, 49, " ")
            try press(controller, 49, " ")
            XCTAssertEqual(controller.inputState, .selecting)
            try press(controller, 49, " ")
            XCTAssertEqual(view.string, "・・・")
            XCTAssertEqual(view.markedRange(), NSRange(location: 0, length: 3))
            try press(controller, 36, "\r")
            XCTAssertEqual(view.string, "・・・")
            XCTAssertFalse(view.hasMarkedText())
        }
    }
}
#endif
