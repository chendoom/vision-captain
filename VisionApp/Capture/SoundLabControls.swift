// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

#if DEBUG
/// Ways to play the Mac's sound, to flip while listening and compare later from
/// the diary, which notes each change and a summary every 30 s. Under the sync
/// test's graph, so a change shows there. Debug builds only, so the words are
/// here rather than in the catalogue. Where the sound sits has its own tab.
struct SoundLabControls: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        VStack(alignment: .leading, spacing: 12) {
            Text("Tests")
                .font(.headline)
            // The one sound setting left: the rest were tried and settled, and
            // are fixed at what worked (decided 21 Nov 2026).
            HStack(spacing: 12) {
                Slider(
                    value: Binding(
                        get: { Double(app.soundLab.manualMilliseconds ?? SoundLab.manualStart) },
                        set: { app.soundLab.manualMilliseconds = Int($0) }
                    ),
                    in: Double(SoundLab.manualRange.lowerBound)...Double(SoundLab.manualRange.upperBound),
                    step: 10
                )
                .frame(width: 360)
                .accessibilityLabel("Buffer")
                Text("Buffer: \(app.soundLab.manualMilliseconds ?? SoundLab.manualStart) ms")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Toggle("Steadier 3D: depth averaged, and its range moves slowly", isOn: $app.steadyDepth)
            Text(app.soundLabStatus.isEmpty ? "Sound set to Vision Pro plays here; counts every 5 s." : app.soundLabStatus)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }
}
#endif
