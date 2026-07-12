import SwiftUI

struct ActivityView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "tray.full").font(.largeTitle).foregroundStyle(.secondary)
            Text("No active transfers").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
