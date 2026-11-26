// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

/// The diary, newest at the bottom, with Share for the file.
struct DiaryView: View {
    @Environment(AppModel.self) private var app
    @State private var file: URL?

    var body: some View {
        let catalogue = app.store.catalogue
        let lines = app.diary.diary.lines
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Text(catalogue.text(.diaryHelp))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                if let file {
                    ShareLink(item: file) {
                        Label(catalogue.text(.diaryShare), systemImage: "square.and.arrow.up")
                    }
                }
            }
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if lines.isEmpty {
                            Text(catalogue.text(.diaryEmpty))
                        }
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.system(.callout, design: .monospaced))
                                .id(index)
                        }
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onAppear {
                    reader.scrollTo(lines.count - 1, anchor: .bottom)
                }
                .onChange(of: lines.count) {
                    reader.scrollTo(lines.count - 1, anchor: .bottom)
                    file = app.diary.sharedFile()
                }
            }
        }
        .padding(28)
        .task { file = app.diary.sharedFile() }
    }
}
