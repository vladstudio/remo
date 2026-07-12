import Foundation

enum TransferDirection: String, Sendable {
    case upload, download
}

enum TransferState: Sendable, Equatable {
    case queued, running, completed, failed(String), cancelled
}

struct Transfer: Identifiable, Sendable {
    let id: UUID
    let direction: TransferDirection
    let source: String
    let destination: String
    let startTime: Date
    var state: TransferState = .queued
    var bytesTransferred: Int64?
    var totalBytes: Int64?
    var speed: String?
    var eta: String?
    var output = ""
}

struct TransferProgress: Sendable {
    let bytesTransferred: Int64
    let totalBytes: Int64?
    let speed: String?
    let eta: String?
}
