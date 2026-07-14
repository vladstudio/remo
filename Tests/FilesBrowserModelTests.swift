import Testing
import Foundation
@testable import Remo

// MARK: - Mock RcloneClient for file operations

final class MockFileClient: RcloneClientProtocol, @unchecked Sendable {
    let executable: URL
    var directories: [String: [RemoteItem]] = [:]
    var listError: (any Error)?

    init() {
        self.executable = URL(fileURLWithPath: "/usr/local/bin/rclone")
    }

    func addDirectory(at path: RemotePath, items: [RemoteItem]) {
        directories[path.rcloneArgument] = items
    }

    func listRemotes() async throws -> [String] { ["mock"] }

    func listDirectory(at path: RemotePath) async throws -> [RemoteItem] {
        if let error = listError { throw error }
        guard let items = directories[path.rcloneArgument] else {
            throw RcloneError.badJSON("Unknown path: \(path.rcloneArgument)")
        }
        return items
    }

    func createDirectory(at path: RemotePath) async throws {}
    func delete(_ item: RemoteItem, from parent: RemotePath) async throws {}
    func rename(parent: RemotePath, from oldName: String, to newName: String) async throws {}
    func startTransfer(args: [String]) -> RcloneTransfer {
        fatalError("Not implemented in mock")
    }
}

extension RemoteItem {
    static func dir(_ name: String) -> RemoteItem {
        RemoteItem(path: name, name: name, isDirectory: true, size: nil, modifiedAt: nil)
    }
    static func file(_ name: String, size: Int64 = 100) -> RemoteItem {
        RemoteItem(path: name, name: name, isDirectory: false, size: size, modifiedAt: nil)
    }
}

// MARK: - Tests

@MainActor
@Test func filesLoadsRoot() async {
    let mock = MockFileClient()
    mock.addDirectory(at: RemotePath(remoteName: "gdrive"), items: [
        .dir("pics"),
        .file("readme.txt", size: 200),
    ])

    let model = FilesBrowserModel(remoteName: "gdrive", client: mock)
    await model.reload()

    #expect(model.items.count == 2)
    #expect(model.isLoading == false)
    #expect(model.error == nil)
    #expect(model.isRoot == true)
}

@MainActor
@Test func filesNavigate() async {
    let mock = MockFileClient()
    let root = RemotePath(remoteName: "gdrive")
    mock.addDirectory(at: root, items: [.dir("pics")])
    mock.addDirectory(at: root.appending("pics"), items: [.file("photo.jpg")])

    let model = FilesBrowserModel(remoteName: "gdrive", client: mock)
    await model.reload()
    #expect(model.items.count == 1)

    model.navigateInto(model.items[0])
    try? await Task.sleep(for: .milliseconds(200))

    #expect(model.items.count == 1)
    #expect(model.items[0].name == "photo.jpg")
    #expect(model.isRoot == false)
    #expect(model.canGoBack == true)
}

@MainActor
@Test func filesGoBack() async {
    let mock = MockFileClient()
    let root = RemotePath(remoteName: "gdrive")
    mock.addDirectory(at: root, items: [.dir("pics")])
    mock.addDirectory(at: root.appending("pics"), items: [.file("photo.jpg")])
    mock.addDirectory(at: root.appending("videos"), items: [.file("clip.mov")])

    let model = FilesBrowserModel(remoteName: "gdrive", client: mock)
    await model.reload()
    #expect(model.items.count == 1)

    model.navigateInto(model.items[0])
    try? await Task.sleep(for: .milliseconds(200))
    #expect(model.items[0].name == "photo.jpg")

    model.goUp()
    try? await Task.sleep(for: .milliseconds(200))
    #expect(model.items.count == 1)
    #expect(model.isRoot == true)
}

@MainActor
@Test func filesFiltering() async {
    let mock = MockFileClient()
    mock.addDirectory(at: RemotePath(remoteName: "gdrive"), items: [
        .file("notes.txt"),
        .file("photo.jpg"),
        .file("readme.md"),
    ])

    let model = FilesBrowserModel(remoteName: "gdrive", client: mock)
    await model.reload()

    #expect(model.filteredItems.count == 3)
    model.searchText = "note"
    #expect(model.filteredItems.count == 1)
    #expect(model.filteredItems[0].name == "notes.txt")

    model.searchText = ""
    #expect(model.filteredItems.count == 3)
}

@MainActor
@Test func filesSelection() async {
    let mock = MockFileClient()
    mock.addDirectory(at: RemotePath(remoteName: "gdrive"), items: [
        .file("a.txt"),
        .file("b.txt"),
    ])

    let model = FilesBrowserModel(remoteName: "gdrive", client: mock)
    await model.reload()

    #expect(model.selectedItems.isEmpty)
    #expect(model.canDelete == false)
    #expect(model.canDownload == false)

    model.selectedItemIDs = Set(model.items.map(\.id))
    #expect(model.selectedItems.count == 2)
    #expect(model.canDelete == true)
    #expect(model.canDownload == true)
}

@MainActor
@Test func filesNavigateBackAndForward() async {
    let mock = MockFileClient()
    let root = RemotePath(remoteName: "gdrive")
    mock.addDirectory(at: root, items: [.dir("a"), .dir("b")])
    mock.addDirectory(at: root.appending("a"), items: [.file("a1.txt")])
    mock.addDirectory(at: root.appending("b"), items: [.file("b1.txt")])

    let model = FilesBrowserModel(remoteName: "gdrive", client: mock)
    await model.reload()
    #expect(model.items.count == 2)

    model.navigateInto(model.items[0])
    try? await Task.sleep(for: .milliseconds(200))
    #expect(model.canGoBack == true)
    #expect(model.canGoForward == false)

    model.goBack()
    try? await Task.sleep(for: .milliseconds(200))
    #expect(model.canGoBack == false)
    #expect(model.canGoForward == true)
    #expect(model.isRoot == true)

    model.goForward()
    try? await Task.sleep(for: .milliseconds(200))
    #expect(model.canGoBack == true)
    #expect(model.canGoForward == false)
}

@MainActor
@Test func filesCancelLoading() async {
    let mock = MockFileClient()
    let model = FilesBrowserModel(remoteName: "gdrive", client: mock)

    #expect(model.isLoading == false)
    model.cancelLoading()
    #expect(model.error == nil)
}
