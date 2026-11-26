// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import RealityKit
import SwiftUI
import VisionHDMICore

/// The sharpness test: a virtual screen about 3 m away, in the person's room.
///
/// The main window closes once the chart is showing, because it would float in
/// front of it, and comes back when the space closes, however that happens. It
/// stays open while the charts draw, so there's always something to look at.
struct SharpnessSpaceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @State private var session = SharpnessSession()

    var body: some View {
        RealityView { content, attachments in
            content.add(session.rig)
            if let controls = attachments.entity(for: "controls") {
                // Low and close, so it clears the chart at the default size, and
                // tipped back to face the eyes: from 0.58 m below and 1.1 m ahead
                // they're about 28 degrees up. Turning the other way about this
                // axis faces it at the floor, as it did until a tester said so.
                controls.position = [0, -0.58, -1.1]
                controls.orientation = simd_quatf(angle: -.pi / 6, axis: [1, 0, 0])
                session.rig.addChild(controls)
            }
        } attachments: {
            Attachment(id: "controls") {
                SharpnessControls(session: session)
                    .environment(model)
            }
        }
        .task {
            await session.prepare(settings: model.catalogue.testSettings.sharpness)
            if session.stage == .comparing {
                dismissWindow(id: SceneID.main)
            }
            #if DEBUG
            await playByItselfIfAsked()
            #endif
        }
        .onDisappear {
            openWindow(id: SceneID.main)
        }
    }

    #if DEBUG
    /// `--screen sharpness-run` answers "A and B", shows the reveal, then closes
    /// the space, which should bring the main window back.
    private func playByItselfIfAsked() async {
        guard DebugLaunch.current.screen == "sharpness-run", session.stage == .comparing else { return }
        for index in SharpnessSession.labels.indices {
            session.shown = index
            try? await Task.sleep(for: .seconds(2))
        }
        session.choice = .aAndB
        if let result = session.reveal() {
            model.record(sharpness: result)
            DebugLaunch.printJSON(result)
            DebugLaunch.log("order: \(session.order.map(\.label).joined(separator: ", "))")
        }
        try? await Task.sleep(for: .seconds(8))
        await dismissImmersiveSpace()
        DebugLaunch.log("sharpness space closed")
    }
    #endif
}

/// The panel under the screen.
private struct SharpnessControls: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @Bindable var session: SharpnessSession

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch session.stage {
            case .preparing:
                HStack(spacing: 14) {
                    ProgressView()
                    Text("Drawing the test charts")
                        .font(.title3)
                }
            case .comparing:
                comparing
            case .revealed:
                revealed
            case .failed:
                Text("The test couldn't start")
                    .font(.title3)
                Text("Close it and try again.")
                    .foregroundStyle(.secondary)
                endButton
            }
        }
        .padding(26)
        .frame(width: 860, alignment: .leading)
        .glassBackgroundEffect()
    }

    private var comparing: some View {
        Group {
            Text("Which ones look the same?")
                .font(.title2)
            Text("Look at the small text and the fine lines, then switch between A, B and C as often as you like. They're in a random order, so it's a fair test.")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(alignment: .top, spacing: 24) {
                chartPicker
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Text("\(Int(session.settings.minimumWidthDegrees))°")
                        Slider(value: $session.widthDegrees, in: session.settings.widthRange, step: 5) {
                            Text("Screen width")
                        }
                        Text("\(Int(session.settings.maximumWidthDegrees))°")
                    }
                    .font(.caption)
                    Text(sizeLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 14) {
                Text("These look the same:")
                    .font(.headline)
                    .fixedSize()
                Picker("These look the same", selection: $session.choice) {
                    ForEach(SameChoice.allCases) { choice in
                        Text(choice.title).tag(Optional(choice))
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            HStack {
                Button("Show the answer") {
                    if let result = session.reveal() {
                        model.record(sharpness: result)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.choice == nil)
                Spacer()
                moveButton
                endButton
            }
        }
    }

    private var revealed: some View {
        Group {
            if let note = model.note(withPrefix: "sharpness-") {
                Text(note.title)
                    .font(.title2)
                Text(note.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Text(sizeLine)
                .font(.caption)
                .foregroundStyle(.secondary)

            chartPicker

            HStack {
                Button("Try another size") {
                    session.compareAgain()
                }
                .buttonStyle(.borderedProminent)
                Spacer()
                endButton
            }
        }
    }

    private var chartPicker: some View {
        Picker("Chart", selection: $session.shown) {
            ForEach(session.order.indices, id: \.self) { index in
                Text(chartName(index)).tag(index)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private func chartName(_ index: Int) -> String {
        let label = SharpnessSession.labels[index]
        return session.stage == .revealed ? "\(label) was \(session.order[index].label)" : label
    }

    private var sizeLine: String {
        let degrees = Int(session.widthDegrees)
        let meters = session.widthMeters.formatted(.number.precision(.fractionLength(1)))
        let distance = session.settings.distanceMeters.formatted(.number.precision(.fractionLength(0...1)))
        return "\(degrees)° wide, about \(meters) m across, about \(distance) m away"
    }

    private var moveButton: some View {
        Button("Move in front of me") {
            Task { await session.placeInFrontOfPerson() }
        }
    }

    private var endButton: some View {
        Button("Done") {
            Task { await dismissImmersiveSpace() }
        }
    }
}
