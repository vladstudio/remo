import Testing
import Foundation
@testable import Remo

struct ProgressParserTests {

    @Test func typicalProgress() {
        let line = "Transferred:   	1.234 GiB / 2.456 GiB, 50%, 12.345 MiB/s, ETA 1m30s"
        let result = ProgressParser.parse(line)
        #expect(result != nil)
        #expect(result?.bytesTransferred == 1_324_555_894)  // 1.234 * 1024^3
        #expect(result?.totalBytes == 2_637_162_348)         // 2.456 * 1024^3
        #expect(result?.speed == "12.345 MiB/s")
        #expect(result?.eta == "1m30s")
    }

    @Test func singleFile() {
        let line = "Transferred:   	        1.234 GiB / 1.234 GiB, 100%, 12.345 MiB/s, ETA 0s"
        let result = ProgressParser.parse(line)
        #expect(result != nil)
        #expect(result?.bytesTransferred == result?.totalBytes)
    }

    @Test func unknownTotal() {
        let line = "Transferred:   	1.234 GiB / ?, ?, 12.345 MiB/s, ETA -"
        let result = ProgressParser.parse(line)
        #expect(result != nil)
        #expect(result?.totalBytes == nil)
        #expect(result?.eta == nil)
    }

    @Test func zeroProgress() {
        let line = "Transferred:   	      0 B / 0 B, -, 0 B/s, ETA -"
        let result = ProgressParser.parse(line)
        #expect(result != nil)
        #expect(result?.bytesTransferred == 0)
        #expect(result?.totalBytes == 0)
        #expect(result?.speed == nil)
        #expect(result?.eta == nil)
    }

    @Test func nonTransferLineReturnsNil() {
        let result = ProgressParser.parse("NOTICE: Some rclone log message")
        #expect(result == nil)
    }

    @Test func emptyLineReturnsNil() {
        let result = ProgressParser.parse("")
        #expect(result == nil)
    }

    @Test func mebibytes() {
        let line = "Transferred:   	500 MiB / 1.0 GiB, 49%, 5 MiB/s, ETA 1m42s"
        let result = ProgressParser.parse(line)
        #expect(result != nil)
        #expect(result?.bytesTransferred == 500 * 1024 * 1024)
        #expect(result?.totalBytes == 1_073_741_824)
        #expect(result?.speed == "5 MiB/s")
        #expect(result?.eta == "1m42s")
    }

    @Test func kibibytes() {
        let line = "Transferred:   	128 KiB / 256 KiB, 50%, 64 KiB/s, ETA 2s"
        let result = ProgressParser.parse(line)
        #expect(result != nil)
        #expect(result?.bytesTransferred == 128 * 1024)
        #expect(result?.totalBytes == 256 * 1024)
        #expect(result?.speed == "64 KiB/s")
    }
}
