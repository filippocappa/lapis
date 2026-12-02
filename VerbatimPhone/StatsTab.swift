import SwiftUI

/// The Mac's Stats page, from the History synced through iCloud.
struct StatsTab: View {
    var body: some View {
        NavigationStack { StatsView() }
    }
}
