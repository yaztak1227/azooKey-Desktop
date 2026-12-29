import Core
import SwiftUI

struct AutoLearnedDictionarySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [AutoLearnedUserDictionary.Entry] = []
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("自動登録した単語").font(.title2.bold())

            Table(entries) {
                TableColumn("単語", value: \.surface)
                TableColumn("読み", value: \.reading)
                TableColumn("") { entry in
                    Button(role: .destructive) {
                        delete(entry)
                    } label: {
                        Label("「\(entry.surface)」を削除", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                    .labelStyle(.iconOnly)
                }.width(40)
            }
            .overlay {
                if entries.isEmpty && errorMessage == nil {
                    Text("自動登録した単語はありません。").foregroundStyle(.secondary)
                }
            }

            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            }

            HStack {
                if errorMessage != nil {
                    Button("再読み込み", action: loadEntries)
                    }
                Spacer()
                Button("閉じる") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 460, height: 320)
        .onAppear(perform: loadEntries)
    }

    private func loadEntries() {
        errorMessage = nil
        do {
            entries = try AutoLearnedUserDictionary.entries(in: AppGroup.memoryDirectoryURL())
        } catch {
            errorMessage = "自動登録した単語を読み込めませんでした。\(error.localizedDescription)"
        }
    }

    private func delete(_ entry: AutoLearnedUserDictionary.Entry) {
        errorMessage = nil
        do {
            try AutoLearnedUserDictionary.forget(
                reading: entry.reading, surface: entry.surface, in: AppGroup.memoryDirectoryURL()
            )
            entries.removeAll { $0.id == entry.id }
        } catch {
            errorMessage = "「\(entry.surface)」を削除できませんでした。\(error.localizedDescription)"
        }
    }
}
