import Cocoa
import Core
import SwiftUI

struct ConfigWindow: View {
    static let showInputSettings = Notification.Name("ConfigWindow.showInputSettings")

    init(showInputSettings: Bool = false) {
        _selectedTab = State(initialValue: showInputSettings ? .customize : .basic)
    }

    @ConfigState private var showDictionaryComments = Config.ShowDictionaryComments()
    @ConfigState private var englishSpaceInsertsBlank = Config.EnglishSpaceInsertsBlank()
    @ConfigState private var liveConversion = Config.LiveConversion()
    @ConfigState private var inputStyle = Config.InputStyle()
    @ConfigState private var typeBackSlash = Config.TypeBackSlash()
    @ConfigState private var punctuationStyle = Config.PunctuationStyle()
    @ConfigState private var typeHalfSpace = Config.TypeHalfSpace()
    @ConfigState private var optionDirectFullWidthInput = Config.OptionDirectFullWidthInput()
    @ConfigState private var shiftTemporaryEnglishInput = Config.ShiftTemporaryEnglishInput()
    @ConfigState private var zenzaiProfile = Config.ZenzaiProfile()
    @ConfigState private var zenzaiPersonalizationLevel = Config.ZenzaiPersonalizationLevel()
    @ConfigState private var openAiApiKey = Config.OpenAiApiKey()
    @ConfigState private var openAiModelName = Config.OpenAiModelName()
    @ConfigState private var openAiReasoningEffort = Config.OpenAiReasoningEffort()
    @ConfigState private var openAiApiEndpoint = Config.OpenAiApiEndpoint()
    @ConfigState private var learning = Config.Learning()
    @ConfigState private var learnPhraseConnections = Config.LearnPhraseConnections()
    @ConfigState private var inferenceLimit = Config.ZenzaiInferenceLimit()
    @ConfigState private var debugWindow = Config.DebugWindow()
    @ConfigState private var atokPrediction = Config.ATOKPrediction()
    @State private var showingSymbolSettings = false
    @ConfigState private var atokSymbolWidth = Config.ATOKSymbolWidth()
    @ConfigState private var atokLetterWidth = Config.ATOKLetterWidth()
    @ConfigState private var atokDigitWidth = Config.ATOKDigitWidth()
    @ConfigState private var atokSpaceWidth = Config.ATOKSpaceWidth()
    @ConfigState private var atokPunctuation = Config.ATOKPunctuation()
    @ConfigState private var atokArrowConversion = Config.ATOKArrowConversion()
    @ConfigState private var atokPreferLearnedSpelling = Config.ATOKPreferLearnedSpelling()
    @ConfigState private var debugPredictiveTyping = Config.DebugPredictiveTyping()
    @ConfigState private var debugTypoCorrection = Config.DebugTypoCorrection()
    @ConfigState private var userDictionary = Config.UserDictionary()
    @ConfigState private var systemUserDictionary = Config.SystemUserDictionary()
    @ConfigState private var keyboardLayout = Config.KeyboardLayout()
    @ConfigState private var keyOperationStyle = Config.KeyOperationStyle()
    @ConfigState private var cycleCandidates = Config.CycleCandidates()
    @ConfigState private var aiBackend = Config.AIBackendPreference()
    @ConfigState private var transformShortcut = Config.TransformShortcut()

    @State private var selectedTab: Tab = .basic
    @State private var zenzaiProfileHelpPopover = false
    @State private var zenzaiInferenceLimitHelpPopover = false
    @State private var openAiApiKeyPopover = false
    @State private var connectionTestInProgress = false
    @State private var showingRomajiTableEditor = false
    @State private var connectionTestResult: String?
    @State private var systemUserDictionaryUpdateMessage: SystemUserDictionaryUpdateMessage?
    @State private var showingLearningResetConfirmation = false
    @State private var learningResetMessage: LearningResetMessage?
    @State private var foundationModelsAvailability: FoundationModelsAvailability?
    @State private var availabilityCheckDone = false
    @State private var debugTypoCorrectionState: DebugTypoCorrectionState = .notDownloaded
    @State private var debugTypoCorrectionDownloadInProgress = false
    @State private var debugTypoCorrectionErrorMessage: String?

    private enum Tab: String, CaseIterable, Hashable {
        case basic = "基本"
        case customize = "カスタマイズ"
        case advanced = "詳細設定"

        var icon: String {
            switch self {
            case .basic: return "star"
            case .customize: return "slider.horizontal.3"
            case .advanced: return "gearshape.2"
            }
        }
    }

    private enum LearningResetMessage {
        case success
        case error(String)
    }

    private enum SystemUserDictionaryUpdateMessage {
        case error(any Error)
        case successfulUpdate
    }

    private var azooKeyApplicationSupportDirectoryURL: URL {
        AppGroup.applicationSupportDirectoryURL()
    }

    private var legacyAzooKeyApplicationSupportDirectoryURL: URL {
        if #available(macOS 13, *) {
            URL.applicationSupportDirectory
                .appending(path: "azooKey", directoryHint: .isDirectory)
        } else {
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent("azooKey", isDirectory: true)
        }
    }

    private var debugTypoCorrectionWeightURL: URL {
        DebugTypoCorrectionWeights.weightURL(
            azooKeyApplicationSupportDirectoryURL: self.azooKeyApplicationSupportDirectoryURL
        )
    }

    private var debugTypoCorrectionStatusText: String {
        if self.debugTypoCorrectionDownloadInProgress {
            return "ダウンロード中..."
        }
        switch self.debugTypoCorrectionState {
        case .downloaded:
            return "重み: ダウンロード済み"
        case .failed:
            return "重み: ダウンロード失敗"
        case .notDownloaded:
            return "重み: ダウンロード未実施"
        }
    }

    @MainActor
    private func refreshDebugTypoCorrectionState() async {
        let weightURL = self.debugTypoCorrectionWeightURL
        let state = await Task.detached(priority: .utility) {
            DebugTypoCorrectionWeights.state(weightURL: weightURL)
        }.value
        guard self.debugTypoCorrection.value, !self.debugTypoCorrectionDownloadInProgress else {
            return
        }
        self.debugTypoCorrectionState = state
        if state == .notDownloaded {
            self.downloadDebugTypoCorrectionWeights()
        }
    }

    @MainActor
    private func downloadDebugTypoCorrectionWeights() {
        guard !self.debugTypoCorrectionDownloadInProgress else {
            return
        }
        self.debugTypoCorrectionDownloadInProgress = true
        self.debugTypoCorrectionErrorMessage = nil
        let weightURL = self.debugTypoCorrectionWeightURL
        Task { @MainActor in
            defer { self.debugTypoCorrectionDownloadInProgress = false }
            do {
                try await DebugTypoCorrectionWeights.downloadWeights(to: weightURL)
                self.debugTypoCorrectionState = .downloaded
            } catch {
                self.debugTypoCorrectionState = .failed
                self.debugTypoCorrectionErrorMessage = error.localizedDescription
            }
        }
    }

    private func openAzooKeyDataDirectoryInFinder() {
        do {
            try FileManager.default.createDirectory(
                at: self.azooKeyApplicationSupportDirectoryURL,
                withIntermediateDirectories: true
            )
            NSWorkspace.shared.activateFileViewerSelecting([self.azooKeyApplicationSupportDirectoryURL])
        } catch {
            // no-op
        }
    }

    private func exportUserDictionary() {
        if let appDelegate = NSApplication.shared.delegate as? AppDelegate {
            appDelegate.exportUserDictionaryAndReloadConverter()
        }
    }

    private func getErrorMessage(for error: OpenAIError) -> String {
        switch error {
        case .invalidURL:
            return "エラー: 無効なURL形式です"
        case .noServerResponse:
            return "エラー: サーバーから応答がありません"
        case .invalidResponseStatus(let code, let body):
            return getHTTPErrorMessage(code: code, body: body)
        case .parseError(let message):
            return "エラー: レスポンス解析失敗 - \(message)"
        case .invalidResponseStructure:
            return "エラー: 予期しないレスポンス形式"
        }
    }

    private func getHTTPErrorMessage(code: Int, body: String) -> String {
        switch code {
        case 401:
            return "エラー: APIキーが無効です"
        case 403:
            return "エラー: アクセスが拒否されました"
        case 404:
            return "エラー: エンドポイントが見つかりません"
        case 429:
            return "エラー: レート制限に達しました"
        case 500...599:
            return "エラー: サーバーエラー (コード: \(code))"
        default:
            return "エラー: HTTPステータス \(code)\n詳細: \(body.prefix(100))..."
        }
    }

    func testConnection() async {
        connectionTestInProgress = true
        connectionTestResult = nil

        do {
            let testRequest = OpenAIRequest(
                prompt: "Text before: おはようございます。今日も",
                target: "てんき",
                modelName: openAiModelName.value.isEmpty ? Config.OpenAiModelName.default : openAiModelName.value,
                reasoningEffort: openAiReasoningEffort.value
            )
            _ = try await OpenAIClient.sendRequest(
                testRequest,
                apiKey: openAiApiKey.value,
                apiEndpoint: openAiApiEndpoint.value
            )

            connectionTestResult = "接続成功"
        } catch let error as OpenAIError {
            connectionTestResult = getErrorMessage(for: error)
        } catch {
            connectionTestResult = "エラー: \(error.localizedDescription)"
        }

        connectionTestInProgress = false
    }

    @MainActor
    private func resetLearningData() {
        guard let appDelegate = NSApplication.shared.delegate as? AppDelegate else {
            learningResetMessage = .error("学習データのリセットに失敗しました")
            Task {
                try? await Task.sleep(for: .seconds(30))
                if case .error = learningResetMessage {
                    learningResetMessage = nil
                }
            }
            return
        }

        do {
            let memoryDirectoryURL = AppGroup.memoryDirectoryURL()
            try LegacyDataMigration.discardStagedLearning(for: memoryDirectoryURL)
            try ATOKBackspaceLearning.resetPreferences(in: memoryDirectoryURL)
            try AutoLearnedUserDictionary.reset(in: memoryDirectoryURL)
        } catch {
            learningResetMessage = .error(error.localizedDescription)
            return
        }
        appDelegate.kanaKanjiConverter.resetMemory()
        learningResetMessage = .success

        // 10秒後にメッセージを消す
        Task {
            try? await Task.sleep(for: .seconds(10))
            if case .success = learningResetMessage {
                learningResetMessage = nil
            }
        }
    }

    @ViewBuilder
    private func helpButton(helpContent: LocalizedStringKey, isPresented: Binding<Bool>) -> some View {
        if #available(macOS 14, *) {
            Button("ヘルプ", systemImage: "questionmark") {
                isPresented.wrappedValue = true
            }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.circle)
            .popover(isPresented: isPresented) {
                Text(helpContent).padding()
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // カスタムタブバー
            HStack(spacing: 4) {
                ForEach([Tab.basic, Tab.customize, Tab.advanced], id: \.self) { tab in
                    Button(
                        action: {
                            selectedTab = tab
                        },
                        label: {
                            HStack(spacing: 5) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(selectedTab == tab ? Color(nsColor: .controlAccentColor) : Color(nsColor: .secondaryLabelColor))
                                Text(tab.rawValue)
                                    .font(.system(size: 11, weight: selectedTab == tab ? .medium : .regular))
                                    .foregroundColor(selectedTab == tab ? Color(nsColor: .labelColor) : Color(nsColor: .secondaryLabelColor))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(selectedTab == tab ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(
                                        selectedTab == tab ? Color(nsColor: .separatorColor).opacity(0.5) : Color.clear,
                                        lineWidth: 0.5
                                    )
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6))
                        }
                    )
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(nsColor: .unemphasizedSelectedContentBackgroundColor).opacity(0.3))
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            // コンテンツエリア（選択されたタブのみ表示）
            Group {
                if selectedTab == .basic {
                    basicTabView
                } else if selectedTab == .customize {
                    customizeTabView
                } else {
                    advancedTabView
                }
            }
        }
        .frame(width: 600, height: 500)
        .onReceive(NotificationCenter.default.publisher(for: Self.showInputSettings)) { _ in
            selectedTab = .customize
        }
        .sheet(isPresented: $showingRomajiTableEditor) {
            RomajiTableEditorWindow(base: CustomInputTableStore.loadTable()) { exported in
                do {
                    _ = try CustomInputTableStore.save(exported: exported)
                    CustomInputTableStore.registerIfExists()
                } catch {
                    print("Failed to save custom input table: \(error)")
                }
            }
        }
    }

    // MARK: - 基本タブ
    @ViewBuilder
    private var basicTabView: some View {
        Form {
            Section {
                VStack(alignment: .leading) {
                    Picker("いい感じ変換", selection: $aiBackend) {
                        Text("オフ").tag(Config.AIBackendPreference.Value.off)

                        if let availability = foundationModelsAvailability, availability.isAvailable {
                            Text("Foundation Models").tag(Config.AIBackendPreference.Value.foundationModels)
                        }

                        Text("OpenAI API").tag(Config.AIBackendPreference.Value.openAI)
                    }
                    .onAppear {
                        if !availabilityCheckDone {
                            foundationModelsAvailability = FoundationModelsClientCompat.checkAvailability()
                            availabilityCheckDone = true

                            let hasSetAIBackend = UserDefaults.standard.bool(forKey: "hasSetAIBackendManually")
                            if !hasSetAIBackend,
                               aiBackend.value == .off,
                               let availability = foundationModelsAvailability,
                               availability.isAvailable {
                                aiBackend.value = .foundationModels
                                UserDefaults.standard.set(true, forKey: "hasSetAIBackendManually")
                            }

                            if aiBackend.value == .foundationModels,
                               let availability = foundationModelsAvailability,
                               !availability.isAvailable {
                                aiBackend.value = .off
                            }
                        }
                    }
                    .onChange(of: aiBackend.value) { _ in
                        UserDefaults.standard.set(true, forKey: "hasSetAIBackendManually")
                    }
                }

                HStack {
                    Text("ショートカット")
                    Spacer()
                    KeyboardShortcutRecorder(shortcut: $transformShortcut)
                        .frame(width: 160, height: 24)
                }
                .help("クリックして新しいキーを入力します。Deleteでデフォルト（⌃S）に戻り、Escでキャンセルします。")

                if aiBackend.value == .openAI {
                    HStack {
                        SecureField("APIキー", text: $openAiApiKey, prompt: Text("例:sk-xxxxxxxxxxx"))
                        helpButton(
                            helpContent: "OpenAI APIキーはローカルのみで管理され、外部に公開されることはありません。生成の際にAPIを利用するため、課金が発生します。",
                            isPresented: $openAiApiKeyPopover
                        )
                    }
                    TextField("モデル名", text: $openAiModelName, prompt: Text("例: gpt-4o-mini"))
                    Picker("推論の強さ", selection: $openAiReasoningEffort) {
                        Text("モデルの既定値").tag(nil as OpenAIReasoningEffort?)
                        ForEach(OpenAIReasoningEffort.allCases, id: \.self) { effort in
                            Text(effort.rawValue).tag(Optional(effort))
                        }
                    }
                    .help("利用できる値はモデルによって異なります。対応していない場合は「モデルの既定値」を選んでください。")
                    TextField("エンドポイント", text: $openAiApiEndpoint, prompt: Text("例: https://api.openai.com/v1/chat/completions"))
                        .help("例: https://api.openai.com/v1/chat/completions\nGemini: https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")

                    HStack {
                        Button("接続テスト") {
                            Task {
                                await testConnection()
                            }
                        }
                        .disabled(connectionTestInProgress || openAiApiKey.value.isEmpty)

                        if connectionTestInProgress {
                            ProgressView()
                                .scaleEffect(0.8)
                        }
                    }

                    if let result = connectionTestResult {
                        Text(result)
                            .foregroundColor(result.contains("成功") ? .green : .red)
                            .font(.caption)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } header: {
                Label("いい感じ変換", systemImage: "sparkles")
            }

            Section {
                LabeledContent {
                    HStack {
                        Text("\(self.userDictionary.value.items.count)件のアイテム")
                        Button("編集") {
                            (NSApplication.shared.delegate as? AppDelegate)!.openUserDictionaryEditorWindow()
                        }
                    }
                } label: {
                    Text("azooKeyユーザ辞書")
                }
                DictionaryLinkControls()
                LabeledContent {
                    HStack {
                        switch self.systemUserDictionaryUpdateMessage {
                        case .none:
                            if let updated = self.systemUserDictionary.value.lastUpdate {
                                let date = updated.formatted(date: .omitted, time: .omitted)
                                Text("最終更新: \(date) / \(self.systemUserDictionary.value.items.count)件のアイテム")
                            } else {
                                Text("未設定")
                            }
                        case .error(let error):
                            Text("読み込みエラー: \(error.localizedDescription)")
                        case .successfulUpdate:
                            Text("読み込みに成功しました / \(self.systemUserDictionary.value.items.count)件のアイテム")
                        }
                        Button("読み込む") {
                            do {
                                let systemUserDictionaryEntries = try SystemUserDictionaryHelper.fetchEntries()
                                self.systemUserDictionary.value.items = systemUserDictionaryEntries.map {
                                    .init(word: $0.phrase, reading: $0.shortcut)
                                }
                                self.systemUserDictionary.value.lastUpdate = .now
                                self.systemUserDictionaryUpdateMessage = .successfulUpdate
                                self.exportUserDictionary()
                            } catch {
                                self.systemUserDictionaryUpdateMessage = .error(error)
                            }
                        }
                        Button("リセット") {
                            self.systemUserDictionary.value.lastUpdate = nil
                            self.systemUserDictionary.value.items = []
                            self.systemUserDictionaryUpdateMessage = nil
                            self.exportUserDictionary()
                        }
                    }
                } label: {
                    Text("システムのユーザ辞書")
                }
            } header: {
                Label("ユーザ辞書", systemImage: "book.closed")
            }

            Section {
                Toggle("ライブ変換を有効化", isOn: $liveConversion)
                Toggle("変換候補に辞書のコメントと詳細を表示", isOn: $showDictionaryComments)
                Text("候補の横にコメント、サイドペインにMarkdownの詳細を表示します。ATOK風では Control＋W で詳細を切り替えられます。")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("変換プロフィール", text: $zenzaiProfile, prompt: Text("例：田中太郎/高校生"))
                    helpButton(
                        helpContent: """
                    Zenzaiはあなたのプロフィールを考慮した変換を行うことができます。
                    名前や仕事、趣味などを入力すると、それに合わせた変換が自動で推薦されます。
                    （実験的な機能のため、精度が不十分な場合があります）
                    """,
                        isPresented: $zenzaiProfileHelpPopover
                    )
                }
            } header: {
                Label("変換設定", systemImage: "brain")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private var atokOptions: some View {
        Toggle("Shift＋A〜Zで一時的に英語入力に切り替える", isOn: $shiftTemporaryEnglishInput)
        if shiftTemporaryEnglishInput.value {
            if inputStyle.value == .defaultKanaUS || inputStyle.value == .defaultKanaJIS {
                Text("一時英語入力を使うには、入力方式をローマ字入力にしてください。")
                    .foregroundStyle(.secondary)
            } else {
                Text("Shift＋A のあとに pple と打つと Apple になります。Shift単独または「かな」で日本語に戻り、Returnで確定します。")
                    .font(.callout).foregroundStyle(.secondary)
                Picker("英語入力中のスペース", selection: $englishSpaceInsertsBlank) {
                    Text("大文字・小文字の候補を表示").tag(false)
                    Text("半角スペースを入力").tag(true)
                }
            }
        }
        Toggle("省入力候補を表示してTabで選択", isOn: $atokPrediction)
        if atokPrediction.value {
            Text("読みを2文字以上入力すると、候補があるときに表示します。Tabで選択、Returnで確定、Escで元の読みに戻ります。")
                .font(.callout).foregroundStyle(.secondary)
        }
        DisclosureGroup("変換キーの使い方") {
            LabeledContent("Tab ／ Shift＋Tab", value: "次の省入力候補 ／ 前の省入力候補")
            LabeledContent("Shift＋Return", value: "先頭の省入力候補をすぐに確定")
            LabeledContent("F6 ／ F7 ／ F8", value: "ひらがな ／ カタカナ ／ 半角カナ")
            LabeledContent("F9 ／ F10", value: "全角英字 ／ 半角英字")
            LabeledContent("F10を繰り返す", value: "tomato → TOMATO → Tomato")
            LabeledContent("F7を繰り返す", value: "末尾からひらがなに戻す")
            LabeledContent("← ／ →", value: "入力中はカーソル移動、変換中は文節の伸縮")
            LabeledContent("Shift＋← ／ →", value: "変換中に前 ／ 次の文節へ移動")
            LabeledContent("Control・Option＋← ／ →", value: "入力中は読みの両端、変換中は先頭・末尾の文節へ")
            LabeledContent("Return ／ Control＋M", value: "候補一覧を開いていても全文を一度に確定")
            LabeledContent("↓ ／ Control＋N", value: "通常変換中は部分確定。省入力の一覧では↓で次候補")
            LabeledContent("Control＋Delete", value: "直前の確定を取り消す。候補一覧では学習を解除")
            LabeledContent("Control＋Shift＋Y", value: "選択した日本語やカーソル位置の語を再変換")
            LabeledContent("再変換中の Esc ／ Delete", value: "元の表記に戻す ／ 読みを編集")
            LabeledContent("Control＋G", value: "カーソルの右の文字を削除")
            LabeledContent("Option＋Return", value: "学習せずに確定")
            LabeledContent("Control＋W ／ End", value: "辞書の詳細を開く・閉じる")
            LabeledContent("Control＋Shift＋Page Up ／ Down", value: "詳細をスクロール")
            LabeledContent("Control＋Shift＋E", value: "入力開始前にユーザ辞書を開く")
            LabeledContent("Space ／ Shift＋Space", value: "次の候補 ／ 前の候補")
            LabeledContent("Page Down ／ Page Up", value: "次のページ ／ 前のページ")
            LabeledContent("Option＋Space ／ ＋Shift", value: "次のページ ／ 前のページ")
            LabeledContent("Control＋Shift＋Space", value: "英数・カナ・ひらがなの候補を表示")
            LabeledContent("1〜9 ／ 0（テンキーも可）", value: "表示中の候補を選択（0は10番目）")
            LabeledContent("Delete ／ Esc", value: "変換を取り消して読みに戻す")
            Text("Fキーで変換したあとも表記を変えられます。Returnで確定します。音量などが変わる場合は、fnキーと一緒に押してください。")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func atokAlphanumericWidthPicker(_ label: LocalizedStringKey,
                                              selection: Binding<Config.ATOKAlphanumericWidth>) -> some View {
        Picker(label, selection: selection) {
            Text("半角に固定").tag(Config.ATOKAlphanumericWidth.halfWidth)
            Text("全角に固定").tag(Config.ATOKAlphanumericWidth.fullWidth)
            Text("学習に従う").tag(Config.ATOKAlphanumericWidth.learned)
        }
        .help("F9で全角、F10で半角に変換して確定すると文字種ごとに幅を学習します。学習前は半角です。")
    }

    // MARK: - カスタマイズタブ
    @ViewBuilder
    private var customizeTabView: some View {
        Form {
            Section {
                Picker("キー操作", selection: $keyOperationStyle) {
                    Text("標準").tag(Config.KeyOperationStyle.Value.standard)
                    Text("ATOK風").tag(Config.KeyOperationStyle.Value.atok)
                }
                Toggle("変換候補の末尾から先頭に戻る", isOn: $cycleCandidates)
                    .help("先頭から前に戻ると末尾に移ります。ページ送りにも適用します。オフにすると両端で止まります。")
                Button("ATOK風の入力設定を適用") {
                    keyOperationStyle.value = .atok
                    inputStyle.value = .default
                    typeHalfSpace.value = true
                    atokSpaceWidth.value = .halfWidth
                    atokLetterWidth.value = .learned
                    atokDigitWidth.value = .learned
                    punctuationStyle.value = .kutenAndToten
                    liveConversion.value = false
                    shiftTemporaryEnglishInput.value = true
                    atokPrediction.value = true
                }
                .help("ローマ字入力、半角スペース、句読点「、。」、ライブ変換オフ、Shift＋英字で一時英語入力、Tabで省入力候補を選択できるようにします。")
                if keyOperationStyle.value == .atok {
                    atokOptions
                } else {
                    Toggle("Shiftキーを押している間は英字を入力", isOn: $shiftTemporaryEnglishInput)
                }
            } header: {
                Label("操作スタイル", systemImage: "keyboard")
            }

            Section {
                Toggle("円記号の代わりにバックスラッシュを入力", isOn: $typeBackSlash)
                if keyOperationStyle.value == .standard || atokSpaceWidth.value == .legacy {
                    Toggle("スペースの既定を半角にする", isOn: $typeHalfSpace)
                }
                Toggle("Optionキーで直接全角英数を入力", isOn: $optionDirectFullWidthInput)
                Picker("句読点の種類", selection: $punctuationStyle) {
                    Text("、と。").tag(Config.PunctuationStyle.Value.`kutenAndToten`)
                    Text("、と．").tag(Config.PunctuationStyle.Value.periodAndToten)
                    Text("，と。").tag(Config.PunctuationStyle.Value.kutenAndComma)
                    Text("，と．").tag(Config.PunctuationStyle.Value.periodAndComma)
                }
                if keyOperationStyle.value == .atok {
                    atokAlphanumericWidthPicker("英字の幅（ATOK風）", selection: $atokLetterWidth)
                    atokAlphanumericWidthPicker("数字の幅（ATOK風）", selection: $atokDigitWidth)
                    Picker("スペースの幅（ATOK風）", selection: $atokSpaceWidth) {
                        Text("従来の設定に従う").tag(Config.ATOKSpaceWidth.Value.legacy)
                        Text("半角に固定").tag(Config.ATOKSpaceWidth.Value.halfWidth)
                        Text("全角に固定").tag(Config.ATOKSpaceWidth.Value.fullWidth)
                        Text("学習に従う").tag(Config.ATOKSpaceWidth.Value.learned)
                        Text("文脈で自動").tag(Config.ATOKSpaceWidth.Value.contextual)
                    }
                    .help("日本語の未入力時に適用されます。Shift＋Spaceで反対の幅を入力し、学習モードではその幅が次回の既定になります。")
                    Picker("記号の幅（ATOK風）", selection: $atokSymbolWidth) {
                        Text("従来どおり").tag(Config.ATOKSymbolWidth.Value.legacy)
                        Text("半角に固定").tag(Config.ATOKSymbolWidth.Value.halfWidth)
                        Text("全角に固定").tag(Config.ATOKSymbolWidth.Value.fullWidth)
                        Text("学習に従う").tag(Config.ATOKSymbolWidth.Value.learned)
                    }
                    .help("記号をF9で全角、F10で半角に変換して確定すると、その幅を学習します。")
                    Picker("句読点の入力方式（ATOK風）", selection: $atokPunctuation) {
                        Text("従来どおり").tag(Config.ATOKPunctuation.Value.legacy)
                        Text("文脈で自動").tag(Config.ATOKPunctuation.Value.contextual)
                        Text("半角に固定").tag(Config.ATOKPunctuation.Value.halfWidth)
                        Text("日本語に固定").tag(Config.ATOKPunctuation.Value.japanese)
                    }
                    LabeledContent("記号ごとの入力設定") {
                        Button("中点・スラッシュ・記号の詳細…") { showingSymbolSettings = true }
                            .sheet(isPresented: $showingSymbolSettings) { ATOKSymbolSettings() }
                    }
                    Toggle("「->」を「→」に変換", isOn: $atokArrowConversion)
                    Toggle("学習した表記を優先", isOn: $atokPreferLearnedSpelling)
                }
            } header: {
                Label("入力オプション", systemImage: "character.cursor.ibeam")
            }

            Section {
                Picker("履歴学習", selection: $learning) {
                    Text("学習する").tag(Config.Learning.Value.inputAndOutput)
                    Text("学習を停止").tag(Config.Learning.Value.onlyOutput)
                    Text("学習を無視").tag(Config.Learning.Value.nothing)
                }
                if learning.value != .nothing, keyOperationStyle.value != .atok || atokPreferLearnedSpelling.value {
                    Text(learning.value == .inputAndOutput
                         ? "同じ読みを変換するときは、最後に確定した候補を優先します。"
                         : "保存済みの候補を優先します。新しい確定は記録しません。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle("変換の結びつきを学習", isOn: $learnPhraseConnections)
                    .disabled(learning.value == .nothing)
                VStack(alignment: .leading, spacing: 4) {
                    if learnPhraseConnections.value && learning.value == .inputAndOutput {
                        Text("「まじゅつしき」を変換し、文節を分けるか、変換を取り消して「魔術」「式」と確定すると、次回は「魔術式」が候補に出ます。")
                    } else if learnPhraseConnections.value && learning.value == .onlyOutput {
                        Text("学習の停止中は、保存済みの結びつきと自動登録した単語を変換に使います。")
                    } else {
                        Text("現在、自動登録した単語の利用は停止中です。")
                    }
                    Text("「学習する」と「変換の結びつきを学習」が有効なとき、文節を調整して確定した未登録語をユーザ辞書に自動登録します。")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                LabeledContent {
                    HStack {
                        switch learningResetMessage {
                        case .none:
                            EmptyView()
                        case .success:
                            Text("履歴学習データをリセットしました")
                                .foregroundColor(.green)
                        case .error(let message):
                            Text("エラー: \(message)")
                                .foregroundColor(.red)
                        }
                        Spacer()
                        Button("リセット") {
                            showingLearningResetConfirmation = true
                        }
                        .confirmationDialog(
                            "履歴学習データをリセットしますか？",
                            isPresented: $showingLearningResetConfirmation,
                            titleVisibility: .visible
                        ) {
                            Button("リセット", role: .destructive) {
                                resetLearningData()
                            }
                            Button("キャンセル", role: .cancel) {}
                        } message: {
                            Text("自動登録した単語も削除します。")
                        }
                    }
                } label: {
                    Text("履歴学習データ")
                }
                LegacyDataImportView(privateApplicationSupportURL: self.legacyAzooKeyApplicationSupportDirectoryURL)
            } header: {
                Label("学習", systemImage: "memorychip")
            }

            Section {
                Picker("入力方式", selection: $inputStyle) {
                    Text("デフォルト").tag(Config.InputStyle.Value.default)
                    Text("かな入力（JIS）").tag(Config.InputStyle.Value.defaultKanaJIS)
                    Text("かな入力（US）").tag(Config.InputStyle.Value.defaultKanaUS)
                    Text("AZIK").tag(Config.InputStyle.Value.defaultAZIK)
                    Text("カスタム").tag(Config.InputStyle.Value.custom)
                }
                if inputStyle.value == .custom {
                    LabeledContent {
                        Button("編集") {
                            showingRomajiTableEditor = true
                        }
                    } label: {
                        Text("カスタム入力テーブル")
                    }
                }
            } header: {
                Label("入力方式", systemImage: "keyboard")
            }

            Section {
                Picker("キーボード配列", selection: $keyboardLayout) {
                    Text("QWERTY").tag(Config.KeyboardLayout.Value.qwerty)
                    Text("Australian").tag(Config.KeyboardLayout.Value.australian)
                    Text("British").tag(Config.KeyboardLayout.Value.british)
                    Text("Colemak").tag(Config.KeyboardLayout.Value.colemak)
                    Text("Dvorak").tag(Config.KeyboardLayout.Value.dvorak)
                    Text("Dvorak - QWERTY ⌘").tag(Config.KeyboardLayout.Value.dvorakQwertyCommand)
                }
            } header: {
                Label("キーボード配列", systemImage: "keyboard.badge.ellipsis")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - 詳細設定タブ
    @ViewBuilder
    private var advancedTabView: some View {
        Form {
            Section {
                HStack {
                    TextField("変換プロフィール", text: $zenzaiProfile, prompt: Text("例：田中太郎/高校生"))
                    helpButton(
                        helpContent: """
                    Zenzaiはあなたのプロフィールを考慮した変換を行うことができます。
                    名前や仕事、趣味などを入力すると、それに合わせた変換が自動で推薦されます。
                    （実験的な機能のため、精度が不十分な場合があります）
                    """,
                        isPresented: $zenzaiProfileHelpPopover
                    )
                }
                HStack {
                    TextField(
                        "Zenzaiの推論上限",
                        text: Binding(
                            get: {
                                String(self.$inferenceLimit.wrappedValue)
                            },
                            set: {
                                if let value = Int($0), (1 ... 50).contains(value) {
                                    self.$inferenceLimit.wrappedValue = value
                                }
                            }
                        )
                    )
                    Stepper("", value: $inferenceLimit, in: 1 ... 50)
                        .labelsHidden()
                    helpButton(helpContent: "推論上限を小さくすると、入力中のもたつきが改善されることがあります。", isPresented: $zenzaiInferenceLimitHelpPopover)
                }
            } header: {
                Label("Zenzai設定", systemImage: "cpu")
            }

            Section {
                Toggle("デバッグウィンドウを有効化", isOn: $debugWindow)
                if keyOperationStyle.value != .atok {
                    Toggle("開発中の予測入力を有効化", isOn: $debugPredictiveTyping)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("開発中の入力訂正を有効化", isOn: $debugTypoCorrection)
                    Text("入力中に訂正候補を準備し、削除キーで表示します。初回は約58 MBをダウンロードします。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if self.debugTypoCorrection.value {
                        HStack {
                            Text(self.debugTypoCorrectionStatusText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if self.debugTypoCorrectionDownloadInProgress {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Spacer()
                            switch self.debugTypoCorrectionState {
                            case .downloaded:
                                EmptyView()
                            case .failed:
                                Button("再ダウンロード") {
                                    self.downloadDebugTypoCorrectionWeights()
                                }
                                .disabled(self.debugTypoCorrectionDownloadInProgress)
                            case .notDownloaded:
                                Button("ダウンロード") {
                                    self.downloadDebugTypoCorrectionWeights()
                                }
                                .disabled(self.debugTypoCorrectionDownloadInProgress)
                            }
                        }
                        if case .failed = self.debugTypoCorrectionState,
                           let errorMessage = self.debugTypoCorrectionErrorMessage {
                            Text(errorMessage)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .onAppear {
                    guard self.debugTypoCorrection.value else {
                        return
                    }
                    Task { @MainActor in
                        await self.refreshDebugTypoCorrectionState()
                    }
                }
                .onChange(of: self.debugTypoCorrection.value) { enabled in
                    if enabled {
                        Task { @MainActor in
                            await self.refreshDebugTypoCorrectionState()
                        }
                    } else {
                        self.debugTypoCorrectionState = .notDownloaded
                        self.debugTypoCorrectionErrorMessage = nil
                    }
                }
                Picker("パーソナライズ", selection: $zenzaiPersonalizationLevel) {
                    Text("オフ").tag(Config.ZenzaiPersonalizationLevel.Value.off)
                    Text("弱く").tag(Config.ZenzaiPersonalizationLevel.Value.soft)
                    Text("普通").tag(Config.ZenzaiPersonalizationLevel.Value.normal)
                    Text("強く").tag(Config.ZenzaiPersonalizationLevel.Value.hard)
                }
                LabeledContent("アプリデータ") {
                    HStack {
                        Button("Finderで開く") {
                            self.openAzooKeyDataDirectoryInFinder()
                        }
                    }
                }
            } header: {
                Label("開発者向け設定", systemImage: "hammer")
            }

            Section {
                LabeledContent("Version") {
                    Text(PackageMetadata.gitTag ?? PackageMetadata.gitCommit ?? "Unknown Version")
                        .monospaced()
                        .bold()
                        .copyable([
                            PackageMetadata.gitTag ?? PackageMetadata.gitCommit ?? "Unknown Version"
                        ])
                }
                .textSelection(.enabled)
            } header: {
                Label("アプリ情報", systemImage: "info.circle")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

#Preview {
    ConfigWindow()
}
