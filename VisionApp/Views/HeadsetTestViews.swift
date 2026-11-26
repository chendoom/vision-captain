// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

/// Shown when the Mac's Check my setup reaches the sharpness test. The chart
/// itself opens in its own space around the person.
struct SharpnessTestPrompt: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @State private var resultAtStart: SharpnessResult?
    @State private var wouldNotOpen = false

    private var catalogue: Catalogue { model.catalogue }

    private var isDone: Bool {
        model.results.sharpness != nil && model.results.sharpness != resultAtStart
    }

    var body: some View {
        VStack(spacing: 22) {
            if model.localTest == nil {
                Text(catalogue.text(.headsetMacAsked))
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            Text(catalogue.text(.checkSharpnessTitle))
                .font(.largeTitle.weight(.semibold))
            if isDone {
                Label(catalogue.text(.headsetTestDone), systemImage: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                Button("Run it again") {
                    Task { await open() }
                }
            } else {
                Text(catalogue.text(.checkSharpnessText))
                    .font(.title3)
                Button("Start") {
                    Task { await open() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.extraLarge)
            }
            if wouldNotOpen {
                Text(catalogue.text(.sharpnessWouldNotOpen))
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 600)
        .padding(40)
        .onAppear {
            resultAtStart = model.results.sharpness
        }
        #if DEBUG
        .task {
            if ["sharpness", "sharpness-run"].contains(DebugLaunch.current.screen) {
                await open()
            }
        }
        #endif
    }

    private func open() async {
        wouldNotOpen = false
        if case .opened = await openImmersiveSpace(id: SceneID.sharpness) {
            return
        }
        wouldNotOpen = true
    }
}

/// The numbers from a smoothness run, as secondary text.
struct SmoothnessNumbers: View {
    let result: SmoothnessResult

    private func rate(_ value: Double?) -> String {
        value.map { "\($0.formatted(.number.precision(.fractionLength(0)))) Hz" } ?? "not measured"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Usual rate \(rate(result.measuredRateBeforeHz)). After asking for 120 Hz: \(rate(result.measuredRateAfterHz)).")
            if let rating = result.personRating {
                Text("You said: \(rating.plainWords).")
            }
            if AppModel.isSimulator {
                Text("This is the simulator, so these rates aren't meaningful.")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

extension SmoothnessRating {
    var plainWords: String {
        switch self {
        case .smooth: "Smooth"
        case .slightStutter: "A slight stutter"
        case .poor: "Poor"
        }
    }
}
