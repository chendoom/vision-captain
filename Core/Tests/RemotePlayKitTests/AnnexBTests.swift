// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import CoreMedia
import Foundation
import Testing

@testable import RemotePlayKit

@Suite struct AnnexBTests {
    // A real H.264 SPS and PPS for 1280x720, baseline.
    static let sps: [UInt8] = [0x67, 0x42, 0xC0, 0x1F, 0xD9, 0x00, 0x50, 0x05, 0xBB, 0x01, 0x10, 0x00, 0x00, 0x03, 0x00, 0x10, 0x00, 0x00, 0x03, 0x03, 0xC0, 0xF1, 0x83, 0x19, 0x60]
    static let pps: [UInt8] = [0x68, 0xCB, 0x83, 0xCB, 0x20]

    private func units(_ bytes: [UInt8]) -> [[UInt8]] {
        bytes.withUnsafeBytes { raw in AnnexB.units(in: raw).map { Array(bytes[$0]) } }
    }

    @Test func splitsAtShortAndLongStartCodes() {
        let stream: [UInt8] = [0, 0, 0, 1, 0x67, 1, 2, 0, 0, 1, 0x68, 3, 0, 0, 0, 1, 0x65, 4, 5, 6]
        #expect(units(stream) == [[0x67, 1, 2], [0x68, 3], [0x65, 4, 5, 6]])
    }

    @Test func dropsTheZeroBytesThatTrailAUnit() {
        // The console pads its codec header with zeros.
        let stream: [UInt8] = [0, 0, 1, 0x67, 9, 0, 0, 0, 0, 0, 0]
        #expect(units(stream) == [[0x67, 9]])
    }

    @Test func nothingBeforeTheFirstStartCodeIsAUnit() {
        #expect(units([7, 7, 7]).isEmpty)
        #expect(units([]).isEmpty)
    }

    @Test func aFrameKeepsItsPictureAndLosesParameterSetsAndDelimiters() {
        let frame: [UInt8] = [0, 0, 0, 1, 0x09, 0xF0] + [0, 0, 0, 1] + Self.sps + [0, 0, 0, 1, 0x65, 0xAA, 0xBB, 0xCC]
        let data = frame.withUnsafeBytes { AnnexB.lengthPrefixed(frame: $0, hevc: false) }
        #expect(Array(data) == [0, 0, 0, 4, 0x65, 0xAA, 0xBB, 0xCC])
    }

    @Test func hevcParameterSetsAreToldFromSlices() {
        // Unit types sit in bits 1 to 6 of the first byte: VPS 32, SPS 33, PPS 34, AUD 35, IDR 19.
        #expect(AnnexB.isParameterSetOrDelimiter(32 << 1, hevc: true))
        #expect(AnnexB.isParameterSetOrDelimiter(35 << 1, hevc: true))
        #expect(!AnnexB.isParameterSetOrDelimiter(19 << 1, hevc: true))
        #expect(!AnnexB.isParameterSetOrDelimiter(1 << 1, hevc: true))
    }

    @Test func aHeaderGivesTheFormatAndASampleToShow() throws {
        let header: [UInt8] = [0, 0, 0, 1] + Self.sps + [0, 0, 0, 1] + Self.pps + [0, 0, 0, 0]
        let format = try #require(header.withUnsafeBytes { AnnexB.format(header: $0, hevc: false) })
        let size = CMVideoFormatDescriptionGetDimensions(format)
        #expect(size.width == 1280 && size.height == 720)
        let frame: [UInt8] = [0, 0, 0, 1, 0x65, 1, 2, 3]
        let sample = try #require(frame.withUnsafeBytes { AnnexB.sample(frame: $0, hevc: false, format: format) })
        #expect(CMSampleBufferGetTotalSampleSize(sample) == 8)
    }

    @Test func aKeyframeThatCarriesItsOwnSetsIsSpotted() {
        let keyframe: [UInt8] = [0, 0, 0, 1, 0x09, 0xF0, 0, 0, 0, 1] + Self.sps + [0, 0, 0, 1] + Self.pps + [0, 0, 0, 1, 0x65, 1]
        #expect(keyframe.withUnsafeBytes { AnnexB.startsWithParameterSet($0, hevc: false) })
        let later: [UInt8] = [0, 0, 0, 1, 0x41, 1, 2, 3]
        #expect(!later.withUnsafeBytes { AnnexB.startsWithParameterSet($0, hevc: false) })
        // The whole keyframe serves as the header.
        #expect(keyframe.withUnsafeBytes { AnnexB.format(header: $0, hevc: false) } != nil)
    }

    @Test func aHeaderWithoutBothSetsGivesNoFormat() {
        let header: [UInt8] = [0, 0, 0, 1] + Self.sps
        #expect(header.withUnsafeBytes { AnnexB.format(header: $0, hevc: false) } == nil)
    }
}

@Suite struct RemotePlayControllerStateTests {
    @Test func sticksPointUpWithANegativeNumber() {
        #expect(RemotePlayControllerState.axis(1) == 32_767)
        #expect(RemotePlayControllerState.axis(1, flipped: true) == -32_767)
        #expect(RemotePlayControllerState.axis(0) == 0)
        #expect(RemotePlayControllerState.axis(-2) == -32_768)
    }

    @Test func triggersRunToTwoFiftyFive() {
        #expect(RemotePlayControllerState.trigger(0) == 0)
        #expect(RemotePlayControllerState.trigger(1) == 255)
        #expect(RemotePlayControllerState.trigger(1.5) == 255)
    }

    @Test func noFingerIsMinusOne() {
        var state = RemotePlayControllerState()
        #expect(state.raw.touch_id.0 == -1 && state.raw.touch_id.1 == -1)
        state.touches = [.init(id: 4, x: 100, y: 200)]
        #expect(state.raw.touch_id.0 == 4 && state.raw.touch_x.0 == 100 && state.raw.touch_id.1 == -1)
    }
}
