import Core
import SwiftUI
import UniformTypeIdentifiers

struct DictionaryImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var file: URL?
    @State private var encoding = DictionaryFile.Encoding.auto
    @State private var csv = false
    @State private var parsed: DictionaryFile?
    @State private var mapping = DictionaryFile.Mapping()
    @State private var rows: [ImportRow] = []
    @State private var selected = Set<Int>()
    @State private var busy = false
    @State private var problem = ""
    @State private var message = ""
    @State private var stored = ImportedDictionary()
    @State private var showIssues = false

    private var eligible: Set<Int> {
        Set(rows.lazy.filter { $0.issue == nil }.map(\.id))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("ファイルから登録").font(.title2.bold())
                Spacer()
                Text("ファイル登録 \(stored.files.count) / 10,000件")
                if stored.lastBatch > 0 {
                    Button("直前の\(stored.lastBatch)件を取り消す") { commit(.undo) }
                }
            }
            Text("手動登録とは別に保存します。品詞は固有名詞として扱い、読みと単語が同じ場合は手動・macOS辞書を優先します。")
                .font(.caption)
            HStack {
                Button("ファイルを選ぶ…", action: choose)
                Text(file?.lastPathComponent ?? "TSV・CSV・TXT").lineLimit(1).truncationMode(.middle)
                Spacer()
                Picker("形式", selection: $csv) {
                    Text("TSV").tag(false)
                    Text("CSV").tag(true)
                }.fixedSize()
                Picker("文字コード", selection: $encoding) {
                    ForEach(DictionaryFile.Encoding.allCases, id: \.self) { Text($0.rawValue) }
                }.fixedSize()
                Button("再読込") { parse() }.disabled(file == nil)
            }
            if let parsed, let first = parsed.records.first {
                ScrollView(.horizontal) {
                    VStack(alignment: .leading) {
                        ForEach(parsed.records.prefix(5), id: \.line) { record in
                            Text(record.fields.enumerated().map { "\($0.offset + 1): \($0.element.prefix(60))" }.joined(separator: "   "))
                                .lineLimit(1)
                        }
                    }
                }.frame(height: 90)
                HStack {
                    Toggle("先頭行は見出し", isOn: $mapping.header)
                    column("読み", $mapping.reading, first.fields.count)
                    column("単語", $mapping.word, first.fields.count)
                    column("コメント", $mapping.hint, first.fields.count, optional: true)
                    column("詳細", $mapping.details, first.fields.count, optional: true)
                    Button("プレビュー") { preview(parsed) }
                }
            }
            if !rows.isEmpty {
                HStack {
                    let count = eligible.count
                    let duplicates = rows.filter(\.duplicate).count
                    Text("追加候補 \(count)　重複 \(duplicates)　要修正 \(rows.count - count - duplicates)")
                    Spacer()
                    Toggle("除外行のみ", isOn: $showIssues)
                    Button("全候補を選択") { selected = eligible }
                    Button("全解除") { selected.removeAll() }
                }
                Table(showIssues ? rows.filter { $0.issue != nil } : rows) {
                    TableColumn("選択") { row in
                        Toggle("", isOn: Binding(get: { selected.contains(row.id) }, set: { value in
                            if value { selected.insert(row.id) } else { selected.remove(row.id) }
                        })).labelsHidden().disabled(row.issue != nil)
                    }.width(42)
                    TableColumn("行") { Text(String($0.id)) }.width(50)
                    TableColumn("読み", value: \.entry.reading)
                    TableColumn("単語", value: \.entry.word)
                    TableColumn("コメント") { Text($0.entry.hint ?? "") }
                    TableColumn("詳細") { Text($0.entry.details ?? "").lineLimit(1) }
                    TableColumn("判定") { Text($0.issue ?? "追加候補") }
                }
            } else {
                Spacer()
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.red).textSelection(.enabled) }
            if !message.isEmpty { Text(message).textSelection(.enabled) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                if selected.count + stored.files.count > 10_000 {
                    Text("残り\(10_000 - stored.files.count)件以内で選択してください。").foregroundStyle(.red)
                }
                Spacer()
                Button("閉じる") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("選択した\(selected.count)件を登録") {
                    commit(.append(rows.filter { selected.contains($0.id) }.map(\.entry)))
                }.disabled(selected.isEmpty || selected.count + stored.files.count > 10_000)
            }
        }
        .padding(20)
        .frame(width: 820, height: 580)
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .onChange(of: mapping) { _ in clearPreview() }
        .onChange(of: encoding) { _ in invalidateFile() }
        .onChange(of: csv) { _ in invalidateFile() }
        .task { await loadStored() }
    }

    private func column(_ title: String, _ value: Binding<Int>, _ width: Int, optional: Bool = false) -> some View {
        Picker(title, selection: value) {
            if optional { Text("なし").tag(-1) }
            ForEach(0..<width, id: \.self) { index in Text("\(index + 1)列").tag(index) }
        }
    }

    private func clearPreview() {
        rows = []
        selected.removeAll()
        showIssues = false
    }

    private func invalidateFile() {
        if busy { return }
        parsed = nil
        clearPreview()
        if file != nil { message = "「再読込」で形式と文字コードを適用してください。" }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        file = url
        csv = url.pathExtension.lowercased() == "csv"
        parse()
    }

    private func parse() {
        guard let file else { return }
        clearPreview()
        parsed = nil
        problem = ""
        message = ""
        busy = true
        Task { [csv, encoding] in
            defer { busy = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    let scoped = file.startAccessingSecurityScopedResource()
                    defer { if scoped { file.stopAccessingSecurityScopedResource() } }
                    guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                        throw DictionaryImportError("通常のファイルを選んでください。")
                    }
                    let handle = try FileHandle(forReadingFrom: file)
                    defer { try? handle.close() }
                    let data = try handle.read(upToCount: DictionaryFile.byteLimit + 1) ?? Data()
                    return try DictionaryFile(data: data, encoding: encoding, csv: csv)
                }.value
                mapping = .init(first: result.records[0].fields)
                parsed = result
            } catch { problem = error.localizedDescription }
        }
    }

    private func preview(_ file: DictionaryFile) {
        clearPreview()
        busy = true
        problem = ""
        message = ""
        Task { [mapping] in
            defer { busy = false }
            do {
                rows = try await Task.detached(priority: .userInitiated) {
                    try CompiledUserDictionaryStore.preview(file.rows(mapping), memoryDirectoryURL: AppGroup.memoryDirectoryURL())
                }.value
                if rows.isEmpty { problem = "見出し以外の行がありません。" }
                let ids = eligible
                if ids.count + stored.files.count <= 10_000 { selected = ids }
            } catch { problem = error.localizedDescription }
        }
    }

    private func loadStored() async {
        do {
            stored = try await Task.detached {
                try CompiledUserDictionaryStore.imported(memoryDirectoryURL: AppGroup.memoryDirectoryURL())
            }.value
        } catch { problem = error.localizedDescription }
    }

    private func commit(_ change: ImportedDictionary.Change) {
        busy = true
        problem = ""
        message = ""
        Task {
            defer { busy = false }
            do {
                let added = try await DictionaryLink.shared.commit(change)
                clearPreview()
                message = added.isEmpty ? "直前の登録を取り消しました。" : "\(added.count)件を登録し、変換に反映しました。"
                await loadStored()
            } catch { problem = error.localizedDescription }
        }
    }
}
