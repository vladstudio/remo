import Testing
import Foundation
@testable import Remo

@Test func decodeSingleFile() throws {
    let json = #"""
    [
        {"Path": "readme.txt", "Name": "readme.txt", "Size": 1234, "ModTime": "2024-01-15T10:30:00.000000000Z", "IsDir": false}
    ]
    """#
    let data = Data(json.utf8)
    let items = try JSONDecoder().decode([RemoteItem].self, from: data)
    #expect(items.count == 1)
    let item = items[0]
    #expect(item.name == "readme.txt")
    #expect(item.path == "readme.txt")
    #expect(item.isDirectory == false)
    #expect(item.size == 1234)
    #expect(item.modifiedAt != nil)
}

@Test func decodeSingleFolder() throws {
    let json = #"""
    [
        {"Path": "subdir", "Name": "subdir", "Size": -1, "ModTime": "2024-01-15T10:30:00.000000000Z", "IsDir": true}
    ]
    """#
    let data = Data(json.utf8)
    let items = try JSONDecoder().decode([RemoteItem].self, from: data)
    #expect(items.count == 1)
    let item = items[0]
    #expect(item.name == "subdir")
    #expect(item.isDirectory == true)
    #expect(item.size == nil)
}

@Test func decodeMixedItems() throws {
    let json = #"""
    [
        {"Path": "file.txt", "Name": "file.txt", "Size": 100, "ModTime": "2024-01-15T10:30:00.000000000Z", "IsDir": false},
        {"Path": "pics", "Name": "pics", "Size": -1, "ModTime": "2024-01-14T08:00:00.000000000Z", "IsDir": true},
        {"Path": "notes.md", "Name": "notes.md", "Size": 42, "ModTime": "2024-01-13T12:00:00.000000000Z", "IsDir": false}
    ]
    """#
    let data = Data(json.utf8)
    let items = try JSONDecoder().decode([RemoteItem].self, from: data)
    #expect(items.count == 3)
    // No sorting test here — sorting is done by sortedForDisplay()
}

@Test func decodeEmpty() throws {
    let json = "[]"
    let data = Data(json.utf8)
    let items = try JSONDecoder().decode([RemoteItem].self, from: data)
    #expect(items.isEmpty)
}

@Test func decodeWithExtraFields() throws {
    // rclone may include extra fields (ID, MimeType) — must not break decoding
    let json = #"""
    [
        {"Path": "doc.pdf", "Name": "doc.pdf", "Size": 5000, "ModTime": "2024-01-15T10:30:00.000000000Z", "IsDir": false, "ID": "abc123", "MimeType": "application/pdf"}
    ]
    """#
    let data = Data(json.utf8)
    let items = try JSONDecoder().decode([RemoteItem].self, from: data)
    #expect(items.count == 1)
    #expect(items[0].name == "doc.pdf")
}

@Test func sortingFoldersFirst() throws {
    let json = #"""
    [
        {"Path": "b.txt", "Name": "b.txt", "Size": 1, "ModTime": "2024-01-01T00:00:00Z", "IsDir": false},
        {"Path": "a", "Name": "a", "Size": -1, "ModTime": "2024-01-01T00:00:00Z", "IsDir": true},
        {"Path": "C", "Name": "C", "Size": -1, "ModTime": "2024-01-01T00:00:00Z", "IsDir": true},
        {"Path": "a.txt", "Name": "a.txt", "Size": 1, "ModTime": "2024-01-01T00:00:00Z", "IsDir": false}
    ]
    """#
    let data = Data(json.utf8)
    let items = try JSONDecoder().decode([RemoteItem].self, from: data)
    let sorted = items.sortedForDisplay()
    #expect(sorted[0].name == "a")    // folder, case-insensitive sort
    #expect(sorted[1].name == "C")    // folder
    #expect(sorted[2].name == "a.txt") // file
    #expect(sorted[3].name == "b.txt") // file
}

@Test func sortingCaseInsensitive() throws {
    let json = #"""
    [
        {"Path": "B", "Name": "B", "Size": 1, "ModTime": "2024-01-01T00:00:00Z", "IsDir": false},
        {"Path": "a", "Name": "a", "Size": 1, "ModTime": "2024-01-01T00:00:00Z", "IsDir": false}
    ]
    """#
    let data = Data(json.utf8)
    let items = try JSONDecoder().decode([RemoteItem].self, from: data)
    let sorted = items.sortedForDisplay()
    #expect(sorted[0].name == "a")
    #expect(sorted[1].name == "B")
}
