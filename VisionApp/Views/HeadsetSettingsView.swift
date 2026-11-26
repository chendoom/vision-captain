// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

/// The headset's one setting: whether it checks GitHub for new guidance.
struct HeadsetSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var store = model.store
        NavigationStack {
            Form {
                Section {
                    LabeledContent(store.statusLine) {
                        Button {
                            Task { await store.refresh() }
                        } label: {
                            if store.isRefreshing {
                                ProgressView()
                            } else {
                                Text("Refresh")
                            }
                        }
                        .disabled(store.isRefreshing)
                    }
                    Toggle("Check for new guidance", isOn: $store.updateChecksEnabled)
                } header: {
                    Text("Guidance")
                } footer: {
                    Text(model.catalogue.text(.updateChecksHeadset))
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .frame(minWidth: 560, minHeight: 360)
    }
}
