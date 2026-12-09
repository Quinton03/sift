import XCTest
@testable import SiftCore

final class SegmentMergerTests: XCTestCase {
    func r(_ s: Double, _ e: Double, _ t: String) -> RawResult { RawResult(start: s, end: e, text: t) }

    func testEmptyAndEmptyText() {
        XCTAssertEqual(SegmentMerger.merge([]), [])
        XCTAssertEqual(SegmentMerger.merge([r(0, 1, "  "), r(1, 2, "")]), [])
    }

    func testJoinsCloseResults() {
        let m = SegmentMerger.merge([r(0, 2, "Hello"), r(2.5, 4, " world ")])
        XCTAssertEqual(m, [Segment(start: 0, end: 4, text: "Hello world")])
    }

    func testGapBreak() {
        let m = SegmentMerger.merge([r(0, 2, "One"), r(3.2, 4, "Two"), r(4.5, 6, "Three")])
        XCTAssertEqual(m.count, 2)
        XCTAssertEqual(m[0], Segment(start: 0, end: 2, text: "One"))
        XCTAssertEqual(m[1], Segment(start: 3.2, end: 6, text: "Two Three"))
        // just under the gap stays joined
        XCTAssertEqual(SegmentMerger.merge([r(0, 2, "a"), r(3.1, 4, "b")]).count, 1)
    }

    func testSortsByStart() {
        let m = SegmentMerger.merge([r(2, 3, "second"), r(0, 1.5, "first")])
        XCTAssertEqual(m, [Segment(start: 0, end: 3, text: "first second")])
    }

    func testSoftMaxBreaksAtSentenceEnd() {
        let m = SegmentMerger.merge([r(0, 10, "Part one"), r(10, 21, "ends here."), r(21, 25, "Next")])
        XCTAssertEqual(m.count, 2)
        XCTAssertEqual(m[0].text, "Part one ends here.")
        XCTAssertEqual(m[1].text, "Next")
    }

    func testSoftMaxWithoutSentenceEndKeepsGoing() {
        let m = SegmentMerger.merge([r(0, 10, "a"), r(10, 21, "b"), r(21, 30, "c.")])
        XCTAssertEqual(m.count, 1)
        XCTAssertEqual(m[0].end, 30)
    }

    func testHardMax() {
        let m = SegmentMerger.merge([r(0, 20, "a"), r(20, 41, "b"), r(41, 45, "c")])
        XCTAssertEqual(m.count, 2)
        XCTAssertEqual(m[0].text, "a b")
        XCTAssertEqual(m[1].text, "c")
    }

    func testShortSentenceEndDoesNotBreak() {
        XCTAssertEqual(SegmentMerger.merge([r(0, 3, "Hi."), r(3, 6, "There?")]).count, 1)
    }
}

final class TranscriptTextTests: XCTestCase {
    let segs = [Segment(start: 0, end: 5, text: "a"), Segment(start: 5, end: 9, text: "b"), Segment(start: 12, end: 20, text: "c")]

    func testCurrentIndex() {
        XCTAssertNil(TranscriptText.currentIndex(in: [], at: 3))
        XCTAssertEqual(TranscriptText.currentIndex(in: segs, at: -1), 0)
        XCTAssertEqual(TranscriptText.currentIndex(in: segs, at: 0), 0)
        XCTAssertEqual(TranscriptText.currentIndex(in: segs, at: 4.9), 0)
        XCTAssertEqual(TranscriptText.currentIndex(in: segs, at: 5), 1)
        XCTAssertEqual(TranscriptText.currentIndex(in: segs, at: 10), 1) // in a gap: last started
        XCTAssertEqual(TranscriptText.currentIndex(in: segs, at: 12), 2)
        XCTAssertEqual(TranscriptText.currentIndex(in: segs, at: 999), 2)
        XCTAssertEqual(TranscriptText.currentIndex(in: [segs[1]], at: 0), 0)
    }

    func testTexts() {
        XCTAssertEqual(TranscriptText.plainText(segs), "a\n\nb\n\nc")
        XCTAssertEqual(TranscriptText.plainText([]), "")
        let st = TranscriptText.stampedText([Segment(start: 12, end: 13, text: "x"), Segment(start: 3725, end: 3730, text: "y")])
        XCTAssertEqual(st, "[0:12] x\n[1:02:05] y")
    }

    func testBlobRoundTrip() {
        let d = Blob.encode(segs)
        XCTAssertEqual(Blob.decode([Segment].self, d), segs)
        XCTAssertNil(Blob.decode([Segment].self, nil))
        XCTAssertNil(Blob.decode([Segment].self, Data()))
    }
}

final class FormatTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ mi: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi))!
    }

    func testDurationAndTimer() {
        for f in [Format.duration, Format.timer] {
            XCTAssertEqual(f(0), "00:00")
            XCTAssertEqual(f(5), "00:05")
            XCTAssertEqual(f(5.9), "00:05")
            XCTAssertEqual(f(521), "08:41")
            XCTAssertEqual(f(1934), "32:14")
            XCTAssertEqual(f(3599), "59:59")
            XCTAssertEqual(f(3600), "1:00:00")
            XCTAssertEqual(f(3723), "1:02:03")
            XCTAssertEqual(f(-4), "00:00")
            XCTAssertEqual(f(36000), "10:00:00")
        }
    }

    func testStamp() {
        XCTAssertEqual(Format.stamp(0), "0:00")
        XCTAssertEqual(Format.stamp(12), "0:12")
        XCTAssertEqual(Format.stamp(65), "1:05")
        XCTAssertEqual(Format.stamp(760), "12:40")
        XCTAssertEqual(Format.stamp(3723), "1:02:03")
    }

    func testDayLabel() {
        let now = date(2026, 12, 9, 15, 40) // Wednesday
        XCTAssertEqual(Format.dayLabel(date(2026, 12, 9, 0, 5), now: now, calendar: cal), "Today")
        XCTAssertEqual(Format.dayLabel(date(2026, 12, 8, 23, 59), now: now, calendar: cal), "Yesterday")
        XCTAssertEqual(Format.dayLabel(date(2026, 12, 7), now: now, calendar: cal), "Mon")
        XCTAssertEqual(Format.dayLabel(date(2026, 12, 4), now: now, calendar: cal), "Fri")
        XCTAssertEqual(Format.dayLabel(date(2026, 12, 3), now: now, calendar: cal), "Dec 3")
        XCTAssertEqual(Format.dayLabel(date(2026, 1, 15), now: now, calendar: cal), "Jan 15")
        XCTAssertEqual(Format.dayLabel(date(2025, 12, 3), now: now, calendar: cal), "Dec 3, 2025")
    }

    func testDefaultTitle() {
        XCTAssertEqual(Format.defaultTitle(date(2026, 12, 9, 15, 40), calendar: cal), "Dec 9, 3:40 PM")
        XCTAssertEqual(Format.defaultTitle(date(2026, 3, 1, 0, 5), calendar: cal), "Mar 1, 12:05 AM")
    }
}

final class WaveformTests: XCTestCase {
    func testEmpty() {
        XCTAssertEqual(Waveform.bars([], count: 4), [0.12, 0.12, 0.12, 0.12])
        XCTAssertEqual(Waveform.bars([1, 2], count: 0), [])
    }

    func testMaxPooling() {
        let b = Waveform.bars([0, 255, 51, 102, 0, 0], count: 3)
        XCTAssertEqual(b.count, 3)
        XCTAssertEqual(b[0], 1.0, accuracy: 1e-9)
        XCTAssertEqual(b[1], 0.4, accuracy: 1e-9)
        XCTAssertEqual(b[2], 0.12, accuracy: 1e-9) // floor
    }

    func testUnevenPoolingKeepsPeak() {
        let levels = [UInt8](repeating: 10, count: 7) + [200]
        let b = Waveform.bars(levels, count: 3)
        XCTAssertEqual(b.count, 3)
        XCTAssertEqual(b.max()!, 200.0 / 255.0, accuracy: 1e-9)
    }

    func testStretch() {
        let b = Waveform.bars([255, 0], count: 4)
        XCTAssertEqual(b, [1.0, 1.0, 0.12, 0.12])
        XCTAssertEqual(Waveform.bars([128], count: 3).count, 3)
    }

    func testRMSMapping() {
        XCTAssertEqual(Waveform.level(fromRMS: 0), 0)
        XCTAssertEqual(Waveform.level(fromRMS: 0.001), 0) // -60 dB clamps
        XCTAssertEqual(Waveform.level(fromRMS: 1), 255)
        XCTAssertEqual(Waveform.level(fromRMS: 2), 255)
        XCTAssertEqual(Waveform.level(fromRMS: 0.0031622776), 0, accuracy: 1) // -50 dB
        XCTAssertEqual(Int(Waveform.level(fromRMS: 0.0562341)), 128, accuracy: 1) // -25 dB
        XCTAssertEqual(Waveform.level(fromRMS: .nan), 0)
        XCTAssertLessThan(Waveform.level(fromRMS: 0.01), Waveform.level(fromRMS: 0.1))
    }
}
