# Remo implementation checklist

## Phase 1 — Scaffold (DONE)
- [x] Create `Package.swift` with Swift 6, macOS 15, no external deps
- [x] Create `Info.plist` — regular app (APPL), no LSUIElement, bundle `studio.vlad.remo`
- [x] Create `RemoApp.swift` — `@main` SwiftUI App, plain `WindowGroup`
- [x] Create `app.sh`, `build.sh`, `release.sh` sourcing shared scripts
- [x] `remo-1024.png` icon placed at app root
- [x] `swift build` succeeds

## Phase 2 — Rclone foundation (DONE)
- [x] `RcloneExecutable` — PATH search + version validation (`find()` + `validate(at:)`)
- [x] `RcloneError` — typed errors (notFound, launchFailed, nonZeroExit, badJSON, cancelled, invalidPath)
- [x] `RemotePath` — `remoteName`, `components`, `rcloneArgument`, `parent`, `appending`, `validateName`
- [x] `RemoteItem` — `path`, `name`, `isDirectory`, `size`, `modifiedAt`, `Identifiable` + `Decodable` for lsjson
- [x] `RcloneClient` — `listRemotes()` and `listDirectory(at:)` using `lsjson --recursive=false`
- [x] `shortProcess` helper — typed `ProcessOutput` with stdout/stderr/capture, actor-safe
- [x] JSON decoding tests (15 tests: single file/folder, mixed, empty, extra fields, sorting, case-insensitive)
- [x] Path safety tests (spaces, special chars, root, nested, parent navigation, appending, validation)

## Phase 3 — Connections and navigation (DONE)
- [x] `ConnectionsModel` — `@Observable`, states: loading/loaded/empty/error, async `load(client:)`
- [x] `ConnectionsView` — list remotes with selection + Connect toolbar button + Refresh; rclone-unavailable blocking state w/ Try Again; empty/error/loading views
- [x] `AppModel` — `@Observable`, boot: `RcloneExecutable.find()` + `validate()` → create `RcloneClient`; single `rclone: RcloneState` enum (checking/ready/unavailable)
- [x] `FilesBrowserModel` — `@Observable` per-window; `currentPath`, `items`, `isLoading`, `error`; `reload()`, `navigateInto(_:)`, `goUp()`, `goBack()`, `goForward()`; computed `canGoBack`/`canGoForward`
- [x] Navigation: path updates immediately (sync), load is async; back/forward stacks managed; `loadTask` stored + cancelled on re-navigation
- [x] Stale-result protection — `generation` counter, `loadCurrent()` checks `guard generation == gen` before applying
- [x] Folder-first, case-insensitive sorting (via `sortedForDisplay()` on `[RemoteItem]` from Phase 2)
- [x] Up row as synthetic Button in List (not a RemoteItem, not selectable)
- [x] No Up row at root (`model.isRoot` check)
- [x] `FilesWindowView` — toolbar (Back/Forward/Up + path label + loading spinner), List with folder/file icons, size/date columns, empty state, error+retry state
- [x] Scene setup — `WindowGroup` for Connections + `WindowGroup(for: String.self)` for value-driven Files windows

## Post-Phase-3 code review fixes
- [x] **#1 — `openedRemotes` set never shrinks**: REMOVED entirely. No guard — `openWindow(value:)` called directly. SwiftUI handles deduplication.
- [x] **#3 — Fire-and-forget Task survival**: `loadTask` stored as property, cancelled by `startLoad()` before spawning new one.
- [x] **#4 — `ISO8601DateFormatter` per-item**: Cached via `nonisolated(unsafe) private let` — configured once, reused across all decodes.
- [x] **#5 — No cancellation for rapid navigation**: Each navigation calls `startLoad()` which cancels previous `loadTask` before spawning new one.
- [x] **#6 — Three independent state sources (AppModel)**: Collapsed into single `RcloneState` enum: `.checking | .ready(RcloneClient) | .unavailable(RcloneError)`.
- [x] **#7 — Model created inside `.task` with silent nil exit**: `.task(id: appModel.rcloneClientExecutable)` re-runs when client becomes available; also guards against re-creating model.
- [x] **#8 — `shortProcess` as free function**: Moved to `RcloneExecutable.runProcess()` static method. `RcloneClient` calls `RcloneExecutable.runProcess(...)`.
- [x] **#9 — `RcloneError.badJSON` stores raw `Data`**: Changed from `badJSON(Data, underlying: any Error)` to `badJSON(String)` — stores error message only.

### Over-engineering cuts
- `canGoBack`/`canGoForward` stored → **computed from stack** (removed `updateNavFlags()` + stored vars, saved ~10 lines)
- `removingSuffix` extension → **inline check** (removed private extension, saved 3 lines)
- Tightened formatting: merged single-expression bodies onto one line, removed redundant newlines/comments
- `RcloneClient` streamlined: removed `MARK:` comments, merged short methods, inlined single-use helper
- `AppModel.swift`: 26 lines down from ~50 (enum collapse eliminated 3 published vars + init boilerplate)

## Phase 4 — Native file browser (DONE)
- [x] `FileTableView` — `NSViewRepresentable` wrapping `NSTableView` with Up row, Name/Size/Date columns
- [x] Columns: Name (icon+text), Size (byte-formatted, blank for folders), Modified (date shorthand)
- [x] Native multi-selection: single-click, Cmd-click, Shift-click, keyboard arrows, `shouldSelectRow` prevents Up row selection
- [x] Double-click activation: Up → parent, folder → enter, file → download to ~/Downloads (`copyto`)
- [x] `FilesWindowView` toolbar: Back, Forward, New Folder (alert), Upload (fileImporter panel), Download (to Downloads), Delete (confirmation alert)
- [x] Activity button — opens placeholder `ActivityView` WindowGroup (id: "activity")
- [x] Empty state, loading spinner, inline error with Retry — preserved from Phase 3, conditionally shown around FileTableView
- [x] Toolbar enablement — `canCreateFolder`/`canUpload` disabled during load/mutate/error, `canDelete`/`canDownload` disabled when nothing selected

### Added in Phase 4
- `RcloneClient`: `createDirectory(at:)`, `delete(_:from:)`, `copyToRemote(local:toRemote:)`, `copyToLocal(source:toLocal:isDirectory:)`
- `FilesBrowserModel`: `selectedItemIDs` tracking, `isMutating` guard, `createFolder(named:)`, `deleteSelection()`, `upload(urls:)`, `downloadSelection(to:)`, `activate(_:)`
- `FileTableView.swift`: NSTableView wrapper with `NSTableViewDataSource`/`NSTableViewDelegate` coordinator
- `ActivityView.swift`: placeholder scene

## Phase 5 — CRUD and basic transfers (DONE)
- [x] New Folder — name validation, `mkdir`, reload
- [x] Delete — confirmation, `deletefile` vs `purge` based on item type
- [x] Upload — `fileImporter` (files + dirs), `copyto`/`copy`
- [x] Download selection — resolve ~/Downloads, `copyto`/`copy`
- [x] Download single file on activation — `copyto` to ~/Downloads
- [x] Reload only affected path after mutations

## Phase 6 — Transfer activity (DONE)
- [x] `Transfer` model — stable UUID, direction, source/dest, progress state
- [x] `TransferManager` — register, enqueue, concurrency limit (3), cancel, remove
- [x] `ProgressParser` — parse `--stats=1s --stats-one-line` output, conservative update
- [x] `RcloneClient.startTransfer` — streaming transfer with `AsyncThrowingStream`
- [x] `ActivityView` — active and queued transfers, progress bars, swipe-to-cancel/remove
- [x] Transfer lifecycle: queued → running → completed/failed/cancelled
- [x] Closing Files window does not cancel transfers (managed app-wide)
- [x] `cancelAll()` on app termination — no orphan rclone processes
- [x] 7 ProgressParser tests (typical, single file, unknown total, zero, MiB, KiB, non-transfer lines)

## Phase 7 — Finder drag/drop (DONE)
- [x] Finder-to-Remo: register `fileURL` pasteboard type, upload via TransferManager (acceptDrop + validateDrop)
- [x] Remo-to-Finder: `NSFilePromiseProvider` per selected item (pasteboardWriterForRow + DragPromiseDelegate)
- [x] Multi-item drag support (multiple selected rows → multiple NSFilePromiseProviders)
- [x] Failure reporting per transfer (async throws variant propagates errors to Finder)
- [x] Activity tracking for promise downloads (registerPromiseDownload + completePromiseTransfer)
- [x] Reload after upload drops (model.upload calls reload)

## Phase 8 — Polish and release
- [ ] Accessibility labels, tooltips, SF Symbols
- [ ] Date/size formatting helpers
- [ ] Error copy — operation summary + rclone stderr
- [ ] Test with local rclone remote
- [ ] Test with authenticated network remote (e.g., S3, Dropbox)
- [ ] `swift build` release + `./build.sh` signing
- [ ] App launches on macOS 15
