import SwiftUI

// MARK: - Transfer manager environment key

private struct TransferManagerKey: EnvironmentKey {
    static let defaultValue: TransferManager? = nil
}

extension EnvironmentValues {
    var transferManager: TransferManager? {
        get { self[TransferManagerKey.self] }
        set { self[TransferManagerKey.self] = newValue }
    }
}
