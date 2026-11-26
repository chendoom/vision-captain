// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

/// One finding from the guidance, with numbers kept in secondary text.
struct NoteRow: View {
    let note: GuidanceNote

    private var symbol: String {
        switch note.severity {
        case .good: "checkmark.circle.fill"
        case .info: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch note.severity {
        case .good: .green
        case .info: .blue
        case .warning: .orange
        }
    }

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(note.title)
                    .font(.headline)
                Text(note.explanation)
                if let detail = note.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let evidence = note.evidenceLabel {
                    EvidenceLine(text: evidence)
                }
            }
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(tint)
        }
    }
}

/// How sure we are, in plain words.
struct EvidenceLine: View {
    let text: String

    var body: some View {
        // No tick beside it, because most of what it says is "not tested yet".
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

extension LinkFailure: @retroactive Identifiable {
    public var id: String { rawValue }
}
