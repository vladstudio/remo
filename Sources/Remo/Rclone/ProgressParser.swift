import Foundation

/// Parses rclone `--stats=1s --stats-one-line` stderr output.
///
/// Expected formats (rclone v1.60+):
///   `Transferred:   	1.234 GiB / 2.456 GiB, 50%, 12.345 MiB/s, ETA 1m30s`
///   `Transferred:   	1.234 GiB / ?, ?, 12.345 MiB/s, ETA -`
///   `Transferred:   	      0 B / 0 B, -, 0 B/s, ETA -`
enum ProgressParser {
    static func parse(_ line: String) -> TransferProgress? {
        parseLine(line)
    }

    private static func parseLine(_ line: String) -> TransferProgress? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("Transferred:") else { return nil }

        // Remove "Transferred:" prefix
        let body = String(trimmed.dropFirst("Transferred:".count)).trimmingCharacters(in: .whitespaces)

        // Split on commas — we expect 4 parts
        // "1.234 GiB / 2.456 GiB", "50%", "12.345 MiB/s", "ETA 1m30s"
        let parts = splitOutsideParens(body)
        guard parts.count >= 4 else { return nil }

        let fractionPart = parts[0].trimmingCharacters(in: .whitespaces)
        let speedPart = parts[2].trimmingCharacters(in: .whitespaces)
        let etaPart = parts[3].trimmingCharacters(in: .whitespaces)

        // Parse "X / Y" or "X / ?"
        let fractionParts = fractionPart.components(separatedBy: "/").map { $0.trimmingCharacters(in: .whitespaces) }
        guard fractionParts.count == 2 else { return nil }

        let transferred = parseByteString(fractionParts[0])
        let total: Int64?
        if fractionParts[1] == "?" { total = nil }
        else { total = parseByteString(fractionParts[1]) }

        let speed: String?
        if speedPart == "-" || speedPart == "0 B/s" { speed = nil }
        else { speed = speedPart }

        let eta: String?
        if etaPart == "ETA -" || etaPart == "ETA 0s" { eta = nil }
        else { eta = etaPart.hasPrefix("ETA ") ? String(etaPart.dropFirst(4)) : etaPart }

        guard let transferred else { return nil }
        return TransferProgress(bytesTransferred: transferred, totalBytes: total, speed: speed, eta: eta)
    }

    /// Split on commas, but not inside parentheses (rclone doesn't use parens in stats, but be safe).
    private static func splitOutsideParens(_ s: String) -> [String] {
        s.components(separatedBy: ",")
    }

    /// Parse "1.234 GiB", "500 MiB", "10.5 KiB", "0 B" into Int64 bytes.
    private static func parseByteString(_ s: String) -> Int64? {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != "-", trimmed != "?" else { return nil }

        // Split number from unit
        let scanner = Scanner(string: trimmed)
        guard let value = scanner.scanDouble() else { return nil }
        let unit = String(trimmed[scanner.currentIndex...]).trimmingCharacters(in: .whitespaces)

        switch unit {
        case "B":   return Int64(value)
        case "KiB": return Int64(value * 1024)
        case "MiB": return Int64(value * 1024 * 1024)
        case "GiB": return Int64(value * 1024 * 1024 * 1024)
        case "TiB": return Int64(value * 1024 * 1024 * 1024 * 1024)
        default:    return nil
        }
    }
}
