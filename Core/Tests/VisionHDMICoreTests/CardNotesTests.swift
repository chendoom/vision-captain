// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Testing
@testable import VisionHDMICore

/// The capture viewer looks for its card each time a camera is plugged in or
/// unplugged; the diary says each thing once.
struct CardNotesTests {
    /// A look that found no card.
    private func gone(_ notes: inout CardNotes) -> CardNotes.Gone? { notes.gone() }

    /// A look that found this card.
    private func found(_ notes: inout CardNotes, _ id: String) -> Bool { notes.found(id) }

    @Test func noCardAtOpeningIsSaidOnce() {
        var notes = CardNotes()
        #expect(gone(&notes) == .noCard)
        #expect(gone(&notes) == nil)
        #expect(gone(&notes) == nil)
    }

    @Test func aCardIsSaidOnceHoweverOftenItIsLookedFor() {
        var notes = CardNotes()
        #expect(found(&notes, "card"))
        #expect(!found(&notes, "card"))
        #expect(!found(&notes, "card"))
    }

    @Test func pullingTheCardOutIsUnpluggedOnce() {
        var notes = CardNotes()
        #expect(found(&notes, "card"))
        #expect(gone(&notes) == .unplugged)
        // Other cameras coming and going bring more looks with none found.
        #expect(gone(&notes) == nil)
    }

    @Test func theSameCardPluggedBackInIsSaidAgain() {
        var notes = CardNotes()
        #expect(found(&notes, "card"))
        #expect(gone(&notes) == .unplugged)
        #expect(found(&notes, "card"))
        #expect(gone(&notes) == .unplugged)
    }

    @Test func aCardAfterNoneIsSaidAndThenUnplugged() {
        var notes = CardNotes()
        #expect(gone(&notes) == .noCard)
        #expect(found(&notes, "card"))
        #expect(gone(&notes) == .unplugged)
    }

    @Test func anotherCardInItsPlaceIsSaid() {
        var notes = CardNotes()
        #expect(found(&notes, "first"))
        #expect(found(&notes, "second"))
        #expect(!found(&notes, "second"))
        #expect(found(&notes, "first"))
    }

    /// Each opening of the viewer starts with nothing said.
    @Test func aNewOpeningSaysItAgain() {
        var notes = CardNotes()
        #expect(gone(&notes) == .noCard)
        notes = CardNotes()
        #expect(gone(&notes) == .noCard)
    }
}
