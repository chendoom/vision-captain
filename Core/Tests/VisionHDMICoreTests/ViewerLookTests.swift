// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

/// The viewer's picture and screen settings are kept between openings (decided 26 Nov 2026).
struct ViewerLookTests {
    @Test func itComesBackAsItWasSaved() throws {
        var look = ViewerLook()
        look.curved = true
        look.curve = 1.1
        look.threeD = true
        look.strength = 0.8
        look.sizeID = "2560x1440@60"
        let back = try JSONDecoder().decode(ViewerLook.self, from: JSONEncoder().encode(look))
        #expect(back == look)
    }

    @Test func aFileFromBeforeAFieldReadsAsItsDefault() throws {
        let old = try JSONDecoder().decode(ViewerLook.self, from: Data(#"{"curved":true}"#.utf8))
        #expect(old.curved)
        #expect(!old.threeD && !old.smooth)
        #expect(old.curve == nil && old.strength == nil && old.sizeID == nil)
    }

    @Test func savedAmountsStayInsideWhatTheScreenCanDo() {
        var look = ViewerLook()
        #expect(look.curve(in: 0.2...1.4, start: 0.7) == 0.7)
        #expect(look.strength(start: 0.5) == 0.5)
        look.curve = 9
        look.strength = 0
        #expect(look.curve(in: 0.2...1.4, start: 0.7) == 1.4)
        #expect(look.strength(start: 0.5) == 0.1)
        look.curve = .nan
        #expect(look.curve(in: 0.2...1.4, start: 0.7) == 0.7)
    }
}
