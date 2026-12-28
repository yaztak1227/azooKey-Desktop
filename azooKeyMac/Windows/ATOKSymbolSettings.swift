import Core
import SwiftUI

struct ATOKSymbolSettings: View {
    private typealias Rule = Config.ATOKSymbolOverrides.Rule
    @Environment(\.dismiss) private var dismiss
    @ConfigState private var rules = Config.ATOKSymbolOverrides()
    @ConfigState private var triple = Config.ATOKTripleDot()

    private func selection(_ keys: String) -> Binding<Rule> {
        Binding {
            rules.value[String(keys.prefix(1))] ?? .inherit
        } set: { rule in
            var updated = rules.value
            for key in keys {
                updated[String(key)] = rule == .inherit ? nil : rule
            }
            $rules.wrappedValue = updated
        }
    }

    private func punctuation(_ key: String, japanese: String, wide: String) -> some View {
        Picker(key, selection: selection(key)) {
            Text("句読点の入力方式に従う").tag(Rule.inherit)
            Text("文脈で自動（\(japanese) / \(key)）").tag(Rule.contextual)
            Text("日本語（\(japanese)）").tag(Rule.japanese)
            Text("半角（\(key)）").tag(Rule.halfWidth)
            Text("全角（\(wide)）").tag(Rule.fullWidth)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("記号ごとの入力設定").font(.headline)
                Spacer()
                Button("完了") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding()
            Divider()
            Form {
                Section {
                    Picker("スラッシュ（/）", selection: selection("/")) {
                        Text("記号の幅に従う").tag(Rule.inherit)
                        Text("通常は「・」、英数字の直後は「/」").tag(Rule.contextual)
                        Text("全角中点（・）").tag(Rule.japanese)
                        Text("半角中点（･）").tag(Rule.halfDot)
                        Text("半角スラッシュ（/）").tag(Rule.halfWidth)
                        Text("全角スラッシュ（／）").tag(Rule.fullWidth)
                        Text("学習に従う").tag(Rule.learned)
                    }
                    Picker("中点の3連打（///）", selection: $triple) {
                        Text("そのまま（・・・）").tag(Config.ATOKTripleDot.Value.unchanged)
                        Text("半角中点3つ（･･･）").tag(Config.ATOKTripleDot.Value.halfDots)
                        Text("三点リーダー1文字（…）").tag(Config.ATOKTripleDot.Value.ellipsis)
                    }
                    Text("「/」で全角中点を3つ続けて入力したときに適用します。一時英語入力中はスラッシュのままです。")
                        .font(.caption).foregroundStyle(.secondary)
                } header: { Text("中点とスラッシュ") }
                Section("句読点") {
                    punctuation(",", japanese: "、", wide: "，")
                    punctuation(".", japanese: "。", wide: "．")
                }
                Section {
                    ForEach(["?", "!", ":", ";", "()", "[]", "{}", "<>", "@", "#", "$", "%", "&", "*", "+", "=", "_", "~", "^", "|"], id: \.self) { keys in
                        Picker(keys == "?" ? "?（Shift＋/）" : keys, selection: selection(keys)) {
                            Text("記号の幅に従う").tag(Rule.inherit)
                            Text("半角に固定").tag(Rule.halfWidth)
                            Text("全角に固定").tag(Rule.fullWidth)
                            Text("学習に従う").tag(Rule.learned)
                        }
                    }
                } header: { Text("記号の幅と学習") }
                Section {
                    Button("個別設定を解除") {
                        $rules.wrappedValue = [:]
                        $triple.wrappedValue = .unchanged
                    }
                    .disabled(rules.value.isEmpty && triple.value == .unchanged)
                    Text("記号と句読点の共通設定に戻します。学習履歴は残ります。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.formStyle(.grouped)
        }
        .frame(width: 520, height: 470)
    }
}
