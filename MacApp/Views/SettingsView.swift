// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var isConfirmingForget = false

    var body: some View {
        @Bindable var store = model.store
        Form {
            Section("Guidance") {
                Toggle("Check for guidance updates", isOn: $store.updateChecksEnabled)
                Wrapped(model.store.catalogue.text(.updateChecksMac))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                LabeledContent("In use", value: model.store.statusLine)
                HStack {
                    Button("Check now") {
                        Task { await model.refreshGuidance(always: true) }
                    }
                    .disabled(model.store.isRefreshing)
                    if model.store.isRefreshing {
                        ProgressView().controlSize(.small)
                    }
                }
            }

            Section("Headsets") {
                LabeledContent("Status", value: model.connectionLine)
                // Each headset has a key of its own, so one can go without the others.
                ForEach(model.pairedHeadsets) { headset in
                    LabeledContent {
                        Button("Forget", role: .destructive) {
                            Task { await model.forget(headset) }
                        }
                    } label: {
                        Text(model.name(of: headset))
                        Text(headset.isConnected ? "Connected" : headset.sharesOldKey ? "Not connected. Paired the old way: pair it again when you can" : "Not connected")
                    }
                }
                if model.forgetFailed {
                    Text("Couldn't forget it: this Mac's Keychain refused. Try again, or quit and reopen Vision Captain.")
                        .foregroundStyle(.orange)
                }
                Button("Forget all headsets", role: .destructive) {
                    isConfirmingForget = true
                }
                .disabled(!model.hasPairedHeadset)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog("Forget all headsets?", isPresented: $isConfirmingForget) {
            Button("Forget", role: .destructive) {
                Task { await model.forgetHeadsets() }
            }
        } message: {
            Text("Every headset paired with this Mac will need pairing again.")
        }
    }
}
