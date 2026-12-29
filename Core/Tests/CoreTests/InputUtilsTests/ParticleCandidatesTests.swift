@testable import Core
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary
import Testing

private let nounCID = CIDData.一般名詞.cid
private let particleCID = CIDData.係助詞ハ.cid

private func ga() -> Candidate {
    Candidate(text: "が", value: 0, composingCount: .surfaceCount(1),
              lastMid: MIDData.一般.mid,
              data: [.init(word: "が", ruby: "ガ", cid: particleCID,
                           mid: MIDData.一般.mid, value: 0)])
}

private func noun(_ word: String, _ ruby: String) -> Candidate {
    Candidate(text: word, value: 0, composingCount: .surfaceCount(ruby.count),
              lastMid: MIDData.一般.mid,
              data: [.init(word: word, ruby: ruby.toKatakana(), cid: nounCID,
                           mid: MIDData.一般.mid, value: 0)])
}

private func joined(_ word: String, _ ruby: String, particle: String = "が") -> Candidate {
    let head = String(word.dropLast(particle.count))
    let headRuby = String(ruby.dropLast(particle.count))
    return Candidate(text: word, value: 0, composingCount: .surfaceCount(ruby.count),
                     lastMid: MIDData.一般.mid,
                     data: [
                        .init(word: head, ruby: headRuby.toKatakana(), cid: nounCID,
                              mid: MIDData.一般.mid, value: 0),
                        .init(word: particle, ruby: particle.toKatakana(), cid: particleCID,
                              mid: MIDData.一般.mid, value: 0)
                     ])
}

@Test func particleHomophonesAppearAheadOfKanaWithoutMovingExistingWords() {
    let reading = "じょしが"
    let visible = [joined("女子が", reading), noun("ジョシガ", reading), noun(reading, reading)]
    let dictionary: (String) -> [Candidate] = { key in
        switch key {
        case reading: [joined("女子が", reading), joined("助詞が", reading), joined("女史が", reading)]
        case "が": [ga()]
        default: []
        }
    }
    let result = ParticleCandidates.enrich(visible, reading: reading,
                                            composingCount: .surfaceCount(reading.count), dictionary: dictionary)
    #expect(result.prefix(3).map(\.text) == ["女子が", "助詞が", "女史が"])
    #expect(result.map(\.text).filter { $0 == "助詞が" }.count == 1)
    #expect(result.suffix(2).map(\.text) == ["ジョシガ", reading])
}

@Test func particleHomophonesCanBeBuiltFromDictionaryStems() {
    let reading = "じょしが"
    let particle = ga()
    let result = ParticleCandidates.enrich([joined("女子が", reading)], reading: reading,
                                            composingCount: .inputCount(5)) { key in
        switch key {
        case reading: [joined("女子が", reading)]
        case "じょし": [noun("女子", "じょし"), noun("助詞", "じょし")]
        case "が": [particle]
        default: []
        }
    }
    let choice = result.first { $0.text == "助詞が" }
    #expect(choice != nil)
    #expect(choice?.data.map(\.word).joined() == "助詞が")
    #expect(choice?.data.map(\.ruby).joined() == reading.toKatakana())
    #expect(choice?.composingCount == .inputCount(5))
}

@Test func particleEnrichmentRequiresADictionaryParticleBoundary() {
    let reading = "しごと"
    let visible = [noun("仕事", reading), noun(reading, reading)]
    let result = ParticleCandidates.enrich(visible, reading: reading,
                                            composingCount: .surfaceCount(reading.count)) { key in
        switch key {
        case reading: [noun("仕事", reading)]
        case "しご": [noun("死語", "しご")]
        case "と": [Candidate(text: "と", value: 0, composingCount: .surfaceCount(1), lastMid: MIDData.一般.mid,
                            data: [.init(word: "と", ruby: "ト", cid: particleCID, mid: MIDData.一般.mid, value: 0)])]
        default: []
        }
    }
    #expect(result.map(\.text) == visible.map(\.text))
}
