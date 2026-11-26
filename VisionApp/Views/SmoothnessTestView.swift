// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

struct SmoothnessTestView: View {
    @Environment(AppModel.self) private var model
    @State private var run = SmoothnessRun()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(headline)
                    .font(.title2)
                Text(explanation)
                    .foregroundStyle(.secondary)

                if run.showsBar {
                    BarStage(
                        requests120Hz: run.requests120Hz,
                        requestedRateHz: Float(run.settings.requestedRateHz),
                        onTick: { run.tick($0) },
                        onRateMatchingKnown: { run.rateMatchingKnown($0) }
                    )
                    .frame(height: 240)
                    .clipShape(.rect(cornerRadius: 16))
                }

                switch run.stage {
                case .ready:
                    Button("Start") {
                        run.begin(settings: model.catalogue.testSettings.smoothness)
                    }
                    .buttonStyle(.borderedProminent)
                case .measuringUsual, .asking, .measuringRequest:
                    ProgressView()
                case .rating:
                    rating
                case .finished:
                    finished
                }

                if run.rateMatchingAllowed == false {
                    Text(model.catalogue.text(.smoothnessRateRefused))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if AppModel.isSimulator, run.stage != .finished {
                    Label("This is the simulator, so the rates here aren't meaningful.", systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Smoothness")
        #if DEBUG
        .task {
            await playByItselfIfAsked()
        }
        #endif
    }

    private var headline: String {
        switch run.stage {
        case .ready: "How smooth does motion look?"
        case .measuringUsual: "Measuring your headset's usual rate"
        case .asking, .measuringRequest: "Asking your headset to update faster"
        case .rating: "How does the bar look?"
        case .finished: "All done"
        }
    }

    private var explanation: String {
        switch run.stage {
        case .ready:
            "A bar moves in 60 steps a second. This measures how often your headset's display really updates, then asks it to update 120 times a second and measures again. It takes about 10 seconds, then you say how it looked."
        case .measuringUsual, .asking, .measuringRequest:
            "Watch the bar. There's nothing to do yet."
        case .rating:
            "Follow the bar with your eyes. Switch between the two to compare them, then choose how it looks."
        case .finished:
            model.catalogue.text(.headsetTestDone)
        }
    }

    private var rating: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Display rate", selection: $run.requests120Hz) {
                Text("Usual rate").tag(false)
                Text("Faster rate").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 420)

            HStack(spacing: 14) {
                ForEach(SmoothnessRating.allCases, id: \.self) { rating in
                    Button(rating.plainWords) {
                        finish(rating)
                    }
                }
            }
        }
    }

    private var finished: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let note = model.note(withPrefix: "smoothness-") {
                NoteRow(note: note)
            }
            if let note = model.note(withPrefix: "display-100hz") {
                NoteRow(note: note)
            }
            if let note = model.note(withPrefix: "headset-m2") {
                NoteRow(note: note)
            }
            if let result = model.results.smoothness {
                SmoothnessNumbers(result: result)
            }
            Button("Run it again") {
                run.reset()
            }
        }
    }

    private func finish(_ rating: SmoothnessRating) {
        model.record(smoothness: run.finish(rating: rating, toleranceHz: model.catalogue.thresholds.displayRateToleranceHz))
    }

    #if DEBUG
    /// `--screen smoothness-run` plays the test with a rating of smooth, then prints the result.
    private func playByItselfIfAsked() async {
        guard DebugLaunch.current.screen == "smoothness-run", run.stage == .ready else { return }
        run.begin(settings: model.catalogue.testSettings.smoothness)
        while run.stage != .rating {
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .seconds(4))
        finish(.smooth)
        if let result = model.results.smoothness {
            DebugLaunch.printJSON(result)
        }
    }
    #endif
}
