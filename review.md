# Remo code-quality review

## Assessment

Remo is a good prototype with sensible separation: UI models, rclone client, transfer manager, and pure parsing tests are compact and generally readable. The project builds in release mode and all 23 unit tests pass.

It is **not release-ready**. Core file operations have correctness and lifecycle defects.

## Must fix before shipping

### 1. Ordinary file downloads to Downloads fail

`TransferManager.enqueueDownload` runs:

```text
rclone copyto <remote-file> <Downloads-directory>
```

at `Sources/Remo/Activity/TransferManager.swift:40-52`.

`rclone copyto` requires a *file* destination, not an existing directory. A local reproduction with rclone 1.74.4 exits 1 with `is a directory not a file`.

This breaks the Download action and double-click file download.

### 2. Directory downloads flatten their contents

The same method invokes:

```text
rclone copy <remote-folder> <Downloads>
```

This copies the folder’s children directly into Downloads instead of creating `Downloads/<folder-name>/`. That violates the intended exact-name behavior and risks collisions.

### 3. Remote-to-Finder drag is likely non-functional

`NSFilePromiseProvider.delegate` is `weak`, but `DragPromiseDelegate` is a local variable in `pasteboardWriterForRow`:

- `Sources/Remo/Files/FileTableView.swift:135-145`

The delegate is deallocated after the method returns, leaving the file promise with no delegate to name or write its file.

### 4. The process runner can deadlock on directory listings

`runProcess` waits for process termination before reading stdout or stderr:

- `Sources/Remo/Rclone/RcloneExecutable.swift:27-38`

A directory listing large enough to fill a pipe buffer causes rclone to block while writing, while Remo waits for rclone to exit. The UI request never completes.

Transfer processes also create an unread stdout pipe:

- `Sources/Remo/Rclone/RcloneClient.swift:87-90`

That has the same failure mode if rclone writes stdout.

## High-priority reliability issues

### 5. Removing a running transfer leaks a concurrency slot

`remove(id:)` removes the transfer before its cancelled task decrements `runningCount`:

- `Sources/Remo/Activity/TransferManager.swift:67-74`
- `Sources/Remo/Activity/TransferManager.swift:142-165`

The cancelled task can no longer find the ID, returns early, and never frees its slot. Removing three active transfers can permanently stall the queue.

### 6. Finder promise cancellation only changes UI state

`promiseTasks` is never populated:

- `Sources/Remo/Activity/TransferManager.swift:14`
- `Sources/Remo/Activity/TransferManager.swift:55-59`

Cancelling a Finder promise transfer updates the displayed state but does not cancel its rclone process. It can continue writing after appearing cancelled.

### 7. Transfer errors may lose useful stderr

The transfer readability handler consumes and discards all non-progress stderr lines. Termination then reports only unread residual stderr:

- `Sources/Remo/Rclone/RcloneClient.swift:101-126`

A long-running failure can therefore show an empty or unhelpful rclone error rather than the actual command failure.

### 8. Browsing cancellation is cosmetic

The browser model cancels its `Task` during navigation:

- `Sources/Remo/Files/FilesBrowserModel.swift:135-138`

But `runProcess` does not observe cancellation or terminate its child process. Stale UI results are hidden, but stale rclone processes continue running.

## Correctness and maintainability

### 9. Many valid timestamps render blank

`ISO8601DateFormatter` is configured only with `.withFractionalSeconds`:

- `Sources/Remo/Models/RemoteItem.swift:15-19`

It cannot parse a valid timestamp such as `2024-01-01T00:00:00Z`. The decoding tests contain that format but do not assert `modifiedAt` for it.

### 10. Tests do not cover product risks

The test suite covers pure helpers only. It has no coverage for:

- Process output and pipe backpressure.
- Transfer queue cancellation and removal.
- Exact rclone command construction and destinations.
- Finder drag/file promises.
- A local or authenticated rclone remote.

The project checklist also identifies real-rclone testing as unfinished.

### 11. Smaller implementation smells

- `@preconcurrency import AppKit` suppresses concurrency diagnostics rather than documenting actor isolation.
- `splitOutsideParens` does not do what its name says; it splits all commas.
- `copyToRemote` and `copyToLocal` duplicate transfer behavior but are unused.
- Upload reloads immediately, before queued transfers complete, so the browser may not show newly uploaded files.

## Strengths

- rclone is invoked through argument arrays, avoiding shell injection.
- State is mostly contained in `@MainActor` observable models.
- Navigation includes stale-result protection.
- Empty, loading, and error states are thoughtfully represented.
- The codebase is small and can be corrected without an architectural rewrite.

## Conclusion

A senior engineer would approve the overall direction and code size, but block release until download destination handling, file-promise lifetime, process I/O, and transfer lifecycle are fixed.

## Verification performed

- `swift test`: passed, 23 tests.
- `swift build -c release`: passed.
- Verified locally with rclone 1.74.4 that `rclone copyto <file> <existing-directory>` fails with `is a directory not a file`.
