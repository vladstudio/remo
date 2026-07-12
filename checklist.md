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
- [x] `AppModel` — `@Observable`, boot: `RcloneExecutable.find()` + `validate()` → create `RcloneClient`; `rcloneError`/`rcloneClient`/`isCheckingRclone` published
- [x] `FilesBrowserModel` — `@Observable` per-window; `currentPath`, `items`, `isLoading`, `error`; `reload()`, `navigateInto(_:)`, `goUp()`, `goBack()`, `goForward()`
- [x] Navigation: path updates immediately (sync), load is async; back/forward stacks managed + `canGoBack`/`canGoForward` flags
- [x] Stale-result protection — `generation` counter, `loadCurrent()` checks `guard self.generation == gen` before applying
- [x] Folder-first, case-insensitive sorting (via `sortedForDisplay()` on `[RemoteItem]` from Phase 2)
- [x] Up row as synthetic Button in List (not a RemoteItem, not selectable)
- [x] No Up row at root (`model.isRoot` check)
- [x] `FilesWindowView` — toolbar (Back/Forward/Up + path label + loading spinner), List with folder/file icons, size/date columns, empty state, error+retry state
- [x] Scene setup — `WindowGroup` for Connections + `WindowGroup(for: String.self)` for value-driven Files windows

## Phase 4 — Native file browser
- [ ] `FileTableView` — `NSViewRepresentable` wrapping `NSTableView`
- [ ] Columns: Name (icon), Size (blank for folders), Modified
- [ ] Native selection: single-click, Cmd-click, Shift-click, keyboard arrows
- [ ] Double-click activation: Up → parent, folder → enter, file → download to ~/Downloads
- [ ] `FilesWindowView` with toolbar: Back, Forward, New Folder, Upload, Download, Delete
- [ ] Activity button with active transfer count
- [ ] Empty state, loading spinner, inline error with Retry
- [ ] Toolbar enablement/disabling based on selection and loading state

## Phase 5 — CRUD and basic transfers
- [ ] New Folder — name validation, `mkdir`, reload
- [ ] Delete — confirmation, `deletefile` vs `purge` based on item type
- [ ] Upload — `NSOpenPanel` (files + dirs), `copyto`/`copy`
- [ ] Download selection — resolve ~/Downloads, `copyto`/`copy`
- [ ] Download single file on activation — `copyto` to ~/Downloads
- [ ] Reload only affected path after mutations

## Phase 6 — Transfer activity
- [ ] `TransferOperation` — stable UUID, direction, source/dest, progress, Cancellable
- [ ] `TransferManager` — register, enqueue, concurrency limit (3), cancel
- [ ] `ProgressParser` — parse `--stats=1s` output, conservative update logic
- [ ] `ActivityView` — active and queued transfers, progress bars, cancel button
- [ ] Transfer lifecycle: queued → running → completed/failed/cancelled
- [ ] Closing Files window does not cancel transfers
- [ ] Quit warning when transfers active
- [ ] No orphan rclone processes on quit

## Phase 7 — Finder drag/drop
- [ ] Finder-to-Remo: register `fileURL` pasteboard type, upload via TransferManager
- [ ] Remo-to-Finder: `NSFilePromiseProvider` per selected item
- [ ] Multi-item drag support
- [ ] Failure reporting per transfer
- [ ] Reload after upload drops

## Phase 8 — Polish and release
- [ ] Accessibility labels, tooltips, SF Symbols
- [ ] Date/size formatting helpers
- [ ] Error copy — operation summary + rclone stderr
- [ ] Test with local rclone remote
- [ ] Test with authenticated network remote (e.g., S3, Dropbox)
- [ ] `swift build` release + `./build.sh` signing
- [ ] App launches on macOS 15
