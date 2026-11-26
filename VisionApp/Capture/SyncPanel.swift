// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import AVFoundation
import Charts
import SwiftUI
import VisionHDMICore

/// The sync test: its switch and, while it's on, a graph of each
/// beat of the test video: how long after its flash arrived here the step in its tone
/// arrived, and when that step plays.
struct SyncTestControls: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        let catalogue = app.store.catalogue
        VStack(alignment: .leading, spacing: 12) {
            Toggle(catalogue.text(.syncSwitch), isOn: $app.measuringSync)
            Text(catalogue.text(.syncHelp))
                .font(.callout)
                .foregroundStyle(.secondary)
            if app.measuringSync {
                SyncPanel(bench: app.syncBench, mac: app.mac?.syncAtMac, catalogue: catalogue)
                SyncRoundsList(rounds: app.syncRounds, catalogue: catalogue)
                MacSoundChart(history: app.macSoundHistory, catalogue: catalogue, linkUp: app.mac?.desktopLinkUp)
                SoundFormats(mac: app.mac?.captureSoundFormat, catalogue: catalogue)
            }
        }
        .padding(20)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }
}

struct SyncPanel: View {
    let bench: SyncBench
    /// What the Mac measures at its own capture device, if it has said.
    let mac: SyncReading?
    let catalogue: Catalogue

    var body: some View {
        // The bench is fed from other threads, so it's read on a timer.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let points = bench.points
            let reading = bench.reading()
            let nothing = catalogue.text(.syncNothingYet)
            VStack(alignment: .leading, spacing: 8) {
                if bench.cantReadPicture {
                    Text(catalogue.text(.syncCantRead))
                } else if points.isEmpty {
                    Text(catalogue.text(.syncNoBeats))
                } else {
                    SyncChart(points: points, mac: mac, catalogue: catalogue)
                        .frame(height: 260)
                }
                Group {
                    Text(catalogue.text(.syncArriving, value: reading.arrived?.words ?? nothing))
                    Text(catalogue.text(.syncPlayed, value: reading.played?.words ?? nothing))
                    Text(catalogue.text(.syncAtMac, value: mac?.words ?? nothing))
                }
                .font(.system(.callout, design: .monospaced))
                Text(catalogue.text(.syncNote))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Milliseconds the sound came after the picture, beat by beat.
struct SyncChart: View {
    let points: [SyncPoint]
    let mac: SyncReading?
    let catalogue: Catalogue

    var body: some View {
        let start = points.first?.at ?? 0
        // Beats more than 3 s apart aren't joined: no line across a gap.
        let runs = points.indices.reduce(into: [Int]()) { runs, index in
            let last = runs.last ?? 0
            runs.append(index > 0 && points[index].at - points[index - 1].at > 3 ? last + 1 : last)
        }
        let arrives = catalogue.text(.syncSeriesArrives)
        let plays = catalogue.text(.syncSeriesPlays)
        let atMac = catalogue.text(.syncSeriesMac)
        let seconds = catalogue.text(.syncAxisSeconds)
        let late = catalogue.text(.syncAxisLate)
        Chart {
            RuleMark(y: .value(late, 0))
                .foregroundStyle(Color.secondary)
            if let mac {
                RuleMark(y: .value(late, mac.middle))
                    .foregroundStyle(by: .value("Measure", atMac))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [6, 4]))
            }
            ForEach(Array(points.enumerated()), id: \.element.id) { index, point in
                LineMark(x: .value(seconds, point.at - start), y: .value(late, point.arrived), series: .value("Run", "a\(runs[index])"))
                    .foregroundStyle(by: .value("Measure", arrives))
                if let played = point.played {
                    LineMark(x: .value(seconds, point.at - start), y: .value(late, played), series: .value("Run", "p\(runs[index])"))
                        .foregroundStyle(by: .value("Measure", plays))
                }
            }
        }
        .chartForegroundStyleScale([arrives: Color.teal, plays: Color.orange, atMac: Color.purple])
        .chartXAxisLabel(seconds)
        .chartYAxisLabel(late)
    }
}

/// Each round of the test video as a row of a table: the sync from the steps
/// in its tone, then the breaks in that tone. The newest first. They were
/// sentences, which couldn't be compared down the page (decided 20 Nov 2026).
struct SyncRoundsList: View {
    let rounds: [SyncRound]
    let catalogue: Catalogue

    private static let headings: [ScreenText] = [
        .syncColRound, .syncColSync, .syncColRange, .syncColBeats, .syncColTone,
        .syncColBreaks, .syncColBroken, .syncColLongest, .syncColJumps, .syncColWay,
    ]

    /// A round's cells, in the headings' order.
    static func cells(_ round: SyncRound, catalogue: Catalogue) -> [String] {
        let none = "–"
        return [
            String(round.id),
            round.played.map { String($0.middle) } ?? none,
            round.played.map { "\($0.low) to \($0.high)" } ?? none,
            round.played.map { String($0.beats) } ?? none,
            String(format: "%.1f", round.tone.seconds),
            String(round.tone.breaks),
            String(format: "%.0f", round.tone.breakMilliseconds),
            String(format: "%.0f", round.tone.longestBreakMilliseconds),
            String(round.tone.jumps),
            catalogue.text(round.inDatagrams ? .syncWayShortDatagrams : .syncWayShortStream),
        ]
    }

    /// True for the cells that say what went wrong in a round: its breaks,
    /// with how long they were, or its jumps. Columns as in `cells`.
    static func isAtFault(column: Int, _ round: SyncRound) -> Bool {
        switch column {
        case 5, 6, 7: round.tone.breaks > 0
        case 8: round.tone.jumps > 0
        default: false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(catalogue.text(.syncCyclesTitle))
                .font(.headline)
            if rounds.isEmpty {
                Text(catalogue.text(.syncCyclesNone))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 6) {
                    GridRow {
                        ForEach(Self.headings, id: \.self) { heading in
                            Text(catalogue.text(heading))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    Divider()
                    ForEach(rounds.reversed().prefix(8)) { round in
                        GridRow {
                            ForEach(Array(Self.cells(round, catalogue: catalogue).enumerated()), id: \.offset) { index, cell in
                                Text(cell)
                                    // Only what was wrong stands out, not its whole row (decided 20 Nov 2026).
                                    .foregroundStyle(Self.isAtFault(column: index, round) ? Color.orange : Color.primary)
                                    .fontWeight(Self.isAtFault(column: index, round) ? .semibold : .regular)
                            }
                        }
                        .font(.system(.callout, design: .monospaced))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The sound's shape at each stage, so it's plain how many channels there are
/// from the capture device to the ears (decided 20 Nov 2026).
struct SoundFormats: View {
    @Environment(AppModel.self) private var app
    let mac: SoundFormatFact?
    let catalogue: Catalogue

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(catalogue.text(.syncFormatsTitle))
                .font(.headline)
            Group {
                Text(catalogue.text(.syncFormatMac, value: mac?.words ?? catalogue.text(.syncNothingYet)))
                Text(catalogue.text(.syncFormatSent, value: SoundFormatFact.stream.words))
                Text(catalogue.text(.syncFormatPlayed, value: played.words))
            }
            .font(.system(.callout, design: .monospaced))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What visionOS says its output takes.
    private var played: SoundFormatFact {
        let session = AVAudioSession.sharedInstance()
        return SoundFormatFact(channels: session.outputNumberOfChannels, sampleRate: session.sampleRate, bits: 0)
    }
}

/// The Mac's own side under the sync graph: how busy its processor was and
/// how much sound it dropped, so a bad spell shows which end was struggling
/// (decided 20 Nov 2026).
struct MacSoundChart: View {
    let history: [MacSoundSample]
    let catalogue: Catalogue
    /// Whether the Mac's own link for Mac Virtual Display is up, if it has said.
    var linkUp: Bool?

    var body: some View {
        if let latest = history.last {
            let start = history.first?.at ?? 0
            let processor = catalogue.text(.syncSeriesProcessor)
            let dropped = catalogue.text(.syncSeriesDropped)
            let seconds = catalogue.text(.syncAxisSeconds)
            let percent = catalogue.text(.syncAxisPercent)
            VStack(alignment: .leading, spacing: 8) {
                Chart {
                    ForEach(history) { sample in
                        LineMark(x: .value(seconds, sample.at - start), y: .value(percent, sample.stats.processorPercent), series: .value("Run", "p"))
                            .foregroundStyle(by: .value("Measure", processor))
                        LineMark(x: .value(seconds, sample.at - start), y: .value(percent, sample.stats.droppedPercent), series: .value("Run", "d"))
                            .foregroundStyle(by: .value("Measure", dropped))
                    }
                }
                .chartForegroundStyleScale([processor: Color.blue, dropped: Color.red])
                .chartYScale(domain: 0...100)
                .chartXAxisLabel(seconds)
                .chartYAxisLabel(percent)
                .frame(height: 140)
                Text(catalogue.text(.syncMacStats, fill: ["cpu": String(latest.stats.processorPercent), "dropped": String(latest.stats.droppedPercent)]))
                    .font(.system(.callout, design: .monospaced))
                Text(catalogue.text(.syncDesktopLink, value: catalogue.text(linkUp == true ? .syncLinkUp : linkUp == false ? .syncLinkDown : .syncLinkUnknown)))
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(linkUp == true ? Color.orange : Color.primary)
            }
        }
    }
}

#if DEBUG
extension SyncPanel {
    /// A black or white frame, for `--sync-sample`.
    static func sampleFrame(bright: Bool) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer), bright ? 255 : 0, CVPixelBufferGetBytesPerRow(buffer) * 64)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }
}
#endif
