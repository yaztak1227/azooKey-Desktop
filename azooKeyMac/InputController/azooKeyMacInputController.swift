import Cocoa
import Core
import InputMethodKit
import KanaKanjiConverterModuleWithDefaultDictionary

private final class PassiveCandidatePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@objc(azooKeyMacInputController)
class azooKeyMacInputController: IMKInputController, NSMenuItemValidation { // swiftlint:disable:this type_name
    var segmentsManager: SegmentsManager
    private(set) var inputState: InputState = .none
    private var inputLanguage: InputLanguage = .japanese
    private var shiftTap = ShiftTapTracker()
    private var lastATOKCommit: (SegmentsManager.ATOKCommit, NSRange)?
    private struct ATOKEditableCommit {
        let commits: [SegmentsManager.ATOKCommit]
        let text: String
        let range: NSRange
    }
    private var editableATOKCommit: ATOKEditableCommit?
    private var editableATOKPair: ATOKEditableCommit?
    private var precedingATOKCommit: (SegmentsManager.ATOKCommit, NSRange)?
    private var reconversionOriginal: String?
    private struct ATOKDeletion {
        let source: ATOKEditableCommit
        var edit: ATOKBackspaceLearning.Edit
        var needsLearning: Bool
    }
    private var atokDeletion: ATOKDeletion?
    private var atokInsertion: (ATOKEditableCommit, ATOKBackspaceLearning.Edit, NSRange)?
    private let atokBackspaceScheduler = DebouncedActionScheduler()

    private var atokEnglishEnabled: Bool {
        guard Config.KeyOperationStyle().value == .atok, Config.ShiftTemporaryEnglishInput().value else { return false }
        switch Config.InputStyle().value {
        case .defaultKanaUS, .defaultKanaJIS: return false
        case .default, .defaultAZIK, .custom: return true
        }
    }

    override func recognizedEvents(_ sender: Any!) -> Int {
        guard self.atokEnglishEnabled else { return super.recognizedEvents(sender) }
        return Int(NSEvent.EventTypeMask([.keyDown, .flagsChanged, .leftMouseDown]).rawValue)
    }
    /// 入力先アプリに未確定文字列が残っているか。確定直後に空の setMarkedText を送らないために使う
    private var clientMarkedTextTracker = ClientMarkedTextTracker()
    var liveConversionEnabled: Bool {
        Config.LiveConversion().value
    }
    private var isDisplayingDebugCandidates: Bool {
        self.inputState == .selecting && self.segmentsManager.shouldShowDebugCandidateWindow
    }

    var appMenu: NSMenu
    var liveConversionToggleMenuItem: NSMenuItem
    var transformSelectedTextMenuItem: NSMenuItem

    private var candidatesWindow: NSWindow
    private(set) var candidatesViewController: CandidatesViewController

    private var predictionWindow: NSWindow
    private var predictionViewController: PredictionCandidatesViewController
    private var lastPredictionCandidates: [String] = []
    private var lastPredictionUpdateTime: TimeInterval = 0
    private var predictionHideWorkItem: DispatchWorkItem?

    private var replaceSuggestionWindow: NSWindow
    private var replaceSuggestionsViewController: ReplaceSuggestionsViewController

    var promptInputWindow: PromptInputWindow
    var isPromptWindowVisible: Bool = false

    // ダブルタップ検出用
    private var lastKey: (time: TimeInterval, code: UInt16) = (0, 0)
    private static let doubleTapInterval: TimeInterval = 0.5
    private static let candidateWindowInitialSize = CGSize(width: 400, height: 1000)

    // ピン留めプロンプトのキャッシュ（パフォーマンス向上のため）
    private var pinnedPromptsCache: [PromptHistoryItem] = []

    private static func makeCandidateWindow(contentViewController: NSViewController, clickable: Bool = false) -> NSWindow {
        let window: NSWindow
        if clickable {
            let panel = PassiveCandidatePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                              backing: .buffered, defer: false)
            panel.becomesKeyOnlyIfNeeded = true
            panel.contentViewController = contentViewController
            window = panel
        } else {
            window = NSWindow(contentViewController: contentViewController)
            window.styleMask = [.borderless]
        }
        window.level = .popUpMenu

        // Chromium 系アプリの deadlock 回避のため、初期化時に client への
        // 問い合わせを行わない（Chromium issue 503787240）。
        // ウィンドウは直後に orderOut されるため origin はユーザーから不可視であり、
        // 最初の候補表示時に refreshCandidateWindow() で正しい位置に再配置される。
        var frame = NSRect.zero
        frame.size = candidateWindowInitialSize
        window.setFrame(frame, display: true)
        window.setIsVisible(false)
        window.orderOut(nil)
        return window
    }

    func appendDebugMessage(_ message: String) {
        self.segmentsManager.appendDebugMessage(message)
    }

    // MARK: - ダブルタップ検出
    private func checkAndUpdateDoubleTap(keyCode: UInt16) -> Bool {
        let now = Date().timeIntervalSince1970
        let isDouble = (self.lastKey.code == keyCode) && (now - self.lastKey.time < Self.doubleTapInterval)
        self.lastKey = (time: now, code: keyCode)
        return isDouble
    }

    /// ピン留めプロンプトのキャッシュを更新
    func reloadPinnedPromptsCache() {
        guard let data = Config.data(forKey: Config.PromptHistory.key),
              let history = try? JSONDecoder().decode([PromptHistoryItem].self, from: data) else {
            self.pinnedPromptsCache = []
            return
        }
        self.pinnedPromptsCache = history.filter { $0.isPinned }
    }

    // MARK: - カスタムプロンプトショートカット検出
    private func checkCustomPromptShortcut(event: NSEvent) -> String? {
        guard let characters = event.charactersIgnoringModifiers,
              !characters.isEmpty else {
            return nil
        }

        let key = characters.lowercased()
        let eventModifiers = KeyEventCore.ModifierFlag(from: event.modifierFlags)

        // 修飾キーがない場合は早期リターン（通常の入力）
        if eventModifiers.isEmpty {
            return nil
        }

        // キャッシュからショートカット付きのピン留めプロンプトを検索
        if let matched = self.pinnedPromptsCache.first(where: { item in
            guard let itemShortcut = item.shortcut else {
                return false
            }
            return itemShortcut.key == key && itemShortcut.modifiers == eventModifiers
        }) {
            return matched.prompt
        }

        return nil
    }

    override init!(server: IMKServer!, delegate: Any!, client inputClient: Any!) {
        let applicationDirectoryURL = AppGroup.memoryDirectoryURL()
        let containerURL = AppGroup.containerURL()
        #if AZOOKEY_ISOLATED_TESTS
        // The background test host has no AppDelegate or shared converter.
        self.segmentsManager = SegmentsManager(
            kanaKanjiConverter: StandardDictionary.converter(),
            applicationDirectoryURL: applicationDirectoryURL,
            containerURL: containerURL,
            context: .init(useZenzai: false)
        )
        #else
        self.segmentsManager = SegmentsManager(
            kanaKanjiConverter: (NSApplication.shared.delegate as? AppDelegate)!.kanaKanjiConverter,
            applicationDirectoryURL: applicationDirectoryURL,
            containerURL: containerURL
        )
        #endif

        self.appMenu = NSMenu(title: "azooKey")
        self.liveConversionToggleMenuItem = NSMenuItem()
        self.transformSelectedTextMenuItem = NSMenuItem()

        let candidatesViewController = CandidatesViewController()
        let predictionViewController = PredictionCandidatesViewController()
        let replaceSuggestionsViewController = ReplaceSuggestionsViewController()

        self.candidatesViewController = candidatesViewController
        self.predictionViewController = predictionViewController
        self.replaceSuggestionsViewController = replaceSuggestionsViewController

        self.candidatesWindow = Self.makeCandidateWindow(contentViewController: candidatesViewController, clickable: true)
        self.predictionWindow = Self.makeCandidateWindow(contentViewController: predictionViewController)
        self.replaceSuggestionWindow = Self.makeCandidateWindow(contentViewController: replaceSuggestionsViewController)

        // PromptInputWindowの初期化
        self.promptInputWindow = PromptInputWindow()

        #if AZOOKEY_ISOLATED_TESTS
        // The server initializer requires an IMK client proxy. The test subclass
        // supplies a local NSTextView via client() instead of registering a server.
        super.init()
        #else
        super.init(server: server, delegate: delegate, client: inputClient)
        #endif

        // デリゲートの設定を super.init の後に移動
        self.candidatesViewController.delegate = self
        self.replaceSuggestionsViewController.delegate = self
        self.segmentsManager.delegate = self
        self.setupMenu()
    }

    @MainActor
    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        // アプリケーションサポートのディレクトリを準備しておく
        self.prepareApplicationSupportDirectory()
        // Register custom input table (if available) for `.tableName` usage
        CustomInputTableStore.registerIfExists()
        self.updateLiveConversionToggleMenuItem(newValue: self.liveConversionEnabled)
        self.updateTransformSelectedTextMenuItemTitle()
        self.updateTransformSelectedTextMenuItemShortcut()
        // ピン留めプロンプトのキャッシュを更新
        self.reloadPinnedPromptsCache()
        self.segmentsManager.activate()

        if let client = sender as? IMKTextInput {
            client.overrideKeyboard(withKeyboardNamed: Config.KeyboardLayout().value.layoutIdentifier)
        }
        // Chromium 系アプリで JS コンパイル中に activate された場合、
        // client.attributes(forCharacterIndex:) の同期呼び出しが deadlock を
        // 引き起こすため呼び出さない（Chromium issue 503787240）。
        // refreshCandidateWindow / refreshPredictionWindow は composing/selecting 状態で
        // client.attributes(...) を呼ぶ経路があるため、activate 中は使わずウィンドウを
        // 明示的に閉じる。
        self.candidatesViewController.hide()
        self.candidatesWindow.setIsVisible(false)
        self.candidatesWindow.orderOut(nil)
        self.hidePredictionWindow()
    }

    @MainActor
    override func deactivateServer(_ sender: Any!) {
        finishATOKBackspace(in: sender as? IMKTextInput)
        atokInsertion = nil
        lastATOKCommit = nil
        precedingATOKCommit = nil
        reconversionOriginal = nil
        self.segmentsManager.deactivate(flushLearningData: false)
        (NSApplication.shared.delegate as? AppDelegate)?.scheduleLearningDataCommit()
        if self.inputState == .replaceSuggestion {
            // 入力先を離れたあとに非同期の置換候補を表示しない。
            self.inputState = .composing
            self.segmentsManager.resetSuggestionSelection()
        }
        self.candidatesViewController.hide()
        self.candidatesWindow.orderOut(nil)
        self.predictionWindow.orderOut(nil)
        self.replaceSuggestionWindow.orderOut(nil)
        self.shiftTap = ShiftTapTracker()
        self.segmentsManager.endTemporaryEnglish()
        super.deactivateServer(sender)
    }

    @MainActor
    override func commitComposition(_ sender: Any!) {
        guard !self.isDisplayingDebugCandidates else { return }
        precedingATOKCommit = nil
        // Unicode入力モードの場合は状態だけリセットして終了
        // マウスクリック等でOSがMarkedTextを確定した場合、IME側からは消せないため
        if case .unicodeInput = self.inputState {
            self.inputState = .none
            return
        }
        if self.segmentsManager.isEmpty {
            return
        }
        // 入力先が未確定文字列を持ったまま空（文字数 0・選択範囲なし）の状態で確定を求められることがあり、
        // このとき確定しても反映されず文字が消える。確定せず、未確定文字列をそのまま続ける（詳しくは CommitCompositionPolicy）
        // 入力先への問い合わせは同期で重いことがあるため（#395）、クロージャで渡して判定に必要な分だけ行う
        if let client = sender as? IMKTextInput,
           CommitCompositionPolicy.shouldKeepComposition(
            markedRange: { client.markedRange() },
            selectedRange: { client.selectedRange() },
            clientLength: { client.length() }
           ) {
            return
        }
        let text = self.segmentsManager.commitMarkedText(inputState: self.inputState)
        if let client = sender as? IMKTextInput {
            self.insertTextToClient(text, client: client)
        }
        self.inputState = .none
        self.refreshMarkedText()
        self.refreshCandidateWindow()
        self.refreshPredictionWindow()
    }

    // MARK: - setValue: 状態同期のみ
    @MainActor
    override func setValue(_ value: Any!, forTag tag: Int, client sender: Any!) {
        defer {
            super.setValue(value, forTag: tag, client: sender)
        }

        if let value = value as? NSString {
            self.client()?.overrideKeyboard(withKeyboardNamed: Config.KeyboardLayout().value.layoutIdentifier)
            let englishMode = value == "com.apple.inputmethod.Roman"

            if englishMode {
                precedingATOKCommit = nil
                // 英語モードへの切り替え通知（実際の処理はhandleで行う）
                // メニューバーやshortcut経由の切り替えに対応する。
                // composing中でも英数キーMarkedTextを保ったまま英語入力へ移る。
                if self.inputLanguage == .japanese {
                    self.inputLanguage = .english
                    self.segmentsManager.stopJapaneseInput()
                    self.refreshCandidateWindow()
                    self.refreshPredictionWindow()
                }
            } else {
                // 日本語モードへの切り替え
                if self.inputLanguage == .english {
                    self.inputLanguage = .japanese
                    let (clientAction, clientActionCallback) = self.inputState.event(
                        eventCore: .init(modifierFlags: [], characters: nil, charactersIgnoringModifiers: nil, keyCode: 0x00),
                        userAction: .かな,
                        inputLanguage: self.inputLanguage,
                        liveConversionEnabled: false,
                        enableDebugWindow: false,
                        enableSuggestion: false
                    )
                    _ = self.handleClientAction(
                        clientAction,
                        clientActionCallback: clientActionCallback,
                        client: self.client()
                    )
                }
            }
        }
    }

    override func menu() -> NSMenu! {
        self.appMenu
    }

    // swiftlint:disable:next cyclomatic_complexity
    @MainActor override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        defer {
            (NSApplication.shared.delegate as? AppDelegate)?.postponeLearningDataCommit()
        }
        guard let event, let client = sender as? IMKTextInput else {
            return false
        }
        if event.type == .flagsChanged {
            if self.shiftTap.flagsChanged(keyCode: event.keyCode, modifiers: .init(from: event.modifierFlags)),
               self.inputState == .composing, self.segmentsManager.isTypingEnglish {
                self.segmentsManager.endTemporaryEnglish()
                self.refreshMarkedText()
            }
            return false
        }
        // flagsChangedを購読するとIMK既定のクリック時確定が無効になる。
        if event.type == .leftMouseDown {
            guard !self.isDisplayingDebugCandidates else { return false }
            cancelATOKBackspace()
            lastATOKCommit = nil
            precedingATOKCommit = nil
            atokInsertion = nil
            if !self.segmentsManager.isEmpty {
                self.commitComposition(client)
            }
            return false
        }
        guard event.type == .keyDown else {
            return false
        }

        self.shiftTap.keyDown()
        let style = Config.KeyOperationStyle().value
        let keyEvent = event.keyEventCore
        let modifiers = keyEvent.modifierFlags
        let showsDebugCandidates = self.isDisplayingDebugCandidates
        let symbols = showsDebugCandidates ? nil : atokSymbolContext(for: keyEvent, style: style)
        let userAction = UserAction.getUserAction(eventCore: keyEvent, inputLanguage: inputLanguage, keyOperationStyle: style,
                                                  atokSymbols: symbols)
        if showsDebugCandidates {
            if modifiers.contains(.command) { return false }
            let (action, callback) = self.resolveInputAction(keyEvent, userAction: userAction, style: style,
                                                             allowsEnglish: false, enableSuggestion: false)
            switch action {
            case .cancelConversion, .hideCandidateWindow, .enterFirstCandidatePreviewMode:
                guard case .escape = userAction else { return true }
                self.segmentsManager.requestDebugWindowMode(enabled: false)
            default:
                break
            }
            return self.handleKeyAction(action, callback: callback, keyCode: keyEvent.keyCode, client: client)
        }
        let logicalKey = event.charactersIgnoringModifiers?.lowercased()
        let isCommitRecovery = (modifiers == [.control] && event.keyCode == 51)
            || (modifiers == [.control, .shift] && (logicalKey == "y" || (logicalKey == nil && event.keyCode == 16)))
        if !isCommitRecovery { segmentsManager.flushPendingATOKLearning() }
        let nativeATOKEdit = style == .atok && inputLanguage == .japanese && inputState == .none && modifiers.isEmpty
        if let (preceding, range) = precedingATOKCommit, inputState == .none {
            let startsAdjacentComposition: Bool
            switch userAction {
            case .input, .number:
                startsAdjacentComposition = nativeATOKEdit && client.selectedRange() == NSRange(location: NSMaxRange(range), length: 0)
                    && !ATOKReconversion.hasMarkedText(in: client.markedRange())
                    && exactText(client, in: range) == preceding.text
            default:
                startsAdjacentComposition = false
            }
            if !startsAdjacentComposition { precedingATOKCommit = nil }
        }
        if nativeATOKEdit && (event.keyCode == 51 || event.keyCode == 117) {
            trackATOKDeletion(event.keyCode == 51 ? .backward : .forward, in: client)
            lastATOKCommit = nil
            return false
        }
        if nativeATOKEdit && (event.keyCode == 123 || event.keyCode == 124) {
            trackATOKCaretMove(in: client)
        } else {
            if style == .atok, inputLanguage == .japanese, inputState == .none, modifiers.isSubset(of: [.shift]) {
                switch userAction {
                case .input, .space: trackATOKInsertion(in: client)
                default: atokInsertion = nil
                }
            }
            switch userAction {
            case .input where modifiers.isSubset(of: [.shift]), .number where modifiers.isSubset(of: [.shift]):
                finishATOKBackspace(in: client)
            default:
                cancelATOKBackspace()
            }
        }
        if !isCommitRecovery {
            lastATOKCommit = nil
        }
        let allowsEnglish = self.atokEnglishEnabled
        if !allowsEnglish { self.segmentsManager.endTemporaryEnglish() }

        // カスタムプロンプトショートカットのチェック
        if let matchedPrompt = checkCustomPromptShortcut(event: event) {
            let aiBackendEnabled = Config.AIBackendPreference().value != .off
            if aiBackendEnabled && !self.isPromptWindowVisible {
                let selectedRange = client.selectedRange()
                if selectedRange.length > 0 {
                    if self.triggerAiTranslation(initialPrompt: matchedPrompt) {
                        return true
                    }
                }
            }
            // ショートカットがマッチした場合はイベントを消費して他のハンドラに渡さない
            return true
        }

        let eventModifiers = KeyEventCore.ModifierFlag(from: event.modifierFlags)
        let charactersForOptionDirectInput = event.characters(byApplyingModifiers: event.modifierFlags.subtracting(.option))
        if Config.OptionDirectFullWidthInput().value,
           let text = OptionDirectInputResolver.resolve(
            characters: charactersForOptionDirectInput,
            modifierFlags: eventModifiers,
            inputLanguage: inputLanguage,
            inputState: inputState,
            typeBackSlash: Config.TypeBackSlash().value
           ) {
            self.insertTextToClient(text, client: client)
            return true
        }

        if style == .standard, Config.ShiftTemporaryEnglishInput().value,
           let text = ShiftEnglishInputResolver.resolve(
            characters: event.characters,
            modifierFlags: eventModifiers,
            inputLanguage: inputLanguage,
            inputState: inputState
           ) {
            if inputState != .none {
                _ = self.handleClientAction(.commitMarkedText, clientActionCallback: .transition(.none), client: client)
            }
            self.insertTextToClient(text, client: client)
            return true
        }

        // 英数キー（keyCode 102）の処理
        if event.keyCode == 102 {
            let isDoubleTap = checkAndUpdateDoubleTap(keyCode: 102)

            if isDoubleTap {
                let selectedRange = client.selectedRange()
                if selectedRange.length > 0 {
                    if self.triggerAiTranslation(initialPrompt: "english") {
                        return true
                    }
                }
                if !self.segmentsManager.isEmpty {
                    _ = self.handleClientAction(.submitHalfWidthRomanCandidate, clientActionCallback: .transition(.none), client: client)
                    self.switchInputLanguage(.english, client: client)
                    return true
                }
            }
        }

        // かなキー（keyCode 104）の処理（ダブルタップで日本語への翻訳）
        if event.keyCode == 104 {
            let isDoubleTap = checkAndUpdateDoubleTap(keyCode: 104)
            if isDoubleTap {
                let selectedRange = client.selectedRange()
                if selectedRange.length > 0 {
                    if self.triggerAiTranslation(initialPrompt: "japanese") {
                        return true
                    }
                }
            }
        }

        // Check if AI backend is enabled
        let aiBackendEnabled = Config.AIBackendPreference().value != .off

        // Handle suggest action with selected text check (prevent recursive calls)
        if case .suggest = userAction {
            // If AI backend is off, ignore the suggest action
            if !aiBackendEnabled {
                self.segmentsManager.appendDebugMessage("Suggest action ignored: AI backend is off")
                return false
            }

            // Prevent recursive window calls
            if self.isPromptWindowVisible {
                self.segmentsManager.appendDebugMessage("Suggest action ignored: prompt window already visible")
                return true
            }

            let selectedRange = client.selectedRange()
            self.segmentsManager.appendDebugMessage("Suggest action detected. Selected range: \(selectedRange)")
            if selectedRange.length > 0 {
                self.segmentsManager.appendDebugMessage("Selected text found, showing prompt input window")
                // There is selected text, show prompt input window
                return self.handleClientAction(.showPromptInputWindow, clientActionCallback: .fallthrough, client: client)
            } else {
                self.segmentsManager.appendDebugMessage("No selected text, using normal suggest behavior")
            }
        }

        let (action, callback) = self.resolveInputAction(keyEvent, userAction: userAction, style: style,
                                                         allowsEnglish: allowsEnglish, enableSuggestion: aiBackendEnabled)
        return self.handleKeyAction(action, callback: callback, keyCode: keyEvent.keyCode, client: client)
    }

    @MainActor
    private func resolveInputAction(_ keyEvent: KeyEventCore, userAction: UserAction, style: Config.KeyOperationStyle.Value,
                                    allowsEnglish: Bool, enableSuggestion: Bool) -> (ClientAction, ClientActionCallback) {
        self.inputState.event(
            eventCore: keyEvent,
            userAction: userAction,
            inputLanguage: self.inputLanguage,
            liveConversionEnabled: Config.LiveConversion().value,
            enableDebugWindow: self.isDisplayingDebugCandidates || Config.DebugWindow().value,
            enableSuggestion: enableSuggestion,
            keyOperationStyle: style,
            atok: .init(shiftEnglishEnabled: allowsEnglish,
                        typingEnglish: self.segmentsManager.isTypingEnglish,
                        spaceInsertsBlank: Config.EnglishSpaceInsertsBlank().value,
                        hasPredictions: self.segmentsManager.hasATOKPredictions,
                        selectingPrediction: self.segmentsManager.isSelectingPrediction,
                        idleSpace: atokSpaceContext(for: keyEvent, style: style))
        )
    }

    @MainActor
    private func handleKeyAction(_ action: ClientAction, callback: ClientActionCallback, keyCode: UInt16, client: IMKTextInput) -> Bool {
        if case .cancelConversion = action, keyCode == 53, let original = reconversionOriginal {
            segmentsManager.stopComposition()
            inputState = .none
            insertTextToClient(original, client: client)
            refreshCandidateWindow()
            refreshPredictionWindow()
            return true
        }
        return self.handleClientAction(action, clientActionCallback: callback, client: client)
    }

    @MainActor
    private func atokSpaceContext(for event: KeyEventCore, style: Config.KeyOperationStyle.Value) -> ATOKSpaceContext? {
        guard style == .atok, inputLanguage == .japanese, inputState == .none, event.keyCode == 49,
              event.modifierFlags.isSubset(of: [.shift]) else { return nil }
        let width = Config.ATOKSpaceWidth().value
        return .init(width: width,
                     committedBeforeCursor: width == .contextual ? segmentsManager.getCleanLeftSideContext(maxCount: 24) ?? "" : "",
                     learnedFullWidth: width == .learned ? segmentsManager.learnedATOKSymbolWidths[" "] : nil)
    }

    @MainActor
    private func atokSymbolContext(for event: KeyEventCore, style: Config.KeyOperationStyle.Value) -> ATOKSymbolContext? {
        guard style == .atok, inputLanguage == .japanese, !self.segmentsManager.isTypingEnglish,
              event.modifierFlags.isSubset(of: [.option, .shift]),
              let character = event.characters?.first, event.characters?.count == 1,
              character.isASCII || character == "¥" || event.modifierFlags.contains(.option) else { return nil }
        let logical = event.modifierFlags.contains(.option) ? event.charactersIgnoringModifiers?.first : character
        guard let logical, logical == "¥" || (logical.isASCII && !logical.isLetter && !logical.isNumber) else { return nil }
        let punctuation = Config.ATOKPunctuation().value
        let reading = segmentsManager.atokTextBeforeCursor(in: inputState)
        let overrides = Config.ATOKSymbolOverrides().value
        let rule = overrides[String(logical)] ?? .inherit
        let needsCommittedText = reading.isEmpty && (rule == .contextual ||
            (rule == .inherit && punctuation == .contextual && (logical == "," || logical == ".")))
        let width = Config.ATOKSymbolWidth().value
        return .init(width: width, punctuation: punctuation, readingBeforeCursor: reading,
                     committedBeforeCursor: needsCommittedText ? segmentsManager.getCleanLeftSideContext(maxCount: 24) ?? "" : "",
                     learnedWidths: width == .learned || rule == .learned ? segmentsManager.learnedATOKSymbolWidths : [:],
                     overrides: overrides)
    }

    @MainActor
    private func insertInputPieces(_ pieces: [InputPiece], inputStyle: InputStyle) {
        let atok = inputLanguage == .japanese && Config.KeyOperationStyle().value == .atok
        let middleDot = atok && pieces.inputString() == "・"
        segmentsManager.insertAtCursorPosition(pieces: pieces, inputStyle: inputStyle,
                                               atokArrow: atok && Config.ATOKArrowConversion().value, atokDigits: atok,
                                               atokTripleDot: middleDot ? Config.ATOKTripleDot().value : .unchanged)
    }

    private var inputStyle: InputStyle {
        switch Config.InputStyle().value {
        case .default:
            .mapped(id: .defaultRomanToKana)
        case .defaultAZIK:
            .mapped(id: .defaultAZIK)
        case .defaultKanaUS:
            .mapped(id: .defaultKanaUS)
        case .defaultKanaJIS:
            .mapped(id: .defaultKanaJIS)
        case .custom:
            if CustomInputTableStore.exists() {
                .mapped(id: .tableName(CustomInputTableStore.tableName))
            } else {
                .mapped(id: .defaultRomanToKana)
            }
        }
    }

    // この種のコードは複雑にしかならないので、lintを無効にする
    // swiftlint:disable:next cyclomatic_complexity
    @MainActor func handleClientAction(_ clientAction: ClientAction, clientActionCallback: ClientActionCallback, client: IMKTextInput) -> Bool {
        // デバッグ一覧の操作中は、背後の変換候補と学習を操作しない。
        if self.isDisplayingDebugCandidates {
            switch clientAction {
            case .enableDebugWindow, .disableDebugWindow, .selectNextCandidate, .selectPrevCandidate, .selectCandidatePage,
                 .scrollDictionaryComment, .showDictionaryComment, .cancelConversion, .hideCandidateWindow,
                 .enterFirstCandidatePreviewMode:
                break
            default:
                return true
            }
        }
        // return only false
        switch clientAction {
        case .showCandidateWindow:
            self.segmentsManager.requestSetCandidateWindowState(visible: true)
        case .hideCandidateWindow:
            precedingATOKCommit = nil
            self.segmentsManager.rememberCancelledConversion()
            self.segmentsManager.requestSetCandidateWindowState(visible: false)
        case .scrollDictionaryComment(let pages):
            self.candidatesViewController.scrollComment(pages: pages)
            return true
        case .showDictionaryComment(let close):
            self.candidatesViewController.toggleComment(close: close)
        case .undoCommit:
            reopenATOKText(client, showChoices: false)
            return true
        case .reconvert:
            reopenATOKText(client, showChoices: true)
            return true
        case .insertAndLearnATOKSpace(let fullWidth):
            insertTextToClient(fullWidth ? "　" : " ", client: client)
            segmentsManager.learnATOKSpaceWidth(fullWidth: fullWidth)
            return true
        case .editDictionary:
            self.openDictionaryEditor(self)
            return true
        case .moveClause(let direction):
            if self.segmentsManager.moveClause(direction) { self.inputState = .previewing }
        case .moveReadingCursor(let count):
            self.segmentsManager.moveReadingCursor(count)
        case .deleteForward:
            self.segmentsManager.deleteForward()
        case .submitFirstClause:
            guard let candidate = self.segmentsManager.firstClauseToCommit(in: self.inputState) else { return true }
            self.submitCandidate(candidate)
            self.segmentsManager.requestResettingSelection()
        case .commitWithoutLearning:
            atokInsertion = nil
            rememberATOKCommit(client, learn: false)
            let text = self.segmentsManager.commitMarkedText(inputState: self.inputState, learn: false)
            self.insertTextToClient(text, client: client)
        case .appendTemporaryEnglish(let text):
            if self.inputState == .previewing || self.inputState == .selecting {
                let committed = self.segmentsManager.commitMarkedText(inputState: self.inputState)
                self.insertTextToClient(committed, client: client)
            }
            self.segmentsManager.appendTemporaryEnglish(text)
        case .endTemporaryEnglish:
            self.segmentsManager.endTemporaryEnglish()
        case .postConvert(let function, let showChoices):
            self.inputState = self.segmentsManager.postConvert(
                function, from: self.inputState, inputStyle: self.inputStyle, showChoices: showChoices
            )
        case .enterPreviousCandidateMode:
            self.segmentsManager.enterCandidateSelection(from: self.inputState, inputStyle: self.inputStyle, atok: Config.KeyOperationStyle().value == .atok)
            self.segmentsManager.requestSelectingPrevCandidate()
        case .enterFirstCandidatePreviewMode:
            self.segmentsManager.insertCompositionSeparator(inputStyle: self.inputStyle, skipUpdate: false)
            if Config.KeyOperationStyle().value == .atok { self.segmentsManager.beginATOKClauses() }
            self.segmentsManager.requestSetCandidateWindowState(visible: false)
        case .enterCandidateSelectionMode:
            self.segmentsManager.enterCandidateSelection(from: self.inputState, inputStyle: self.inputStyle, atok: Config.KeyOperationStyle().value == .atok)
        case .appendToMarkedText(let string):
            // 英語モードの場合は.directでローマ字変換せずそのまま入力
            let inputStyle: InputStyle = self.inputLanguage == .english ? .direct : self.inputStyle
            self.segmentsManager.insertAtCursorPosition(string, inputStyle: inputStyle)
        case .appendPieceToMarkedText(let pieces):
            // 英語モードの場合は.directでローマ字変換せずそのまま入力
            let inputStyle: InputStyle = self.inputLanguage == .english ? .direct : self.inputStyle
            insertInputPieces(pieces, inputStyle: inputStyle)
        case .insertWithoutMarkedText(let string):
            self.insertTextToClient(string, client: client)
        case .editSegment(let count):
            self.segmentsManager.editSegment(count: count, atok: Config.KeyOperationStyle().value == .atok)
        case .commitMarkedText:
            rememberATOKCommit(client)
            let text = self.segmentsManager.commitMarkedText(inputState: self.inputState, deferATOKLearning: lastATOKCommit != nil)
            self.insertTextToClient(text, client: client)
        case .commitMarkedTextAndAppendToMarkedText(let string):
            let text = self.segmentsManager.commitMarkedText(inputState: self.inputState)
            self.insertTextToClient(text, client: client)
            // 英語モードの場合は.directでローマ字変換せずそのまま入力
            let inputStyle: InputStyle = self.inputLanguage == .english ? .direct : self.inputStyle
            self.segmentsManager.insertAtCursorPosition(string, inputStyle: inputStyle)
        case .commitMarkedTextAndAppendPieceToMarkedText(let pieces):
            let text = self.segmentsManager.commitMarkedText(inputState: self.inputState)
            self.insertTextToClient(text, client: client)
            // 英語モードの場合は.directでローマ字変換せずそのまま入力
            let inputStyle: InputStyle = self.inputLanguage == .english ? .direct : self.inputStyle
            insertInputPieces(pieces, inputStyle: inputStyle)
        case .submitSelectedCandidate:
            self.submitSelectedCandidate()
        case .removeLastMarkedText:
            self.segmentsManager.deleteBackwardFromCursorPosition()
            self.segmentsManager.requestResettingSelection()
        case .cancelConversion:
            precedingATOKCommit = nil
            reconversionOriginal = nil
            self.segmentsManager.cancelConversion()
        case .selectPrevCandidate:
            self.segmentsManager.requestSelectingPrevCandidate()
        case .selectNextCandidate:
            self.segmentsManager.requestSelectingNextCandidate()
        case .selectCandidatePage(let count):
            self.segmentsManager.requestSelectingPage(count)
        case .showCharacterStyleCandidates:
            self.segmentsManager.requestSelectingAdditionalCandidates()
        case .selectNumberCandidate(let num):
            guard self.segmentsManager.requestSelectingNumber(num) else { return true }
            self.submitSelectedCandidate()
        case .submitHiraganaCandidate:
            self.submitCandidate(self.segmentsManager.getModifiedRubyCandidate(inputState: self.inputState) {
                $0.toHiragana()
            })
        case .submitKatakanaCandidate:
            self.submitCandidate(self.segmentsManager.getModifiedRubyCandidate(inputState: self.inputState) {
                $0.toKatakana()
            })
        case .submitHankakuKatakanaCandidate:
            self.submitCandidate(self.segmentsManager.getModifiedRubyCandidate(inputState: self.inputState) {
                $0.toKatakana().applyingTransform(.fullwidthToHalfwidth, reverse: false)!
            })
        case .submitFullWidthRomanCandidate:
            self.submitCandidate(self.segmentsManager.getModifiedRomanCandidate {
                $0.applyingTransform(.fullwidthToHalfwidth, reverse: true)!
            })
        case .submitHalfWidthRomanCandidate:
            self.submitCandidate(self.segmentsManager.getModifiedRomanCandidate {
                $0.applyingTransform(.fullwidthToHalfwidth, reverse: false)!
            })
        case .enableDebugWindow:
            self.segmentsManager.requestDebugWindowMode(enabled: true)
        case .disableDebugWindow:
            self.segmentsManager.requestDebugWindowMode(enabled: false)
        case .stopComposition:
            atokInsertion = nil
            self.segmentsManager.stopComposition()
        case .forgetMemory:
            self.segmentsManager.forgetMemory()
        case .selectInputLanguage(let language):
            self.switchInputLanguage(language, client: client)
        case .commitMarkedTextAndSelectInputLanguage(let language):
            let text = self.segmentsManager.commitMarkedText(inputState: self.inputState)
            self.insertTextToClient(text, client: client)
            self.switchInputLanguage(language, client: client)
        // PredictiveSuggestion
        case .selectPrediction(let last, let commit):
            guard self.segmentsManager.selectPrediction(last: last) else { return true }
            if commit { self.submitSelectedCandidate() }
        case .acceptPredictionCandidate:
            self.acceptPredictionCandidate()
        // ReplaceSuggestion
        case .requestReplaceSuggestion:
            self.requestReplaceSuggestion()
        case .selectNextReplaceSuggestionCandidate:
            self.replaceSuggestionsViewController.selectNextCandidate()
        case .selectPrevReplaceSuggestionCandidate:
            self.replaceSuggestionsViewController.selectPrevCandidate()
        case .submitReplaceSuggestionCandidate:
            self.submitSelectedSuggestionCandidate()
        case .hideReplaceSuggestionWindow:
            self.replaceSuggestionWindow.setIsVisible(false)
            self.replaceSuggestionWindow.orderOut(nil)
        // Selected Text Transform
        case .showPromptInputWindow:
            self.segmentsManager.appendDebugMessage("Executing showPromptInputWindow")
            self.showPromptInputWindow()
        case .transformSelectedText(let selectedText, let prompt):
            self.segmentsManager.appendDebugMessage("Executing transformSelectedText with text: '\(selectedText)' and prompt: '\(prompt)'")
            self.transformSelectedText(selectedText: selectedText, prompt: prompt)
        // Unicode Input (Shift+Ctrl+U)
        case .enterUnicodeInputMode:
            // 状態遷移は clientActionCallback で行われるので、ここでは何もしない
            break
        case .appendToUnicodeInput:
            // markedText の更新は refreshMarkedText で行われる
            break
        case .removeLastUnicodeInput:
            // markedText の更新は refreshMarkedText で行われる
            break
        case .submitUnicodeInput(let codePoint):
            if let scalar = UInt32(codePoint, radix: 16), let unicodeScalar = Unicode.Scalar(scalar) {
                let character = String(Character(unicodeScalar))
                self.insertTextToClient(character, client: client)
            }
        case .cancelUnicodeInput:
            // 状態遷移は clientActionCallback で行われるので、ここでは何もしない
            break
        case .submitSelectedCandidateAndEnterUnicodeInputMode:
            // 選択中の候補を確定
            self.submitSelectedCandidate()
            // 残りのテキストがあればひらがなのまま確定
            if !self.segmentsManager.isEmpty {
                let text = self.segmentsManager.convertTarget
                self.insertTextToClient(text, client: client)
                self.segmentsManager.stopComposition()
            }
        // MARK: 特殊ケース
        case .consume:
            // 何もせず先に進む
            break
        case .fallthrough:
            return false
        }

        switch clientActionCallback {
        case .fallthrough:
            break
        case .transition(let inputState):
            // 遷移した時にreplaceSuggestionWindowをhideする
            if inputState != .replaceSuggestion {
                self.replaceSuggestionWindow.orderOut(nil)
            }
            if inputState == .none {
                self.switchInputLanguage(self.inputLanguage, client: client)
            }
            self.inputState = inputState
        case .basedOnBackspace(let ifIsEmpty, let ifIsNotEmpty), .basedOnSubmitCandidate(let ifIsEmpty, let ifIsNotEmpty):
            self.inputState = self.segmentsManager.isEmpty ? ifIsEmpty : ifIsNotEmpty
        }

        self.refreshMarkedText()
        self.refreshCandidateWindow()
        self.refreshPredictionWindow()
        return true
    }

    @MainActor func switchInputLanguage(_ language: InputLanguage, client: IMKTextInput) {
        self.segmentsManager.endTemporaryEnglish()
        self.inputLanguage = language
        client.overrideKeyboard(withKeyboardNamed: Config.KeyboardLayout().value.layoutIdentifier)
        switch language {
        case .english:
            client.selectMode("dev.yaztak1227.inputmethod.azooKeyMac.Roman")
            self.segmentsManager.stopJapaneseInput()
        case .japanese:
            client.selectMode("dev.yaztak1227.inputmethod.azooKeyMac.Japanese")
        }
    }

    func refreshCandidateWindow() {
        // 省入力候補の表示中は、同じ位置に通常候補と詳細を重ねない。
        if self.inputState == .composing && self.segmentsManager.hasATOKPredictions {
            self.candidatesWindow.orderOut(nil)
            self.candidatesViewController.hide()
            return
        }
        let comments = Config.ShowDictionaryComments().value
            ? (NSApp.delegate as? AppDelegate)?.dictionaryComments ?? DictionaryComments()
            : DictionaryComments()
        let presentations: [CandidatePresentation]
        let index: Int?
        switch self.segmentsManager.getCurrentCandidateWindow(inputState: self.inputState) {
        case .selecting(let candidates, let selection), .composing(let candidates, let selection):
            presentations = self.segmentsManager.makeCandidatePresentations(candidates, comments: comments)
            index = selection
        case .hidden:
            guard self.inputState == .previewing,
                  let preview = self.segmentsManager.previewCandidate,
                  let info = comments.context(for: preview) else {
                self.candidatesWindow.orderOut(nil)
                self.candidatesViewController.hide()
                return
            }
            presentations = [.init(candidate: preview, displayContext: info)]
            index = 0
        }
        var rect: NSRect = .zero
        let offset = self.segmentsManager.focusedClauseOffset
        var anchor = 0
        if offset > 0 {
            let marked = self.client().markedRange()
            if marked.location != NSNotFound, offset < marked.length {
                anchor = marked.location + offset
            }
        }
        self.client().attributes(forCharacterIndex: anchor, lineHeightRectangle: &rect)
        self.candidatesViewController.showCandidateIndex = self.inputState == .selecting && !self.isDisplayingDebugCandidates
        self.candidatesViewController.allowsPageScroll = self.inputState == .selecting
        self.candidatesViewController.updateCandidatePresentations(presentations, selectionIndex: index, cursorLocation: rect.origin)
        #if AZOOKEY_ISOLATED_TESTS
        self.candidatesViewController.view.layoutSubtreeIfNeeded()
        #else
        self.candidatesWindow.orderFront(nil)
        self.candidatesViewController.refreshDetailsPane()
        #endif
    }

    func refreshPredictionWindow() {
        guard self.inputState == .composing, !self.segmentsManager.isTypingEnglish else {
            self.hidePredictionWindow()
            return
        }

        let predictions = self.requestPreferredPredictionCandidates()
        if predictions.isEmpty {
            let now = Date().timeIntervalSince1970
            let elapsed = now - self.lastPredictionUpdateTime
            if Config.KeyOperationStyle().value != .atok, elapsed < 1.0, !self.lastPredictionCandidates.isEmpty {
                self.showCachedPredictionWindow()
                self.schedulePredictionHide(after: max(0, 1.0 - elapsed))
                return
            }
            self.hidePredictionWindow()
            return
        }

        self.predictionHideWorkItem?.cancel()
        let candidates = predictions.map { prediction in
            Candidate(
                text: prediction.displayText,
                value: 0,
                composingCount: .surfaceCount(prediction.displayText.count),
                lastMid: 0,
                data: []
            )
        }

        self.lastPredictionCandidates = candidates.map(\.text)
        self.lastPredictionUpdateTime = Date().timeIntervalSince1970

        var rect: NSRect = .zero
        self.client().attributes(forCharacterIndex: 0, lineHeightRectangle: &rect)
        self.predictionViewController.updateCandidatePresentations(
            candidates.map { .init(candidate: $0) },
            selectionIndex: nil,
            cursorLocation: rect.origin
        )

        if Config.LiveConversion().value {
            self.predictionWindow.orderFront(nil)
            return
        }

        if self.candidatesWindow.isVisible {
            self.positionPredictionWindowRightOfCandidateWindow()
        }
        self.predictionWindow.orderFront(nil)
    }

    private func positionPredictionWindowRightOfCandidateWindow(gap: CGFloat = 8) {
        // アンカーである候補ウィンドウの中心が乗っているスクリーンを基準にする。
        // predictionWindow.screen / candidatesWindow.screen はマルチディスプレイ遷移直後に
        // 古いディスプレイを返すことがあるため、frame の中心点で能動的に判定する。
        let anchorFrame = self.candidatesWindow.frame
        let anchorCenter = CGPoint(x: anchorFrame.midX, y: anchorFrame.midY)
        guard let screen = ScreenLookup.screen(containing: anchorCenter, fallbackWindow: self.candidatesWindow) else {
            return
        }

        let frame = WindowPositioning.frameRightOfAnchor(
            currentFrame: WindowPositioning.Rect(self.predictionWindow.frame),
            anchorFrame: WindowPositioning.Rect(anchorFrame),
            screenRect: WindowPositioning.Rect(screen.visibleFrame),
            gap: Double(gap)
        )
        self.predictionWindow.setFrame(frame.cgRect, display: true)
    }

    private func showCachedPredictionWindow() {
        let candidates = self.lastPredictionCandidates.map { text in
            Candidate(
                text: text,
                value: 0,
                composingCount: .surfaceCount(text.count),
                lastMid: 0,
                data: []
            )
        }
        guard !candidates.isEmpty else {
            return
        }
        var rect: NSRect = .zero
        self.client().attributes(forCharacterIndex: 0, lineHeightRectangle: &rect)
        self.predictionViewController.updateCandidatePresentations(
            candidates.map { .init(candidate: $0) },
            selectionIndex: nil,
            cursorLocation: rect.origin
        )
        self.predictionWindow.orderFront(nil)
    }

    private func schedulePredictionHide(after delay: TimeInterval) {
        self.predictionHideWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }
            let now = Date().timeIntervalSince1970
            if now - self.lastPredictionUpdateTime >= 1.0 {
                self.hidePredictionWindow()
            }
        }
        self.predictionHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func hidePredictionWindow() {
        self.predictionWindow.setIsVisible(false)
        self.predictionWindow.orderOut(nil)
        self.lastPredictionCandidates = []
        self.lastPredictionUpdateTime = 0
        self.predictionHideWorkItem?.cancel()
        self.predictionHideWorkItem = nil
    }

    @MainActor
    private func acceptPredictionCandidate() {
        self.segmentsManager.acceptPredictionCandidate()
    }

    private func requestPreferredPredictionCandidates() -> [SegmentsManager.PredictionCandidate] {
        SegmentsManager.preferredPredictionCandidates(
            typoCorrectionCandidates: self.segmentsManager.requestTypoCorrectionPredictionCandidates(),
            predictionCandidates: self.segmentsManager.requestPredictionCandidates()
        )
    }

    var retryCount = 0
    let maxRetries = 3

    @MainActor func handleSuggestionError(_ error: Error, cursorPosition: CGPoint) {
        let errorMessage = "エラーが発生しました: \(error.localizedDescription)"
        self.segmentsManager.appendDebugMessage(errorMessage)
    }

    func getCursorLocation() -> CGPoint {
        var rect: NSRect = .zero
        self.client()?.attributes(forCharacterIndex: 0, lineHeightRectangle: &rect)
        self.segmentsManager.appendDebugMessage("カーソル位置取得: \(rect.origin)")
        return rect.origin
    }

    @MainActor
    private func rememberATOKCommit(_ client: IMKTextInput, submitting candidate: Candidate? = nil, learn: Bool = true) {
        let preceding = precedingATOKCommit
        precedingATOKCommit = nil
        lastATOKCommit = nil
        editableATOKCommit = nil
        editableATOKPair = nil
        guard inputLanguage == .japanese, Config.KeyOperationStyle().value == .atok,
              let saved = segmentsManager.atokCommit(in: inputState, submitting: candidate, learn: learn) else { return }
        let marked = client.markedRange()
        guard marked.location >= 0, marked.location < NSNotFound - saved.text.utf16.count, marked.length > 0 else { return }
        let range = NSRange(location: marked.location, length: saved.text.utf16.count)
        lastATOKCommit = (saved, range)
        if saved.canAnchorRepairedReading { precedingATOKCommit = (saved, range) }
        if saved.canLearnBackspace {
            editableATOKCommit = ATOKEditableCommit(commits: [saved], text: saved.text, range: range)
            if let (first, firstRange) = preceding, first.canLearnBackspace,
               NSMaxRange(firstRange) == range.location, exactText(client, in: firstRange) == first.text {
                let text = first.text + saved.text
                let joinedRange = NSRange(location: firstRange.location, length: text.utf16.count)
                if joinedRange.length <= ATOKReconversion.limit,
                   segmentsManager.canAttemptRepairedReading(after: [first, saved]) {
                    editableATOKPair = ATOKEditableCommit(commits: [first, saved], text: text, range: joinedRange)
                }
            }
        }
    }

    @MainActor
    private func trackATOKDeletion(_ direction: ATOKBackspaceLearning.Direction, in client: IMKTextInput) {
        let previous = atokDeletion
        let original = editableATOKCommit
        let pair = editableATOKPair
        cancelATOKBackspace()
        guard previous != nil || original != nil || pair != nil,
              Config.Learning().value == .inputAndOutput, segmentsManager.isEmpty,
              !ATOKReconversion.hasMarkedText(in: client.markedRange()) else { return }
        let length = client.length()
        let selection = client.selectedRange()
        let read = { (range: NSRange) in self.exactText(client, in: range) }
        let target: (ATOKEditableCommit, ATOKBackspaceLearning.Edit)
        if let previous {
            target = (previous.source, previous.edit)
        } else {
            guard selection.length == 0 else { return }
            let deletionLocation = direction == .backward ? selection.location - 1 : selection.location
            let source = pair.flatMap { pair in
                let firstEnd = pair.range.location + pair.commits[0].text.utf16.count
                return (pair.range.location..<firstEnd).contains(deletionLocation) ? pair : nil
            } ?? original
            guard let source else { return }
            let range = source.range
            guard (range.location...NSMaxRange(range)).contains(selection.location),
                  let edit = ATOKBackspaceLearning.Edit(text: source.text, location: range.location,
                                                        documentLength: length, read: read) else { return }
            target = (source, edit)
        }
        let (source, edit) = target
        guard edit.matches(documentLength: length, selection: selection, read: read),
              let expected = edit.deleting(direction, selection: selection) else { return }
        atokDeletion = ATOKDeletion(source: source, edit: expected, needsLearning: true)
        atokBackspaceScheduler.schedule(after: 0.5) { [weak self] in
            guard let self else { return }
            self.finishATOKBackspace(in: self.client(), retainEdit: true)
        }
    }

    @MainActor
    private func trackATOKCaretMove(in client: IMKTextInput) {
        guard let deletion = atokDeletion else { return }
        if deletion.edit.matches(documentLength: client.length(), selection: client.selectedRange(),
                                 read: { self.exactText(client, in: $0) }) {
            atokDeletion?.edit = deletion.edit.acceptingCaretMovement()
        } else {
            cancelATOKBackspace()
        }
    }

    @MainActor
    private func trackATOKInsertion(in client: IMKTextInput) {
        guard (editableATOKCommit != nil || atokDeletion != nil), Config.Learning().value == .inputAndOutput,
              !ATOKReconversion.hasMarkedText(in: client.markedRange()) else { return }
        let selection = client.selectedRange()
        let length = client.length()
        let read = { (range: NSRange) in self.exactText(client, in: range) }
        let target: (ATOKEditableCommit, ATOKBackspaceLearning.Edit)
        if let deletion = atokDeletion {
            guard deletion.source.commits.count == 1 else { return }
            target = (deletion.source, deletion.edit)
        } else {
            guard let source = editableATOKCommit else { return }
            let range = source.range
            guard selection.location > range.location,
                  selection.location <= NSMaxRange(range),
                  let edit = ATOKBackspaceLearning.Edit(text: source.text, location: range.location,
                                                        documentLength: length, read: read) else { return }
            target = (source, edit)
        }
        guard target.1.matches(documentLength: length, selection: selection, read: read) else { return }
        atokInsertion = (target.0, target.1, selection)
    }

    @MainActor
    private func cancelATOKBackspace() {
        editableATOKCommit = nil
        editableATOKPair = nil
        guard atokDeletion != nil else { return }
        atokBackspaceScheduler.cancel()
        atokDeletion = nil
    }

    @MainActor
    private func finishATOKBackspace(in client: IMKTextInput?, retainEdit: Bool = false) {
        let deletion = atokDeletion
        if !retainEdit { cancelATOKBackspace() }
        guard let deletion, deletion.needsLearning else { return }
        guard Config.KeyOperationStyle().value == .atok, Config.Learning().value == .inputAndOutput,
              inputState == .none, inputLanguage == .japanese, let client,
              !ATOKReconversion.hasMarkedText(in: client.markedRange()),
              deletion.edit.matches(documentLength: client.length(), selection: client.selectedRange(),
                                    read: { self.exactText(client, in: $0) }) else {
            if retainEdit { cancelATOKBackspace() }
            return
        }
        if retainEdit { atokDeletion?.needsLearning = false }
        let learned: Bool
        if deletion.source.commits.count == 2 {
            learned = segmentsManager.learnRepairedReading(after: deletion.source.commits, keeping: deletion.edit.text)
        } else if let commit = deletion.source.commits.first {
            learned = segmentsManager.learnATOKBackspace(commit, keeping: deletion.edit.text)
        } else {
            learned = false
        }
        if learned {
            (NSApplication.shared.delegate as? AppDelegate)?.scheduleLearningDataCommit()
        }
    }

    /// 要求と異なる範囲しか返せない入力先では、別の文字列を置換しない。
    private func exactText(_ client: IMKTextInput, in range: NSRange) -> String? {
        guard (1...ATOKReconversion.limit).contains(range.length), range.location >= 0,
              range.location < NSNotFound - range.length else { return nil }
        var actual = NSRange(location: NSNotFound, length: 0)
        guard let text = client.string(from: range, actualRange: &actual),
              actual == range, text.utf16.count == range.length else { return nil }
        return text
    }

    private func reconversionRange(_ client: IMKTextInput, selection: NSRange) -> NSRange? {
        if selection.length > 0 { return selection }
        let start = max(0, selection.location - 48)
        let end = min(client.length(), selection.location + 48)
        guard end > start, let context = exactText(client, in: NSRange(location: start, length: end - start)),
              let word = ATOKReconversion.wordRange(in: context, cursor: selection.location - start) else { return nil }
        return NSRange(location: start + word.location, length: word.length)
    }

    @MainActor
    private func reopenATOKText(_ client: IMKTextInput, showChoices: Bool) {
        let saved = lastATOKCommit
        lastATOKCommit = nil
        atokInsertion = nil
        var restored = false
        defer { if !restored { segmentsManager.flushPendingATOKLearning() } }
        guard inputState == .none, segmentsManager.isEmpty,
              !ATOKReconversion.hasMarkedText(in: client.markedRange()) else { return }
        let selection = client.selectedRange()
        guard selection.location >= 0, selection.location < NSNotFound - 48 else { return }
        let range: NSRange
        if let (commit, target) = saved, selection.length == 0, selection.location == NSMaxRange(target),
           ATOKReconversion.canUndo(commit.text, range: target, selection: selection, actual: exactText(client, in: target)) {
            inputState = segmentsManager.restoreATOKCommit(commit, showChoices: showChoices)
            restored = true
            range = target
            reconversionOriginal = showChoices ? commit.text : nil
        } else {
            guard showChoices, let target = reconversionRange(client, selection: selection),
                  let text = exactText(client, in: target), segmentsManager.reconvertATOK(text) else { return }
            inputState = .selecting
            range = target
            reconversionOriginal = text
        }
        refreshMarkedText(replacing: range)
        refreshCandidateWindow()
        refreshPredictionWindow()
    }

    func refreshMarkedText(replacing range: NSRange = NSRange(location: NSNotFound, length: 0)) {
        let highlight = self.mark(
            forStyle: kTSMHiliteSelectedConvertedText,
            at: NSRange(location: NSNotFound, length: 0)
        ) as? [NSAttributedString.Key: Any]
        let underline = self.mark(
            forStyle: kTSMHiliteConvertedText,
            at: NSRange(location: NSNotFound, length: 0)
        ) as? [NSAttributedString.Key: Any]
        let text = NSMutableAttributedString(string: "")
        let currentMarkedText = self.segmentsManager.getCurrentMarkedText(inputState: self.inputState)
        for part in currentMarkedText where !part.content.isEmpty {
            let attributes: [NSAttributedString.Key: Any]? = switch part.focus {
            case .focused: highlight
            case .unfocused: underline
            case .none: [:]
            }
            text.append(
                NSAttributedString(
                    string: part.content,
                    attributes: attributes
                )
            )
        }
        let markedTextIsEmpty = text.length == 0
        // 確定直後など、入力先アプリに未確定文字列が残っていないときに空の setMarkedText を送ると、
        // アプリによっては長さ0の未確定範囲が残り続ける（「メモ」で先頭の文字が消える・意図しない改行が入る原因）。
        // そのため、空の未確定文字列は消すべきものがあるときだけ送る。
        guard self.clientMarkedTextTracker.shouldSendMarkedText(markedTextIsEmpty: markedTextIsEmpty),
              let client = self.client() else {
            return
        }
        client.setMarkedText(
            text,
            selectionRange: currentMarkedText.selectionRange,
            replacementRange: range
        )
        self.clientMarkedTextTracker.didSendMarkedText(markedTextIsEmpty: markedTextIsEmpty)
    }

    /// 入力先アプリに文字列を確定させる。確定するとアプリ側の未確定文字列はなくなる
    @MainActor
    func insertTextToClient(_ text: String, client: IMKTextInput) {
        reconversionOriginal = nil
        let insertion = atokInsertion
        atokInsertion = nil
        client.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        self.clientMarkedTextTracker.didInsertText()
        if let (source, edit, selection) = insertion, let expected = edit.inserting(text, selection: selection) {
            editableATOKCommit = nil
            atokDeletion = ATOKDeletion(source: source, edit: expected, needsLearning: true)
            atokBackspaceScheduler.schedule(after: 0.5) { [weak self] in
                guard let self else { return }
                self.finishATOKBackspace(in: self.client(), retainEdit: true)
            }
        }
    }

    @MainActor
    func submitCandidate(_ candidate: Candidate) {
        if let client = self.client() {
            // インサートを行う前にコンテキストを取得する
            let cleanLeftSideContext = self.segmentsManager.getCleanLeftSideContext(maxCount: 30)
            rememberATOKCommit(client, submitting: candidate)
            self.insertTextToClient(candidate.text, client: client)
            // アプリケーションサポートのディレクトリを準備しておく
            self.segmentsManager.prefixCandidateCommited(candidate, leftSideContext: cleanLeftSideContext ?? "",
                                                         deferATOKLearning: lastATOKCommit != nil)
        }
    }

    @MainActor
    func submitSelectedCandidate() {
        guard !self.isDisplayingDebugCandidates else { return }
        if let candidate = self.segmentsManager.firstClauseToCommit(in: .selecting) {
            self.submitCandidate(candidate)
            self.segmentsManager.requestResettingSelection()
        }
    }
}

extension azooKeyMacInputController: CandidatesViewControllerDelegate {
    func candidateClicked(_ row: Int) {
        Task { @MainActor in
            guard self.inputState == .selecting, !self.isDisplayingDebugCandidates, self.candidatesWindow.isVisible,
                  self.candidatesViewController.page.range.contains(row) else { return }
            self.segmentsManager.requestSelectingRow(row)
            self.submitSelectedCandidate()
            self.inputState = self.segmentsManager.isEmpty ? .none : .previewing
            self.refreshMarkedText()
            self.refreshCandidateWindow()
            self.refreshPredictionWindow()
        }
    }

    func candidatePageRequested(_ delta: Int) {
        Task { @MainActor in
            guard self.inputState == .selecting, self.candidatesWindow.isVisible else { return }
            self.segmentsManager.requestSelectingPage(delta)
            self.refreshMarkedText()
            self.refreshCandidateWindow()
        }
    }

    func candidateSubmitted() {
        Task { @MainActor in
            guard !self.isDisplayingDebugCandidates else { return }
            self.submitSelectedCandidate()
            self.inputState = self.segmentsManager.isEmpty ? .none : .previewing
            self.refreshMarkedText()
            self.refreshCandidateWindow()
            self.refreshPredictionWindow()
        }
    }

    func candidateSelectionChanged(_ row: Int) {
        Task { @MainActor in
            self.segmentsManager.requestSelectingRow(row)
            self.inputState = .selecting
            self.refreshMarkedText()
            self.refreshCandidateWindow()
        }
    }
}

extension azooKeyMacInputController: SegmentManagerDelegate {
    func getLeftSideContext(maxCount: Int) -> String? {
        let endIndex = self.contextRange().location
        guard endIndex >= 0, endIndex < NSNotFound else { return nil }
        let leftRange = NSRange(location: max(endIndex - maxCount, 0), length: min(endIndex, maxCount))
        var actual = NSRange()
        // 同じ行の文字のみコンテキストに含める
        let leftSideContext = self.client().string(from: leftRange, actualRange: &actual)
        return leftSideContext
    }

    func getRightSideContext(maxCount: Int) -> String? {
        let range = self.contextRange()
        let startIndex = range.location + range.length
        let documentLength = self.client().length()
        guard startIndex < documentLength else {
            return nil
        }
        let rightRange = NSRange(location: startIndex, length: min(documentLength - startIndex, maxCount))
        var actual = NSRange()
        let rightSideContext = self.client().string(from: rightRange, actualRange: &actual)
        return rightSideContext
    }

    private func contextRange() -> NSRange {
        let markedRange = self.client().markedRange()
        if markedRange.location != NSNotFound {
            return markedRange
        }
        let selectedRange = self.client().selectedRange()
        if selectedRange.location != NSNotFound {
            return selectedRange
        }
        return NSRange(location: 0, length: 0)
    }
}

extension azooKeyMacInputController: ReplaceSuggestionsViewControllerDelegate {
    @MainActor func replaceSuggestionSelectionChanged(_ row: Int) {
        self.segmentsManager.requestSelectingSuggestionRow(row)
    }

    func replaceSuggestionSubmitted() {
        Task { @MainActor in
            self.submitSelectedSuggestionCandidate()
        }
    }
}

// Suggest Candidate
extension azooKeyMacInputController {
    // MARK: - Replace Suggestion Request Handling
    @MainActor func requestReplaceSuggestion() {
        self.segmentsManager.appendDebugMessage("requestReplaceSuggestion: 開始")

        // リクエスト開始時に前回の候補をクリアし、ウィンドウを非表示にする
        self.segmentsManager.setReplaceSuggestions([])
        self.replaceSuggestionWindow.setIsVisible(false)
        self.replaceSuggestionWindow.orderOut(nil)

        // Get selected backend preference
        let preference = Config.AIBackendPreference().value

        // If backend is off, do nothing
        if preference == .off {
            self.segmentsManager.appendDebugMessage("AI backend is off, skipping suggestion")
            return
        }

        let composingText = self.segmentsManager.convertTarget
        guard !composingText.isEmpty else {
            return
        }

        // プロンプトを取得
        let leftContext = self.getLeftSideContext(maxCount: 100) ?? ""
        let rightContext = self.getRightSideContext(maxCount: 100) ?? ""
        let prompt = [
            leftContext.isEmpty ? nil : "Text before: ...\(leftContext)",
            rightContext.isEmpty ? nil : "Text after: \(rightContext)..."
        ].compactMap(\.self).joined(separator: "\n")
        let requestPrompt = Config.IncludeContextInAITransform().value ? prompt : ""

        self.segmentsManager.appendDebugMessage("プロンプト取得成功: \(prompt) << \(composingText)")

        let apiKey = Config.OpenAiApiKey().value
        let modelName = Config.OpenAiModelName().value
        let request = OpenAIRequest(
            prompt: requestPrompt,
            target: composingText,
            modelName: modelName.isEmpty ? Config.OpenAiModelName.default : modelName,
            reasoningEffort: Config.OpenAiReasoningEffort().value
        )
        self.segmentsManager.appendDebugMessage("APIリクエスト準備完了: prompt=\(prompt), target=\(composingText), modelName=\(modelName)")

        // Get selected backend
        let backend: AIBackend
        switch preference {
        case .off:
            // Already checked above, but defensive programming
            self.segmentsManager.appendDebugMessage("Unexpected .off state in backend selection")
            return
        case .foundationModels:
            backend = .foundationModels
        case .openAI:
            backend = .openAI
        }
        self.segmentsManager.appendDebugMessage("Using backend: \(backend.rawValue)")

        // 非同期タスクでリクエストを送信
        Task {
            do {
                self.segmentsManager.appendDebugMessage("APIリクエスト送信中...")
                let predictions = try await AIClient.sendRequest(
                    request,
                    backend: backend,
                    apiKey: apiKey,
                    apiEndpoint: Config.OpenAiApiEndpoint().value.isEmpty ? Config.OpenAiApiEndpoint.default : Config.OpenAiApiEndpoint().value,
                    logger: { [weak self] message in
                        self?.segmentsManager.appendDebugMessage(message)
                    }
                )
                self.segmentsManager.appendDebugMessage("APIレスポンス受信成功: \(predictions)")

                // String配列からCandidate配列に変換
                let candidates = predictions.map { text in
                    Candidate(
                        text: text,
                        value: PValue(0),
                        composingCount: .surfaceCount(composingText.count),
                        lastMid: 0,
                        data: [],
                        actions: [],
                        inputable: true
                    )
                }

                self.segmentsManager.appendDebugMessage("候補変換成功: \(candidates.map { $0.text })")

                // 候補をウィンドウに更新
                await MainActor.run {
                    self.segmentsManager.appendDebugMessage("候補ウィンドウ更新中...")
                    guard self.inputState == .replaceSuggestion,
                          self.segmentsManager.convertTarget == composingText else {
                        return
                    }
                    if !candidates.isEmpty {
                        self.segmentsManager.setReplaceSuggestions(candidates)
                        self.replaceSuggestionsViewController.updateCandidatePresentations(
                            candidates.map { .init(candidate: $0) },
                            selectionIndex: 0,
                            cursorLocation: getCursorLocation()
                        )
                        self.replaceSuggestionWindow.setIsVisible(true)
                        self.replaceSuggestionWindow.makeKeyAndOrderFront(nil)
                        self.segmentsManager.appendDebugMessage("候補ウィンドウ更新完了")
                    }
                }
            } catch {
                let errorMessage = "APIリクエストエラー: \(error.localizedDescription)"
                self.segmentsManager.appendDebugMessage(errorMessage)

                // ユーザーに通知
                await MainActor.run {
                    let alert = NSAlert()
                    alert.messageText = "変換に失敗しました"
                    alert.informativeText = error.localizedDescription
                    alert.alertStyle = .warning
                    alert.addButton(withTitle: "OK")
                    alert.runModal()
                }
            }
        }
        self.segmentsManager.appendDebugMessage("requestReplaceSuggestion: 終了")
    }

    // MARK: - Window Management
    @MainActor func hideReplaceSuggestionCandidateView() {
        self.replaceSuggestionWindow.setIsVisible(false)
        self.replaceSuggestionWindow.orderOut(nil)
    }

    @MainActor func submitSelectedSuggestionCandidate() {
        if let candidate = self.replaceSuggestionsViewController.getSelectedCandidate() {
            if let client = self.client() {
                self.insertTextToClient(candidate.text, client: client)
                self.replaceSuggestionWindow.setIsVisible(false)
                self.replaceSuggestionWindow.orderOut(nil)
                self.segmentsManager.stopComposition()
                self.inputState = .none
                self.refreshMarkedText()
                self.refreshCandidateWindow()
                self.refreshPredictionWindow()
            }
        }
    }

    // MARK: - Helper Methods
    private func retrySuggestionRequestIfNeeded(cursorPosition: CGPoint) {
        if retryCount < maxRetries {
            retryCount += 1
            self.segmentsManager.appendDebugMessage("再試行中... (\(retryCount)回目)")

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.requestReplaceSuggestion()
            }
        } else {
            self.segmentsManager.appendDebugMessage("再試行上限に達しました。")
            retryCount = 0
        }
    }

}
