// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
#if os(macOS)
import AppKit
#endif
import VisionHDMICore

/// Everything about getting the open platform as good as it can be: whether you
/// can play it now, red, yellow or green, and why, then a list of the parts its
/// game travels through, in that order, links badged by what they are now, each one
/// line with its grade. Choosing one, here or on the picture, opens a card of
/// its rows, tests, fixes and settings on the picture, pointing at the part
/// (chosen 14 Nov 2026, layout A). Until then the part the verdict
/// comes from is outlined in its colour. Mac ends with Mac Virtual Display's
/// settings and has the part that matters only for multiplayer games under its
/// own heading, shown only while its switch beside the platform tabs is on. Last comes what would
/// go further. Pointing at a part, a fix or a setting lights it on the picture.
struct FocusPanel: View {
    @Environment(PlatformScreen.self) private var screen
    /// The "Let's play" dialog, while it's open.
    @State private var showsPlay = false
    @State private var showsTest = false
    @Environment(\.openWindow) private var openWindow
    private static let topID = "panel-top"

    var body: some View {
        let catalogue = screen.catalogue
        let target = screen.focusedPlatform
        let focus = screen.focus
        ScrollViewReader { reader in
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(catalogue.wording.label(for: target))
                        .font(.title2.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                        .id(Self.topID)
                    // How you'll play is chosen on the tab row (WaysPicker).
                    VerdictLine(verdict: focus.verdict)
                    if focus.ways.isEmpty, let way = focus.wayTitle {
                        Text(way)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    // Grey for want of a test, such as the network test after the
                    // Vision Pro moved to Ethernet: its button is right here, not
                    // only inside its part's card on the picture.
                    if focus.verdict.grade == .unknown,
                       let needed = focus.parts.first(where: { $0.key == focus.verdict.part })?.rows.compactMap(\.test).first {
                        TestButton(test: needed.test, hasRun: needed.hasRun)
                            .padding(.top, 4)
                    }
                }
                // On the panel, not the button: the button goes while the verdict
                // can't say, such as when closing Mac Virtual Display moves the
                // Mac to another Wi-Fi band, and the dialog would go with it.
                .sheet(isPresented: $showsPlay) {
                    if let play = focus.play {
                        #if os(visionOS)
                        // Vision Captain plays the PS5 itself: its own wizard,
                        // one big step a page (decided 25 Nov 2026).
                        if play.remotePlay {
                            RemotePlayWizard(play: play)
                        } else {
                            LetsPlaySheet(platform: catalogue.wording.label(for: target), play: play)
                        }
                        #else
                        LetsPlaySheet(platform: catalogue.wording.label(for: target), play: play)
                        #endif
                    }
                }
                .sheet(isPresented: $showsTest) {
                    LetsTestSheet()
                }
                // Another platform, opened here or in the other app: its verdict
                // is at the top, and a dialog or a way kept lit for the last
                // platform says nothing about this one.
                .onChange(of: target) {
                    showsPlay = false
                    showsTest = false
                    screen.keptImprovement = nil
                    screen.hoveredImprovement = nil
                    reader.scrollTo(Self.topID, anchor: .top)
                }
                // A way with no steps to show has no dialog.
                .onChange(of: focus.play == nil) { _, none in
                    if none { showsPlay = false }
                }
                // The parts as a list; the chosen one's details open on the picture.
                let main = focus.parts.filter { !$0.isOptional }
                VStack(spacing: 8) {
                    ForEach(main) { part in
                        PartRow(part: part)
                    }
                }
                // You can play, as good as it gets or with a compromise: one
                // button says how, under the parts (decided 19 Nov 2026).
                if [.good, .couldBeBetter].contains(focus.verdict.grade), focus.play != nil {
                    Button {
                        #if os(visionOS)
                        // A PS5 the app plays itself, with everything set up: it plays at once.
                        if focus.play?.remotePlay == true, RemotePlayWizard.playAtOnce(openWindow) { return }
                        #endif
                        showsPlay = true
                    } label: {
                        Label(catalogue.text(.letsPlayButton), systemImage: "play.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    // visionOS draws a prominent button as quiet glass; the main
                    // action is blue there too, as on the Mac (decided 19 Nov 2026).
                    .tint(.blue)
                    .controlSize(.large)
                    .onAppear { if screen.opensPlay { showsPlay = true } }
                }
                // Under Let's play: tests for a way that plays in the capture
                // viewer, which is what the sync test measures (decided 20 Nov 2026).
                // Only on the Mac, which saves the test's video. In the Vision Pro
                // the test itself is in the capture viewer's menu, under Checks, so
                // a second way in here would only point there (decided 20 Nov 2026).
                if !screen.source.isHeadset, focus.parts.contains(where: { $0.key == .sound }) {
                    Button {
                        showsTest = true
                    } label: {
                        // Quieter than Let's play: plain weight, no fill of its own colour.
                        Label(catalogue.text(.letsTestButton), systemImage: "waveform.path.ecg")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .foregroundStyle(.secondary)
                    .onAppear { if screen.opensTest { showsTest = true } }
                }

                if !focus.otherImprovements.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(focus.otherImprovements) { way in
                            ImprovementRow(way: way)
                        }
                    }
                    .padding(.horizontal, -6)
                }
                // What matters only for multiplayer games, under its own heading,
                // only while the "Multiplayer" switch beside the tabs is on.
                let multiplayer = focus.parts.filter(\.isOptional)
                if !multiplayer.isEmpty, screen.source.answers.playsMultiplayer {
                    Divider()
                    heading(catalogue.text(.focusMultiplayerHeading))
                    VStack(spacing: 8) {
                        ForEach(multiplayer) { part in
                            PartRow(part: part)
                        }
                    }
                }
                // Only when there's a better way: on the best one, the verdict
                // and the parts say what's left.
                if let next = focus.goFurther {
                    Divider()
                    heading(catalogue.text(.focusGoFurther))
                    ImprovementRow(way: next)
                        .padding(.horizontal, -6)
                }
                SupportSection()
                Color.clear.frame(height: 1).id("end")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            guard screen.scrollsToEnd else { return }
            try? await Task.sleep(for: .seconds(1))
            reader.scrollTo("end", anchor: .bottom)
        }
        }
        #if os(macOS)
        .background(.background.secondary)
        #endif
        // The first time a platform opens, nothing is chosen; the verdict's part is outlined.
        .onAppear { screen.openWorstPartIfNew() }
        .onChange(of: target) { screen.openWorstPartIfNew() }
    }

    private func heading(_ words: String) -> some View {
        Text(words.uppercased())
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One part of the path as a line in the list: its badge, name, when it
/// matters and worst colour. Clicking it chooses it, opening its card on the
/// picture; clicking it again closes the card. Chosen, it's outlined in blue;
/// with nothing chosen, the part the verdict comes from is outlined in its colour.
private struct PartRow: View {
    @Environment(PlatformScreen.self) private var screen
    let part: FocusPart

    var body: some View {
        let isChosen = screen.chosenPart?.key == part.key
        let isMarked = screen.markedPart?.key == part.key && !isChosen
        let isLit = screen.hoveredSection?.key == part.key || screen.spotlight.map { !$0.parts.isDisjoint(with: part.lights) } == true
        Button {
            screen.choosePart(isChosen ? nil : part.key)
        } label: {
            HStack(alignment: .center, spacing: 8) {
                PartBadge(badge: part.badge)
                VStack(alignment: .leading, spacing: 2) {
                    Text(part.title)
                        .font(.headline)
                        .lineLimit(2)
                    if let note = part.note {
                        Wrapped(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                GradeIcon(grade: part.grade)
                    .font(.title3)
                Image(systemName: "chevron.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(isChosen ? Color.accentColor : Color.secondary)
                    .frame(width: 14)
                    .accessibilityHidden(true)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isChosen ? Color.accentColor.opacity(0.12) : Color.panelFill))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isLit ? Color.spotlight : isChosen ? Color.accentColor : isMarked ? GradeIcon.color(part.grade) : Color.hairline, lineWidth: isLit || isChosen || isMarked ? 2 : 1))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .onHover { screen.hover(part, $0) }
    }
}

/// A part's details, in its card on the picture: the strap's switch where it
/// has one, its rows and tests, and its fixes and settings. The card's heading
/// names the part.
struct PartDetails: View {
    @Environment(PlatformScreen.self) private var screen
    @Environment(\.openURL) private var openURL
    let part: FocusPart

    var body: some View {
        let catalogue = screen.catalogue
        VStack(alignment: .leading, spacing: 10) {
            if let setup = part.setup {
                SetupInfo(setup: setup)
            }
            if let choice = part.soundChoice {
                SoundChoiceList(choice: choice)
            }
            if let toggle = part.strapToggle {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(catalogue.text(.focusHaveStrap))
                            .font(.callout.weight(.semibold))
                        if toggle.isSeen {
                            Wrapped(catalogue.text(.focusStrapSeen))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Toggle(catalogue.text(.focusHaveStrap), isOn: Binding(get: { toggle.isOn }, set: { screen.setHasStrap($0) }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .disabled(toggle.isSeen)
                }
                .help(catalogue.text(.strapExplainer))
                Divider()
            }
            ForEach(part.rows) { row in
                if let test = row.test {
                    TestBox(row: row, test: test)
                } else {
                    ComponentRowView(row: row)
                }
            }
            if !part.improvements.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(part.improvements) { way in
                        ImprovementRow(way: way)
                    }
                }
                .padding(.horizontal, -6)
            }
            if let guide = part.guide {
                guideSteps(guide)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { screen.hover(part, $0) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(part.title)
    }
}

extension PartDetails {
    /// Steps to follow, numbered, and on the Mac a button to the place to finish them.
    @ViewBuilder
    fileprivate func guideSteps(_ guide: PartGuide) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text(guide.title)
                .font(.callout.weight(.semibold))
            ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(String(index + 1))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.accentColor.opacity(0.2)))
                        .accessibilityHidden(true)
                    Wrapped(step.text)
                        .font(.callout)
                }
                switch step.picture {
                case .controllerPairButtons:
                    ControllerPicture()
                        .padding(.leading, 28)
                case nil:
                    EmptyView()
                }
            }
            #if os(macOS)
            if guide.opensBluetooth, let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
                Button(screen.catalogue.text(.controllerOpenBluetooth)) { openURL(url) }
                    .padding(.top, 2)
            }
            #else
            if guide.opensBluetooth {
                Wrapped(screen.catalogue.text(.controllerOpenBluetoothOnMac))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
            #endif
        }
    }
}

/// What to do to start playing, once a platform is green: its steps in order,
/// and on the Mac a button for each of its game apps that's installed, such as Steam.
/// A way that starts in the Vision Pro, such as GeForce NOW, says on the Mac to
/// move there and which button to tap; there, it has that button, and first a
/// step to close Mac Virtual Display while it's open.
private struct LetsPlaySheet: View {
    @Environment(PlatformScreen.self) private var screen
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow
    /// On the Mac: sends Remote Play's sign-in and pairing to the Vision Pro.
    @Environment(\.remotePlayHandover) private var remotePlayHandover
    let platform: String
    let play: PlayGuide
    /// The step that closes Mac Virtual Display, kept once shown so that it
    /// ticks, rather than vanishing and moving the others up, when it's closed.
    @State private var closeStep: String?

    private var sheet: PlaySheet {
        play.sheet(on: screen.source.isHeadset ? .headset : .mac, virtualDisplay: screen.virtualDisplay, otherAppNeedsUpdate: screen.otherAppNeedsUpdate, catalogue: screen.catalogue)
    }

    var body: some View {
        let catalogue = screen.catalogue
        let sheet = sheet
        let closed = closeStep != nil && sheet.closeVirtualDisplay == nil
        let steps = (closeStep.map { [$0] } ?? []) + sheet.steps
        VStack(alignment: .leading, spacing: 14) {
            Label(catalogue.text(.letsPlayTitle, value: platform), systemImage: "gamecontroller.fill")
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            // Where it starts, first and plainly: here, or go to the other device.
            if let start = sheet.startHere {
                // Tinted words are too faint on visionOS's glass, so there they take
                // the text colour and only the Mac's are blue.
                Label(start, systemImage: Self.thisDevice)
                    .font(.headline)
                    #if os(visionOS)
                    .foregroundStyle(.primary)
                    #else
                    .foregroundStyle(.tint)
                    #endif
            }
            if let move = sheet.moveToMac {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "laptopcomputer")
                        .font(.largeTitle)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(catalogue.text(.letsPlayMoveMacTitle))
                            .font(.headline)
                        Wrapped(move)
                            .font(.body)
                    }
                }
            }
            if let move = sheet.moveToHeadset {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "visionpro")
                        .font(.largeTitle)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(catalogue.text(.letsPlayMoveTitle))
                            .font(.headline)
                        Wrapped(move)
                            .font(.body)
                    }
                }
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                let done = closed && index == 0
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Group {
                        if done {
                            Image(systemName: "checkmark")
                                .font(.callout.weight(.bold))
                                .foregroundStyle(.green)
                        } else {
                            Text(String(index + 1))
                                .font(.callout.weight(.bold).monospacedDigit())
                        }
                    }
                    .frame(width: 24, height: 24)
                    .background(Circle().fill((done ? Color.green : Color.accentColor).opacity(0.2)))
                    .accessibilityHidden(true)
                    Wrapped(done ? catalogue.text(.letsPlayDisplayClosed) : step)
                        .font(done ? .body.weight(.semibold) : .body)
                        .foregroundStyle(done ? Color.green : Color.primary)
                }
            }
            if play.remotePlay {
                // Vision Captain plays the PS5 itself: what's left to do first.
                // The Mac can do it too and send it across.
                Divider()
                RemotePlayStepsView(sendToHeadset: remotePlayHandover)
            }
            #if os(macOS)
            let apps = Self.installed(play.macApps)
            // Not installed yet: where to get it.
            if sheet.moveToHeadset == nil, apps.isEmpty, let download = play.macDownload {
                Button {
                    openURL(download.url.url)
                } label: {
                    Label(download.title, systemImage: "arrow.down.circle")
                }
                .controlSize(.large)
                .padding(.top, 2)
            }
            if sheet.moveToHeadset == nil, !apps.isEmpty {
                HStack(spacing: 10) {
                    ForEach(apps, id: \.url) { app in
                        Button {
                            NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
                            dismiss()
                        } label: {
                            Label {
                                Text(catalogue.text(.letsPlayOpen, value: app.name))
                            } icon: {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                                    .resizable()
                                    .frame(width: 18, height: 18)
                            }
                        }
                        .controlSize(.large)
                    }
                }
                .padding(.top, 2)
            }
            #endif
            HStack {
                #if os(visionOS)
                if sheet.opensViewer {
                    Button {
                        openWindow(id: SceneID.captureViewer)
                        dismiss()
                    } label: {
                        Label(catalogue.text(.captureViewerOpen), systemImage: "inset.filled.tv")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                #endif
                if let link = sheet.link {
                    Button {
                        openURL(link.url.url)
                        dismiss()
                    } label: {
                        Label(link.title, systemImage: "safari")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                Spacer()
                Button(catalogue.text(.letsPlayDone)) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 440)
        .onAppear { closeStep = sheet.closeVirtualDisplay }
        // Shown again if it's opened again, or its words change once the Mac connects.
        .onChange(of: sheet.closeVirtualDisplay) { _, step in
            if let step { closeStep = step }
        }
    }

    #if os(macOS)
    /// The apps among these installed on this Mac, with their own names.
    private static func installed(_ bundleIDs: [String]) -> [(name: String, url: URL)] {
        bundleIDs.compactMap { id in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            return (FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), url)
        }
    }
    #endif
}

/// A part's badge: what its link is, or its device's symbol.
struct PartBadge: View {
    let badge: FocusPart.Badge

    var body: some View {
        switch badge {
        case .link(let icon):
            symbol(icon.symbol)
        case .device(let kind):
            symbol(kind.symbol)
        case .multiplayer:
            symbol("globe")
        case .virtualDisplay:
            symbol("display")
        case .controller:
            symbol("gamecontroller")
        case .sound:
            symbol("headphones")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .foregroundStyle(.secondary)
            .frame(width: 20)
            .accessibilityHidden(true)
    }
}

/// One thing about a part: its colour, what it is, its value, what that
/// means, and its test.
private struct ComponentRowView: View {
    @Environment(PlatformScreen.self) private var screen
    @Environment(\.openURL) private var openURL
    let row: ComponentRow

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            GradeIcon(grade: row.grade)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                if !row.title.isEmpty {
                    Text(row.title)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Wrapped(row.value)
                    .font(.body.weight(.semibold))
                if let stream = row.stream {
                    StreamChartView(chart: stream)
                        .padding(.vertical, 4)
                }
                if let detail = row.detail, !detail.isEmpty {
                    Wrapped(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                // Something this app can't see, which the person signs off.
                if let ask = row.ask {
                    AskButtons(ask: ask)
                        .padding(.top, 4)
                }
                if let link = row.link {
                    Button(link.title) { openURL(link.url) }
                        .controlSize(.small)
                        .padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
    }
}

/// The stream test as a picture: the test's seconds from left to right, a thin
/// bar for each tenth of a second, as tall as its frames were late. On time is
/// a low grey bar, late is tall and yellow, and what the stream never reached
/// is a faint red block. Stalls that come round regularly show as evenly
/// spaced spikes. The rates tried are named along the bottom.
private struct StreamChartView: View {
    @Environment(PlatformScreen.self) private var screen
    let chart: StreamChart

    /// The picture's top, in ms: four times the late mark, so a usual stall
    /// stands tall. Anything later than that reaches the top and no further,
    /// or one bad patch would shrink every other bar to nothing.
    private var top: Double { chart.lateMs * 4 }

    var body: some View {
        let catalogue = screen.catalogue
        VStack(alignment: .leading, spacing: 3) {
            Canvas { context, size in
                let count = max(chart.tenths, 1)
                let step = size.width / CGFloat(count)
                let width = max(step - 1, 1)
                func y(_ ms: Double) -> CGFloat { size.height - CGFloat(min(ms, top) / top) * (size.height - 2) - 2 }
                // What was never reached, as one faint block.
                if chart.lateMsByTenth.count < count {
                    let from = CGFloat(chart.lateMsByTenth.count) * step
                    context.fill(Path(CGRect(x: from, y: 0, width: size.width - from, height: size.height)), with: .color(.red.opacity(0.18)))
                }
                for (index, late) in chart.lateMsByTenth.enumerated() {
                    let isLate = late > chart.lateMs
                    let bar = CGRect(x: CGFloat(index) * step, y: y(late), width: width, height: size.height - y(late))
                    context.fill(Path(bar), with: .color(isLate ? Color.yellow : Color.secondary.opacity(0.55)))
                }
                // The late mark, and where each rate begins.
                var mark = Path()
                mark.move(to: CGPoint(x: 0, y: y(chart.lateMs)))
                mark.addLine(to: CGPoint(x: size.width, y: y(chart.lateMs)))
                context.stroke(mark, with: .color(.secondary.opacity(0.7)), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                for rate in chart.ratesMbps.indices.dropFirst() {
                    let x = size.width * CGFloat(rate) / CGFloat(chart.ratesMbps.count)
                    var edge = Path()
                    edge.move(to: CGPoint(x: x, y: 0))
                    edge.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(edge, with: .color(.secondary.opacity(0.35)), lineWidth: 0.5)
                }
            }
            .frame(height: 56)
            // The mark's words sit on its dashed line, a quarter of the way up.
            .overlay(alignment: .bottomTrailing) {
                Text(chart.lateWords)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 2)
                    .background(Color.panelFill.opacity(0.8))
                    .padding(.bottom, 56 * chart.lateMs / top - 6)
            }
            HStack(spacing: 0) {
                ForEach(Array(chart.rateWords.enumerated()), id: \.offset) { _, rate in
                    Text(rate)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(catalogue.text(.streamChartLabel))
        .accessibilityValue(summary(catalogue))
    }

    /// The picture in words: how many tenths of a second were late, and how many never came.
    private func summary(_ catalogue: Catalogue) -> String {
        let late = chart.lateMsByTenth.count { $0 > chart.lateMs }
        let missing = chart.tenths - chart.lateMsByTenth.count
        let words = "\(late) of \(chart.tenths) tenths of a second late"
        return missing > 0 ? "\(words), \(missing) \(catalogue.text(.streamChartNotReached))" : words
    }
}

/// A test, boxed so it reads as one: the question it answers, what it finds
/// out, its result as what that means for you, and a button that names it.
/// Once it has a result that still holds, it shrinks to that result, with
/// "Run again", since it's a one-off check rather than something to do each time.
private struct TestBox: View {
    @Environment(PlatformScreen.self) private var screen
    let row: ComponentRow
    let test: RowTest

    private var isRunning: Bool {
        switch test.test {
        case .network: screen.source.isNetworkTestRunning
        case .encode: screen.source.encodeProgress != nil
        case .internet: screen.source.isInternetTestRunning
        case .headsetInternet: screen.source.isHeadsetInternetTestRunning
        case .sharpness, .smoothness: screen.source.headsetTest == test.test
        }
    }

    var body: some View {
        if test.hasRun, row.grade != .unknown, !isRunning {
            compact
        } else {
            full
        }
    }

    /// The question and its answer, with "Run again" beside it.
    private var compact: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            GradeIcon(grade: row.grade)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Wrapped(test.question)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Wrapped(row.value)
                    .font(.body.weight(.semibold))
                if let detail = row.detail, !detail.isEmpty {
                    Wrapped(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            TestButton(test: test.test, hasRun: true, compact: true)
        }
        .accessibilityElement(children: .contain)
    }

    private var full: some View {
        let catalogue = screen.catalogue
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(catalogue.text(.testChip).uppercased())
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                Wrapped(test.question)
                    .font(.callout.weight(.semibold))
            }
            Wrapped(test.about)
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                GradeIcon(grade: row.grade)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Wrapped(row.value)
                        .font(.body.weight(.semibold))
                    if let detail = row.detail, !detail.isEmpty {
                        Wrapped(detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            TestButton(test: test.test, hasRun: test.hasRun)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

/// A fix, a setting or what would go further. Pointing at it lights its part
/// of the picture; clicking keeps it lit. A fix says only what to do: why is on
/// the picture, where its part lights up.
private struct ImprovementRow: View {
    @Environment(PlatformScreen.self) private var screen
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let way: Improvement

    private var catalogue: Catalogue { screen.catalogue }

    var body: some View {
        let isLit = screen.spotlight?.id == way.id
        let isKept = screen.keptImprovementID == way.id
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            icon
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Wrapped(way.title)
                    .font(.callout.weight(.semibold))
                if way.kind != .fix, !way.text.isEmpty {
                    Wrapped(way.text)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                // What gets harder there, so going further isn't a surprise.
                if let caveat = way.caveat {
                    Label {
                        Wrapped(caveat)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                }
                if case .test(let test) = way.kind {
                    TestButton(test: test, hasRun: false)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isLit ? Color.yellow.opacity(0.16) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(isKept && isClickable ? Color.yellow.opacity(0.9) : .clear, lineWidth: 1.5))
        .contentShape(.rect(cornerRadius: 8))
        .onHover { inside in
            if inside {
                screen.hoveredImprovement = way.id
            } else if screen.hoveredImprovement == way.id {
                screen.hoveredImprovement = nil
            }
        }
        // Go further is to read, not to click (decided 18 Nov 2026); fixes and
        // settings still keep their parts lit when clicked.
        .onTapGesture { if isClickable { toggle() } }
        #if os(macOS)
        // Reachable and worked from the keyboard, as a click is.
        .focusable(isClickable)
        .onKeyPress(.space) {
            guard isClickable else { return .ignored }
            toggle()
            return .handled
        }
        .onKeyPress(.return) {
            guard isClickable else { return .ignored }
            toggle()
            return .handled
        }
        #endif
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isLit)
        // A row with a test keeps its button as its own element, so it can be reached.
        .accessibilityElement(children: isTest ? .contain : .combine)
        .accessibilityAddTraits(isClickable && !isTest ? .isButton : [])
        .accessibilityValue(isKept ? "Shown on the picture" : "")
        .accessibilityAction { if isClickable { toggle() } }
    }

    private var isTest: Bool {
        if case .test = way.kind { true } else { false }
    }

    private var isClickable: Bool { way.kind != .nextTier }

    private func toggle() {
        screen.keptImprovement = screen.keptImprovementID == way.id ? nil : way.id
    }

    @ViewBuilder
    private var icon: some View {
        switch way.kind {
        case .fix:
            MarkIcon(mark: .short)
        case .setting:
            Image(systemName: "slider.horizontal.3").foregroundStyle(.tint).accessibilityLabel("Setting")
        case .test:
            MarkIcon(mark: .waiting)
        case .nextTier:
            Image(systemName: "arrow.up.circle").foregroundStyle(.tint).accessibilityLabel("Next tier")
        }
    }

}

/// Whether you can play the open platform now, and why.
private struct VerdictLine: View {
    let verdict: PlatformVerdict

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            GradeIcon(grade: verdict.grade)
                .font(.title2)
            VStack(alignment: .leading, spacing: 3) {
                Text(verdict.headline)
                    .font(.headline)
                if let reason = verdict.reason {
                    Wrapped(reason)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(GradeIcon.color(verdict.grade).opacity(0.14)))
        .accessibilityElement(children: .combine)
    }
}

/// A grade as a colour and a shape, so it never rests on colour alone: a green
/// tick, a yellow "!", a red cross, or a grey "?".
struct GradeIcon: View {
    let grade: ComponentGrade

    var body: some View {
        Image(systemName: Self.symbol(grade))
            .foregroundStyle(Self.color(grade))
            .accessibilityLabel(words)
    }

    nonisolated static func symbol(_ grade: ComponentGrade) -> String {
        switch grade {
        case .good: "checkmark.circle.fill"
        case .couldBeBetter: "exclamationmark.circle.fill"
        case .holdingBack: "xmark.circle.fill"
        case .unknown: "questionmark.circle.fill"
        case .info: "info.circle.fill"
        }
    }

    nonisolated static func color(_ grade: ComponentGrade) -> Color {
        switch grade {
        case .good: .green
        case .couldBeBetter: .yellow
        case .holdingBack: .red
        case .unknown: .gray
        case .info: .blue
        }
    }

    private var words: String { Self.words(grade) }

    nonisolated static func words(_ grade: ComponentGrade) -> String {
        switch grade {
        case .good: "As good as it gets"
        case .couldBeBetter: "Playable, with a compromise"
        case .holdingBack: "Can't play now"
        case .unknown: "Not known yet"
        case .info: "As it is"
        }
    }
}

/// Runs a test, or says which test is running. Its words name the test, and
/// say "again" once it has a result.
struct TestButton: View {
    @Environment(PlatformScreen.self) private var screen
    let test: SetupTest
    let hasRun: Bool
    /// A small "Run again" beside a result, which names the test in its help.
    var compact = false

    private var source: any PlatformScreenSource { screen.source }

    /// The Vision Pro's own tests run in place there; on the Mac they're asked
    /// of the Vision Pro, so they need it connected.
    private var runsInPlace: Bool { source.isHeadset && isVisionProTest }

    private var isVisionProTest: Bool { [.sharpness, .smoothness, .headsetInternet].contains(test) }

    /// Only the Mac runs the encoding and internet tests.
    private var runsOnlyOnTheMac: Bool { source.isHeadset && (test == .encode || test == .internet) }

    /// The network test measures the link between the two, so in the Vision
    /// Pro it can't run while the Mac isn't connected.
    private var needsTheMac: Bool { test == .network && source.isHeadset && !source.isConnected && !source.isNetworkTestRunning }

    private var canRun: Bool {
        switch test {
        case .network: source.isConnected
        case .encode, .internet: !source.isHeadset
        case .sharpness, .smoothness, .headsetInternet: source.isHeadset || source.isConnected
        }
    }

    var body: some View {
        let catalogue = screen.catalogue
        let name = catalogue.text(nameKey)
        if runsOnlyOnTheMac {
            Text(catalogue.text(.testRunOnMac))
                .font(.callout)
                .foregroundStyle(.secondary)
        } else if needsTheMac {
            // Said in words, where a greyed-out button gave no reason (decided 25 Nov 2026).
            Wrapped("This test runs between your Mac and your Vision Pro. Open Vision Captain on your Mac and connect it to run the test.")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else if compact {
            Button(catalogue.text(.testRunAgainShort)) { source.runTest(test) }
                .linkButton()
                .font(.callout)
                .disabled(!canRun)
                .help(catalogue.text(againKey, value: name))
        } else {
            full(name, catalogue)
        }
    }

    private var againKey: ScreenText {
        isVisionProTest && !runsInPlace ? .testRunAgainInHeadset : .testRunAgain
    }

    private var runKey: ScreenText {
        isVisionProTest && !runsInPlace ? .testRunInHeadset : .testRun
    }

    @ViewBuilder
    private func full(_ name: String, _ catalogue: Catalogue) -> some View {
        switch test {
        case .network:
            VStack(alignment: .leading, spacing: 6) {
                if screen.source.isNetworkTestRunning {
                    running(catalogue.text(.testRunning, value: name))
                } else {
                    Button(catalogue.text(hasRun ? .testRunAgain : .testRun, value: name)) { screen.source.runTest(.network) }
                        .disabled(!screen.source.isConnected)
                }
                if let failure = source.networkTestFailure {
                    Wrapped(failure.message(in: catalogue))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        case .encode:
            if let progress = source.encodeProgress {
                VStack(alignment: .leading, spacing: 4) {
                    Text(catalogue.text(.testRunning, value: name)).font(.callout.weight(.semibold))
                    HStack(spacing: 8) {
                        ProgressView(value: progress.fraction).frame(width: 100)
                        Text(progress.label).font(.callout).foregroundStyle(.secondary)
                    }
                }
            } else {
                Button(catalogue.text(hasRun ? .testRunAgain : .testRun, value: name)) { screen.source.runTest(.encode) }
            }
        case .internet:
            VStack(alignment: .leading, spacing: 6) {
                if source.isInternetTestRunning {
                    running(catalogue.text(.testRunning, value: name))
                } else {
                    Button(catalogue.text(hasRun ? .testRunAgain : .testRun, value: name)) { source.runTest(.internet) }
                }
                if source.internetTestFailed {
                    Wrapped(catalogue.text(.testInternetFailed))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        case .headsetInternet:
            VStack(alignment: .leading, spacing: 6) {
                if source.isHeadsetInternetTestRunning {
                    running(catalogue.text(runsInPlace ? .testRunning : .testRunningInHeadset, value: name))
                } else {
                    Button(catalogue.text(hasRun ? againKey : runKey, value: name)) { source.runTest(test) }
                        .disabled(!canRun)
                }
                if source.headsetInternetTestFailed {
                    Wrapped(catalogue.text(.testHeadsetInternetFailed))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        case .sharpness, .smoothness:
            if screen.source.headsetTest == test {
                VStack(alignment: .leading, spacing: 6) {
                    running(catalogue.text(.testRunningInHeadset, value: name))
                    Button(catalogue.text(.testStop)) { screen.source.stopHeadsetTest() }
                }
            } else {
                Button(catalogue.text(hasRun ? againKey : runKey, value: name)) { source.runTest(test) }
                    .disabled(!canRun)
            }
        }
    }

    private var nameKey: ScreenText {
        switch test {
        case .network: .testNameNetwork
        case .encode: .testNameEncode
        case .sharpness: .testNameSharpness
        case .smoothness: .testNameSmoothness
        case .internet, .headsetInternet: .testNameInternet
        }
    }

    private func running(_ words: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Wrapped(words).font(.callout.weight(.semibold))
        }
    }
}

extension LinkIcon {
    var symbol: String {
        switch self {
        case .internet: "globe"
        case .wifi: "wifi"
        case .ethernet: "cable.connector"
        case .cable: "cable.connector.horizontal"
        case .network: "network"
        }
    }
}

/// A part's setup steps behind an "i": closed until asked for, since they're
/// needed once. The button stays where it is and fills in while they're open.
private struct SetupInfo: View {
    let setup: PartGuide
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                isOpen.toggle()
            } label: {
                Label(setup.title, systemImage: isOpen ? "info.circle.fill" : "info.circle")
                    .font(.callout.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .accessibilityValue(isOpen ? Text("Open") : Text("Closed"))
            if isOpen {
                ForEach(Array(setup.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(String(index + 1))
                            .font(.caption.weight(.bold).monospacedDigit())
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.accentColor.opacity(0.2)))
                            .accessibilityHidden(true)
                        Wrapped(step.text)
                            .font(.callout)
                    }
                }
                Divider()
            }
        }
    }
}

/// The ways to hear a game whose sound doesn't reach the Vision Pro, one of
/// them ticked. Choosing one moves the sound's node on the picture to it.
private struct SoundChoiceList: View {
    @Environment(PlatformScreen.self) private var screen
    let choice: SoundChoice

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(choice.options) { option in
                let isChosen = option.way == choice.chosen
                Button {
                    screen.setSoundWay(option.way)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: isChosen ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(isChosen ? Color.accentColor : .secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title)
                                .font(.callout.weight(.semibold))
                            Wrapped(option.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }
}

/// The answers to a row's question, as buttons: the chosen one filled. One
/// answer on its own is a tick box.
private struct AskButtons: View {
    @Environment(PlatformScreen.self) private var screen
    let ask: RowAsk

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ask.options) { option in
                let isChosen = option.value == ask.chosen
                Button {
                    screen.say(ask, option.value)
                } label: {
                    if ask.options.count == 1 {
                        Label(option.title, systemImage: isChosen ? "checkmark.square.fill" : "square")
                    } else {
                        Text(option.title)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(isChosen ? Color.accentColor : Color.secondary.opacity(0.18)))
                            .foregroundStyle(isChosen ? Color.white : Color.primary)
                    }
                }
                .buttonStyle(.plain)
                .font(.callout.weight(.semibold))
                .foregroundStyle(ask.options.count == 1 && isChosen ? Color.accentColor : Color.primary)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }
}

extension LetsPlaySheet {
    /// This device, as the symbol beside "Start here".
    static var thisDevice: String {
        #if os(macOS)
        "laptopcomputer"
        #else
        "visionpro"
        #endif
    }
}

/// How they'll play the open platform, as a drop-down on the tab row: the chosen
/// way shows, and its menu lists every way with where it starts and no marks, so
/// only the chosen way's verdict shows, in the panel. Choosing one switches the
/// picture and Let's play to it (decided 19 Nov 2026; before, a list with every
/// way's mark in the panel).
struct WaysPicker: View {
    @Environment(PlatformScreen.self) private var screen
    let target: PlayTarget
    let ways: [WayChoice]

    var body: some View {
        let catalogue = screen.catalogue
        Picker(catalogue.text(.waysQuestion), selection: Binding(
            get: { ways.first(where: \.isChosen)?.routeID ?? ways.first?.routeID ?? "" },
            set: { screen.chooseWay(target, $0) }
        )) {
            ForEach(ways) { way in
                Label(way.menuTitle(catalogue), systemImage: way.startsOn == .headset ? "visionpro" : "laptopcomputer")
                    .tag(way.routeID)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
        .help(catalogue.text(.waysQuestion))
    }
}
