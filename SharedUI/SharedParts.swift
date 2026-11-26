// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Chendoom
import SwiftUI
import VisionHDMICore

/// Words that wrap rather than run off the edge.
struct Wrapped: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text).fixedSize(horizontal: false, vertical: true)
    }
}

struct MarkIcon: View {
    let mark: AdviceMark

    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(color)
            .accessibilityLabel(words)
    }

    private var symbol: String {
        switch mark {
        case .good: "checkmark.circle.fill"
        case .short: "exclamationmark.circle.fill"
        case .reported: "questionmark.circle.fill"
        case .waiting: "circle"
        }
    }

    private var color: Color {
        switch mark {
        case .good: .green
        case .short: .yellow
        case .reported: .gray
        case .waiting: .secondary
        }
    }

    private var words: String {
        switch mark {
        case .good: "Suits your setup"
        case .short: "Could be better"
        case .reported: "Reported by others, not tested here"
        case .waiting: "Not yet"
        }
    }
}

/// ✓, !, ? or +, the link's state as a shape.
struct LinkMark: View {
    let state: DiagramPicture.State

    var body: some View {
        Image(systemName: Self.symbol(state))
            .font(.title3)
            .foregroundStyle(Self.color(state))
    }

    static func symbol(_ state: DiagramPicture.State) -> String {
        switch state {
        case .good: "checkmark.circle.fill"
        case .couldBeBetter: "exclamationmark.circle.fill"
        case .unknown: "questionmark.circle.fill"
        case .needsBuying: "plus.circle.fill"
        }
    }

    static func color(_ state: DiagramPicture.State) -> Color {
        switch state {
        case .good: .green
        case .couldBeBetter: .yellow
        case .unknown: .gray
        case .needsBuying: .secondary
        }
    }

    static func words(_ state: DiagramPicture.State) -> String {
        switch state {
        case .good: "Good enough to play"
        case .couldBeBetter: "Falls short"
        case .unknown: "Can't be seen from here"
        case .needsBuying: "Still needs buying"
        }
    }
}

extension NetworkPicture.Link {
    /// Red when nothing goes between the two right now.
    var grade: ComponentGrade {
        if isDown { return .holdingBack }
        if isUnknown { return .unknown }
        return isPerfect ? .good : .couldBeBetter
    }

    var color: Color { GradeIcon.color(grade) }
}

extension DiagramPicture.State {
    /// The same state as the panel grades it; still to buy is not known yet.
    var grade: ComponentGrade {
        switch self {
        case .good: .good
        case .couldBeBetter: .couldBeBetter
        case .unknown, .needsBuying: .unknown
        }
    }
}

extension TierDiagram.NodeKind {
    var symbol: String {
        switch self {
        case .ps5: "gamecontroller"
        case .xbox: "gamecontroller.fill"
        case .mac: "laptopcomputer"
        case .router: "wifi.router"
        case .headset: "visionpro"
        case .captureCard: "rectangle.connected.to.line.below"
        case .cloud: "cloud"
        }
    }
}
