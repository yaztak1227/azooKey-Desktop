@testable import Core
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

struct CounterPhrasesTests {
    private func part(_ reading: String, _ text: String) -> ATOKClauses.Part {
        .init(reading: reading, choice: ATOKClauses.verbatim(text, reading: reading))
    }

    @Test func numericChoicesKeepSurroundingWords() {
        #expect(CounterPhrases.alternatives(for: part("ごぜんろくじはんに", "午前6時半に")).contains("午前六時半に"))
        #expect(CounterPhrases.alternatives(for: part("はつかまで", "２０日まで")) == ["二十日まで"])
        for input in [part("5にち", "5日"), part("ぜろさんがつ", "03月"), part("みせのなまえ", "ショップ2"),
                      part("いってんごにち", "1.5日"), part("せんごひゃくえん", "1,500円")] {
            #expect(CounterPhrases.alternatives(for: input).isEmpty)
        }
    }

    @Test func restoresAgeBoundaryButLeavesTopicParticlesAlone() {
        let first = part("らいねんは", "来年は")
        let following = [part("たちに", "質に"), part("なります", "なります")]
        let input = [first] + following
        let output = CounterPhrases.refine(input)
        #expect(output.map(\.choice.text) == ["来年", "二十歳に", "なります"])
        #expect(output.map(\.reading).joined() == input.map(\.reading).joined())
        var learned = first
        learned.choice.data[0].metadata.insert(.isLearned)
        #expect(CounterPhrases.refine([learned] + following).first?.choice.text == "来年は")
        #expect(CounterPhrases.refine([first, part("たちに", "立ちに"), part("いく", "行く")]).first?.choice.text == "来年は")
    }

    @Test func choosesFloorOnlyInBuildingContext() {
        let floor = part("さんがいの", "三界の")
        #expect(CounterPhrases.refine([part("こうしゃの", "校舎の"), floor]).last?.choice.text == "三階の")
        #expect(CounterPhrases.refine([part("ぶっきょうの", "仏教の"), floor]).last?.choice.text == "三界の")
    }

    @Test func volumeRequiresAMeasureAndAnIndependentCounter() {
        let rice = part("こめを", "米を")
        let sho = part("いっしょう", "一生")
        #expect(CounterPhrases.refine([rice, sho]).last?.choice.text == "一升")
        for input in [[rice, part("いっしょうけんめい", "一生懸命")],
                      [rice, sho, part("けんめいに", "懸命に")],
                      [part("めもりを", "メモリを"), sho],
                      [rice, part("かった。", "買った。"), sho]] {
            #expect(CounterPhrases.refine(input).map(\.choice.text) == input.map(\.choice.text))
        }
    }
}
