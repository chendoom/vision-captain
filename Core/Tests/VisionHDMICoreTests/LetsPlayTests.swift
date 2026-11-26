// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import Foundation
import Testing
@testable import VisionHDMICore

@Suite struct LetsPlayTests {
    let catalogue = Catalogue.builtIn

    private func play(_ route: String) throws -> PlayGuide {
        try #require(catalogue.route(route)?.play)
    }

    @Test func geforceNowOnTheMacSaysToMoveToTheVisionProAndWhatToTap() throws {
        let sheet = try play("geforce-now").sheet(on: .mac, virtualDisplay: .open, catalogue: catalogue)
        let move = try #require(sheet.moveToHeadset)
        #expect(move.contains("Vision Captain"))
        #expect(move.contains("Open GeForce NOW"))
        // Its steps are in the Vision Pro, and so is the button that starts it.
        #expect(sheet.steps.isEmpty)
        #expect(sheet.link == nil)
        #expect(sheet.closeVirtualDisplay == nil)
    }

    @Test func anOlderAppOnTheOtherDeviceIsUpdatedFirst() throws {
        // PS5 opens from 1.1. A 1.0 app there shows it as coming soon, so going
        // there to click Let's play would be a dead end.
        #expect(!catalogue.offers(.ps5, toAppVersion: nil))
        #expect(!catalogue.offers(.ps5, toAppVersion: "1.0"))
        #expect(catalogue.offers(.ps5, toAppVersion: "1.1"))
        #expect(catalogue.offers(.geforceNow, toAppVersion: nil))
        // The PS5's way that starts on the Mac is the capture card through it.
        let onMac = try play("capture-mac-display").sheet(on: .headset, virtualDisplay: .closed, otherAppNeedsUpdate: true, catalogue: catalogue)
        #expect(onMac.moveToMac == catalogue.text(.letsPlayUpdateMac))
        let inHeadset = try play("ps5-vision-captain").sheet(on: .mac, virtualDisplay: .closed, otherAppNeedsUpdate: true, catalogue: catalogue)
        #expect(inHeadset.moveToHeadset == catalogue.text(.letsPlayUpdateHeadset))
        // On the device the way starts on, its own steps are unchanged.
        let here = try play("capture-mac-display").sheet(on: .mac, virtualDisplay: .closed, otherAppNeedsUpdate: true, catalogue: catalogue)
        #expect(here.steps == (try play("capture-mac-display").steps))
    }

    @Test func geforceNowInTheVisionProClosesMacVirtualDisplayFirstThenHasTheLink() throws {
        let guide = try play("geforce-now")
        let open = guide.sheet(on: .headset, virtualDisplay: .open, catalogue: catalogue)
        #expect(open.moveToHeadset == nil)
        #expect(open.closeVirtualDisplay == catalogue.text(.letsPlayCloseDisplay))
        #expect(open.steps == guide.steps)
        #expect(open.link?.url.url == URL(string: "https://play.geforcenow.com"))
        #expect(open.link?.title == "Open GeForce NOW")

        // Not known while the Mac isn't connected, so it says "if".
        #expect(guide.sheet(on: .headset, virtualDisplay: .unknown, catalogue: catalogue).closeVirtualDisplay == catalogue.text(.letsPlayCloseDisplayIfOpen))
        #expect(guide.sheet(on: .headset, virtualDisplay: .closed, catalogue: catalogue).closeVirtualDisplay == nil)
    }

    @Test func theWiredWayStartsInTheVisionProToo() throws {
        let wired = try play("geforce-now-wired")
        #expect(wired.startsOn == .headset)
        #expect(wired.link == (try play("geforce-now")).link)
    }

    /// A way starts on one device: there it says "Start here" with its steps;
    /// on the other it says only where to go (decided 18 Nov 2026).
    @Test func aMacGameStartsOnTheMacAndTheVisionProSaysToGoThere() throws {
        let guide = try play("mac-games-virtual-display")
        #expect(guide.startsOn == .mac)
        let here = guide.sheet(on: .mac, virtualDisplay: .open, catalogue: catalogue)
        #expect(here.startHere == catalogue.text(.letsPlayStartMac))
        #expect(here.steps == guide.steps)
        #expect(here.moveToMac == nil)
        let there = guide.sheet(on: .headset, virtualDisplay: .open, catalogue: catalogue)
        #expect(there.moveToMac == catalogue.text(.letsPlayMoveMac))
        #expect(there.steps.isEmpty)
        for sheet in [here, there] {
            #expect(sheet.moveToHeadset == nil)
            #expect(sheet.closeVirtualDisplay == nil)
            #expect(sheet.link == nil)
        }
        #expect(try play("ps5-vision-captain").sheet(on: .headset, virtualDisplay: .closed, catalogue: catalogue).startHere == catalogue.text(.letsPlayStartHeadset))
    }

    @Test func everyWayThatStartsInTheVisionProSaysSoAndOnlyThoseHaveALink() {
        for route in catalogue.routes {
            guard let play = route.play else { continue }
            if play.link != nil { #expect(play.startsOn == .headset, "\(route.id)") }
            if play.startsOn == .headset { #expect(play.macApps.isEmpty, "\(route.id)") }
        }
    }

    @Test func theMacNamesTheVisionProButtonOnlyWhenItStartsTheGame() throws {
        // Portal for Xbox's button gets the app from the App Store, so the Mac just says to tap Let's play.
        let data = try CatalogueFile.edited { object in
            var routes = object["routes"] as? [[String: Any]] ?? []
            guard let index = routes.firstIndex(where: { $0["id"] as? String == "xbox-portal" }) else { return }
            routes[index]["play"] = ["startsOn": "headset", "steps": ["Open Portal for Xbox."], "link": ["title": "Portal on the App Store", "url": "https://apps.apple.com/app/id6737148404"]]
            object["routes"] = routes
        }
        let edited = try Catalogue.decode(data)
        let portal = try #require(edited.route("xbox-portal")?.play)
        let sheet = portal.sheet(on: .mac, virtualDisplay: .closed, catalogue: edited)
        #expect(sheet.moveToHeadset == edited.text(.letsPlayMove))
        // In the Vision Pro the button is there.
        let there = portal.sheet(on: .headset, virtualDisplay: .closed, catalogue: edited)
        #expect(there.link?.title == "Portal on the App Store")
        #expect(!there.remotePlay)
    }

    /// Vision Captain plays a PS5 itself, by Remote Play, in the Vision Pro (25 Nov 2026).
    @Test func remotePlayIsPlayedInTheVisionProAndTheMacSaysToGoThere() throws {
        let guide = try play("ps5-vision-captain")
        #expect(guide.remotePlay)
        #expect(!guide.viewer)
        #expect(guide.startsOn == .headset)
        #expect(guide.link == nil)
        let there = guide.sheet(on: .headset, virtualDisplay: .closed, catalogue: catalogue)
        #expect(there.remotePlay)
        #expect(!there.opensViewer)
        #expect(there.startHere == catalogue.text(.letsPlayStartHeadset))
        #expect(there.steps == guide.steps)
        #expect(there.steps.first?.contains("turn on Remote Play") == true)
        #expect(there.moveToHeadset == nil)
        // On the Mac it says to move to the Vision Pro, and names Play.
        let onMac = guide.sheet(on: .mac, virtualDisplay: .open, catalogue: catalogue)
        #expect(!onMac.remotePlay)
        #expect(onMac.steps.isEmpty)
        #expect(onMac.moveToHeadset == catalogue.text(.letsPlayMoveLink, value: catalogue.text(.remotePlayPlay)))
        #expect(onMac.moveToHeadset?.contains("your Vision Pro") == true)
        #expect(catalogue.text(.remotePlayPlay) == "Play")
        // No other way is Remote Play, and a play block without the flag isn't.
        #expect(catalogue.routes.filter { $0.play?.remotePlay == true }.map(\.id) == ["ps5-vision-captain"])
        #expect(try play("capture-direct").sheet(on: .headset, virtualDisplay: .closed, catalogue: catalogue).remotePlay == false)
    }

    /// A card on the strap plays in Vision Captain's own viewer (18 Nov 2026).
    @Test func aCardOnTheStrapOpensTheViewerInTheVisionPro() throws {
        let guide = try play("capture-direct")
        #expect(guide.viewer)
        let there = guide.sheet(on: .headset, virtualDisplay: .closed, catalogue: catalogue)
        #expect(there.opensViewer)
        #expect(there.link == nil)
        let move = try #require(guide.sheet(on: .mac, virtualDisplay: .open, catalogue: catalogue).moveToHeadset)
        #expect(move.contains(catalogue.text(.captureViewerOpen)))
        #expect(try play("capture-mac-display").sheet(on: .mac, virtualDisplay: .open, catalogue: catalogue).opensViewer == false)
    }

    @Test func everyPS5WayHasLetsPlay() {
        for id in ["ps5-vision-captain", "capture-mac-display", "capture-direct"] {
            #expect(Catalogue.builtIn.route(id)?.play != nil, "\(id)")
        }
    }
}
