import SwiftUI

/// Subscriptions arrive with the "Should" items (SPEC §15, M8).
struct SubscriptionsView: View {
    var body: some View {
        ContentUnavailableView("Subscriptions are coming",
                               systemImage: "arrow.triangle.2.circlepath",
                               description: Text("Soon a channel archive can keep itself up to date. For now, download the channel again: only new uploads arrive."))
    }
}
