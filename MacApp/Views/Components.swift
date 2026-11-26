import SwiftUI

/// Something the person has to put right, such as Local Network access.
struct WarningLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .frame(width: 18)
                .accessibilityLabel("Warning")
            Wrapped(text)
        }
    }
}
