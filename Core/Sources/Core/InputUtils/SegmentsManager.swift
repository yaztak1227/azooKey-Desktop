import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

public final class SegmentsManager {
    private static let textReplacer = TextReplacer.withDefaultEmojiDictionary()
    @MainActor private static var importedWordKeys: [URL: (modified: Date?, size: Int?, keys: Set<ImportedWord.Key>)] = [:]

    public init(
        kanaKanjiConverter: KanaKanjiConverter,
        applicationDirectoryURL: URL,
        containerURL: URL?,
        context: Context = Context()
    ) {
        self.kanaKanjiConverter = kanaKanjiConverter
        self.conversionSessionID = kanaKanjiConverter.createSession()
        self.applicationDirectoryURL = applicationDirectoryURL
        self.containerURL = containerURL
        self.context = context
    }

    /// テストなどの設定注入のための型。外部には設定を露出させない。
    public struct Context {
        public init() {}
        public init(useZenzai: Bool, resourcesDirectoryURL: URL? = nil) {
            self.useZenzai = useZenzai
            self.resourcesDirectoryURL = resourcesDirectoryURL
        }

        var useZenzai: Bool = true
        var atokPredictionEnabled: Bool?
        var resourcesDirectoryURL: URL?
    }

    public weak var delegate: (any SegmentManagerDelegate)?
    private let kanaKanjiConverter: KanaKanjiConverter
    private let conversionSessionID: KanaKanjiConverter.ConversionSessionID

    deinit {
        self.typoPreparation?.cancel()
        self.kanaKanjiConverter.removeSession(self.conversionSessionID)
    }

    /// 辞書・モデルは共有し、変換中の状態は入力セッションごとに分離する。
    @MainActor
    private func withConverter<Result>(_ operation: (KanaKanjiConverter) -> Result) -> Result {
        do {
            return try self.kanaKanjiConverter.withSession(self.conversionSessionID) {
                operation(self.kanaKanjiConverter)
            }
        } catch {
            // このセッションを破棄するのは自分自身のdeinitだけ。
            preconditionFailure("SegmentsManager lost its conversion session: \(error)")
        }
    }
    private let applicationDirectoryURL: URL
    private let containerURL: URL?
    private let context: Context
    private let phraseSourceID = UUID().uuidString
    @MainActor private lazy var phraseConnectionLearning = PhraseConnectionLearning(directory: self.azooKeyMemoryDir)
    @MainActor private lazy var repairedReadingLearning = RepairedReadingLearning(directory: self.azooKeyMemoryDir)
    @MainActor private lazy var recentConversionLearning = RecentConversionLearning(directory: self.azooKeyMemoryDir)
    private var pendingRecentConversion: (reading: String, surface: String)?
    private var cancelledWholeReading: (reading: String, at: Date, generation: Int)?
    private var atokCommitSequence = 0
    private var lastRepairedCommitID: UUID?
    private var lastAutoLearnedCommit: (sequence: Int, entry: AutoLearnedUserDictionary.Entry)?
    private static let repairedReadingWindow: TimeInterval = 30

    private var phraseLearningEnabled: Bool {
        Config.LearnPhraseConnections().value && Config.Learning().value == .inputAndOutput
    }

    private var phraseCandidateEnabled: Bool {
        Config.LearnPhraseConnections().value && Config.Learning().value != .nothing
    }

    @MainActor private func recordRecentConversion(reading: String, candidate: Candidate, committedText: String,
                                                   deferATOKLearning: Bool) {
        guard Config.Learning().value == .inputAndOutput,
              (Config.KeyOperationStyle().value != .atok || Config.ATOKPreferLearnedSpelling().value),
              !isTypingEnglish, !isPostConverting, !isSelectingPrediction,
              clauses?.isReconversion != true, !didExperienceSegmentEdition,
              candidate.isLearningTarget, candidate.text == committedText,
              ATOKClauses.isAligned(candidate, with: reading) else { return }
        if deferATOKLearning, Config.KeyOperationStyle().value == .atok {
            pendingRecentConversion = (reading, committedText)
        } else {
            _ = recentConversionLearning.record(reading: reading, surface: committedText)
        }
    }

    @MainActor private func beginPhraseConnectionEdit(explicitBoundaryEdit: Bool = false) {
        guard phraseLearningEnabled, !isTypingEnglish, !isPostConverting, !isSelectingPrediction,
              atokReopened == nil else { return }
        phraseConnectionLearning.beginEditedConversion(reading: convertTarget, sourceID: phraseSourceID,
                                                       explicitBoundaryEdit: explicitBoundaryEdit)
    }

    /// A candidate must represent exactly the reading that was committed. This also
    /// excludes transformed text, suggestions, reconversion, and name-like entries.
    @MainActor private func recordPhrasePart(reading: String, candidate: Candidate, learn: Bool = true) {
        guard phraseConnectionLearning.hasPending(sourceID: phraseSourceID) else { return }
        guard learn, phraseLearningEnabled, candidate.isLearningTarget,
              ATOKClauses.isAligned(candidate, with: reading),
              !ATOKCorrectionLearning.isNameLike(candidate) else {
            phraseConnectionLearning.reset(sourceID: phraseSourceID)
            return
        }
        phraseConnectionLearning.confirm(reading: reading, surface: candidate.text,
                                         sourceID: phraseSourceID, learningEnabled: true)
        if let completed = phraseConnectionLearning.takeCompletedExplicitEntry(),
           !isKnownDictionaryWord(reading: completed.reading, surface: completed.surface) {
            do {
                if try AutoLearnedUserDictionary.record(completed, in: azooKeyMemoryDir) {
                    lastAutoLearnedCommit = (atokCommitSequence,
                                             .init(reading: completed.reading, surface: completed.surface))
                }
            } catch {
                appendDebugMessage("文節からの自動辞書登録に失敗しました")
            }
        }
    }

    @MainActor private func isKnownDictionaryWord(reading: String, surface: String) -> Bool {
        let key = reading.toKatakana()
        if dictionaryClauses(reading).contains(where: {
            $0.text == surface && $0.data.count == 1 && $0.data[0].word == surface
                && $0.data[0].ruby.toKatakana() == key
        }) { return true }
        let manual = Config.UserDictionary().value.items + Config.SystemUserDictionary().value.items
        if manual.contains(where: { $0.reading.toKatakana() == key && $0.word == surface }) { return true }
        let directory = azooKeyMemoryDir.standardizedFileURL
        let file = CompiledUserDictionaryStore.directoryURL(memoryDirectoryURL: directory)
            .appendingPathComponent("imported.json")
        let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let keys: Set<ImportedWord.Key>
        if let cached = Self.importedWordKeys[directory],
           cached.modified == values?.contentModificationDate,
           cached.size == values?.fileSize {
            keys = cached.keys
        } else if let imported = try? CompiledUserDictionaryStore.imported(memoryDirectoryURL: directory) {
            keys = Set((imported.files + imported.kotonoha).map(\.key))
            Self.importedWordKeys[directory] = (values?.contentModificationDate, values?.fileSize, keys)
        } else {
            return false
        }
        return keys.contains(.init(reading: key, word: surface))
    }

    @MainActor private func recordPhraseParts(_ parts: [ATOKClauses.Part], committedText: String, learn: Bool = true) {
        guard phraseConnectionLearning.hasPending(sourceID: phraseSourceID) else { return }
        guard !parts.isEmpty, parts.map(\.choice.text).joined() == committedText else {
            phraseConnectionLearning.reset(sourceID: phraseSourceID)
            return
        }
        for part in parts {
            recordPhrasePart(reading: part.reading, candidate: part.choice, learn: learn)
        }
    }

    private var composingText: ComposingText = ComposingText()
    private var conversionStartComposingText: ComposingText?
    private var clauses: ATOKClauses?
    private var atokReopened: (text: String, context: ATOKCorrectionLearning.Context?)?
    private var atokReadingBeforeCorrection: String?
    private var pendingATOKLearning: (Candidate, [ATOKLearningAction])?
    private var lastATOKFormEdit: (UUID, ATOKCorrectionLearning.Rule)?

    private enum ATOKLearningAction {
        case spelling(ATOKBackspaceLearning.Entry)
        case rule(ATOKCorrectionLearning.Rule)
        case widths([String: Bool])
        case clearDifferent(Candidate)
    }
    private var temporaryEnglishStart: Int?
    public var isTypingEnglish: Bool { self.temporaryEnglishStart != nil }

    private struct PostConversion {
        let function: UserAction.Function
        let choices: [Candidate]
        let kanaSuffix: Int
        let caseOnly: Bool
        let symbolWidths: [String: Bool]
    }
    private var postConversion: PostConversion?
    public var isPostConverting: Bool { self.postConversion != nil }

    private var lastInputStyle: InputStyle = .direct

    private var liveConversionEnabled: Bool {
        Config.LiveConversion().value
    }
    private var zenzaiPersonalizationLevel: Config.ZenzaiPersonalizationLevel.Value {
        Config.ZenzaiPersonalizationLevel().value
    }
    private var rawCandidates: ConversionResult? {
        didSet {
            self.restrictedRawCandidates = self.rawCandidates.map(self.restrictToFocusedReading)
            self.clauses = nil
            self.liveSelectionCandidates = nil
            self.predictionChoices = nil
            self.atokPredictions = []
            self.manuallySelectedCandidate = false
            self.selectionIndex = nil
            self.preferredPageRow = nil
        }
    }
    private var restrictedRawCandidates: [Candidate]?
    private var predictionChoices: [Candidate]?
    private var atokPredictions: [Candidate] = []
    public var isSelectingPrediction: Bool { self.predictionChoices != nil }
    public var hasATOKPredictions: Bool {
        !atokPredictions.isEmpty && !isSelectingPrediction && !isTypingEnglish && composingText.isAtEndIndex
            && backspaceAdjustedPredictionCandidate == nil && (shouldShowCandidateWindow || liveDisplayedCandidate != nil)
    }
    private var liveSelectionCandidates: [Candidate]?

    private var liveDisplayedCandidate: Candidate? {
        guard self.composingText.isAtEndIndex, self.lastOperation != .delete, self.liveConversionEnabled, self.composingText.convertTarget.count > 1 else {
            return nil
        }
        return self.liveSelectionCandidates?.first ?? self.rawCandidates?.mainResults.first
    }

    private var selectionIndex: Int?
    /// Row requested before landing on a short final page.
    private var preferredPageRow: Int?
    private var manuallySelectedCandidate = false
    private var originalSegmentChoice: (reading: String, length: Int, candidate: Candidate)?
    private var didExperienceSegmentEdition = false {
        didSet { if !didExperienceSegmentEdition { originalSegmentChoice = nil } }
    }
    private var lastOperation: Operation = .other
    private var shouldShowCandidateWindow = false

    private var isShowingAdditionalCandidates = false
    private var additionalCandidates: [CandidatePresentation] = []

    public private(set) var shouldShowDebugCandidateWindow: Bool = false
    private var debugCandidates: [Candidate] = []
    private var debugSelectionIndex = 0
    private var debugPreferredPageRow: Int?

    private var replaceSuggestions: [Candidate] = []
    private var suggestSelectionIndex: Int?
    private var backspaceAdjustedPredictionCandidate: PredictionCandidate?
    private var backspaceTypoCorrectionLock: BackspaceTypoCorrectionLock?
    private var typoPreparation: Task<Void, Never>?
    private var typoCompositionID = UUID()
    private var preparedTypoCorrection: PreparedTypoCorrection?

    private struct PreparedTypoCorrection {
        var input: [ComposingText.InputElement]
        var inputStyle: InputStyle
        var leftSideContext: String
        var correctedReading: String
    }

    public struct PredictionCandidate: Sendable, Equatable {
        public var displayText: String
        public var appendText: String
        public var deleteCount: Int = 0
    }

    struct BackspaceTypoCorrectionLock: Sendable {
        var displayText: String
        var targetReading: String
    }

    public func firstClauseToCommit(in state: InputState) -> Candidate? {
        if let clauses {
            return clauses.joined(selected: selectedCandidate, throughFocus: true, inputCount: composingText.input.count)
        }
        if state == .selecting || self.isPostConverting { return self.selectedCandidate }
        guard state == .previewing, let preview = self.previewCandidate else { return nil }
        return self.rawCandidates?.firstClauseResults.first {
            !$0.text.isEmpty && preview.text.hasPrefix($0.text) && preview.data.starts(with: $0.data)
        } ?? preview
    }

    public var previewCandidate: Candidate? {
        if let clauses { return self.selectedCandidate ?? clauses.current.choice }
        if self.isPostConverting { return self.selectedCandidate }
        guard let candidate = self.rawCandidates?.mainResults.first,
              self.composingText.isWholeComposingText(composingCount: candidate.composingCount) else { return nil }
        return candidate
    }

    public func makeCandidatePresentations(_ candidates: [Candidate], comments: DictionaryComments = .init()) -> [CandidatePresentation] {
        if shouldShowDebugCandidateWindow {
            return candidates.map { CandidatePresentation(candidate: $0) }
        }
        let additionalPresentations = self.additionalCandidatePresentationsForSelectionIndex
        return candidates.indices.map { index in
            if index < additionalPresentations.count {
                return .init(candidate: candidates[index], displayContext: additionalPresentations[index].displayContext)
            }
            return .init(candidate: candidates[index], displayContext: comments.context(for: candidates[index]) ?? .init())
        }
    }

    private lazy var zenzaiPersonalizationMode: ConvertRequestOptions.ZenzaiMode.PersonalizationMode? = self.getZenzaiPersonalizationMode()

    private func getZenzaiPersonalizationMode() -> ConvertRequestOptions.ZenzaiMode.PersonalizationMode? {
        let alpha = self.zenzaiPersonalizationLevel.alpha
        // オフなので。
        if alpha == 0 {
            return nil
        }
        guard let containerURL else {
            self.appendDebugMessage("❌ Failed to get container URL.")
            return nil
        }

        let base = self.resourcesDirectoryURL.appendingPathComponent("lm", isDirectory: false).path
        let personal = containerURL.appendingPathComponent("Library/Application Support/p13n_v1").path + "/lm"
        // check personal lm existence
        guard [
            FileManager.default.fileExists(atPath: personal + "_c_abc.marisa"),
            FileManager.default.fileExists(atPath: personal + "_r_xbx.marisa"),
            FileManager.default.fileExists(atPath: personal + "_u_abx.marisa"),
            FileManager.default.fileExists(atPath: personal + "_u_xbc.marisa")
        ].allSatisfy(\.self) else {
            self.appendDebugMessage("❌ Seems like there is missing marisa file for prefix \(personal)")
            return nil
        }

        return .init(baseNgramLanguageModel: base, personalNgramLanguageModel: personal, alpha: alpha)
    }

    private enum Operation: Sendable {
        case insert
        case delete
        case editSegment
        case other
    }

    private enum ContextLength {
        static let conversion = 30
    }

    public func appendDebugMessage(_ string: String) {
        if shouldShowDebugCandidateWindow, !debugCandidates.isEmpty {
            debugSelectionIndex = min(debugSelectionIndex + 1, 99)
        }
        self.debugCandidates.insert(
            Candidate(
                text: string.replacingOccurrences(of: "\n", with: "\\n"),
                value: 0,
                composingCount: .surfaceCount(0),
                lastMid: 0,
                data: []
            ),
            at: 0
        )
        while self.debugCandidates.count > 100 {
            self.debugCandidates.removeLast()
        }
    }

    private func zenzaiMode(
        leftSideContext: String?,
        rightSideContext: String?,
        requestRichCandidates: Bool
    ) -> ConvertRequestOptions.ZenzaiMode {
        if !self.context.useZenzai {
            return .off
        }
        return .on(
            weight: self.resourcesDirectoryURL.appendingPathComponent("ggml-model-Q5_K_M.gguf", isDirectory: false),
            inferenceLimit: Config.ZenzaiInferenceLimit().value,
            requestRichCandidates: requestRichCandidates,
            personalizationMode: self.zenzaiPersonalizationMode,
            versionDependentMode: .v3(
                .init(
                    profile: Config.ZenzaiProfile().value,
                    leftSideContext: leftSideContext,
                    rightSideContext: rightSideContext,
                    enableAlignmentSeparator: true,
                    )
            )
        )
    }

    private var resourcesDirectoryURL: URL {
        if let resourcesDirectoryURL = self.context.resourcesDirectoryURL {
            return resourcesDirectoryURL
        }
        if let resourceURL = Bundle.main.resourceURL {
            return resourceURL
        }
        return Bundle.main.bundleURL.appendingPathComponent("Contents/Resources", isDirectory: true)
    }

    private var metadata: ConvertRequestOptions.Metadata {
        if let tag = PackageMetadata.gitTag {
            .init(versionString: "azooKey on macOS (\(tag))")
        } else if let commit = PackageMetadata.gitCommit {
            .init(versionString: "azooKey on macOS (\(commit.prefix(7)))")
        } else {
            .init(versionString: "azooKey on macOS (unknown version)")
        }
    }

    private func options(
        leftSideContext: String?,
        rightSideContext: String?,
        requestRichCandidates: Bool,
        requireJapanesePrediction: ConvertRequestOptions.PredictionMode,
        requireEnglishPrediction: ConvertRequestOptions.PredictionMode
    ) -> ConvertRequestOptions {
        .init(
            requireJapanesePrediction: requireJapanesePrediction,
            requireEnglishPrediction: requireEnglishPrediction,
            keyboardLanguage: .ja_JP,
            englishCandidateInRoman2KanaInput: false,
            fullWidthRomanCandidate: true,
            learningType: Config.Learning().value.learningType,
            memoryDirectoryURL: self.azooKeyMemoryDir,
            sharedContainerURL: CompiledUserDictionaryStore.directoryURL(memoryDirectoryURL: self.azooKeyMemoryDir),
            textReplacer: Self.textReplacer,
            specialCandidateProviders: KanaKanjiConverter.defaultSpecialCandidateProviders,
            zenzaiMode: self.zenzaiMode(
                leftSideContext: leftSideContext,
                rightSideContext: rightSideContext,
                requestRichCandidates: requestRichCandidates
            ),
            experimentalZenzaiPredictiveInput: true,
            typoCorrectionMode: .automatic,
            metadata: self.metadata
        )
    }

    public var azooKeyMemoryDir: URL {
        self.applicationDirectoryURL
    }

    private var typoCorrectionWeightURL: URL {
        DebugTypoCorrectionWeights.weightURL(
            azooKeyApplicationSupportDirectoryURL: self.applicationDirectoryURL.deletingLastPathComponent()
        )
    }

    @MainActor
    public func activate() {
        self.zenzaiPersonalizationMode = self.getZenzaiPersonalizationMode()
    }

    @MainActor
    public func reloadUserDictionary() {
        self.withConverter { converter in
            converter.updateUserDictionaryURL(
                CompiledUserDictionaryStore.directoryURL(memoryDirectoryURL: self.azooKeyMemoryDir),
                forceReload: true
            )
        }
    }

    @MainActor
    public func resetLearningData() {
        pendingATOKLearning = nil
        pendingRecentConversion = nil
        lastATOKFormEdit = nil
        cancelledWholeReading = nil
        lastRepairedCommitID = nil
        lastAutoLearnedCommit = nil
        atokCommitSequence += 1
        phraseConnectionLearning.reset(sourceID: phraseSourceID)
        do {
            try AutoLearnedUserDictionary.reset(in: azooKeyMemoryDir)
        } catch {
            appendDebugMessage("自動登録した単語をリセットできませんでした")
        }
        do {
            try ATOKBackspaceLearning.resetPreferences(in: self.azooKeyMemoryDir)
        } catch {
            self.appendDebugMessage("確定後の削除による優先候補をリセットできませんでした")
        }
        self.withConverter { $0.resetMemory() }
    }

    @MainActor
    public func deactivate(flushLearningData: Bool = true) {
        flushPendingATOKLearning()
        phraseConnectionLearning.reset(sourceID: phraseSourceID)
        cancelledWholeReading = nil
        atokCommitSequence += 1
        // 入力セッションはウィンドウを切り替えても存続するため、未確定入力を保持する。
        if flushLearningData {
            self.withConverter { $0.commitUpdateLearningData() }
        }
    }

    @MainActor
    /// この入力を打ち切る
    public func stopComposition() {
        atokReopened = nil
        atokReadingBeforeCorrection = nil
        self.temporaryEnglishStart = nil
        self.postConversion = nil
        self.cancelTypoPreparation()
        self.typoCompositionID = UUID()
        self.composingText.stopComposition()
        self.conversionStartComposingText = nil
        self.withConverter { $0.stopComposition() }
        self.rawCandidates = nil
        self.didExperienceSegmentEdition = false
        self.lastOperation = .other
        self.shouldShowCandidateWindow = false
        self.selectionIndex = nil
        self.resetAdditionalCandidates()
        self.backspaceAdjustedPredictionCandidate = nil
        self.backspaceTypoCorrectionLock = nil
        self.lastInputStyle = .direct
    }

    @MainActor
    /// 日本語入力自体をやめる
    public func stopJapaneseInput() {
        phraseConnectionLearning.reset(sourceID: phraseSourceID)
        self.temporaryEnglishStart = nil
        self.postConversion = nil
        self.cancelTypoPreparation()
        self.typoCompositionID = UUID()
        self.rawCandidates = nil
        self.conversionStartComposingText = nil
        self.didExperienceSegmentEdition = false
        self.lastOperation = .other
        self.withConverter { $0.commitUpdateLearningData() }
        self.shouldShowCandidateWindow = false
        self.selectionIndex = nil
        self.resetAdditionalCandidates()
        self.backspaceAdjustedPredictionCandidate = nil
        self.backspaceTypoCorrectionLock = nil
        self.lastInputStyle = .direct
    }

    /// 英字も未確定のまま保持し、直前の日本語や英字の大小を変えない。
    @MainActor
    public func appendTemporaryEnglish(_ text: String) {
        if self.temporaryEnglishStart == nil {
            self.cancelTypoPreparation()
            self.temporaryEnglishStart = self.composingText.convertTargetCursorPosition
            self.conversionStartComposingText = nil
            self.rawCandidates = nil
            self.requestResettingSelection()
            self.backspaceAdjustedPredictionCandidate = nil
            self.backspaceTypoCorrectionLock = nil
            self.shouldShowCandidateWindow = false
        }
        let widths = atokAlphanumericWidths()
        self.composingText.insertAtCursorPosition(text.map { character in
            let intention: Character
            switch ATOKAlphanumeric.kind(of: character) {
            case .letter: intention = ATOKAlphanumeric.render(character, fullWidth: widths.letters)
            case .digit: intention = ATOKAlphanumeric.render(character, fullWidth: widths.digits)
            case nil: intention = character
            }
            let piece: InputPiece = intention == character ? .character(character)
                : .key(intention: intention, input: character, modifiers: [])
            return .init(piece: piece, inputStyle: .direct)
        })
        self.lastOperation = .insert
    }

    public func endTemporaryEnglish() {
        self.temporaryEnglishStart = nil
    }

    /// 元のキー列を維持し、文字種の切替や大小変換は表示する候補だけを変更する。
    @MainActor
    public func postConvert(_ function: UserAction.Function, from state: InputState,
                            inputStyle: InputStyle, showChoices: Bool = false) -> InputState {
        guard !self.isEmpty else { return .none }
        let previous = self.postConversion
        let focused = state == .selecting || previous != nil ? self.selectedCandidate : nil
        if state == .composing && !self.isTypingEnglish {
            self.insertCompositionSeparator(inputStyle: inputStyle, skipUpdate: true)
        }
        self.conversionStartComposingText = self.conversionStartComposingText ?? self.composingText
        let count = clauses.map { ComposingCount.surfaceCount($0.current.reading.count) }
            ?? focused?.composingCount ?? .inputCount(self.composingText.input.count)
        var target = self.focusedInput()
        var remaining = target
        remaining.prefixComplete(composingCount: count)
        let reading = String(target.convertTarget.dropLast(remaining.convertTarget.count))
        _ = target.moveCursorFromCursorPosition(count: reading.count - target.convertTargetCursorPosition)
        let raw = target.prefixToCursorPosition().input.map(\.piece).inputString(preferIntention: false)
        let caseOnly = function == .ten && showChoices && self.isTypingEnglish
        let repeated = previous?.function == function && previous?.caseOnly == caseOnly
        var suffix = 0
        var symbolWidthSource = ""
        let texts: [String]
        switch function {
        case .six:
            texts = [reading.toHiragana()]
        case .seven:
            if repeated, !reading.isEmpty {
                suffix = ((previous?.kanaSuffix ?? 0) + 1) % reading.count
            }
            texts = [String(reading.dropLast(suffix)).toKatakana() + String(reading.suffix(suffix)).toHiragana()]
        case .eight:
            texts = [reading.toKatakana().applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? reading]
        case .nine, .ten:
            if let part = clauses?.current, part.isMiddleDotRun {
                texts = [part.middleDots(fullWidth: function == .nine)]
                break
            }
            let prefix = String(reading.prefix(self.temporaryEnglishStart ?? 0))
            let suffixText = self.isTypingEnglish ? String(reading.dropFirst(self.composingText.convertTargetCursorPosition)) : ""
            let letters = self.isTypingEnglish ? String(reading.dropFirst(prefix.count).dropLast(suffixText.count)) : raw
            let half = letters.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? letters
            symbolWidthSource = half
            texts = ATOKLetterCase.variants(half).map { variant in
                let roman: String
                if caseOnly {
                    roman = ATOKAlphanumeric.preserveWidth(in: letters, for: variant)
                } else {
                    roman = function == .nine ? variant.applyingTransform(.fullwidthToHalfwidth, reverse: true) ?? variant : variant
                }
                return prefix + roman + suffixText
            }
        }
        let choices = texts.map { text in
            Candidate(text: text, value: 0, composingCount: count, lastMid: 0, data: [
                DicdataElement(word: text, ruby: reading.toKatakana(), cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: 0)
            ])
        }
        let index = repeated ? ((self.selectionIndex ?? 0) + 1) % choices.count : 0
        self.resetAdditionalCandidates()
        self.predictionChoices = nil
        let symbolWidths = !showChoices && (function == .nine || function == .ten)
            ? ATOKSymbolWidthLearning.choices(in: symbolWidthSource, fullWidth: function == .nine) : [:]
        self.postConversion = PostConversion(function: function, choices: choices, kanaSuffix: suffix, caseOnly: caseOnly,
                                               symbolWidths: symbolWidths)
        self.selectionIndex = index
        self.shouldShowCandidateWindow = (showChoices || repeated) && choices.count > 1
        return self.shouldShowCandidateWindow ? .selecting : .previewing
    }

    /// 変換キーを押したタイミングで入力の区切りを示す
    @MainActor
    public func insertCompositionSeparator(inputStyle: InputStyle, skipUpdate: Bool = false) {
        self.conversionStartComposingText = self.conversionStartComposingText ?? self.composingText
        if !self.composingText.isAtEndIndex && !self.didExperienceSegmentEdition {
            _ = self.composingText.moveCursorFromCursorPosition(count: .max)
        }
        guard self.composingText.input.last?.piece != .compositionSeparator else {
            // すでに末尾がcompositionSeparatorの場合は何もしない
            return
        }
        self.lastInputStyle = inputStyle
        self.composingText.insertAtCursorPosition([.init(piece: .compositionSeparator, inputStyle: inputStyle)])
        self.lastOperation = .insert
        if !skipUpdate {
            self.updateRawCandidate()
        }
    }

    @MainActor
    public func insertAtCursorPosition(_ string: String, inputStyle: InputStyle) {
        self.conversionStartComposingText = nil
        self.lastInputStyle = inputStyle
        self.composingText.insertAtCursorPosition(string, inputStyle: inputStyle)
        self.lastOperation = .insert
        // ライブ変換がオフの場合は変換候補ウィンドウを出したい
        self.shouldShowCandidateWindow = !self.liveConversionEnabled
        self.updateRawCandidate()
        self.prepareTypoCorrection()
    }

    @MainActor
    public func insertAtCursorPosition(pieces: [InputPiece], inputStyle: InputStyle, atokArrow: Bool = false,
                                       atokDigits: Bool = false, atokTripleDot: Config.ATOKTripleDot.Value = .unchanged) {
        self.conversionStartComposingText = nil
        self.lastInputStyle = inputStyle
        if atokArrow, !self.isTypingEnglish, pieces.inputString(preferIntention: false) == ">",
           self.composingText.isAtEndIndex,
           let previous = self.composingText.input.last,
           [previous.piece].inputString(preferIntention: false) == "-",
           let last = self.composingText.convertTargetBeforeCursor.last, "-－ー".contains(last) {
            self.composingText.deleteBackwardFromCursorPosition(count: 1)
            self.composingText.insertAtCursorPosition("->".map { .init(piece: .character($0), inputStyle: ATOKArrowInput.style) })
        } else {
            let input: [InputPiece]
            if atokDigits, pieces.inputString(preferIntention: false).contains(where: { ATOKAlphanumeric.kind(of: $0) == .digit }) {
                let option = Config.ATOKDigitWidth().value
                let fullWidth = option.isFullWidth(learned: option == .learned ? learnedATOKSymbolWidths[ATOKAlphanumeric.digit.rawValue] : nil)
                input = pieces.map { ATOKAlphanumeric.digitPiece($0, fullWidth: fullWidth) }
            } else {
                input = pieces
            }
            let dotRule: Config.ATOKTripleDot.Value = isTypingEnglish ? .unchanged : atokTripleDot
            self.composingText.insertAtCursorPosition(input.map { piece in
                .init(piece: piece, inputStyle: ATOKMiddleDotInput.style(for: piece, rule: dotRule) ?? inputStyle)
            })
        }
        self.lastOperation = .insert
        // ライブ変換がオフの場合は変換候補ウィンドウを出したい
        self.shouldShowCandidateWindow = !self.liveConversionEnabled
        self.updateRawCandidate()
        self.prepareTypoCorrection()
    }

    /// 候補選択や文節編集を取り消し、変換開始時の未確定入力へ戻す。
    @MainActor public func rememberCancelledConversion() {
        guard conversionStartComposingText != nil else { return }
        beginPhraseConnectionEdit()
        phraseConnectionLearning.cancel(sourceID: phraseSourceID)
        if phraseLearningEnabled, !isTypingEnglish, !isPostConverting, !isSelectingPrediction,
           atokReopened == nil, let reading = RepairedReadingLearning.validReading(convertTarget) {
            cancelledWholeReading = (reading, Date(), repairedReadingLearning.generation)
        }
    }

    @MainActor
    public func cancelConversion() {
        let wasPostConverting = postConversion != nil
        self.postConversion = nil
        if Config.KeyOperationStyle().value == .atok, Config.Learning().value == .inputAndOutput,
           atokReopened == nil, let previewCandidate, previewCandidate.isLearningTarget, !isSelectingPrediction {
            atokReadingBeforeCorrection = ATOKCorrectionLearning.isNameLike(previewCandidate) ? nil : self.convertTarget
        }
        guard let original = self.conversionStartComposingText else {
            self.requestSetCandidateWindowState(visible: false)
            self.requestResettingSelection()
            return
        }
        if !wasPostConverting { rememberCancelledConversion() }
        self.cancelTypoPreparation()
        self.composingText = original
        self.conversionStartComposingText = nil
        self.didExperienceSegmentEdition = false
        self.lastOperation = .delete // ライブ変換でも読みをそのまま表示する
        self.shouldShowCandidateWindow = false
        self.selectionIndex = nil
        self.resetAdditionalCandidates()
        self.backspaceAdjustedPredictionCandidate = nil
        self.backspaceTypoCorrectionLock = nil
        if self.isTypingEnglish {
            self.rawCandidates = nil
        } else {
            self.updateRawCandidate()
        }
    }

    @MainActor
    public func editSegment(count: Int, atok: Bool = false) {
        if atok && self.resizeATOKClause(by: count) { return }
        beginPhraseConnectionEdit(explicitBoundaryEdit: true)
        self.endTemporaryEnglish()
        self.conversionStartComposingText = self.conversionStartComposingText ?? self.composingText
        // 初回も表示中の候補が消費する読みを境界の起点にする。
        // 未操作の先頭候補では selectionIndex が nil のことがある。
        if !self.didExperienceSegmentEdition, let candidate = self.selectedCandidate ?? self.candidates?.first {
            let length = self.consumedReadingCount(of: candidate)
            if length > 0 {
                if ATOKClauses.isAligned(candidate, with: String(convertTarget.prefix(length))) {
                    originalSegmentChoice = (convertTarget, length, candidate)
                }
                _ = self.composingText.moveCursorFromCursorPosition(
                    count: length - self.composingText.convertTargetCursorPosition)
            }
        } else if let selectionIndex, let candidates, candidates.indices.contains(selectionIndex) {
            var afterComposingText = self.composingText
            afterComposingText.prefixComplete(composingCount: candidates[selectionIndex].composingCount)
            let prefixCount = self.composingText.convertTarget.count - afterComposingText.convertTarget.count
            _ = self.composingText.moveCursorFromCursorPosition(count: -self.composingText.convertTargetCursorPosition + prefixCount)
        }
        if count > 0 {
            if self.composingText.isAtEndIndex && !self.didExperienceSegmentEdition {
                // 現在のカーソルが右端にある場合、左端の次に移動する
                _ = self.composingText.moveCursorFromCursorPosition(count: -self.composingText.convertTargetCursorPosition + count)
            } else {
                // それ以外の場合、右に広げる
                _ = self.composingText.moveCursorFromCursorPosition(count: count)
            }
        } else {
            _ = self.composingText.moveCursorFromCursorPosition(count: count)
        }
        if self.composingText.isAtStartIndex {
            // 最初にある場合は一つ右に進める
            _ = self.composingText.moveCursorFromCursorPosition(count: 1)
        }
        self.lastOperation = .editSegment
        self.didExperienceSegmentEdition = true
        self.shouldShowCandidateWindow = true
        self.selectionIndex = nil
        self.updateRawCandidate()
        // 元の範囲に戻したときはライブ変換や手動選択の表記も復元する。
        if let original = originalSegmentChoice, original.reading == convertTarget,
           original.length == composingText.convertTargetCursorPosition, let choices = rawCandidatesList {
            liveSelectionCandidates = [original.candidate] + choices.filter { $0.text != original.candidate.text }
        }
    }

    @MainActor
    public func moveReadingCursor(_ count: Int) {
        self.cancelTypoPreparation()
        self.endTemporaryEnglish()
        _ = self.composingText.moveCursorFromCursorPosition(count: count)
        self.requestResettingSelection()
        self.shouldShowCandidateWindow = false
        self.backspaceAdjustedPredictionCandidate = nil
        self.backspaceTypoCorrectionLock = nil
        self.lastOperation = .delete
    }

    @MainActor
    public func deleteForward() {
        guard !self.composingText.isAtEndIndex else { return }
        _ = self.composingText.moveCursorFromCursorPosition(count: 1)
        self.deleteBackwardFromCursorPosition()
        self.requestResettingSelection()
    }

    @MainActor
    public func deleteBackwardFromCursorPosition(count: Int = 1) {
        if let start = self.temporaryEnglishStart {
            self.composingText.deleteBackwardFromCursorPosition(count: count)
            if self.composingText.convertTargetCursorPosition <= start {
                self.endTemporaryEnglish()
            }
            return
        }
        self.conversionStartComposingText = nil
        let prepared = self.preparedTypoCorrection
        self.cancelTypoPreparation()
        var previousComposingText = self.composingText.prefixToCursorPosition()
        if self.didExperienceSegmentEdition && !self.composingText.isAtEndIndex {
            // 右端に持っていく
            _ = self.composingText.moveCursorFromCursorPosition(count: self.composingText.convertTarget.count - self.composingText.convertTargetCursorPosition)
            // 一度segmentの編集状態もリセットにする
            self.didExperienceSegmentEdition = false
            previousComposingText = self.composingText.prefixToCursorPosition()
        }
        // 3打目で幅を変えたときは、BS で2打目の状態に戻す。
        // 変換後の表示を切り詰めると元の / が失われ、再入力や F10 が効かなくなる。
        let dotKeys = previousComposingText.input.suffix(3)
        if count == 1, previousComposingText.convertTarget.hasSuffix("･･･"),
           dotKeys.count == 3, dotKeys.allSatisfy({ $0.inputStyle == ATOKMiddleDotInput.halfDots }) {
            self.composingText.deleteBackwardFromCursorPosition(count: 3)
            self.composingText.insertAtCursorPosition(Array(dotKeys.prefix(2)))
        } else {
            self.composingText.deleteBackwardFromCursorPosition(count: count)
        }
        self.lastOperation = .delete
        // ライブ変換がオフの場合は変換候補ウィンドウを出したい
        self.shouldShowCandidateWindow = !self.liveConversionEnabled
        self.updateRawCandidate()
        guard self.composingText.isAtEndIndex, Config.DebugTypoCorrection().value, count == 1 else {
            self.backspaceAdjustedPredictionCandidate = nil
            self.backspaceTypoCorrectionLock = nil
            return
        }
        let currentConvertTarget = self.composingText.convertTarget
        if let lock = self.backspaceTypoCorrectionLock {
            self.backspaceAdjustedPredictionCandidate = Self.makeBackspaceTypoCorrectionPredictionCandidate(
                currentConvertTarget: currentConvertTarget,
                targetReading: lock.targetReading,
                displayText: lock.displayText
            )
            if self.backspaceAdjustedPredictionCandidate == nil {
                self.backspaceTypoCorrectionLock = nil
            }
            return
        }
        let leftSideContext = self.getCleanLeftSideContext(maxCount: ContextLength.conversion) ?? ""
        if let prepared,
           prepared.input == previousComposingText.input,
           prepared.inputStyle == self.lastInputStyle,
           prepared.leftSideContext == leftSideContext {
            self.backspaceTypoCorrectionLock = self.makeBackspaceTypoCorrectionLock(
                correctedReading: prepared.correctedReading,
                previousReading: previousComposingText.convertTarget,
                leftSideContext: leftSideContext
            )
        }
        if let lock = self.backspaceTypoCorrectionLock {
            self.backspaceAdjustedPredictionCandidate = Self.makeBackspaceTypoCorrectionPredictionCandidate(
                currentConvertTarget: currentConvertTarget,
                targetReading: lock.targetReading,
                displayText: lock.displayText
            )
        } else {
            self.backspaceAdjustedPredictionCandidate = nil
        }
    }

    @MainActor
    public func forgetMemory() {
        if let selectedCandidate {
            let reading = clauses?.current.reading ?? convertTarget
            _ = recentConversionLearning.forget(reading: reading, surface: selectedCandidate.text)
            if phraseCandidateEnabled {
                _ = repairedReadingLearning.forget(reading: reading, surface: selectedCandidate.text)
            }
            if phraseConnectionLearning.candidate(for: reading)?.surface == selectedCandidate.text {
                _ = phraseConnectionLearning.forget(reading: reading)
            } else if let clauses {
                let fullReading = clauses.parts.map(\.reading).joined()
                if let entry = phraseConnectionLearning.candidate(for: fullReading),
                   clauses.original?.text == entry.surface,
                   clauses.parts.map(\.choice.text).joined() == entry.surface,
                   selectedCandidate.text == clauses.current.choice.text {
                    _ = phraseConnectionLearning.forget(reading: fullReading)
                }
            }
            try? AutoLearnedUserDictionary.forget(reading: reading, surface: selectedCandidate.text,
                                                   in: azooKeyMemoryDir)
            do {
                try ATOKBackspaceLearning.forget(selectedCandidate, in: self.azooKeyMemoryDir)
                let ruby = (clauses?.current.reading ?? convertTarget).toKatakana()
                let following = (clauses?.suffix ?? "") + (getCleanRightSideContext(maxCount: 12) ?? "")
                let scope = ATOKCorrectionLearning.Context.forClause(selectedCandidate.text, following: following)
                let number = ATOKCorrectionLearning.NumberForm.parse(selectedCandidate.text)
                let spacing = ATOKCorrectionLearning.spacing(selectedCandidate.text)
                try ATOKCorrectionLearning.forget(in: self.azooKeyMemoryDir) { rule in
                    switch rule {
                    case .contextual(ruby, let context, selectedCandidate.text): context == scope
                    case .number(let use, let style): use == number?.use && style == number?.style
                    case .boundary(let direction, let separated): direction == spacing?.0 && separated == spacing?.1
                    case .reading(ruby, selectedCandidate.text): true
                    default: false
                    }
                }
            } catch {
                self.appendDebugMessage("確定後の削除による優先候補を解除できませんでした")
            }
            self.withConverter { $0.forgetMemory(selectedCandidate) }
            self.appendDebugMessage("\(#function): forget \(selectedCandidate.data.map {$0.word})")
        }
    }

    private var candidates: [Candidate]? {
        if let predictionChoices { return predictionChoices }
        if let postConversion { return postConversion.choices }
        guard let rawCandidates = self.rawCandidatesList else {
            return self.isShowingAdditionalCandidates
                ? self.additionalCandidatesForSelectionIndex
                : nil
        }
        return self.isShowingAdditionalCandidates
            ? self.additionalCandidatesForSelectionIndex + rawCandidates
            : rawCandidates
    }

    private var rawCandidatesList: [Candidate]? {
        if let clauses {
            return clauses.alternatives.isEmpty ? [clauses.current.choice] : clauses.alternatives
        }
        if let liveSelectionCandidates {
            return liveSelectionCandidates
        }
        return restrictedRawCandidates
    }

    private func restrictToFocusedReading(_ rawCandidates: ConversionResult) -> [Candidate] {
        // The converter can return several prefix lengths for the same input. Keep the
        // reading fixed until the user explicitly edits its boundary.
        var targetCount = self.composingText.convertTargetCursorPosition
        let nameBoundary = !didExperienceSegmentEdition
            ? self.continuousNameBoundary(in: self.composingText.convertTarget, candidates: rawCandidates) : nil
        if !didExperienceSegmentEdition {
            if let nameBoundary {
                targetCount = nameBoundary
            } else if let first = rawCandidates.firstClauseResults.first ?? rawCandidates.mainResults.first {
                targetCount = self.consumedReadingCount(of: first)
                // 「修正する」のような一文節のプレビューを「修正州｜る」に置き換えない。
                if targetCount < composingText.convertTarget.count, let preview = rawCandidates.mainResults.first,
                   !preview.text.hasPrefix(first.text),
                   composingText.isWholeComposingText(composingCount: preview.composingCount),
                   ATOKClauses.isAligned(preview, with: composingText.convertTarget),
                   ATOKClauses.split(preview, reading: composingText.convertTarget).count == 1 {
                    targetCount = composingText.convertTarget.count
                }
            }
        }
        let pool: [Candidate]
        if targetCount == self.composingText.convertTarget.count || didExperienceSegmentEdition {
            pool = rawCandidates.mainResults
        } else {
            let seen = rawCandidates.firstClauseResults.mapSet(transform: \.text)
            pool = rawCandidates.firstClauseResults + rawCandidates.mainResults.filter { !seen.contains($0.text) }
        }
        if targetCount == self.composingText.convertTarget.count {
            return pool.filter { self.composingText.isWholeComposingText(composingCount: $0.composingCount) }
        }
        let matching = pool.filter { self.consumedReadingCount(of: $0) == targetCount }
        guard nameBoundary == targetCount else { return matching }
        let surnameReading = String(self.composingText.convertTarget.prefix(targetCount))
        return JapaneseNameCandidates.appending(to: matching, reading: surnameReading,
                                                composingCount: .surfaceCount(targetCount))
    }

    /// Preserve a converter-proposed surname boundary when the remainder is a known given name.
    private func continuousNameBoundary(in reading: String, candidates: ConversionResult) -> Int? {
        guard reading.count >= 4, JapaneseNameCandidates.entries(for: reading).isEmpty else { return nil }
        if let first = candidates.mainResults.first,
           self.composingText.isWholeComposingText(composingCount: first.composingCount),
           first.data.count == 1, ATOKClauses.isAligned(first, with: reading) {
            return nil
        }
        let proposedSurnames = candidates.firstClauseResults + candidates.mainResults
        return proposedSurnames.lazy.compactMap { candidate -> Int? in
            guard candidate.data.count == 1, let word = candidate.data.first,
                  word.lcid == CIDData.人名姓.cid, word.word == candidate.text else { return nil }
            let length = self.consumedReadingCount(of: candidate)
            guard (1..<reading.count).contains(length),
                  word.ruby.toKatakana() == String(reading.prefix(length)).toKatakana(),
                  JapaneseNameCandidates.entries(for: String(reading.dropFirst(length))).contains(where: {
                      $0.lcid == CIDData.人名名.cid
                  }) else { return nil }
            return length
        }.first
    }

    private func consumedReadingCount(of candidate: Candidate) -> Int {
        var remaining = self.composingText
        remaining.prefixComplete(composingCount: candidate.composingCount)
        return self.composingText.convertTarget.count - remaining.convertTarget.count
    }

    private var additionalCandidatesForSelectionIndex: [Candidate] {
        self.additionalCandidatePresentationsForSelectionIndex.map(\.candidate)
    }

    private var additionalCandidatePresentationsForSelectionIndex: [CandidatePresentation] {
        guard self.isShowingAdditionalCandidates else {
            return []
        }
        return self.additionalCandidates
    }

    public var convertTarget: String {
        self.composingText.convertTarget
    }

    public func atokTextBeforeCursor(in state: InputState) -> String {
        switch state {
        case .previewing, .selecting: return self.getCurrentMarkedText(inputState: state).map(\.content).joined()
        default: return String(self.composingText.convertTargetBeforeCursor)
        }
    }

    @MainActor public var learnedATOKSymbolWidths: [String: Bool] {
        guard Config.Learning().value != .nothing else { return [:] }
        return (try? ATOKSymbolWidthLearning.widths(in: self.azooKeyMemoryDir)) ?? [:]
    }

    @MainActor private func atokAlphanumericWidths() -> (letters: Bool, digits: Bool) {
        let letter = Config.ATOKLetterWidth().value
        let digit = Config.ATOKDigitWidth().value
        let learned = letter == .learned || digit == .learned ? learnedATOKSymbolWidths : [:]
        return (letter.isFullWidth(learned: learned[ATOKAlphanumeric.letter.rawValue]),
                digit.isFullWidth(learned: learned[ATOKAlphanumeric.digit.rawValue]))
    }
    @MainActor public func learnATOKSpaceWidth(fullWidth: Bool) {
        guard Config.Learning().value == .inputAndOutput else { return }
        do {
            try ATOKSymbolWidthLearning.record([" ": fullWidth], in: self.azooKeyMemoryDir)
        } catch {
            self.appendDebugMessage("ATOK風のスペース幅を学習できませんでした")
        }
    }

    public var isEmpty: Bool {
        self.composingText.isEmpty
    }

    public func getCleanLeftSideContext(maxCount: Int) -> String? {
        self.delegate?.getLeftSideContext(maxCount: maxCount).map {
            var last = $0.split(separator: "\n", omittingEmptySubsequences: false).last ?? $0[...]
            // 前方の空白を削除する
            while last.first?.isWhitespace ?? false {
                last = last.dropFirst()
            }
            return String(last)
        }
    }

    public func getCleanRightSideContext(maxCount: Int) -> String? {
        self.delegate?.getRightSideContext(maxCount: maxCount).map {
            var first = $0.split(separator: "\n", omittingEmptySubsequences: false).first ?? $0[...]
            // 後方の空白を削除する
            while first.last?.isWhitespace ?? false {
                first = first.dropLast()
            }
            return String(first)
        }
    }

    /// Updates the `self.rawCandidates` based on the current input context.
    ///
    /// This function is responsible for handling candidate conversion,
    /// taking into account partial confirmations and optionally fetching rich candidates.
    /// It also allows an override for the left-side context when necessary.
    ///
    /// - Parameters:
    ///   - requestRichCandidates: A Boolean flag indicating whether to fetch rich candidates (default is `false`). Generating rich candidates takes longer time.
    ///   - forcedLeftSideContext: An optional string that overrides the left-side context (default is `nil`).
    ///
    /// - Note:
    ///   This function is executed on the `@MainActor` to ensure UI consistency.
    @MainActor private func updateRawCandidate(
        requestRichCandidates: Bool = false,
        forcedLeftSideContext: String? = nil,
        forcedRightSideContext: String? = nil
    ) {
        self.postConversion = nil
        if self.lastOperation != .delete {
            self.backspaceAdjustedPredictionCandidate = nil
            self.backspaceTypoCorrectionLock = nil
        }
        self.resetAdditionalCandidates()
        // 不要
        if composingText.isEmpty {
            self.rawCandidates = nil
            self.withConverter { $0.stopComposition() }
            return
        }
        /// 日付・時刻変換を事前に入れておく
        let dynamicShortcuts: [DicdataElement] =
            [
                ("M/d", -18, DateTemplateLiteral.CalendarType.western),
                ("yyyy/MM/dd", -18.1, .western),
                ("yyyy-MM-dd", -18.2, .western),
                ("M月d日（E）", -18.3, .western),
                ("yyyy年M月d日", -18.4, .western),
                ("Gyyyy年M月d日", -18.5, .japanese),
                ("E曜日", -18.6, .western)
            ].flatMap { (format, value: PValue, type) in
                [
                    .init(word: DateTemplateLiteral(format: format, type: type, language: .japanese, delta: "-2", deltaUnit: 60 * 60 * 24).export(), ruby: "オトトイ", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: value),
                    .init(word: DateTemplateLiteral(format: format, type: type, language: .japanese, delta: "-1", deltaUnit: 60 * 60 * 24).export(), ruby: "キノウ", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: value),
                    .init(word: DateTemplateLiteral(format: format, type: type, language: .japanese, delta: "0", deltaUnit: 1).export(), ruby: "キョウ", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: value),
                    .init(word: DateTemplateLiteral(format: format, type: type, language: .japanese, delta: "1", deltaUnit: 60 * 60 * 24).export(), ruby: "アシタ", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: value),
                    .init(word: DateTemplateLiteral(format: format, type: type, language: .japanese, delta: "2", deltaUnit: 60 * 60 * 24).export(), ruby: "アサッテ", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: value)
                ]
            } + [
                // 月
                .init(word: DateTemplateLiteral(format: "MM月", type: .western, language: .japanese, delta: "0", deltaUnit: 1).export(), ruby: "コンゲツ", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -18),
                // 年
                .init(word: DateTemplateLiteral(format: "yyyy年", type: .western, language: .japanese, delta: "0", deltaUnit: 1).export(), ruby: "コトシ", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -18),
                .init(word: DateTemplateLiteral(format: "Gyyyy年", type: .japanese, language: .japanese, delta: "0", deltaUnit: 1).export(), ruby: "コトシ", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -18.1),
                // 時刻
                .init(word: DateTemplateLiteral(format: "HH:mm", type: .western, language: .japanese, delta: "0", deltaUnit: 1).export(), ruby: "イマ", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -18),
                .init(word: DateTemplateLiteral(format: "HH時mm分", type: .western, language: .japanese, delta: "0", deltaUnit: 1).export(), ruby: "イマ", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -18.1),
                .init(word: DateTemplateLiteral(format: "aK時mm分", type: .western, language: .japanese, delta: "0", deltaUnit: 1).export(), ruby: "イマ", cid: CIDData.固有名詞.cid, mid: MIDData.一般.mid, value: -18.2)
            ]

        self.withConverter { $0.importDynamicUserDictionary([], shortcuts: dynamicShortcuts) }

        let leftSideContext = forcedLeftSideContext ?? self.getCleanLeftSideContext(maxCount: ContextLength.conversion)
        let rightSideContext = forcedRightSideContext ?? self.getCleanRightSideContext(maxCount: ContextLength.conversion)
        // 変換器はカーソルより右も変換するので、文節を指定したときは対象の読みだけを渡す。
        let limited = self.didExperienceSegmentEdition && !self.composingText.isAtEndIndex
        let target = limited ? self.composingText.prefixToCursorPosition() : self.composingText
        let atok = Config.KeyOperationStyle().value == .atok
        let debugPrediction = !atok && Config.DebugPredictiveTyping().value
        let predict = (context.atokPredictionEnabled ?? (atok && Config.ATOKPrediction().value))
            && !limited && self.composingText.isAtEndIndex
            && self.conversionStartComposingText == nil && self.convertTarget.count >= 2
        var result = self.withConverter { converter in
            converter.requestCandidates(
                target,
                options: options(
                    leftSideContext: leftSideContext,
                    rightSideContext: rightSideContext,
                    requestRichCandidates: requestRichCandidates,
                    requireJapanesePrediction: predict || debugPrediction ? .manualMix : .disabled,
                    requireEnglishPrediction: debugPrediction ? .manualMix : .disabled
                )
            )
        }
        if limited {
            // 短い部分候補まで指定範囲全体を消費すると、確定時に途中の読みが消える。
            result.mainResults.removeAll { !target.isWholeComposingText(composingCount: $0.composingCount) }
            // 「きゃ」の途中など、切り出しで元のキー数が変わる場合も後続の読みを残す。
            for index in result.mainResults.indices {
                result.mainResults[index].composingCount = .surfaceCount(target.convertTarget.count)
            }
        }
        if self.conversionStartComposingText != nil || requestRichCandidates {
            result.mainResults = JapaneseNameCandidates.appending(
                to: result.mainResults,
                reading: target.convertTarget,
                composingCount: limited ? .surfaceCount(target.convertTarget.count) : .inputCount(target.input.count)
            )
        }
        if !limited, !didExperienceSegmentEdition, !isTypingEnglish {
            let count = ComposingCount.inputCount(target.input.count)
            let prefixes = phraseCandidateEnabled
                ? AutoLearnedUserDictionary.prefixes(of: target.convertTarget, in: azooKeyMemoryDir) : []
            var remainderCache: [String: [Candidate]] = [:]
            let remainderCandidates: (String) -> [Candidate] = { reading in
                if let cached = remainderCache[reading] { return cached }
                let found = self.dictionaryClauses(reading)
                remainderCache[reading] = found
                return found
            }
            result.mainResults = TechnicalTermCandidates.enriched(
                result.mainResults, reading: target.convertTarget, composingCount: count,
                learnedPrefixes: prefixes, remainderCandidates: remainderCandidates
            )
            result.firstClauseResults = TechnicalTermCandidates.enriched(
                result.firstClauseResults, reading: target.convertTarget, composingCount: count,
                learnedPrefixes: prefixes, remainderCandidates: remainderCandidates
            )
            // Keep the original as a choice. Manual boundaries, predictions and
            // the more specific learning preferences below take precedence.
            if atok, conversionStartComposingText != nil, !isSelectingPrediction,
               target.convertTarget.count >= 4, let initial = result.mainResults.first,
               initial.actions.isEmpty, initial.isLearningTarget,
               target.isWholeComposingText(composingCount: initial.composingCount),
               ATOKClauses.isAligned(initial, with: target.convertTarget) {
                let contextual = ContextualHomophones.rerank(initial, reading: target.convertTarget)
                let adjusted = LongSentenceGrammar.rerank(contextual, reading: target.convertTarget)
                if adjusted.text != initial.text {
                    result.mainResults.removeAll { $0.text == adjusted.text }
                    result.mainResults.insert(adjusted, at: 0)
                }
            }
        }
        // Rank matching candidates before applying more specific spelling and phrase corrections.
        if !limited, !didExperienceSegmentEdition, Config.Learning().value != .nothing,
           (!atok || Config.ATOKPreferLearnedSpelling().value),
           !isTypingEnglish, !isSelectingPrediction {
            var eligible = result.mainResults.filter {
                $0.isLearningTarget
                    && target.isWholeComposingText(composingCount: $0.composingCount)
            }
            var preferred = recentConversionLearning.preferredIndex(for: target.convertTarget, surfaces: eligible.map(\.text))
            // Zenzai が前回の確定語を返さないときに限り、候補一覧と同じ辞書照合を行う。
            if preferred == nil, conversionStartComposingText != nil,
               recentConversionLearning.hasPreference(for: target.convertTarget) {
                eligible = ParticleCandidates.enrich(
                    eligible, reading: target.convertTarget, composingCount: .inputCount(target.input.count),
                    dictionary: { self.dictionaryClauses($0) }
                ).filter(\.isLearningTarget)
                preferred = recentConversionLearning.preferredIndex(for: target.convertTarget, surfaces: eligible.map(\.text))
            }
            if let index = preferred, eligible.indices.contains(index),
               ATOKClauses.isAligned(eligible[index], with: target.convertTarget) {
                let candidate = eligible[index]
                result.mainResults.removeAll { $0.text == candidate.text }
                result.firstClauseResults.removeAll { $0.text == candidate.text }
                result.mainResults.insert(candidate, at: 0)
                result.firstClauseResults.insert(candidate, at: 0)
            }
        }
        if atok, !limited, let entry = preferredATOKBackspaceEntry(for: target.convertTarget) {
            let count = ComposingCount.inputCount(target.input.count)
            result.mainResults = Self.prioritizingATOKBackspace(entry, in: result.mainResults, count: count)
            result.firstClauseResults = Self.prioritizingATOKBackspace(entry, in: result.firstClauseResults, count: count)
        }
        if atok, !limited {
            if let before = atokReadingBeforeCorrection,
               case .reading(_, let corrected)? = ATOKCorrectionLearning.readingCorrection(from: before, to: target.convertTarget),
               var word = dictionaryClauses(corrected).first(where: {
                   $0.text == corrected && ATOKClauses.isAligned($0, with: corrected) && !ATOKCorrectionLearning.isNameLike($0)
               }) {
                word.composingCount = .inputCount(target.input.count)
                result.mainResults.removeAll { $0.text == word.text }
                result.firstClauseResults.removeAll { $0.text == word.text }
                result.mainResults.insert(word, at: 0)
                result.firstClauseResults.insert(word, at: 0)
            }
            if let choice = applyATOKCorrectionRules(to: &result.mainResults, reading: target.convertTarget,
                                                     inputCount: target.input.count, following: rightSideContext ?? "") {
                result.firstClauseResults.removeAll { $0.text == choice.text }
                result.firstClauseResults.insert(choice, at: 0)
            }
            if let corrected = atokCorrectedReading(for: target.convertTarget),
               let hint = result.mainResults.first(where: { $0.text == corrected && !$0.isLearningTarget }) {
                result.firstClauseResults.append(hint)
            }
        }
        if !limited, phraseCandidateEnabled,
           let entry = phraseConnectionLearning.candidate(for: target.convertTarget) {
            let candidate = entry.candidate(composingCount: .inputCount(target.input.count))
            result.mainResults.removeAll { $0.text == candidate.text }
            result.firstClauseResults.removeAll { $0.text == candidate.text }
            result.mainResults.insert(candidate, at: 0)
            result.firstClauseResults.insert(candidate, at: 0)
        }
        if !limited, phraseCandidateEnabled {
            for entry in AutoLearnedUserDictionary.candidates(for: target.convertTarget, in: azooKeyMemoryDir).reversed() {
                let candidate = entry.candidate(composingCount: .inputCount(target.input.count))
                result.mainResults.removeAll { $0.text == candidate.text }
                result.firstClauseResults.removeAll { $0.text == candidate.text }
                result.mainResults.insert(candidate, at: 0)
                result.firstClauseResults.insert(candidate, at: 0)
            }
        }
        if !limited, phraseCandidateEnabled,
           let entry = repairedReadingLearning.candidate(for: target.convertTarget) {
            let candidate = entry.candidate(composingCount: .inputCount(target.input.count))
            result.mainResults.removeAll { $0.text == candidate.text }
            result.firstClauseResults.removeAll { $0.text == candidate.text }
            result.mainResults.insert(candidate, at: 0)
            result.firstClauseResults.insert(candidate, at: 0)
        }
        self.rawCandidates = result
        if predict {
            self.atokPredictions = Self.predictions(for: self.convertTarget, from: result.predictionResults)
        }
    }

    @MainActor public func update(requestRichCandidates: Bool) {
        self.updateRawCandidate(requestRichCandidates: requestRichCandidates)
        self.shouldShowCandidateWindow = true
    }

    @MainActor
    public func enterCandidateSelection(from inputState: InputState, inputStyle: InputStyle, atok: Bool = false) {
        if clauses != nil {
            self.loadClauseChoices()
            return
        }
        if let postConversion, postConversion.choices.count > 1 {
            self.shouldShowCandidateWindow = true
            return
        }
        self.postConversion = nil
        self.endTemporaryEnglish()
        let reading = self.composingText.convertTarget
        let live: Candidate? = if inputState == .composing,
                                  let candidate = self.liveDisplayedCandidate,
                                  self.composingText.isWholeComposingText(composingCount: candidate.composingCount) {
            candidate
        } else {
            nil
        }
        let preferred = atok ? self.previewCandidate : nil
        self.insertCompositionSeparator(inputStyle: inputStyle, skipUpdate: true)
        self.update(requestRichCandidates: true)
        if atok {
            self.beginATOKClauses(preferredCandidate: preferred)
            if clauses != nil {
                self.loadClauseChoices()
                return
            }
        }

        if let live {
            self.selectionIndex = nil
            // 変換区切りで読みが変わった場合は、新しい読みの候補を使う。
            if reading == self.composingText.convertTarget, let candidates = self.rawCandidatesList {
                self.liveSelectionCandidates = Self.prioritizingLiveCandidate(live, in: candidates, for: self.composingText)
            }
        }
        let focusedReading = self.composingText.convertTarget
        if let candidates = self.rawCandidatesList,
           candidates.contains(where: {
               self.composingText.isWholeComposingText(composingCount: $0.composingCount)
           }) {
            let enriched = ParticleCandidates.enrich(
                candidates, reading: focusedReading, composingCount: .inputCount(self.composingText.input.count),
                dictionary: { self.dictionaryClauses($0) }
            )
            if enriched.map(\.text) != candidates.map(\.text) { self.liveSelectionCandidates = enriched }
        }
    }

    static func prioritizingLiveCandidate(_ live: Candidate, in candidates: [Candidate], for composingText: ComposingText) -> [Candidate]? {
        // ライブ表示の先頭と同じ表記なら、その部分候補から選び始められる。
        guard let first = candidates.first, !live.text.hasPrefix(first.text) else {
            return nil
        }
        // ライブ変換の全文を動かすときも、短い文節に全文候補を混ぜない。
        var candidates = candidates.filter { composingText.isWholeComposingText(composingCount: $0.composingCount) }
        guard !candidates.isEmpty else { return nil }
        var live = live
        if let index = candidates.firstIndex(where: { $0.text == live.text }) {
            live = candidates.remove(at: index)
        } else {
            // 区切りを含め、確定時には現在の入力全体を消費する。
            live.composingCount = .inputCount(composingText.input.count)
        }
        candidates.insert(live, at: 0)
        return candidates
    }

    /// - note: 画面更新との整合性を保つため、この関数の実行前に左文脈を取得し、これを引数として与える
    @MainActor public func prefixCandidateCommited(_ candidate: Candidate, leftSideContext: String, deferATOKLearning: Bool = false) {
        let readingBeforeCommit = convertTarget
        let clauseParts: [ATOKClauses.Part]? = clauses.map { session in
            var parts = Array(session.parts.prefix(session.focus + 1))
            if !parts.isEmpty, let selectedCandidate {
                parts[session.focus].choice = selectedCandidate
            }
            return parts
        }
        self.recordCandidateCommit(candidate, deferATOKLearning: deferATOKLearning)
        self.composingText.prefixComplete(composingCount: candidate.composingCount)
        let consumedCount = readingBeforeCommit.count - convertTarget.count
        if let clauseParts {
            recordPhraseParts(clauseParts, committedText: candidate.text)
        } else {
            if consumedCount > 0 {
                recordPhrasePart(reading: String(readingBeforeCommit.prefix(consumedCount)), candidate: candidate)
            } else {
                phraseConnectionLearning.reset(sourceID: phraseSourceID)
            }
        }
        if consumedCount > 0 {
            recordRecentConversion(reading: String(readingBeforeCommit.prefix(consumedCount)),
                                   candidate: candidate, committedText: candidate.text,
                                   deferATOKLearning: deferATOKLearning)
        }
        self.postConversion = nil
        self.temporaryEnglishStart = nil

        if let clauses, !self.composingText.isEmpty {
            let rest = Array(clauses.parts.dropFirst(clauses.focus + 1))
            if !rest.isEmpty && rest.map(\.reading).joined() == self.convertTarget {
                self.rawCandidates = nil
                self.clauses = ATOKClauses(parts: rest, isReconversion: clauses.isReconversion)
                self.conversionStartComposingText = self.composingText
                self.shouldShowCandidateWindow = false
                self.requestResettingSelection()
                return
            }
        }
        if !self.composingText.isEmpty {
            // カーソルを右端に移動する
            _ = self.composingText.moveCursorFromCursorPosition(count: self.composingText.convertTarget.count - self.composingText.convertTargetCursorPosition)
            self.conversionStartComposingText = self.composingText
            self.didExperienceSegmentEdition = false
            self.shouldShowCandidateWindow = true
            self.selectionIndex = nil
            self.updateRawCandidate(requestRichCandidates: true, forcedLeftSideContext: leftSideContext + candidate.text)
        } else {
            self.stopComposition()
        }
    }

    @MainActor private func recordCandidateCommit(_ candidate: Candidate, deferATOKLearning: Bool = false) {
        flushPendingATOKLearning()
        var actions: [ATOKLearningAction] = []
        if Config.KeyOperationStyle().value == .atok, Config.Learning().value == .inputAndOutput {
            if let postConversion {
                actions.append(.widths(postConversion.symbolWidths))
            } else if Config.ATOKPreferLearnedSpelling().value {
                actions = atokLearningActions(for: candidate)
            }
        }
        self.withConverter { $0.setCompletedData(candidate) }
        if deferATOKLearning, Config.KeyOperationStyle().value == .atok, Config.Learning().value == .inputAndOutput {
            pendingATOKLearning = (candidate, actions)
        } else {
            applyATOKLearning(candidate, actions: actions)
        }
    }

    @MainActor public func flushPendingATOKLearning() {
        guard let (candidate, actions) = pendingATOKLearning else { return }
        pendingATOKLearning = nil
        let recent = pendingRecentConversion
        pendingRecentConversion = nil
        guard Config.Learning().value == .inputAndOutput else { return }
        applyATOKLearning(candidate, actions: actions)
        if let recent {
            _ = recentConversionLearning.record(reading: recent.reading, surface: recent.surface)
        }
    }

    @MainActor private func applyATOKLearning(_ candidate: Candidate, actions: [ATOKLearningAction]) {
        do {
            for action in actions {
                switch action {
                case .spelling(let entry): try ATOKBackspaceLearning.prefer(entry, in: self.azooKeyMemoryDir)
                case .rule(let rule): try ATOKCorrectionLearning.record(rule, in: self.azooKeyMemoryDir)
                case .widths(let widths): try ATOKSymbolWidthLearning.record(widths, in: self.azooKeyMemoryDir)
                case .clearDifferent(let candidate): try ATOKBackspaceLearning.forget(candidate, in: self.azooKeyMemoryDir, whenDifferent: true)
                }
            }
        } catch {
            self.appendDebugMessage("ATOK風の入力表記を学習できませんでした")
        }
        let scoped = actions.contains {
            switch $0 {
            case .rule(.contextual), .rule(.boundary), .rule(.number): true
            default: false
            }
        }
        if !scoped { self.withConverter { $0.updateLearningData(candidate) } }
    }

    @MainActor private func atokLearningActions(for candidate: Candidate) -> [ATOKLearningAction] {
        guard !isSelectingPrediction else { return [] }
        let following = manuallySelectedCandidate ? getCleanRightSideContext(maxCount: 12) ?? "" : ""
        let scope = atokReopened?.context ?? (manuallySelectedCandidate
            ? ATOKCorrectionLearning.Context.forClause(candidate.text, following: following) : nil)
        var actions: [ATOKLearningAction] = scope == nil && candidate.isLearningTarget ? [.clearDifferent(candidate)] : []
        let baseline = atokReopened?.text ?? clauses?.original?.text ?? rawCandidates?.mainResults.first?.text
        if let baseline, (manuallySelectedCandidate || atokReopened != nil), baseline != candidate.text {
            if Config.ATOKDigitWidth().value == .learned,
               let rule = ATOKCorrectionLearning.numberCorrection(from: baseline, to: candidate.text) { actions.append(.rule(rule)) }
            if Config.ATOKSpaceWidth().value == .learned,
               let rule = ATOKCorrectionLearning.spacingCorrection(from: baseline, to: candidate.text) { actions.append(.rule(rule)) }
            let reading = candidate.data.map(\.ruby).joined().toKatakana()
            if candidate.isLearningTarget, candidate.data.map(\.word).joined() == candidate.text, reading == convertTarget.toKatakana(),
               (2...24).contains(reading.count), reading.allSatisfy(ATOKReconversion.isKana),
               baseline.allSatisfy({ ATOKReconversion.isKana($0) || ATOKReconversion.isKanji($0) }),
               candidate.text.allSatisfy({ ATOKReconversion.isKana($0) || ATOKReconversion.isKanji($0) }),
               candidate.data.allSatisfy({ ![CIDData.人名姓.cid, CIDData.人名名.cid, CIDData.人名一般.cid].contains($0.lcid)
                   && !$0.metadata.contains(.isFromUserDictionary) }) {
                if let scope {
                    actions.append(.rule(.contextual(reading, scope, candidate.text)))
                } else if atokReopened != nil {
                    actions.append(.spelling(.init(reading: reading, text: candidate.text)))
                }
            }
        }
        if manuallySelectedCandidate, let session = clauses, session.parts.count > 1, let chosen = selectedCandidate,
           chosen.text != session.current.choice.text, chosen.isLearningTarget,
           candidate.text.hasPrefix(session.prefix + chosen.text),
           ATOKClauses.isAligned(chosen, with: session.current.reading),
           chosen.text.allSatisfy({ ATOKReconversion.isKana($0) || ATOKReconversion.isKanji($0) }),
           chosen.data.allSatisfy({ ![CIDData.人名姓.cid, CIDData.人名名.cid, CIDData.人名一般.cid].contains($0.lcid)
               && !$0.metadata.contains(.isFromUserDictionary) }),
           let partScope = ATOKCorrectionLearning.Context.forClause(chosen.text, following: session.suffix + following) {
            actions.append(.rule(.contextual(session.current.reading.toKatakana(), partScope, chosen.text)))
        }
        if let before = atokReadingBeforeCorrection, ATOKClauses.isAligned(candidate, with: convertTarget),
           candidate.text.allSatisfy({ ("ァ"..."ヺ").contains($0) || $0 == "ー" }),
           let rule = ATOKCorrectionLearning.readingCorrection(from: before, to: convertTarget),
           !ATOKCorrectionLearning.isNameLike(candidate) {
            actions.append(.rule(rule))
        }
        if scope == nil, candidate.isLearningTarget { actions += atokSpellingVariants(in: candidate).map { .spelling($0) } }
        return actions
    }

    private func atokSpellingVariants(in committed: Candidate) -> [ATOKBackspaceLearning.Entry] {
        var entries: [ATOKBackspaceLearning.Entry] = []
        if let session = clauses {
            var remaining = committed.text[...]
            for (index, part) in session.parts.enumerated() {
                let focusChoice = index == session.focus ? selectedCandidate : nil
                let choice = focusChoice ?? part.choice
                guard remaining.hasPrefix(choice.text) else { break }
                remaining = remaining.dropFirst(choice.text.count)
                let explicit = focusChoice.flatMap {
                    manuallySelectedCandidate ? ATOKBackspaceLearning.spellingVariant($0, of: part.choice, reading: part.reading) : nil
                }
                if let entry = explicit ?? part.spellingVariant, entry.text == choice.text {
                    entries.append(entry)
                }
            }
        } else if manuallySelectedCandidate, let reference = rawCandidates?.mainResults.first,
                  let entry = ATOKBackspaceLearning.spellingVariant(committed, of: reference, reading: convertTarget) {
            entries.append(entry)
        }
        return entries
    }

    public enum CandidateWindow: Sendable {
        case hidden
        case composing([Candidate], selectionIndex: Int?)
        case selecting([Candidate], selectionIndex: Int?)
    }

    public func requestSetCandidateWindowState(visible: Bool) {
        self.shouldShowCandidateWindow = visible
    }

    public func requestDebugWindowMode(enabled: Bool) {
        guard enabled != self.shouldShowDebugCandidateWindow else { return }
        self.shouldShowDebugCandidateWindow = enabled
        self.debugSelectionIndex = 0
        self.debugPreferredPageRow = nil
    }

    @MainActor
    public func requestSelectingNextCandidate() {
        moveSelection(1, byPage: false)
    }

    @MainActor
    public func requestSelectingPrevCandidate() {
        moveSelection(-1, byPage: false)
    }

    public func requestSelectingPage(_ delta: Int) {
        moveSelection(delta, byPage: true)
    }

    private func moveSelection(_ delta: Int, byPage: Bool) {
        let debug = shouldShowDebugCandidateWindow
        let count = debug ? debugCandidates.count : (candidates?.count ?? 0)
        let current = debug ? debugSelectionIndex : (selectionIndex ?? 0)
        let page = CandidatePage(count: count, selection: current)
        guard let target = page.destination(delta: delta, byPage: byPage,
                                            preferredRow: debug ? debugPreferredPageRow : preferredPageRow,
                                            cycle: Config.CycleCandidates().value) else { return }
        if debug {
            debugSelectionIndex = target.index
            debugPreferredPageRow = target.preferredRow
        } else {
            selectionIndex = target.index
            preferredPageRow = target.preferredRow
            manuallySelectedCandidate = true
        }
    }

    /// Selects a printed number on the current page. Zero means the tenth row.
    @discardableResult
    public func requestSelectingNumber(_ number: Int) -> Bool {
        guard !shouldShowDebugCandidateWindow else { return false }
        guard let count = self.candidates?.count, count > 0,
              let index = CandidatePage(count: count, selection: self.selectionIndex ?? 0).row(forNumber: number) else {
            return false
        }
        if index != (self.selectionIndex ?? 0) {
            self.selectionIndex = index
            self.preferredPageRow = index % CandidatePage.size
            self.manuallySelectedCandidate = true
        }
        return true
    }

    @MainActor
    public func requestSelectingAdditionalCandidates() {
        guard self.postConversion == nil, !self.isSelectingPrediction else { return }
        self.showAdditionalCandidatesIfNeeded()
        guard self.isShowingAdditionalCandidates else {
            return
        }
        self.selectionIndex = 0
        self.preferredPageRow = nil
    }

    public func requestSelectingRow(_ index: Int) {
        if shouldShowDebugCandidateWindow {
            guard debugCandidates.indices.contains(index) else { return }
            debugSelectionIndex = index
            debugPreferredPageRow = index % CandidatePage.size
            return
        }
        guard let count = self.candidates?.count, (0..<count).contains(index) else { return }
        guard index != (self.selectionIndex ?? 0) else { return }
        self.manuallySelectedCandidate = true
        self.selectionIndex = index
        self.preferredPageRow = index % CandidatePage.size
    }

    public func requestSelectingSuggestionRow(_ row: Int) {
        suggestSelectionIndex = row
    }

    public func stopSuggestionSelection() {
        self.selectionIndex = nil
    }

    public func requestResettingSelection() {
        self.manuallySelectedCandidate = false
        self.selectionIndex = nil
        self.preferredPageRow = nil
        self.resetAdditionalCandidates()
    }

    public var selectedCandidate: Candidate? {
        if let candidates, candidates.indices.contains(self.selectionIndex ?? 0),
           self.selectionIndex != nil || shouldShowCandidateWindow {
            return candidates[self.selectionIndex ?? 0]
        }
        return nil
    }

    public func getCurrentCandidateWindow(inputState: InputState) -> CandidateWindow {
        switch inputState {
        case .none, .previewing, .replaceSuggestion, .attachDiacritic, .unicodeInput:
            return .hidden
        case .composing:
            if self.shouldShowCandidateWindow, !self.liveConversionEnabled, let firstCandidate = self.rawCandidates?.mainResults.first {
                return .composing([firstCandidate], selectionIndex: 0)
            } else {
                return .hidden
            }
        case .selecting:
            if self.shouldShowDebugCandidateWindow {
                return .selecting(debugCandidates, selectionIndex: debugCandidates.indices.contains(debugSelectionIndex) ? debugSelectionIndex : nil)
            } else if self.shouldShowCandidateWindow, let candidates, !candidates.isEmpty {
                return .selecting(candidates, selectionIndex: self.selectionIndex ?? 0)
            } else {
                return .hidden
            }
        }
    }

    public struct MarkedText: Sendable, Equatable, Hashable, Sequence {
        public enum FocusState: Sendable, Equatable, Hashable {
            case focused
            case unfocused
            case none
        }

        public struct Element: Sendable, Equatable, Hashable {
            public var content: String
            public var focus: FocusState
        }
        var text: [Element]

        public var selectionRange: NSRange

        public init(text: [Element], selectionRange: NSRange) {
            self.text = text
            self.selectionRange = selectionRange
        }

        public func makeIterator() -> Array<Element>.Iterator {
            text.makeIterator()
        }

        var isEmpty: Bool {
            self.text.isEmpty
        }
    }

    @MainActor
    public func getModifiedRubyCandidate(inputState: InputState, _ transform: (String) -> String) -> Candidate {
        let (ruby, composingCount): (String, ComposingCount) = switch inputState {
        case .selecting:
            if let selectedRuby = selectedCandidate?.data.map({ $0.ruby }).joined() {
                // `selectedCandidate.data` の全ての `ruby` を連結して返す
                (selectedRuby, .surfaceCount(selectedRuby.count))
            } else {
                // 選択範囲なしの場合はconvertTargetを返す
                (self.convertTarget, .inputCount(self.composingText.input.count))
            }
        case .composing, .previewing, .none, .replaceSuggestion, .attachDiacritic, .unicodeInput:
            (self.convertTarget, .inputCount(self.composingText.input.count))
        }
        let candidateText = transform(ruby)
        return Candidate(
            text: candidateText,
            value: 0,
            composingCount: composingCount,
            lastMid: 0,
            data: [DicdataElement(
                word: candidateText,
                ruby: ruby,
                cid: CIDData.固有名詞.cid,
                mid: MIDData.一般.mid,
                value: 0
            )]
        )
    }

    @MainActor
    public func getModifiedRomanCandidate(inputState: InputState = .composing, _ transform: (String) -> String) -> Candidate {
        let targetComposingText: ComposingText
        switch inputState {
        case .selecting:
            var input = self.focusedInput()
            if clauses == nil, let candidate = selectedCandidate {
                let length = consumedReadingCount(of: candidate)
                _ = input.moveCursorFromCursorPosition(count: length - input.convertTargetCursorPosition)
            }
            targetComposingText = input.prefixToCursorPosition()
        case .composing, .previewing, .none, .replaceSuggestion, .attachDiacritic, .unicodeInput:
            targetComposingText = self.composingText
        }
        let inputString = targetComposingText.input.map(\.piece).inputString(preferIntention: false)
        let composingCount: ComposingCount = inputState == .selecting
            ? .surfaceCount(targetComposingText.convertTarget.count) : .inputCount(targetComposingText.input.count)
        let candidateText = transform(inputString)
        let candidate = Candidate(
            text: candidateText,
            value: 0,
            composingCount: composingCount,
            lastMid: 0,
            data: [DicdataElement(
                word: candidateText,
                ruby: inputString,
                cid: CIDData.固有名詞.cid,
                mid: MIDData.一般.mid,
                value: 0
            )]
        )
        return candidate
    }

    @MainActor
    private func createAdditionalCandidates() -> [CandidatePresentation] {
        let candidates: [(candidate: Candidate, annotationText: String?)] = [
            (self.getModifiedRomanCandidate(inputState: .selecting) { $0 }, "英数"),
            (self.getModifiedRomanCandidate(inputState: .selecting) { $0.applyingTransform(.fullwidthToHalfwidth, reverse: true) ?? $0 }, "全角英数"),
            (self.getModifiedRubyCandidate(inputState: .selecting) { $0.toKatakana().applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? $0 }, "半角カナ"),
            (self.getModifiedRubyCandidate(inputState: .selecting) { $0.toKatakana() }, "カタカナ"),
            (self.getModifiedRubyCandidate(inputState: .selecting) { $0.toHiragana() }, "ひらがな")
        ]
        return candidates.map {
            .init(
                candidate: $0.candidate,
                displayContext: .init(annotationText: $0.annotationText)
            )
        }
    }

    @MainActor
    private func showAdditionalCandidatesIfNeeded() {
        if self.isShowingAdditionalCandidates {
            return
        }
        guard !self.convertTarget.isEmpty else {
            self.resetAdditionalCandidates()
            return
        }
        let candidates = self.createAdditionalCandidates()
        guard !candidates.isEmpty else {
            self.resetAdditionalCandidates()
            return
        }
        self.additionalCandidates = candidates
        self.isShowingAdditionalCandidates = true
    }

    private func resetAdditionalCandidates() {
        self.isShowingAdditionalCandidates = false
        self.additionalCandidates = []
    }

    @MainActor
    public func commitMarkedText(inputState: InputState, learn: Bool = true, deferATOKLearning: Bool = false) -> String {
        let markedText = self.getCurrentMarkedText(inputState: inputState)
        let text = markedText.reduce(into: "") {$0.append(contentsOf: $1.content)}
        if learn, let clauses, clauses.parts.count > 1, manuallySelectedCandidate,
           selectedCandidate?.text != clauses.current.choice.text,
           !clauses.isReconversion {
            beginPhraseConnectionEdit(explicitBoundaryEdit: true)
        }
        if learn, let candidate = candidateToCommit(in: inputState, text: text), text.hasPrefix(candidate.text) {
            self.recordCandidateCommit(candidate, deferATOKLearning: deferATOKLearning)
            recordRecentConversion(reading: convertTarget, candidate: candidate, committedText: text,
                                   deferATOKLearning: deferATOKLearning)
            if text == candidate.text, let clauses {
                var parts = clauses.parts
                if let selectedCandidate { parts[clauses.focus].choice = selectedCandidate }
                recordPhraseParts(parts, committedText: text)
            } else if text == candidate.text {
                recordPhrasePart(reading: convertTarget, candidate: candidate)
            } else {
                phraseConnectionLearning.reset(sourceID: phraseSourceID)
            }
        } else {
            phraseConnectionLearning.reset(sourceID: phraseSourceID)
        }
        self.stopComposition()
        return text
    }

    private func candidateToCommit(in state: InputState, text: String) -> Candidate? {
        if let clauses {
            return clauses.joined(selected: selectedCandidate, throughFocus: false, inputCount: composingText.input.count)
        }
        if state == .selecting || self.postConversion != nil { return self.selectedCandidate }
        // 全文を表示したまま確定したときは、一覧用に絞り込む前の候補を学習する。
        let displayed = state == .previewing ? previewCandidate : (state == .composing ? liveDisplayedCandidate : nil)
        if let displayed, displayed.text == text,
           composingText.isWholeComposingText(composingCount: displayed.composingCount) {
            return displayed
        }
        return self.candidates?.first { $0.text == text }
    }

    // サジェスト候補を設定するメソッド
    public func setReplaceSuggestions(_ candidates: [Candidate]) {
        self.replaceSuggestions = candidates
        self.suggestSelectionIndex = nil
    }

    // サジェスト候補の選択状態をリセット
    public func resetSuggestionSelection() {
        suggestSelectionIndex = nil
    }

    public func requestTypoCorrectionPredictionCandidates() -> [PredictionCandidate] {
        guard Config.DebugTypoCorrection().value else {
            return []
        }
        guard let backspaceAdjustedPredictionCandidate else {
            return []
        }
        return [backspaceAdjustedPredictionCandidate]
    }

    public static func preferredPredictionCandidates(
        typoCorrectionCandidates: [PredictionCandidate],
        predictionCandidates: [PredictionCandidate]
    ) -> [PredictionCandidate] {
        if !typoCorrectionCandidates.isEmpty {
            return typoCorrectionCandidates
        }
        return predictionCandidates
    }

    public static func shouldPresentTypoCorrectionPredictionCandidate(
        candidateDisplayText: String,
        previousComposingDisplayText: String
    ) -> Bool {
        // 削除前の previousComposingText と同じ表示候補は、訂正候補としては提示しない。
        candidateDisplayText != previousComposingDisplayText
    }

    static func predictions(for target: String, from candidates: [Candidate]) -> [Candidate] {
        var seen = Set<String>()
        return Array(candidates.filter {
            !$0.text.isEmpty && makePredictionCandidate(currentTarget: target, candidate: $0) != nil
                && seen.insert($0.text).inserted
        }.prefix(3))
    }

    // 入力途中の読みはそのまま残す。選択を取り消せば、未完成のローマ字も復元できる。
    @MainActor
    public func selectPrediction(last: Bool) -> Bool {
        guard hasATOKPredictions else { return false }
        self.cancelTypoPreparation()
        self.conversionStartComposingText = self.composingText
        self.resetAdditionalCandidates()
        self.predictionChoices = atokPredictions.map { candidate in
            var choice = candidate
            choice.composingCount = .inputCount(self.composingText.input.count)
            return choice
        }
        self.selectionIndex = last ? atokPredictions.count - 1 : 0
        self.shouldShowCandidateWindow = true
        return true
    }

    public func requestPredictionCandidates() -> [PredictionCandidate] {
        if hasATOKPredictions {
            return atokPredictions.compactMap { Self.makePredictionCandidate(currentTarget: convertTarget, candidate: $0) }
        }
        guard let candidate = self.firstPredictionCandidate(),
              let prediction = Self.makePredictionCandidate(currentTarget: self.composingText.convertTarget, candidate: candidate) else {
            return []
        }
        return [prediction]
    }

    private func firstPredictionCandidate() -> Candidate? {
        guard Config.KeyOperationStyle().value == .standard, Config.DebugPredictiveTyping().value else {
            return nil
        }

        let target = self.composingText.convertTarget
        guard !target.isEmpty else {
            return nil
        }

        guard let rawCandidates else {
            return nil
        }

        return rawCandidates.predictionResults.first {
            Self.makePredictionCandidate(currentTarget: target, candidate: $0) != nil
        }
    }

    static func makePredictionCandidate(
        currentTarget: String,
        candidate: Candidate
    ) -> PredictionCandidate? {
        var matchTarget = currentTarget
        var deleteCount = 0
        if let last = matchTarget.last,
           last.unicodeScalars.allSatisfy({ $0.isASCII && CharacterSet.letters.contains($0) }) {
            matchTarget.removeLast()
            deleteCount = 1
        }
        guard matchTarget.count >= 2 else {
            return nil
        }

        let readingHiragana = candidate.data.map(\.ruby).joined().toHiragana()
        let matchTargetHiragana = matchTarget.toHiragana()
        guard readingHiragana.hasPrefix(matchTargetHiragana) else {
            return nil
        }
        guard matchTargetHiragana.count < readingHiragana.count else {
            return nil
        }

        let appendText = String(readingHiragana.dropFirst(matchTargetHiragana.count))
        guard !appendText.isEmpty else {
            return nil
        }

        return .init(displayText: candidate.text, appendText: appendText, deleteCount: deleteCount)
    }

    @MainActor
    public func acceptPredictionCandidate() {
        if let prediction = self.requestTypoCorrectionPredictionCandidates().first {
            self.acceptTypoCorrectionPredictionCandidate(prediction)
        } else if let candidate = self.firstPredictionCandidate() {
            self.acceptPredictionCandidate(candidate)
        }
    }

    @MainActor
    func acceptPredictionCandidate(_ candidate: Candidate) {
        guard self.withConverter({ $0.acceptPredictionCandidate(candidate, composingText: &self.composingText) }) else {
            return
        }
        self.lastInputStyle = .direct
        self.lastOperation = .insert
        self.shouldShowCandidateWindow = !self.liveConversionEnabled
        self.updateRawCandidate()
    }

    @MainActor
    func acceptTypoCorrectionPredictionCandidate(_ prediction: PredictionCandidate) {
        if prediction.deleteCount > 0 {
            self.deleteBackwardFromCursorPosition(count: prediction.deleteCount)
        }
        if !prediction.appendText.isEmpty {
            self.insertAtCursorPosition(prediction.appendText, inputStyle: .direct)
        }
    }

    @MainActor
    private func cancelTypoPreparation() {
        self.typoPreparation?.cancel()
        self.typoPreparation = nil
        self.preparedTypoCorrection = nil
    }

    @MainActor
    private func prepareTypoCorrection() {
        self.cancelTypoPreparation()
        guard self.context.useZenzai, Config.DebugTypoCorrection().value,
              self.composingText.isAtEndIndex, !self.composingText.isEmpty else {
            return
        }

        let composing = self.composingText
        let inputStyle = self.lastInputStyle
        let leftSideContext = self.getCleanLeftSideContext(maxCount: ContextLength.conversion) ?? ""
        let weightURL = self.typoCorrectionWeightURL
        let compositionID = self.typoCompositionID
        self.typoPreparation = Task(priority: .userInitiated) { [weak self] in
            let correctedReading = await ZenzTypoCorrectionWorker.shared.prepare(
                weightURL: weightURL, compositionID: compositionID,
                composingText: composing, inputStyle: inputStyle, leftSideContext: leftSideContext
            )
            guard !Task.isCancelled, let self, let correctedReading,
                  self.typoCompositionID == compositionID, self.composingText.input == composing.input,
                  self.composingText.isAtEndIndex, self.lastInputStyle == inputStyle else {
                return
            }
            self.preparedTypoCorrection = .init(
                input: composing.input, inputStyle: inputStyle,
                leftSideContext: leftSideContext, correctedReading: correctedReading
            )
        }
    }

    @MainActor
    private func convertedText(reading: String, leftSideContext: String?) -> String? {
        var composingText = ComposingText()
        composingText.insertAtCursorPosition(reading, inputStyle: .direct)

        let result = self.withConverter { converter in
            converter.requestCandidates(
                composingText,
                options: options(
                    leftSideContext: leftSideContext,
                    rightSideContext: nil,
                    requestRichCandidates: false,
                    requireJapanesePrediction: .disabled,
                    requireEnglishPrediction: .disabled
                )
            )
        }
        return result.mainResults.first?.text
    }

    @MainActor
    private func makeBackspaceTypoCorrectionLock(
        correctedReading: String,
        previousReading: String,
        leftSideContext: String
    ) -> BackspaceTypoCorrectionLock? {
        guard correctedReading != previousReading.toHiragana() else {
            return nil
        }
        let correctedDisplayText = self.convertedText(reading: correctedReading, leftSideContext: leftSideContext) ?? correctedReading
        let previousComposingDisplayText = self.convertedText(reading: previousReading, leftSideContext: leftSideContext) ?? previousReading
        guard Self.shouldPresentTypoCorrectionPredictionCandidate(
            candidateDisplayText: correctedDisplayText,
            previousComposingDisplayText: previousComposingDisplayText
        ) else {
            return nil
        }

        return .init(displayText: correctedDisplayText, targetReading: correctedReading)
    }

    static func makeBackspaceTypoCorrectionPredictionCandidate(
        currentConvertTarget: String,
        targetReading: String,
        displayText: String
    ) -> PredictionCandidate? {
        let operation = Self.makeSuffixEditOperation(from: currentConvertTarget, to: targetReading)
            ?? Self.makeSuffixEditOperation(from: currentConvertTarget.toHiragana(), to: targetReading)
        guard let operation else {
            return nil
        }
        return .init(displayText: displayText, appendText: operation.appendText, deleteCount: operation.deleteCount)
    }

    private static func makeSuffixEditOperation(from currentText: String, to targetText: String) -> (appendText: String, deleteCount: Int)? {
        let sharedPrefixLength = zip(currentText, targetText).prefix(while: ==).count
        let deleteCount = currentText.count - sharedPrefixLength
        let appendText = String(targetText.dropFirst(sharedPrefixLength))
        guard deleteCount > 0 || !appendText.isEmpty else {
            return nil
        }
        return (appendText, deleteCount)
    }

    public func getCurrentMarkedText(inputState: InputState) -> MarkedText {
        if let clauses, inputState == .previewing || inputState == .selecting {
            let prefix = clauses.prefix
            let focused = self.selectedCandidate?.text ?? clauses.current.choice.text
            return MarkedText(text: [
                .init(content: prefix, focus: .unfocused),
                .init(content: focused, focus: .focused),
                .init(content: clauses.suffix, focus: .unfocused)
            ], selectionRange: NSRange(location: prefix.utf16.count + focused.utf16.count, length: 0))
        }
        switch inputState {
        case .none, .attachDiacritic:
            return MarkedText(text: [], selectionRange: .notFound)
        case .composing:
            if let start = self.temporaryEnglishStart {
                let text = self.convertTarget
                let before = self.composingText.convertTargetBeforeCursor
                return MarkedText(text: [
                    .init(content: String(before.prefix(start)), focus: .none),
                    .init(content: String(before.dropFirst(start)), focus: .unfocused),
                    .init(content: String(text.dropFirst(before.count)), focus: .none)
                ], selectionRange: NSRange(location: before.utf16.count, length: 0))
            }
            let text = self.liveDisplayedCandidate?.text ?? self.convertTarget
            let cursor: NSRange = self.composingText.isAtEndIndex
                ? .notFound
                : NSRange(location: self.composingText.convertTargetBeforeCursor.utf16.count, length: 0)
            return MarkedText(text: [.init(content: text, focus: .none)], selectionRange: cursor)
        case .previewing:
            if self.postConversion != nil {
                return self.getCurrentMarkedText(inputState: .selecting)
            }
            if let fullCandidate = self.previewCandidate {
                return MarkedText(text: [.init(content: fullCandidate.text, focus: .none)], selectionRange: .notFound)
            } else {
                return MarkedText(text: [.init(content: self.composingText.convertTarget, focus: .none)], selectionRange: .notFound)
            }
        case .selecting:
            if let candidates, !candidates.isEmpty {
                let index = candidates.indices.contains(self.selectionIndex ?? 0) ? (self.selectionIndex ?? 0) : 0
                var afterComposingText = self.composingText
                afterComposingText.prefixComplete(composingCount: candidates[index].composingCount)
                return MarkedText(
                    text: [
                        .init(content: candidates[index].text, focus: .focused),
                        .init(content: afterComposingText.convertTarget, focus: .unfocused)
                    ],
                    selectionRange: NSRange(location: candidates[index].text.utf16.count, length: 0)
                )
            } else {
                return MarkedText(text: [.init(content: self.composingText.convertTarget, focus: .none)], selectionRange: .notFound)
            }
        case .replaceSuggestion:
            // サジェスト候補の選択状態を独立して管理
            if let index = suggestSelectionIndex,
               replaceSuggestions.indices.contains(index) {
                return MarkedText(
                    text: [.init(content: replaceSuggestions[index].text, focus: .focused)],
                    selectionRange: NSRange(location: replaceSuggestions[index].text.count, length: 0)
                )
            } else {
                return MarkedText(
                    text: [.init(content: composingText.convertTarget, focus: .none)],
                    selectionRange: .notFound
                )
            }
        case .unicodeInput(let codePoint):
            // Unicode入力モード: "U+" + コードポイントを表示
            let displayText = "U+" + codePoint
            return MarkedText(
                text: [.init(content: displayText, focus: .none)],
                selectionRange: NSRange(location: displayText.count, length: 0)
            )
        }
    }
}

extension SegmentsManager {
    /// 元のキー列を残したまま、注目文節だけを後変換に渡す。
    private func focusedInput() -> ComposingText {
        guard let clauses else { return composingText }
        var input = composingText
        if clauses.start > 0 { input.prefixComplete(composingCount: .surfaceCount(clauses.start)) }
        _ = input.moveCursorFromCursorPosition(count: clauses.current.reading.count - input.convertTargetCursorPosition)
        return input.prefixToCursorPosition()
    }

    /// 確定直後だけ保持する。再変換時にも元のキー列・手で直した区切り・選択表記を使う。
    public struct ATOKCommit {
        public let text: String
        public var canLearnBackspace: Bool { correctionSource != nil }
        public var canAnchorRepairedReading: Bool {
            cancelledReading != nil && repairCandidate != nil && text.last.map(ATOKReconversion.isKana) == true
        }
        fileprivate let id = UUID()
        fileprivate let sourceID: String
        fileprivate let sequence: Int
        fileprivate let committedAt: Date
        fileprivate let cancelledReading: (reading: String, at: Date, generation: Int)?
        fileprivate let reading: String
        fileprivate let repairCandidate: Candidate?
        fileprivate let input: ComposingText
        fileprivate let original: ComposingText
        fileprivate let style: InputStyle
        fileprivate let session: ATOKClauses?
        fileprivate let englishStart: Int?
        fileprivate let correctionSource: Candidate?
    }

    @MainActor
    public func atokCommit(in state: InputState, submitting candidate: Candidate? = nil, learn: Bool = true) -> ATOKCommit? {
        guard !isEmpty, convertTarget.utf16.count <= ATOKReconversion.limit else { return nil }
        if let candidate, !composingText.isWholeComposingText(composingCount: candidate.composingCount) { return nil }
        let text = candidate?.text ?? getCurrentMarkedText(inputState: state).map(\.content).joined()
        guard !text.isEmpty, text.utf16.count <= ATOKReconversion.limit else { return nil }
        var session = clauses
        if var saved = session {
            if let selectedCandidate { saved.parts[saved.focus].choice = selectedCandidate }
            saved.alternatives = []
            session = saved
        } else if state != .composing || text != convertTarget {
            let selected = candidate ?? selectedCandidate ?? previewCandidate
            let choice = selected.flatMap { $0.text == text ? $0 : nil }
                ?? ATOKClauses.verbatim(text, reading: convertTarget)
            session = ATOKClauses(parts: [.init(reading: convertTarget, choice: choice)])
        }
        let learningCandidate = learn && Config.Learning().value == .inputAndOutput && temporaryEnglishStart == nil
            ? candidate ?? candidateToCommit(in: state, text: text) : nil
        let correctionSource: Candidate? = learningCandidate.flatMap {
            guard $0.isLearningTarget, $0.text == text, ATOKClauses.isAligned($0, with: convertTarget),
                  text.contains(where: { ATOKReconversion.isKanji($0) || ATOKReconversion.isKana($0) }) else { return nil }
            return $0
        }
        let canEditForm = learn && Config.Learning().value == .inputAndOutput
            && (ATOKCorrectionLearning.spacing(text) != nil || ATOKCorrectionLearning.NumberForm.parse(text) != nil)
        atokCommitSequence += 1
        let cancelledReading = cancelledWholeReading
        cancelledWholeReading = nil
        return ATOKCommit(text: text, sourceID: phraseSourceID, sequence: atokCommitSequence,
                          committedAt: Date(), cancelledReading: cancelledReading, reading: convertTarget,
                          repairCandidate: correctionSource, input: composingText,
                          original: conversionStartComposingText ?? composingText,
                          style: lastInputStyle, session: session, englishStart: temporaryEnglishStart,
                          correctionSource: correctionSource ?? (canEditForm ? ATOKClauses.verbatim(text, reading: convertTarget) : nil))
    }

    /// Check whether the client should track a deletion across two adjacent commits.
    @MainActor
    public func canAttemptRepairedReading(after commits: [ATOKCommit]) -> Bool {
        guard phraseLearningEnabled, commits.count == 2,
              let first = commits.first, let second = commits.last,
              let cancelled = first.cancelledReading,
              cancelled.generation == repairedReadingLearning.generation,
              first.sourceID == phraseSourceID, second.sourceID == phraseSourceID,
              second.sequence == first.sequence + 1, second.sequence == atokCommitSequence,
              second.cancelledReading == nil,
              (0...Self.repairedReadingWindow).contains(Date().timeIntervalSince(cancelled.at)),
              (0...Self.repairedReadingWindow).contains(first.committedAt.timeIntervalSince(cancelled.at)),
              first.text.last.map(ATOKReconversion.isKana) == true,
              second.text.contains(where: ATOKReconversion.isKanji),
              first.repairCandidate != nil, second.repairCandidate != nil,
              cancelled.reading != (first.reading + second.reading).toKatakana() else { return false }
        return true
    }

    @discardableResult
    @MainActor
    public func learnRepairedReading(after commits: [ATOKCommit], keeping text: String) -> Bool {
        guard phraseLearningEnabled, isEmpty, (1...2).contains(commits.count),
              let first = commits.first, let cancelled = first.cancelledReading,
              lastRepairedCommitID != commits.last?.id else { return false }
        let now = Date()
        guard first.sourceID == phraseSourceID,
              cancelled.generation == repairedReadingLearning.generation,
              commits.last?.sequence == atokCommitSequence,
              commits.count == 1 || commits.last?.cancelledReading == nil,
              (0...Self.repairedReadingWindow).contains(first.committedAt.timeIntervalSince(cancelled.at)),
              (0...Self.repairedReadingWindow).contains(now.timeIntervalSince(cancelled.at)) else { return false }

        for (index, commit) in commits.enumerated() {
            guard commit.sourceID == phraseSourceID,
                  (0...Self.repairedReadingWindow).contains(now.timeIntervalSince(commit.committedAt)),
                  let candidate = commit.repairCandidate,
                  candidate.isLearningTarget, candidate.text == commit.text,
                  candidate.data.map(\.word).joined() == commit.text,
                  ATOKClauses.isAligned(candidate, with: commit.reading),
                  !ATOKCorrectionLearning.isNameLike(candidate),
                  candidate.data.allSatisfy({ ![CIDData.人名姓.cid, CIDData.人名名.cid, CIDData.人名一般.cid].contains($0.lcid)
                      && !$0.metadata.contains(.isFromUserDictionary) }),
                  RepairedReadingLearning.validReading(commit.reading) != nil else { return false }
            if index > 0 {
                let previous = commits[index - 1]
                guard commit.sequence == previous.sequence + 1,
                      commit.committedAt >= previous.committedAt else { return false }
            }
        }

        let original = commits.map(\.text).joined()
        guard original != text, original.count <= 32, (2...32).contains(text.count),
              text.contains(where: ATOKReconversion.isKanji),
              text.allSatisfy({ ATOKReconversion.isKana($0) || ATOKReconversion.isKanji($0) }) else { return false }
        let originalCharacters = Array(original)
        let editedCharacters = Array(text)
        let prefixCount = zip(originalCharacters, editedCharacters).prefix { $0.0 == $0.1 }.count
        let suffixCount = zip(originalCharacters.reversed(), editedCharacters.reversed()).prefix { $0.0 == $0.1 }.count
        guard prefixCount > 0, suffixCount > 0,
              prefixCount + suffixCount == editedCharacters.count,
              prefixCount + suffixCount < originalCharacters.count else { return false }
        let removed = originalCharacters[prefixCount..<(originalCharacters.count - suffixCount)]
        guard removed.allSatisfy(ATOKReconversion.isKana),
              commits.count == 1 || prefixCount + removed.count <= first.text.count,
              RepairedReadingLearning.validReading(cancelled.reading) != nil,
              cancelled.reading != commits.map(\.reading).joined().toKatakana() else { return false }
        let saved = repairedReadingLearning.record(reading: cancelled.reading, surface: text)
        if saved { lastRepairedCommitID = commits.last?.id }
        return saved
    }

    @discardableResult
    @MainActor
    public func learnATOKBackspace(_ commit: ATOKCommit, keeping text: String) -> Bool {
        let repaired = learnRepairedReading(after: [commit], keeping: text)
        guard Config.Learning().value == .inputAndOutput, isEmpty, let source = commit.correctionSource else { return repaired }
        do {
            if let rule = (Config.ATOKSpaceWidth().value == .learned ? ATOKCorrectionLearning.spacingCorrection(from: commit.text, to: text) : nil)
                ?? (Config.ATOKDigitWidth().value == .learned ? ATOKCorrectionLearning.numberCorrection(from: commit.text, to: text) : nil) {
                if let (id, previous) = lastATOKFormEdit, id == commit.id, previous == rule { return repaired }
                try ATOKCorrectionLearning.record(rule, in: self.azooKeyMemoryDir)
                lastATOKFormEdit = (commit.id, rule)
                _ = recentConversionLearning.forget(reading: commit.reading, surface: commit.text)
                return true
            }
            let reading = source.data.map(\.ruby).joined().toKatakana()
            let corrected = ATOKBackspaceLearning.Entry(reading: reading, text: text).candidate(composingCount: .surfaceCount(reading.count))
            let insertedKana = text.filter(ATOKReconversion.isKana).toKatakana()
            var available = reading[...]
            for kana in insertedKana {
                guard let index = available.firstIndex(of: kana) else { return repaired }
                available = available[available.index(after: index)...]
            }
            guard let entry = ATOKBackspaceLearning.correction(of: source, keeping: text)
                ?? ATOKBackspaceLearning.spellingVariant(corrected, of: source, reading: reading) else { return repaired }
            try ATOKBackspaceLearning.prefer(entry, in: self.azooKeyMemoryDir)
            let converter = self.kanaKanjiConverter
            let session = converter.createSession()
            defer { converter.removeSession(session) }
            try converter.withSession(session) {
                converter.updateLearningData(entry.candidate(composingCount: .surfaceCount(entry.reading.count)))
            }
            _ = recentConversionLearning.forget(reading: commit.reading, surface: commit.text)
            return true
        } catch {
            self.appendDebugMessage("確定後の削除による優先候補を学習できませんでした")
            return repaired
        }
    }

    @MainActor private func preferredATOKBackspaceEntry(for reading: String) -> ATOKBackspaceLearning.Entry? {
        guard Config.Learning().value != .nothing, Config.ATOKPreferLearnedSpelling().value, !reading.isEmpty else { return nil }
        let key = reading.toKatakana()
        return try? ATOKBackspaceLearning.preferences(in: self.azooKeyMemoryDir).first {
            guard $0.reading == key else { return false }
            let fixedDot = Config.ATOKSymbolOverrides().value["/"]
            return !(fixedDot == .halfDot && $0.text.contains("・")) && !(fixedDot == .japanese && $0.text.contains("･"))
        }
    }

    private static func prioritizingATOKBackspace(_ entry: ATOKBackspaceLearning.Entry,
                                                   in candidates: [Candidate], count: ComposingCount) -> [Candidate] {
        let preferred = candidates.first { $0.text == entry.text && ATOKClauses.isAligned($0, with: entry.reading) }
            ?? entry.candidate(composingCount: count)
        return [preferred] + candidates.filter { $0.text != entry.text }
    }

    @MainActor
    public func restoreATOKCommit(_ commit: ATOKCommit, showChoices: Bool) -> InputState {
        if let lastAutoLearnedCommit, commit.sourceID == phraseSourceID,
           commit.sequence == lastAutoLearnedCommit.sequence {
            try? AutoLearnedUserDictionary.forget(reading: lastAutoLearnedCommit.entry.reading,
                                                   surface: lastAutoLearnedCommit.entry.surface,
                                                   in: azooKeyMemoryDir)
            self.lastAutoLearnedCommit = nil
        }
        stopComposition()
        pendingATOKLearning = nil
        pendingRecentConversion = nil
        atokReopened = (commit.text, showChoices ? ATOKCorrectionLearning.Context.classify(getCleanRightSideContext(maxCount: 12) ?? "") : nil)
        composingText = commit.input
        lastInputStyle = commit.style
        temporaryEnglishStart = commit.englishStart
        clauses = commit.session
        if clauses == nil {
            lastOperation = .delete
            guard showChoices else { return .composing }
            clauses = ATOKClauses(parts: [.init(reading: convertTarget,
                choice: ATOKClauses.verbatim(commit.text, reading: convertTarget))])
        }
        conversionStartComposingText = commit.original
        clauses?.isReconversion = showChoices
        if showChoices { loadClauseChoices() }
        return showChoices ? .selecting : .previewing
    }

    /// 既存の文章を変更するのは候補を選んだあと。最初は選択された表記のまま提示する。
    @MainActor
    public func reconvertATOK(_ text: String) -> Bool {
        guard isEmpty, let reading = ATOKReconversion.reading(for: text) else { return false }
        atokReopened = (text, ATOKCorrectionLearning.Context.classify(getCleanRightSideContext(maxCount: 12) ?? ""))
        let references = dictionaryClauses(reading)
        let matching = references.first { $0.text == text && ATOKClauses.isAligned($0, with: reading) }
        let choice = matching ?? ATOKClauses.verbatim(text, reading: reading)
        let parts: [ATOKClauses.Part]
        if ATOKCorrectionLearning.NumberForm.parse(text) != nil || ATOKCorrectionLearning.spacing(text) != nil {
            parts = [.init(reading: reading, choice: choice)]
        } else {
            parts = ATOKClauses.restoringBoundaries(of: choice, reading: reading, alternatives: references,
                                                   isUnsegmentedText: matching == nil)
        }
        composingText.insertAtCursorPosition(reading, inputStyle: .direct)
        conversionStartComposingText = composingText
        clauses = ATOKClauses(parts: parts, original: choice, isReconversion: true)
        loadClauseChoices()
        return true
    }

    @discardableResult
    @MainActor private func applyATOKCorrectionRules(to candidates: inout [Candidate], reading: String,
                                                     inputCount: Int, following: String) -> Candidate? {
        guard Config.Learning().value != .nothing, Config.ATOKPreferLearnedSpelling().value,
              let saved = try? ATOKCorrectionLearning.observations(in: self.azooKeyMemoryDir) else { return nil }
        let active = saved.lazy.filter { $0.confirmations >= 2 }.map(\.rule)
        let ruby = reading.toKatakana()
        let count = ComposingCount.inputCount(inputCount)
        var preferred: String?
        if active.contains(where: { if case .contextual = $0 { return true }; return false }),
           let scope = ATOKCorrectionLearning.Context.forClause(candidates.first?.text ?? "", following: following) {
            preferred = active.compactMap { rule -> String? in
                if case .contextual(ruby, scope, let text) = rule { return text }
                return nil
            }.first
        }
        if let first = candidates.first, preferred == nil {
            if Config.ATOKDigitWidth().value == .learned, let number = ATOKCorrectionLearning.NumberForm.parse(first.text),
               let style = active.compactMap({ rule -> ATOKCorrectionLearning.NumberStyle? in
                   if case .number(number.use, let style) = rule { return style }
                   return nil
               }).first {
                preferred = number.render(style)
            } else if Config.ATOKSpaceWidth().value == .learned, let (direction, _) = ATOKCorrectionLearning.spacing(first.text),
                      let separated = active.compactMap({ rule -> Bool? in
                          if case .boundary(direction, let separated) = rule { return separated }
                          return nil
                      }).first {
                preferred = ATOKCorrectionLearning.applyingSpacing(to: first.text, separated: separated,
                                                                   fullWidth: learnedATOKSymbolWidths[" "] ?? false)
            }
        }
        let promoted = preferred.map { text in
            var choice = candidates.first { $0.text == text && ATOKClauses.isAligned($0, with: ruby) }
                ?? ATOKClauses.verbatim(text, reading: ruby)
            choice.composingCount = count
            candidates.removeAll { $0.text == text }
            candidates.insert(choice, at: 0)
            return choice
        }
        if let corrected = atokCorrectedReading(for: reading),
           var hint = dictionaryClauses(corrected).first(where: { $0.text == corrected && !ATOKCorrectionLearning.isNameLike($0) }) {
            hint.composingCount = count
            hint.isLearningTarget = false
            candidates.removeAll { $0.text == hint.text }
            candidates.insert(hint, at: min(2, candidates.count))
        }
        return promoted
    }

    @MainActor private func atokCorrectedReading(for reading: String) -> String? {
        guard Config.Learning().value != .nothing, Config.ATOKPreferLearnedSpelling().value,
              let saved = try? ATOKCorrectionLearning.observations(in: self.azooKeyMemoryDir) else { return nil }
        let ruby = reading.toKatakana()
        for observation in saved where observation.confirmations >= 2 {
            if case .reading(ruby, let corrected) = observation.rule { return corrected }
        }
        return nil
    }

    public var focusedClauseOffset: Int { clauses?.prefix.utf16.count ?? 0 }

    @MainActor
    public func beginATOKClauses(preferredCandidate: Candidate? = nil) {
        guard clauses == nil, !isPostConverting, !isSelectingPrediction,
              !didExperienceSegmentEdition else { return }
        if atokCorrectedReading(for: convertTarget) != nil { return }
        if let parts = ATOKClauses.separatingMiddleDots(in: convertTarget, splitText: { reading in
            let choice = clauseCandidates(reading, rich: false).first ?? ATOKClauses.verbatim(reading, reading: reading)
            return ATOKClauses.split(choice, reading: reading)
        }) {
            clauses = ATOKClauses(parts: parts)
            requestResettingSelection()
            return
        }
        guard var preview = preferredCandidate.flatMap({ candidate in
            composingText.isWholeComposingText(composingCount: candidate.composingCount)
                && ATOKClauses.isAligned(candidate, with: convertTarget) ? candidate : nil
        }) ?? previewCandidate else { return }
        // A short reading can be parsed as a lone particle followed by an unrelated word.
        // Prefer a dictionary-wide noun + particle only for that narrow shape.
        if (3...4).contains(convertTarget.count), "をがはのにでと".contains(convertTarget.last ?? " ") {
            let initial = ATOKClauses.split(preview, reading: convertTarget)
            if initial.count > 1, initial[0].reading.count == 1,
               initial[0].choice.text == initial[0].reading {
                if let whole = dictionaryClauses(convertTarget).first(where: { candidate in
                    ATOKClauses.isAligned(candidate, with: convertTarget)
                        && candidate.text != preview.text
                        && candidate.text.hasSuffix(String(convertTarget.suffix(1)))
                        && ATOKClauses.split(candidate, reading: convertTarget).count == 1
                }) {
                    preview = whole
                }
            }
        }
        var parts: [ATOKClauses.Part]
        if convertTarget.count >= 4, ATOKClauses.isAligned(preview, with: convertTarget),
           preview.data.contains(where: { $0.metadata.contains(.isLearned) }) {
            let references = dictionaryClauses(convertTarget)
            parts = ATOKClauses.restoringBoundaries(of: preview, reading: convertTarget, alternatives: references)
        } else {
            parts = ATOKClauses.split(preview, reading: convertTarget)
        }
        let originalCount = parts.count
        if convertTarget.count >= 4, ATOKClauses.isAligned(preview, with: convertTarget),
           !recentConversionLearning.hasPreference(for: convertTarget) {
            parts = ContextualHomophones.refineSplit(parts, original: preview, reading: convertTarget)
            parts = StandardPhrases.grouping(parts)
            parts = CounterPhrases.refine(parts)
            parts = BoundaryCollocations.refine(parts)
        }
        if originalCount == 1, parts.first?.choice.text == preview.text {
            // The full preview can be a single word even when the converter's first
            // prefix result is shorter. Keep that visible full-range choice selectable.
            let firstCount = restrictedRawCandidates?.first.map(consumedReadingCount(of:)) ?? convertTarget.count
            let isWholeParticlePhrase = "をがはのにでと".contains(convertTarget.last ?? " ")
                && preview.text.hasSuffix(String(convertTarget.suffix(1)))
                && preview.text != convertTarget
            guard firstCount < convertTarget.count,
                  (isWholeParticlePhrase
                   || rawCandidates.flatMap({ continuousNameBoundary(in: convertTarget, candidates: $0) }) == nil)
            else { return }
        }
        let learnedParts = applyingATOKClausePreferences(to: parts)
        clauses = ATOKClauses(parts: learnedParts, original: preview)
        requestResettingSelection()
    }

    @MainActor private func applyingATOKClausePreferences(to parts: [ATOKClauses.Part]) -> [ATOKClauses.Part] {
        guard Config.Learning().value != .nothing, Config.ATOKPreferLearnedSpelling().value,
              let saved = try? ATOKCorrectionLearning.observations(in: self.azooKeyMemoryDir),
              saved.contains(where: { if case .contextual = $0.rule { return $0.confirmations >= 2 }; return false }) else { return parts }
        return parts.enumerated().map { index, part in
            let following = parts.dropFirst(index + 1).prefix(2).map(\.choice.text).joined()
            func preferred(reading: String, scope: ATOKCorrectionLearning.Context?) -> String? {
                guard let scope else { return nil }
                let ruby = reading.toKatakana()
                for observation in saved where observation.confirmations >= 2 {
                    if case .contextual(ruby, scope, let text) = observation.rule { return text }
                }
                return nil
            }
            var text = preferred(reading: part.reading, scope: ATOKCorrectionLearning.Context.forClause(part.choice.text, following: following))
            if text == nil, let tail = part.choice.data.last, CIDData.isJoshi(cid: tail.lcid),
               "をが".contains(tail.word), part.reading.toKatakana().hasSuffix(tail.ruby) {
                let headReading = String(part.reading.dropLast(tail.ruby.count))
                text = preferred(reading: headReading, scope: ATOKCorrectionLearning.Context.classify(tail.word + following))
                    .map { $0 + tail.word }
            }
            guard let text, text != part.choice.text else { return part }
            var adjusted = part
            adjusted.choice = ATOKClauses.verbatim(text, reading: part.reading)
            return adjusted
        }
    }

    // 学習済みの語句が一つに結合されても、元の辞書から区切りと同音異義語を取り出す。
    // 本文の変換セッションや学習設定は変更しない。
    @MainActor private static let clauseConverter = StandardDictionary.converter()

    @MainActor
    private func dictionaryClauses(_ reading: String) -> [Candidate] {
        var input = ComposingText()
        input.insertAtCursorPosition(reading, inputStyle: .direct)
        var request = options(leftSideContext: nil, rightSideContext: nil, requestRichCandidates: false,
                              requireJapanesePrediction: .disabled, requireEnglishPrediction: .disabled)
        request.zenzaiMode = .off
        request.learningType = .nothing
        let converter = Self.clauseConverter
        defer { converter.stopComposition() }
        return converter.requestCandidates(input, options: request).mainResults.filter {
            !$0.text.isEmpty && input.isWholeComposingText(composingCount: $0.composingCount)
        }
    }

    @MainActor
    private func clauseCandidates(_ reading: String, rich: Bool) -> [Candidate] {
        var input = ComposingText()
        input.insertAtCursorPosition(reading, inputStyle: .direct)
        let left = (getCleanLeftSideContext(maxCount: ContextLength.conversion) ?? "") + (clauses?.prefix ?? "")
        let options = self.options(
            leftSideContext: String(left.suffix(ContextLength.conversion)),
            rightSideContext: getCleanRightSideContext(maxCount: ContextLength.conversion),
            requestRichCandidates: rich, requireJapanesePrediction: .disabled, requireEnglishPrediction: .disabled
        )
        return withConverter { $0.requestCandidates(input, options: options).mainResults }
            .filter { !$0.text.isEmpty && input.isWholeComposingText(composingCount: $0.composingCount) }
    }

    @MainActor
    private func loadClauseChoices(_ available: [Candidate]? = nil) {
        guard var session = clauses else { return }
        let choice = selectedCandidate ?? session.current.choice
        session.parts[session.focus].choice = choice
        var seen: Set<String> = [choice.text]
        let part = session.current
        let candidates: [Candidate]
        if part.isMiddleDotRun {
            candidates = [true, false].map { ATOKClauses.verbatim(part.middleDots(fullWidth: $0), reading: part.reading) }
        } else {
            let raw = available ?? clauseCandidates(part.reading, rich: true)
            candidates = TechnicalTermCandidates.enriched(
                raw, reading: part.reading, composingCount: .surfaceCount(part.reading.count),
                learnedPrefixes: [], remainderCandidates: { self.dictionaryClauses($0) }
            )
        }
        let fallback = context.useZenzai && !part.isMiddleDotRun ? dictionaryClauses(part.reading) : []
        let formatting: [String]
        if session.isReconversion, Config.ATOKDigitWidth().value == .learned, let number = ATOKCorrectionLearning.NumberForm.parse(choice.text) {
            formatting = [.halfWidth, .fullWidth, .kanji].compactMap(number.render)
        } else if session.isReconversion, Config.ATOKSpaceWidth().value == .learned,
                  let (_, separated) = ATOKCorrectionLearning.spacing(choice.text),
                  let adjusted = ATOKCorrectionLearning.applyingSpacing(to: choice.text, separated: !separated,
                                                                        fullWidth: learnedATOKSymbolWidths[" "] ?? false) {
            formatting = [adjusted]
        } else {
            formatting = []
        }
        let counterForms = session.isReconversion ? [] : CounterPhrases.alternatives(for: part)
        let formatted = (formatting + counterForms).map { ATOKClauses.verbatim($0, reading: part.reading) }
        let alternatives = (Array(candidates.prefix(3)) + formatted + fallback + Array(candidates.dropFirst(3))).filter {
            seen.insert($0.text).inserted
        }
        let arranged = part.isMiddleDotRun ? [choice] + alternatives : ParticleCandidates.enrich(
            [choice] + alternatives, reading: part.reading, composingCount: .surfaceCount(part.reading.count),
            exactCandidates: context.useZenzai ? fallback : nil,
            dictionary: { self.dictionaryClauses($0) }
        )
        if session.isReconversion {
            let words = arranged.dropFirst().filter { ATOKReconversion.isJapaneseText($0.text) }
            let others = arranged.dropFirst().filter { !ATOKReconversion.isJapaneseText($0.text) }
            session.alternatives = [choice] + words + others
        } else {
            session.alternatives = part.isMiddleDotRun ? arranged : ContextualHomophones.rankAlternatives(
                arranged, reading: part.reading, left: session.prefix, right: session.suffix
            )
        }
        if !part.isMiddleDotRun, session.isReconversion {
            var learned = session.alternatives
            applyATOKCorrectionRules(to: &learned, reading: part.reading, inputCount: part.reading.count,
                                     following: session.suffix + (getCleanRightSideContext(maxCount: 18) ?? ""))
            session.alternatives = [choice] + learned.filter { $0.text != choice.text }
        }
        session.alternatives = JapaneseNameCandidates.appending(
            to: session.alternatives, reading: part.reading, composingCount: .surfaceCount(part.reading.count)
        )
        clauses = session
        postConversion = nil
        requestResettingSelection()
        selectionIndex = 0
        shouldShowCandidateWindow = true
    }

    /// 移動では変換を確定せず、離れる文節の選択を記憶する。
    @MainActor
    public func moveClause(_ direction: Int) -> Bool {
        guard var session = clauses else { return false }
        let index: Int
        switch direction {
        case .min: index = 0
        case .max: index = session.parts.count - 1
        default: index = session.focus + direction
        }
        guard session.parts.indices.contains(index), index != session.focus else { return false }
        if !session.isReconversion, manuallySelectedCandidate,
           selectedCandidate?.text != session.current.choice.text {
            beginPhraseConnectionEdit(explicitBoundaryEdit: true)
        }
        if let selectedCandidate {
            let part = session.current
            if manuallySelectedCandidate, postConversion == nil, selectedCandidate.text != part.choice.text {
                session.parts[session.focus].spellingVariant =
                    ATOKBackspaceLearning.spellingVariant(selectedCandidate, of: part.choice, reading: part.reading)
            }
            session.parts[session.focus].choice = selectedCandidate
            if manuallySelectedCandidate, postConversion == nil {
                session.rememberManualChoice(selectedCandidate)
            }
        }
        session.focus = index
        session.alternatives = []
        clauses = session
        postConversion = nil
        requestResettingSelection()
        shouldShowCandidateWindow = false
        return true
    }

    /// 境界の変更は注目文節とその直後の読みだけに適用し、他の選択を維持する。
    @MainActor
    private func resizeATOKClause(by delta: Int) -> Bool {
        let hadClauses = clauses != nil
        if clauses == nil, let preview = previewCandidate, !isSelectingPrediction, !isPostConverting {
            let reading = convertTarget
            if let focused = selectedCandidate ?? candidates?.first {
                let count = consumedReadingCount(of: focused)
                if (1..<reading.count).contains(count),
                   ATOKClauses.isAligned(focused, with: String(reading.prefix(count))) {
                    let remainder = String(reading.dropFirst(count))
                    let parts = [ATOKClauses.Part(reading: String(reading.prefix(count)), choice: focused)]
                        + [ATOKClauses.Part(reading: remainder,
                                            choice: ATOKClauses.verbatim(remainder, reading: remainder))]
                    clauses = ATOKClauses(parts: parts, original: preview)
                }
            }
            if clauses == nil {
                clauses = ATOKClauses(parts: ATOKClauses.split(preview, reading: reading), original: preview)
            }
        }
        guard var session = clauses else { return false }
        if hadClauses, manuallySelectedCandidate, postConversion == nil, let selectedCandidate {
            session.parts[session.focus].choice = selectedCandidate
            session.rememberManualChoice(selectedCandidate)
        }
        let index = session.focus
        // 中点の手前を縮めても、右側の中点まで再分割しない。
        let limit = min(index + 2, session.parts.count)
        let end = index + 1 < limit && session.parts[index + 1].isMiddleDotRun ? index + 1 : limit
        if session.current.isMiddleDotRun {
            if !shouldShowCandidateWindow { loadClauseChoices() }
            return true
        }
        let pair = session.parts[index..<end].map(\.reading).joined()
        let length = session.current.reading.count + delta
        guard (1...pair.count).contains(length) else {
            if !shouldShowCandidateWindow { loadClauseChoices() }
            return true
        }
        let left = String(pair.prefix(length))
        let right = String(pair.dropFirst(length))
        if left != session.current.reading { beginPhraseConnectionEdit(explicitBoundaryEdit: true) }
        session.rememberInitialChoices()
        let choices = clauseCandidates(left, rich: true)
        guard let first = choices.first else { return true }
        let start = session.start
        var replacement = [ATOKClauses.Part(
            reading: left, choice: session.rememberedChoice(start: start, reading: left) ?? first)]
        if !right.isEmpty {
            if let remembered = session.rememberedChoice(start: start + left.count, reading: right) {
                replacement.append(ATOKClauses.Part(reading: right, choice: remembered))
            } else {
                guard let next = clauseCandidates(right, rich: false).first else { return true }
                replacement += ATOKClauses.split(next, reading: right)
            }
        }
        var offset = start
        for partIndex in replacement.indices {
            if let remembered = session.rememberedChoice(start: offset, reading: replacement[partIndex].reading) {
                replacement[partIndex].choice = remembered
            }
            offset += replacement[partIndex].reading.count
        }
        session.parts.replaceSubrange(index..<end, with: replacement)
        session.alternatives = []
        clauses = session
        postConversion = nil
        requestResettingSelection()
        loadClauseChoices(choices)
        return true
    }
}

public protocol SegmentManagerDelegate: AnyObject {
    func getLeftSideContext(maxCount: Int) -> String?
    func getRightSideContext(maxCount: Int) -> String?
}

private extension ComposingText {
    func isWholeComposingText(composingCount: ComposingCount) -> Bool {
        var c = self
        c.prefixComplete(composingCount: composingCount)
        return c.isEmpty
    }
}
