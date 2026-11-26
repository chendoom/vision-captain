// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
#if os(macOS)
import AppKit
#endif
import VisionHDMICore

/// The tests to run once a way is set up, each with its steps, opened by Let's
/// test under Let's play (decided 20 Nov 2026). One so far: the sync test, which
/// measures how far the sound is from the picture. Its video is saved from the
/// Mac; its graph is in the Vision Pro's capture viewer, under its own button.
struct LetsTestSheet: View {
    @Environment(PlatformScreen.self) private var screen
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @State private var syncOpen = true
    @State private var saving = false
    @State private var saved = ""
    @State private var progress = 0.0

    var body: some View {
        let catalogue = screen.catalogue
        VStack(alignment: .leading, spacing: 14) {
            Label(catalogue.text(.letsTestTitle), systemImage: "waveform.path.ecg")
                .font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            // Each test opens to its steps, in the same place whether open or not.
            DisclosureGroup(isExpanded: $syncOpen) {
                VStack(alignment: .leading, spacing: 12) {
                    Wrapped(catalogue.text(.syncTestAbout))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    step(1, catalogue.text(screen.source.isHeadset ? .syncStepSaveOnMac : .syncStepSave))
                    #if os(macOS)
                    HStack {
                        Button(catalogue.text(.syncSaveButton)) { save(catalogue) }
                            .disabled(saving)
                        if saving {
                            ProgressView(value: progress)
                                .frame(width: 120)
                            Text(progress.formatted(.percent.precision(.fractionLength(0))))
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.leading, 34)
                    if !saved.isEmpty {
                        Wrapped(saved)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 34)
                    }
                    #endif
                    step(2, catalogue.text(.syncStepPlay))
                    step(3, catalogue.text(screen.source.isHeadset ? .syncStepMeasureHere : .syncStepMeasure))
                    if !screen.source.isHeadset {
                        Text(catalogue.text(.syncAtThisMac, value: screen.source.syncAtMac?.words ?? catalogue.text(.syncNothingYet)))
                            .font(.system(.callout, design: .monospaced))
                            .padding(.leading, 34)
                    }
                }
                .padding(.top, 10)
            } label: {
                Text(catalogue.text(.syncTestName))
                    .font(.headline)
            }
            HStack {
                #if os(visionOS)
                Button {
                    openWindow(id: SceneID.captureViewer)
                    dismiss()
                } label: {
                    Label(catalogue.text(.captureViewerOpen), systemImage: "inset.filled.tv")
                }
                .controlSize(.large)
                #endif
                Spacer()
                Button(catalogue.text(.letsPlayDone)) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    private func step(_ number: Int, _ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(String(number))
                .font(.callout.weight(.bold).monospacedDigit())
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor.opacity(0.2)))
                .accessibilityHidden(true)
            Wrapped(words)
        }
    }

    #if os(macOS)
    /// Asks for the drive, then makes the video in a Vision Captain folder on
    /// it: a PS5 only lists videos that are inside a folder.
    private func save(_ catalogue: Catalogue) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(filePath: "/Volumes")
        panel.prompt = catalogue.text(.syncChooseButton)
        panel.message = catalogue.text(.syncChooseDrive)
        guard panel.runModal() == .OK, let drive = panel.url else { return }
        saving = true
        saved = ""
        progress = 0
        Task {
            defer { saving = false }
            do {
                // Made here first, so a drive pulled out early leaves no half file.
                let made = FileManager.default.temporaryDirectory.appending(path: SyncTestVideo.fileName)
                try await SyncTestVideo.write(to: made) { done in
                    Task { @MainActor in progress = done }
                }
                let folder = drive.appending(path: SyncTestVideo.folderName)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = folder.appending(path: SyncTestVideo.fileName)
                try? FileManager.default.removeItem(at: file)
                try FileManager.default.moveItem(at: made, to: file)
                saved = catalogue.text(.syncSaved, value: file.path)
            } catch {
                saved = catalogue.text(.syncSaveFailed, value: error.localizedDescription)
            }
        }
    }
    #endif
}
