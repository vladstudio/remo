import Testing
import Foundation
@testable import Remo

@Test func rootPath() {
    let path = RemotePath(remoteName: "gdrive")
    #expect(path.rcloneArgument == "gdrive:")
    #expect(path.components.isEmpty)
    #expect(path.parent == nil)
}

@Test func nestedPath() {
    let path = RemotePath(remoteName: "gdrive", components: ["a", "b"])
    #expect(path.rcloneArgument == "gdrive:a/b")
}

@Test func parentOfNested() {
    let path = RemotePath(remoteName: "dropbox", components: ["a", "b", "c"])
    let parent = path.parent
    #expect(parent != nil)
    #expect(parent?.rcloneArgument == "dropbox:a/b")
    let grandparent = parent?.parent
    #expect(grandparent?.rcloneArgument == "dropbox:a")
    // 3 components → 3 .parent calls reaches root (empty components)
    let root = grandparent?.parent
    #expect(root != nil)
    #expect(root?.components.isEmpty == true)
    // 4th .parent from root returns nil
    #expect(root?.parent == nil)
}

@Test func appending() {
    let root = RemotePath(remoteName: "s3")
    let child = root.appending("pics")
    #expect(child.rcloneArgument == "s3:pics")
    let grandchild = child.appending("2024")
    #expect(grandchild.rcloneArgument == "s3:pics/2024")
}

@Test func pathWithSpaces() {
    let path = RemotePath(remoteName: "drive", components: ["My Folder", "sub dir"])
    #expect(path.rcloneArgument == "drive:My Folder/sub dir")
    // Spaces in a single Process argument are safe — no shell escaping needed.
}

@Test func pathWithSpecialChars() {
    let path = RemotePath(remoteName: "remote", components: ["file (1).txt", "test's file"])
    #expect(path.rcloneArgument == "remote:file (1).txt/test's file")
}

@Test func pathEquality() {
    let a = RemotePath(remoteName: "gdrive", components: ["a", "b"])
    let b = RemotePath(remoteName: "gdrive", components: ["a", "b"])
    let c = RemotePath(remoteName: "dropbox", components: ["a", "b"])
    #expect(a == b)
    #expect(a != c)
}

@Test func nameValidation() {
    #expect(RemotePath.validateName("folder") == true)
    #expect(RemotePath.validateName("my folder") == true)
    #expect(RemotePath.validateName("") == false)
    #expect(RemotePath.validateName(".") == false)
    #expect(RemotePath.validateName("..") == false)
    #expect(RemotePath.validateName("a/b") == false)
    #expect(RemotePath.validateName("/foo") == false)
}
