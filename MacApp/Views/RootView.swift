import SwiftUI

/// One screen: what you play on the left, the picture of the home in the
/// middle, and your setup on the right. There are no other screens.
struct RootView: View {
    var body: some View {
        OneScreenView()
            .frame(minWidth: 1180, minHeight: 640)
    }
}
