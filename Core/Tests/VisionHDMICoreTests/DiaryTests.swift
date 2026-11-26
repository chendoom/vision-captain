// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct DiaryTests {
    let london = TimeZone(identifier: "Europe/London")!
    /// 19 Nov 2026 14:03:12 in London.
    let start = Date(timeIntervalSince1970: 1_795_096_992)

    @Test func eachLineHasItsTime() {
        var diary = Diary()
        diary.add("Card found: Elgato 4K X", at: start, timeZone: london)
        #expect(diary.lines == ["19 Nov 14:03:12  Card found: Elgato 4K X"])
    }

    @Test func onlyTheNewestLinesAreKept() {
        var diary = Diary()
        for number in 1...(Diary.keep + 25) {
            diary.add("Line \(number)", at: start, timeZone: london)
        }
        #expect(diary.lines.count == Diary.keep)
        #expect(diary.lines.first?.hasSuffix("Line 26") == true)
        #expect(diary.lines.last?.hasSuffix("Line \(Diary.keep + 25)") == true)
    }

    @Test func savedTextReadsBackTheSame() {
        var diary = Diary()
        diary.add("Viewer opened", at: start, timeZone: london)
        diary.add("Picture: 1440p60", at: start.addingTimeInterval(2), timeZone: london)
        #expect(Diary(saved: diary.saved) == diary)
        #expect(Diary(saved: "") == Diary())
    }

    @Test func aLongSavedFileIsCutToTheNewest() {
        let saved = (1...(Diary.keep + 3)).map { "line \($0)" }.joined(separator: "\n")
        let diary = Diary(saved: saved)
        #expect(diary.lines.count == Diary.keep)
        #expect(diary.lines.first == "line 4")
    }

    @Test func aLineStaysOnOneLine() {
        var diary = Diary()
        diary.add("Sound stopped\nthen started", at: start, timeZone: london)
        diary.add("   ", at: start, timeZone: london)
        #expect(diary.lines == ["19 Nov 14:03:12  Sound stopped then started"])
    }

    @Test func addressesAndEmailsAreTakenOut() {
        #expect(Diary.clean("Mac at 192.0.2.20:52000 answered") == "Mac at [removed] answered")
        #expect(Diary.clean("Link on fe80::1c2a:3bff:fe4d:5e6f%en0 is up") == "Link on [removed] is up")
        #expect(Diary.clean("Route 2001:db8:85a3:0:0:8a2e:370:7334 used") == "Route [removed] used")
        #expect(Diary.clean("Card a4:83:e7:12:34:56 seen") == "Card [removed] seen")
        #expect(Diary.clean("Sent by someone@example.com") == "Sent by [removed]")
    }

    @Test func ordinaryWordsStay() {
        let line = "Picture: 1440p60, 3 frames dropped in 10 s at 14:03:12, heat fair, MacBook Air"
        #expect(Diary.clean(line) == line)
    }

    @Test func theSharedFileSaysWhereItCameFrom() {
        var diary = Diary()
        diary.add("Viewer opened", at: start, timeZone: london)
        let text = diary.shared(app: "1.1 (5)", system: "visionOS 27.2.1", model: "RealityDevice17,1", at: start, timeZone: london)
        #expect(text.hasPrefix("Vision Captain logs. App 1.1 (5), visionOS 27.2.1, RealityDevice17,1. Saved 19 Nov 2026 14:03:12.\n"))
        #expect(text.hasSuffix("19 Nov 14:03:12  Viewer opened\n"))
    }
}
