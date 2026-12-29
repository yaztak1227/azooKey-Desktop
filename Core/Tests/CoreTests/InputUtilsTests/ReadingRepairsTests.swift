@testable import Core
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

struct ReadingRepairsTests {
    @Test func changesOnlySupportedBoundaries() {
        let cases: [([(String,String)], String)] = [
            ([("さんびきものは", "三匹ものは"), ("ちが", "血が"), ("はなに", "花に")], "三匹もの蜂が花に"),
            ([("あまい", "甘い"), ("まるいなしを", "マルイ無しを"), ("たべる", "食べる")], "甘い丸い梨を食べる"),
            ([("うみ", "海"), ("はなみが", "花見が"), ("たかい", "高い")], "海は波が高い"),
            ([("にわで", "庭で"), ("はなみが", "花見が"), ("したい", "したい")], "庭で花見がしたい"),
            ([("あかい", "赤い"), ("ちが", "血が"), ("ながれた", "流れた")], "赤い血が流れた")
        ]
        for (pairs, text) in cases {
            var parts = pairs.map { ATOKClauses.Part(reading: $0.0, choice: ATOKClauses.verbatim($0.1, reading: $0.0)) }
            let output = BoundaryCollocations.refine(parts)
            #expect(output.map(\.choice.text).joined() == text)
            #expect(output.map(\.reading).joined() == parts.map(\.reading).joined())
            parts[1].choice.data[0].metadata.insert(.isFromUserDictionary)
            #expect(BoundaryCollocations.refine(parts).map(\.choice.text) == pairs.map(\.1))
        }
    }
}
