// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
// Part of Vision Captain's Remote Play, which builds on chiaki-ng's core.
import CoreMedia
import Foundation

/// The console sends H.264 and HEVC in Annex B form: units set apart by start
/// codes. VideoToolbox wants each unit behind its length instead, and the
/// parameter sets on their own. This does both.
enum AnnexB {
    /// The units between the start codes (00 00 01 or 00 00 00 01), without
    /// the codes or the zero bytes that trail a unit.
    static func units(in bytes: UnsafeRawBufferPointer) -> [Range<Int>] {
        var units: [Range<Int>] = []
        let count = bytes.count
        var start: Int?
        var index = 0
        func close(at end: Int) {
            guard let begin = start else { return }
            var last = end
            while last > begin, bytes[last - 1] == 0 { last -= 1 }
            if last > begin { units.append(begin..<last) }
        }
        while index + 2 < count {
            if bytes[index] == 0, bytes[index + 1] == 0, bytes[index + 2] == 1 {
                close(at: index)
                start = index + 3
                index += 3
            } else {
                index += 1
            }
        }
        close(at: count)
        return units
    }

    /// Whether a unit is a parameter set or a delimiter, which stay out of
    /// the picture's own data.
    static func isParameterSetOrDelimiter(_ first: UInt8, hevc: Bool) -> Bool {
        if hevc {
            let type = (first >> 1) & 0x3F
            return (32...35).contains(type)
        }
        let type = first & 0x1F
        return (7...9).contains(type)
    }

    /// Whether a frame carries its own parameter sets, as a keyframe may.
    static func startsWithParameterSet(_ frame: UnsafeRawBufferPointer, hevc: Bool) -> Bool {
        // The sets come first, after at most a delimiter.
        for unit in units(in: UnsafeRawBufferPointer(rebasing: frame.prefix(96))).prefix(2) {
            let first = frame[unit.lowerBound]
            if hevc ? (32...34).contains((first >> 1) & 0x3F) : (7...8).contains(first & 0x1F) { return true }
        }
        return false
    }

    /// The format a codec header describes, or nil when it lacks a parameter set.
    static func format(header: UnsafeRawBufferPointer, hevc: Bool) -> CMVideoFormatDescription? {
        var sets: [[UInt8]] = []
        for unit in units(in: header) {
            let first = header[unit.lowerBound]
            let wanted = hevc ? (32...34).contains((first >> 1) & 0x3F) : (7...8).contains(first & 0x1F)
            if wanted { sets.append(Array(header[unit])) }
        }
        guard sets.count >= (hevc ? 3 : 2) else { return nil }
        var format: CMVideoFormatDescription?
        // The pointers must stay valid across the call, so nest the borrows.
        func build(_ index: Int, _ pointers: [UnsafePointer<UInt8>]) -> OSStatus {
            if index == sets.count {
                let sizes = sets.map(\.count)
                return hevc
                    ? CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                        allocator: nil, parameterSetCount: sets.count, parameterSetPointers: pointers,
                        parameterSetSizes: sizes, nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &format)
                    : CMVideoFormatDescriptionCreateFromH264ParameterSets(
                        allocator: nil, parameterSetCount: sets.count, parameterSetPointers: pointers,
                        parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &format)
            }
            return sets[index].withUnsafeBufferPointer { build(index + 1, pointers + [$0.baseAddress!]) }
        }
        return build(0, []) == noErr ? format : nil
    }

    /// A frame's picture units, each behind its four-byte length.
    static func lengthPrefixed(frame: UnsafeRawBufferPointer, hevc: Bool) -> Data {
        var data = Data(capacity: frame.count + 16)
        for unit in units(in: frame) where !isParameterSetOrDelimiter(frame[unit.lowerBound], hevc: hevc) {
            var length = UInt32(unit.count).bigEndian
            withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
            data.append(contentsOf: UnsafeRawBufferPointer(rebasing: frame[unit]))
        }
        return data
    }

    /// A sample the display layer shows as soon as it is decoded.
    static func sample(frame: UnsafeRawBufferPointer, hevc: Bool, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        let data = lengthPrefixed(frame: frame, hevc: hevc)
        guard !data.isEmpty else { return nil }
        var block: CMBlockBuffer?
        guard
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil,
                customBlockSource: nil, offsetToData: 0, dataLength: data.count, flags: 0, blockBufferOut: &block)
                == noErr, let block
        else { return nil }
        let copied = data.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count)
        }
        guard copied == noErr else { return nil }
        var sample: CMSampleBuffer?
        var size = data.count
        guard
            CMSampleBufferCreateReady(
                allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0,
                sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr,
            let sample
        else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
            CFArrayGetCount(attachments) > 0
        {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}
