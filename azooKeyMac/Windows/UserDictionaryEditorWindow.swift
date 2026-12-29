//
//  UserDictionaryEditorWindow.swift
//  azooKeyMac
//
//  Created by miwa on 2024/09/22.
//

import Core
import SwiftUI

struct UserDictionaryEditorWindow: View {

    @ConfigState private var userDictionary = Config.UserDictionary()

    @State private var showDetailsPreview = false
    @State private var importing = false
    @State private var showingAutoLearnedWords = false
    @State private var editTargetID: UUID?
    @State private var undoItem: Config.UserDictionaryEntry?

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

    /// Read the current user dictionary value through the `@ConfigState` binding (i.e. the
    /// in-memory store) instead of `userDictionary.value` (which decodes from UserDefaults
    /// on every access). Writes still go through `updateUserDictionary` below.
    private var userDictionaryValue: Config.UserDictionary.Value {
        self.$userDictionary.wrappedValue
    }

    private var isAdditionDisabled: Bool {
        self.userDictionaryValue.items.count >= 50
    }

    /// Mutate the user dictionary through the `@ConfigState` binding so the backing store and
    /// any other window observing the same item are kept in sync. Direct `userDictionary.value`
    /// mutation only writes to UserDefaults and bypasses the store, which left "x件のアイテム"
    /// counts stale in other views (see fix/user-dictionary-count-update).
    private func updateUserDictionary(_ transform: (inout Config.UserDictionary.Value) -> Void) {
        var value = self.$userDictionary.wrappedValue
        transform(&value)
        self.$userDictionary.wrappedValue = value
    }

    private func exportUserDictionary() {
        if let appDelegate = NSApplication.shared.delegate as? AppDelegate {
            appDelegate.exportUserDictionaryAndReloadConverter()
        }
    }

    var body: some View {
        VStack {
            Text("ユーザ辞書の設定")
                .bold()
                .font(.title)
            Text("手動登録は最大50件です。ファイルからの登録は別枠です。")
                .font(.caption)
            Spacer()
            if let editTargetID {
                let itemBinding = Binding(
                    get: {
                        self.userDictionaryValue.items.first {
                            $0.id == editTargetID
                        } ?? .init(word: "", reading: "")
                    },
                    set: { newItem in
                        self.updateUserDictionary { value in
                            if let index = value.items.firstIndex(where: { $0.id == editTargetID }) {
                                value.items[index] = newItem
                            }
                        }
                    }
                )
                Form {
                    TextField("単語", text: itemBinding.word)
                    TextField("読み", text: itemBinding.reading)
                    TextField("コメント", text: itemBinding.nonNullHint, axis: .vertical)
                        .lineLimit(1...4)
                    TextField("詳細（Markdown）", text: itemBinding.markdown, axis: .vertical)
                        .lineLimit(2...6)
                    Text(verbatim: "候補の横にコメント、サイドペインに詳細を表示します。見出し（## ）、太字（**語句**）、箇条書き（- ）が使えます。")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Spacer()
                        Button("詳細をプレビュー") { showDetailsPreview = true }
                            .disabled(itemBinding.markdown.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .popover(isPresented: $showDetailsPreview) {
                                ScrollView {
                                    Text(AttributedString(DictionaryMarkdown.render(itemBinding.markdown.wrappedValue)))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                }
                                .frame(width: 372, height: 218)
                                .padding()
                            }
                        Button("完了", systemImage: "checkmark") {
                            self.editTargetID = nil
                            self.exportUserDictionary()
                        }
                        Spacer()
                    }
                }
            } else {
                HStack {
                    Spacer()
                    Button("自動登録した単語…") { showingAutoLearnedWords = true }
                    Button("ファイルから登録…") { importing = true }
                    Button("追加", systemImage: "plus") {
                        let newItem = Config.UserDictionaryEntry(word: "", reading: "", hint: nil)
                        self.updateUserDictionary { value in
                            value.items.append(newItem)
                        }
                        self.editTargetID = newItem.id
                        self.undoItem = nil
                    }
                    .disabled(self.isAdditionDisabled)
                    if self.isAdditionDisabled {
                        Label("手動登録の上限です", systemImage: "exclamationmark.octagon")
                            .foregroundStyle(.red)
                    }
                    if let undoItem {
                        Button("元に戻す", systemImage: "arrow.uturn.backward") {
                            self.updateUserDictionary { value in
                                value.items.append(undoItem)
                            }
                            self.undoItem = nil
                            self.exportUserDictionary()
                        }
                    }
                    Spacer()
                }
            }
            HStack {
                Spacer()
                Table(self.userDictionaryValue.items) {
                    TableColumn("") { item in
                        HStack {
                            Button("編集する", systemImage: "pencil") {
                                self.editTargetID = item.id
                                self.undoItem = nil
                            }
                            .buttonStyle(.bordered)
                            .labelStyle(.iconOnly)
                            Button("削除する", systemImage: "trash", role: .destructive) {
                                self.updateUserDictionary { value in
                                    if let itemIndex = value.items.firstIndex(where: { $0.id == item.id }) {
                                        self.undoItem = value.items[itemIndex]
                                        value.items.remove(at: itemIndex)
                                    }
                                }
                                self.exportUserDictionary()
                            }
                            .buttonStyle(.bordered)
                            .labelStyle(.iconOnly)
                        }
                    }
                    TableColumn("単語", value: \.word)
                    TableColumn("読み", value: \.reading)
                    TableColumn("コメント", value: \.nonNullHint)
                    TableColumn("詳細") { item in
                        if !item.markdown.isEmpty { Image(systemName: "doc.richtext").accessibilityLabel("詳細あり") }
                    }.width(38)
                }
                .disabled(editTargetID != nil)
                Spacer()
            }
            Spacer()
        }
        .sheet(isPresented: $importing) { DictionaryImportSheet() }
        .sheet(isPresented: $showingAutoLearnedWords) { AutoLearnedDictionarySheet() }
        .frame(minHeight: 300, maxHeight: 600)
        .frame(minWidth: 600, maxWidth: 800)
    }
}

#Preview {
    UserDictionaryEditorWindow()
}
