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
    override func client() -> (any IMKTextInput & NSObjectProtocol)! { field }
    override func refreshCandidateWindow() {}
    override func refreshPredictionWindow() {}
}

@MainActor
final class InputFieldTests: XCTestCase {
    private func withField(_ run: (FieldController, NSTextView) throws -> Void) throws {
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
        settings[Config.Learning.key] = try JSONEncoder().encode(Config.Learning.Value.nothing)
        settings[Config.LiveConversion.key] = false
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

    private func press(_ controller: FieldController, _ code: UInt16, _ characters: String) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: code
        ))
        let field = try XCTUnwrap(controller.field)
        XCTAssertTrue(controller.handle(event, client: field), "Unhandled key \(code)")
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
