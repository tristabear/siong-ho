import XCTest
@testable import SiongHoCore

/// Ported from editor/lib/logic.test.ts: the web editor's
/// timing-preservation rules, which the app must keep.
final class EditorTests: XCTestCase {
    func timed(_ text: String, from: Double = 0, step: Double = 0.1) -> [CharTiming] {
        text.codePoints.enumerated().map { i, t in
            CharTiming(t: t,
                       s: ((from + Double(i) * step) * 1000).rounded() / 1000,
                       e: ((from + Double(i + 1) * step) * 1000).rounded() / 1000)
        }
    }

    var sample: [ElementJSON] {
        [
            ElementJSON(lines: ["可是他都沒有", "告訴市民"],
                        lineChars: [timed("可是他都沒有", from: 0.14), timed("告訴市民", from: 0.74)],
                        start: nil, end: nil),
            ElementJSON(lines: ["到底他憑什麼"], lineChars: [timed("到底他憑什麼", from: 1.3)], start: nil, end: nil),
        ]
    }

    func untimed(_ text: String) -> ElementJSON { ElementJSON(lines: [text], lineChars: nil, start: nil, end: nil) }

    func testLoadsElementsWithTiming() {
        let doc = CaptionEditing.doc(from: sample)
        XCTAssertEqual(doc.count, 2)
        XCTAssertEqual(doc[0].lines[0].text, "可是他都沒有")
        XCTAssertEqual(doc[0].lines[0].tokens[0].s, 0.14)
    }

    func testLoadsMissingTimingAsUntimed() {
        let doc = CaptionEditing.doc(from: [untimed("沒有時間資料")])
        XCTAssertTrue(doc[0].lines[0].tokens.allSatisfy { $0.s == nil && $0.e == nil })
        XCTAssertNil(Timing.intrinsic(doc[0]).start)
    }

    func testRetokenizeKeepsUntouchedTimestamps() {
        let before = CaptionEditing.doc(from: sample)[0].lines[0].tokens
        let after = retokenize(before, "可是她都沒有")
        XCTAssertEqual(after.map(\.t).joined(), "可是她都沒有")
        XCTAssertEqual(after[0], before[0])
        XCTAssertEqual(after[1], before[1])
        XCTAssertEqual(after[3], before[3])
        XCTAssertEqual(after[5], before[5])
        XCTAssertNil(after[2].s)
        XCTAssertNil(after[2].e)
    }

    func testRetokenizeInsertDelete() {
        let before = timed("台北市", from: 2.0).map { Token(t: $0.t, s: $0.s, e: $0.e) }
        let inserted = retokenize(before, "台北新市")
        XCTAssertEqual(inserted[0], before[0])
        XCTAssertEqual(inserted[1], before[1])
        XCTAssertNil(inserted[2].s)
        XCTAssertEqual(inserted[3], before[2])
        let deleted = retokenize(before, "台市")
        XCTAssertEqual(deleted[0], before[0])
        XCTAssertEqual(deleted[1], before[2])
    }

    func testSplitLineLooksUpTimestamp() {
        let doc = CaptionEditing.doc(from: sample)
        let original = doc[0].lines[0].tokens
        let r = CaptionEditing.splitLine(doc, lineID: doc[0].lines[0].id, at: 3)
        XCTAssertEqual(r.doc[0].lines.count, 3)
        XCTAssertEqual(r.doc[0].lines[0].text, "可是他")
        XCTAssertEqual(r.doc[0].lines[1].text, "都沒有")
        XCTAssertEqual(r.doc[0].lines[1].tokens[0].s, original[3].s)
        XCTAssertEqual(r.caret?.tokenIndex, 0)
        XCTAssertEqual(Array(r.doc[0].lines.flatMap(\.tokens).prefix(6)), original)
    }

    func testMergeLinesKeepsTimestamps() {
        let doc = CaptionEditing.doc(from: sample)
        let before = doc[0].lines.flatMap(\.tokens)
        let r = CaptionEditing.mergeLineBackwards(doc, lineID: doc[0].lines[1].id)
        XCTAssertEqual(r.doc[0].lines.count, 1)
        XCTAssertEqual(r.doc[0].lines[0].tokens, before)
        XCTAssertEqual(r.caret?.tokenIndex, 6)
    }

    func testBackspaceAtBlockStartMergesBlocks() {
        let doc = CaptionEditing.doc(from: sample)
        let r = CaptionEditing.mergeLineBackwards(doc, lineID: doc[1].lines[0].id)
        XCTAssertEqual(r.doc.count, 1)
        XCTAssertEqual(r.doc[0].lines[1].text, "告訴市民到底他憑什麼")
        XCTAssertEqual(r.doc[0].lines[1].tokens[4].s, 1.3)
    }

    func testBreakAndMergeAreInverse() {
        let doc = CaptionEditing.doc(from: sample)
        let broken = CaptionEditing.breakBlock(doc, blockIndex: 0, lineIndex: 1)
        XCTAssertEqual(broken.count, 3)
        let merged = CaptionEditing.mergeBlockUp(broken, blockIndex: 1)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].lines.flatMap(\.tokens), doc[0].lines.flatMap(\.tokens))
    }

    func testBlockTimingIgnoresUntimedEdges() {
        var doc = CaptionEditing.doc(from: sample)
        doc = CaptionEditing.editText(doc, lineID: doc[0].lines[0].id, text: "啊可是他都沒有嗎")
        let t = Timing.intrinsic(doc[0])
        XCTAssertEqual(t.start, 0.14)
        XCTAssertEqual(t.end, 1.14)
    }

    func testUntimedBlocksBorrowSpan() {
        let doc = CaptionEditing.doc(from: [sample[0], untimed("全新的字幕"), sample[1]])
        let timings = Timing.resolve(doc)
        XCTAssertFalse(timings[0].derived)
        XCTAssertTrue(timings[1].derived)
        XCTAssertEqual(timings[1].start, 1.14)
        XCTAssertEqual(timings[1].end, 1.3)
        XCTAssertTrue(Timing.issues(doc, timings).contains(TimingIssue(blockIndex: 1, kind: .derived)))
    }

    func testCompressedRunIsFlagged() {
        let doc = CaptionEditing.doc(from: [ElementJSON(
            lines: ["這句話被壓縮到很短"], lineChars: [timed("這句話被壓縮到很短", step: 0.01)], start: nil, end: nil)])
        XCTAssertTrue(Timing.issues(doc, Timing.resolve(doc)).contains(TimingIssue(blockIndex: 0, kind: .maybeMisaligned)))
    }

    func testFewFastCharactersNotFlagged() {
        let doc = CaptionEditing.doc(from: [ElementJSON(
            lines: ["快快慢慢慢慢慢"],
            lineChars: [timed("快快", step: 0.01) + timed("慢慢慢慢慢", from: 0.02, step: 0.1)], start: nil, end: nil)])
        XCTAssertFalse(Timing.issues(doc, Timing.resolve(doc)).contains { $0.kind == .maybeMisaligned })
    }

    func testSRT() {
        let doc = CaptionEditing.doc(from: sample)
        XCTAssertEqual(Timing.srt(doc, Timing.resolve(doc)),
                       "1\n00:00:00,140 --> 00:00:01,140\n可是他都沒有\n告訴市民\n\n"
                       + "2\n00:00:01,300 --> 00:00:01,900\n到底他憑什麼\n")
        XCTAssertEqual(Array(Timing.srtData(doc).prefix(3)), [0xEF, 0xBB, 0xBF])
    }

    func testDegenerateSpanWidened() {
        let doc = CaptionEditing.doc(from: [untimed("新字幕")])
        XCTAssertTrue(Timing.srt(doc, [ResolvedTiming(start: 5, end: 5, derived: true)])
            .contains("00:00:05,000 --> 00:00:05,500"))
    }

    func testTimeFormatting() {
        XCTAssertEqual(Timing.srtTime(0), "00:00:00,000")
        XCTAssertEqual(Timing.srtTime(61.5), "00:01:01,500")
        XCTAssertEqual(Timing.srtTime(3661.007), "01:01:01,007")
    }

    func testEmptyBlocksDroppedFromSRT() {
        let doc = CaptionEditing.doc(from: [sample[0], untimed("  ")])
        XCTAssertEqual(Timing.srt(doc, Timing.resolve(doc)).components(separatedBy: "-->").count - 1, 1)
    }

    func testTitles() {
        XCTAssertEqual(CaptionEditing.deriveTitle(CaptionEditing.doc(from: [untimed("台北車站怎麼走"), untimed("謝謝提醒")])),
                       "台北車站怎麼走 謝謝提醒")
        let long = CaptionEditing.doc(from: [untimed("一二三四五六七八九十一二三四五六七八九十🙂多出來的字")])
        XCTAssertEqual(CaptionEditing.deriveTitle(long, maxLength: 21), "一二三四五六七八九十一二三四五六七八九十🙂…")
        XCTAssertEqual(CaptionEditing.deriveTitle(CaptionEditing.doc(from: [untimed("   ")])), "")
    }

    func testDocumentRoundTripsThroughJSON() throws {
        let doc = CaptionEditing.editText(CaptionEditing.doc(from: sample),
                                          lineID: CaptionEditing.doc(from: sample)[0].lines[0].id, text: "x")
        let data = try JSONEncoder().encode(doc)
        XCTAssertEqual(try JSONDecoder().decode(CaptionDoc.self, from: data), doc)
    }
}
