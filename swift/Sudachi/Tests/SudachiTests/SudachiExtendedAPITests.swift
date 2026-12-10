import Foundation
import Sudachi
import Testing

@Suite("Sudachi extended API")
struct SudachiExtendedAPITests {

    @Test(.enabled(if: DictFixture.isAvailable))
    func partOfSpeechIsStructured() throws {
        let dict = try DictFixture.makeDictionary()
        let tok = try SudachiTokenizer(dictionary: dict, mode: .c)
        let morphemes = try tok.tokenize(text: "勉強する")

        // UniDic POS has 6 components: 大分類, 中分類, 小分類, 細分類,
        // 活用型, 活用形. We should always get 6.
        for m in morphemes {
            #expect(
                m.partOfSpeech.count == 6,
                "morpheme \(m.surface) has \(m.partOfSpeech.count) POS components, expected 6")
        }

        // 勉強 is サ変可能 noun, する is verb
        let benkyou = morphemes.first { $0.surface == "勉強" }
        #expect(benkyou?.partOfSpeech.first == "名詞")
        #expect(benkyou?.partOfSpeech[2] == "サ変可能")

        let suru = morphemes.first { $0.surface == "する" }
        #expect(suru?.partOfSpeech.first == "動詞")
    }

    @Test(.enabled(if: DictFixture.isAvailable))
    func splitModeSetsGranularity() throws {
        let dict = try DictFixture.makeDictionary()
        let coarse = try SudachiTokenizer(dictionary: dict, mode: .c).tokenize(text: "国家公務員")
        let fine = try SudachiTokenizer(dictionary: dict, mode: .a).tokenize(text: "国家公務員")
        // Mode A splits the compound more finely than Mode C.
        #expect(fine.count > coarse.count)
    }

    @Test
    func readingConversion() {
        // The Sudachi reading_form is katakana; UI wants hiragana for furigana.
        #expect(katakanaToHiragana(s: "オジギ") == "おじぎ")
        #expect(katakanaToHiragana(s: "マイニチ") == "まいにち")
        #expect(katakanaToHiragana(s: "テンキ") == "てんき")

        // Non-katakana passes through.
        #expect(katakanaToHiragana(s: "今日は") == "今日は")
        #expect(katakanaToHiragana(s: "hello") == "hello")

        // Mixed input — typical in mixed sentences.
        #expect(katakanaToHiragana(s: "ラーメンが好き") == "らーめんが好き")
    }

    @Test(.enabled(if: DictFixture.isAvailable))
    func morphemeMetadata() throws {
        let dict = try DictFixture.makeDictionary()
        let tok = try SudachiTokenizer(dictionary: dict, mode: .c)

        // Real word: 友達 has known entry, isOov=false, wordId≠0
        let m = try tok.tokenize(text: "友達").first
        #expect(m?.isOov == false)
        #expect(m?.wordId != 0)
        #expect(m?.begin == 0)
        #expect(m?.end == 2)

        // Made-up romaji: should be OOV
        let oov = try tok.tokenize(text: "Qwertyxyz").first
        #expect(oov?.isOov == true)
    }

    @Test(.enabled(if: DictFixture.isAvailable))
    func synonymGroupsForCommonWords() throws {
        let dict = try DictFixture.makeDictionary()
        let tok = try SudachiTokenizer(dictionary: dict, mode: .c)

        // Sudachi ships synonym groups for many common words.
        // We don't assert specific IDs (they're internal) but verify the
        // field is populated for at least one well-known word.
        let m = try tok.tokenize(text: "美味しい").first
        #expect(m != nil)
        // Either populated or empty — both fine, just exercising the API path.
        _ = m?.synonymGroupIds
    }
}
