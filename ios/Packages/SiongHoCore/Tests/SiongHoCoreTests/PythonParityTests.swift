import XCTest
@testable import SiongHoCore

/// Checks the Swift port against answers produced by the original Python
/// code (tools/parity/make_fixtures.py). Any difference here means the
/// iPhone would make different captions than the website.
final class PythonParityTests: XCTestCase {
    func fixture(_ name: String) throws -> Any {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "json"))
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url))
    }

    func words(_ raw: Any) -> [TimedWord] {
        (raw as! [[String: Any]]).map {
            TimedWord(word: $0["word"] as! String, start: ($0["start"] as! NSNumber).doubleValue,
                      end: ($0["end"] as! NSNumber).doubleValue)
        }
    }

    func testGlossaryApply() throws {
        let root = try fixture("glossary") as! [String: Any]
        for c in root["apply"] as! [[String: Any]] {
            let entries = (c["glossary"] as! [[String]]).map { GlossaryEntry(wrong: $0[0], right: $0[1]) }
            let input = Transcript(text: c["text"] as! String, words: words(c["words"]!))
            let expected = c["expected"] as! [String: Any]
            let got = Glossary.apply(input, entries: entries)
            XCTAssertEqual(got.text, expected["text"] as? String)
            XCTAssertEqual(got.words, words(expected["words"]!), "glossary \(entries.map(\.wrong))")
        }
    }

    func testGlossaryPrompt() throws {
        let root = try fixture("glossary") as! [String: Any]
        for c in root["prompt"] as! [[String: Any]] {
            let entries = (c["glossary"] as! [[String]]).map { GlossaryEntry(wrong: $0[0], right: $0[1]) }
            XCTAssertEqual(Glossary.initialPrompt(entries: entries), c["expected"] as? String)
        }
    }

    func testAlignChunkPlan() throws {
        for c in try fixture("align_plan") as! [[String: Any]] {
            let text = (c["text"] as! String).codePoints
            let duration = (c["duration"] as! NSNumber).doubleValue
            let got = ForcedAligner.buildChunks(text, duration: duration)
            let expected = c["chunks"] as! [[String: Any]]
            XCTAssertEqual(got.count, expected.count, "duration \(duration)")
            for (g, e) in zip(got, expected) {
                XCTAssertEqual(g.coreStart, (e["core_start"] as! NSNumber).doubleValue)
                XCTAssertEqual(g.coreEnd, (e["core_end"] as! NSNumber).doubleValue)
                XCTAssertEqual(g.extStart, (e["ext_start"] as! NSNumber).doubleValue)
                XCTAssertEqual(g.extEnd, (e["ext_end"] as! NSNumber).doubleValue)
                XCTAssertEqual(g.extText.joined(), e["ext_text"] as? String)
                XCTAssertEqual(g.coreOffset, e["core_offset"] as? Int)
                XCTAssertEqual(g.coreLength, e["core_len"] as? Int)
            }
        }
    }

    func testTrellisAndBacktrack() throws {
        for (k, c) in (try fixture("trellis") as! [[String: Any]]).enumerated() {
            let logits = (c["logits"] as! [[NSNumber]]).map { $0.map(\.floatValue) }
            let tokens = c["tokens"] as! [Int]
            let blank = c["blank"] as! Int
            let emission = ForcedAligner.logSoftmax(logits)
            let trellis = ForcedAligner.trellis(emission, tokens: tokens, blank: blank)

            // JSON has no infinity, so the fixture writes it as "inf"/"-inf".
            let expectedLast = (c["trellis_last_row"] as! [Any]).map { v -> Float in
                if let s = v as? String { return s.hasPrefix("-") ? -.infinity : .infinity }
                return (v as! NSNumber).floatValue
            }
            for (g, e) in zip(trellis.last!, expectedLast) {
                if e.isInfinite { XCTAssertEqual(g, e) } else { XCTAssertEqual(g, e, accuracy: 1e-3, "case \(k)") }
            }

            let path = ForcedAligner.backtrack(trellis, emission, tokens: tokens, blank: blank)
            if let expected = c["segments"] as? [[Int]] {
                let got = try XCTUnwrap(path, "case \(k): Python found a path")
                XCTAssertEqual(ForcedAligner.mergeRepeats(got).map { [$0.start, $0.end] }, expected, "case \(k)")
            } else {
                XCTAssertNil(path, "case \(k): Python found no path")
            }
        }
    }

    struct FixedSegmenter: WordSegmenting {
        let words: [String]
        func segment(_ text: String) throws -> [String] { words }
    }

    struct FixedTagger: PosTagging {
        let tags: [String]
        func tag(_ words: [String]) throws -> [String] { tags }
    }

    func testChunkerLineBreaks() throws {
        let cases = try fixture("chunker") as! [[String: Any]]
        if cases.isEmpty { throw XCTSkip("run tools/parity/compare.py first to produce CKIP output") }
        for c in cases {
            let t = c["transcript"] as! [String: Any]
            let transcript = Transcript(text: t["text"] as! String, words: words(t["words"]!))
            let got = try Chunker.chunk(
                transcript,
                segmenter: FixedSegmenter(words: c["words"] as! [String]),
                tagger: FixedTagger(tags: c["tags"] as! [String]),
                maxCharsPerLine: c["max_chars"] as! Int,
                linesPerElement: c["lines_per_element"] as! Int,
                strategy: BreakStrategy(rawValue: c["strategy"] as! String)!,
                keepPunctuation: c["keep_punctuation"] as! Bool)
            let expectedData = try JSONSerialization.data(withJSONObject: c["elements"]!)
            let expected = try JSONDecoder().decode([ElementJSON].self, from: expectedData)
            XCTAssertEqual(got, expected, "\(c["name"]!) max \(c["max_chars"]!) \(c["strategy"]!)")
        }
    }
}
