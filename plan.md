# Remo — final implementation plan

## 1. Product scope and decisions

Remo is a macOS 15+ Finder-like desktop app for browsing and managing files on existing rclone remotes.

Version 1 supports:

- Discovering existing rclone remotes.
- Opening a Files window for a remote.
- Folder navigation with Back, Forward, and Up.
- Native multi-selection.
- Creating folders and deleting files/folders.
- Uploading and downloading files and folders.
- Finder-to-Remo and Remo-to-Finder drag and drop.
- A global Activity window with live transfers and cancellation.

Out of scope:

- Creating, editing, or authenticating rclone remotes.
- Transfer history after completion.
- A custom conflict-resolution system.
- Silent retries or background transfers after Remo quits.

Key decisions:

- Remo is a normal dock-visible desktop app, not a menu-bar app. Use regular activation behavior and do not set `LSUIElement`.
- Use SwiftUI for scenes and screens, with an `NSTableView` bridge for Finder-quality selection and drag/drop.
- Use `NSFilePromiseProvider` for dragging remote items to Finder. Do not stage all outgoing drags in a temporary directory.
- Invoke rclone directly with `Process` and argument arrays. Never invoke a shell or interpolate paths into command strings.
- Keep remote locations as structured values, not concatenated display strings.
- Use no external dependencies. Add `MacAppKit` only if an existing utility is genuinely useful.

## 2. Architecture

```text
SwiftUI App (regular, multiwindow)
├── Connections window
│   └── ConnectionsModel
├── Files window per connected remote
│   └── FilesBrowserModel per window
├── Activity window
│   └── TransferManager shared app-wide
└── AppModel shared app-wide
    ├── rclone availability
    ├── window coordination
    └── global error presentation

RcloneClient
├── executable discovery and validation
├── typed argument construction
├── short commands: list, mkdir, delete
└── cancellable transfer processes with progress events
```

Concurrency rules:

- UI models are `@MainActor` and `@Observable`.
- `RcloneClient` isolates subprocess execution away from the main actor.
- Each transfer has its own process and may run concurrently.
- `TransferManager` is the sole registry for active transfer tasks/process handles.
- Closing a Files window does not cancel transfers started from it.
- App termination terminates active subprocesses; optionally warn before quitting when transfers are active.

## 3. Project structure

```text
remo/
├── Package.swift
├── Info.plist
├── build.sh
├── release.sh
├── remo-1024.png
├── Sources/
│   ├── RemoApp.swift
│   ├── AppModel.swift
│   ├── Models/
│   │   ├── RemotePath.swift
│   │   ├── RemoteItem.swift
│   │   └── Transfer.swift
│   ├── Rclone/
│   │   ├── RcloneExecutable.swift
│   │   ├── RcloneClient.swift
│   │   ├── RcloneError.swift
│   │   └── ProgressParser.swift
│   ├── Connections/
│   │   ├── ConnectionsModel.swift
│   │   └── ConnectionsView.swift
│   ├── Files/
│   │   ├── FilesBrowserModel.swift
│   │   ├── FilesWindowView.swift
│   │   └── FileTableView.swift
│   └── Activity/
│       ├── TransferManager.swift
│       ├── ActivityView.swift
│       └── TransferRowView.swift
└── Tests/
    ├── RemotePathTests.swift
    ├── RcloneDecodingTests.swift
    ├── NavigationTests.swift
    └── ProgressParserTests.swift
```

Keep files consolidated until their size justifies the subdirectories above. Do not create one-use abstractions merely to match this tree.

`Package.swift` targets Swift 6 and macOS 15. `build.sh` and `release.sh` use the repository's shared `app-scripts` kits. `Info.plist` declares a regular application with the bundle identifier, executable, and version fields expected by the build kit.

## 4. Rclone integration

### 4.1 Executable discovery

At launch:

1. Search the inherited `PATH`, plus common GUI-app locations `/opt/homebrew/bin` and `/usr/local/bin`.
2. Resolve one executable URL and retain it for every command.
3. Run `rclone version` to validate that it starts successfully.
4. If unavailable, show a blocking actionable state:

> Remo requires rclone. Install it with `brew install rclone`, configure a remote in Terminal, then reopen Remo.

Do not display an empty Connections list when rclone itself is unavailable.

### 4.2 Typed command API

Use these operations:

| User action | Command arguments |
|---|---|
| List remotes | `listremotes` |
| List directory | `lsjson <remote:path> --recursive=false` |
| Test/reload remote | Listing the requested path; no separate mandatory probe |
| Create folder | `mkdir <remote:path/new-folder>` |
| Delete file | `deletefile <remote:path/file>` |
| Delete folder | `purge <remote:path/folder>` |
| Upload file | `copyto <local-file> <remote:path/name>` |
| Upload folder | `copy <local-folder> <remote:path/name>` |
| Download file | `copyto <remote:path/file> <local-destination/name>` |
| Download folder | `copy <remote:path/folder> <local-destination/name>` |

Why these choices:

- `listremotes` is the smallest stable API for connection names. Remote provider type is unnecessary in v1 and would require exposing/parsing config data.
- `lsjson` provides stable typed metadata: `Path`, `Name`, `IsDir`, `Size`, and `ModTime`.
- `copyto` preserves the exact destination name for files.
- Folder `copy` targets a matching destination folder and preserves its contents.
- `purge` is used only for an item confirmed as a directory by the current listing and only after user confirmation.

`RcloneClient` should expose intent-oriented methods rather than raw command strings:

```swift
func listRemotes() async throws -> [String]
func listDirectory(at path: RemotePath) async throws -> [RemoteItem]
func createDirectory(at path: RemotePath) async throws
func delete(_ item: RemoteItem, from parent: RemotePath) async throws
func startUpload(localURL: URL, to parent: RemotePath) -> TransferOperation
func startDownload(item: RemoteItem, from parent: RemotePath, to directory: URL) -> TransferOperation
```

A short command captures stdout, stderr, and exit status. A transfer operation additionally provides progress events and cancellation while retaining its process until termination.

### 4.3 Path safety

```swift
struct RemotePath: Hashable, Codable, Sendable {
    let remoteName: String
    let components: [String]

    var rcloneArgument: String { /* remote: or remote:a/b */ }
    var parent: RemotePath? { /* nil at root */ }
    func appending(_ name: String) -> RemotePath
}
```

Rules:

- Store the remote name without its trailing colon.
- Root renders as `remote:`; nested paths render as `remote:a/b`.
- Pass the complete remote path as one `Process` argument. Spaces and shell metacharacters need no shell escaping.
- Navigate using `appending` and `parent`; never parse a window title or breadcrumb back into a path.
- Reject new folder names that are empty, `.`/`..`, or contain `/`.

### 4.4 Progress and cancellation

Copy operations add `--stats=1s` and the most stable machine-readable logging available in the installed rclone version. Parse only fields that are clearly present: transferred bytes, total bytes, speed, and ETA.

Progress handling must be conservative:

- A transfer appears as `Running` immediately after launch.
- Valid parsed stats update its progress bar and labels.
- If output differs between rclone versions or parsing fails, keep showing `Running`; never invent progress.
- Retain stderr for final error reporting even while consuming progress output.
- Cancellation terminates the associated process, waits for exit, then removes the activity entry.
- Task cancellation must also terminate its process.

Limit concurrent transfers to three initially. Additional transfers remain queued and visible as queued. This avoids spawning an unbounded number of rclone processes when many files are selected or dropped.

### 4.5 Errors

Use typed errors for:

- rclone not installed or no longer executable.
- Process launch failure.
- Nonzero exit with stderr.
- Invalid/malformed JSON.
- Local destination unavailable.
- Cancellation.

Show a concise operation summary and rclone's stderr. Listing errors remain inline with Retry and leave the last successful listing visible. Transfer failures remove the active row and show a prominent alert/sheet associated with the initiating window when possible.

## 5. Models and state

### 5.1 Remote item

```swift
struct RemoteItem: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    let isDirectory: Bool
    let size: Int64?
    let modifiedAt: Date?

    var id: String { path }
}
```

The table may prepend a synthetic Up row, but it must not masquerade as a `RemoteItem`. It cannot enter selection, deletion, or transfer commands.

Sort folders first, then files, using localized case-insensitive name comparison.

### 5.2 Connections model

`ConnectionsModel` owns:

- Remote names.
- Loading and error states.
- `reload()`.
- Connect/open action.

The Connections window loads remotes at startup. Empty state:

> No rclone remotes configured. Run `rclone config` in Terminal.

Connecting opens a Files window rooted at the selected remote. Initially keep one Files window per remote; reconnecting focuses the existing window. Keep this coordination in `AppModel`, not in the connections view.

### 5.3 Files browser model

Each Files window owns a `FilesBrowserModel` containing:

- Current `RemotePath`.
- Back and forward stacks.
- Last successful item listing.
- Loading and inline error state.
- Selected item IDs.
- Current reload task/generation.

Methods:

```swift
func reload() async
func navigateInto(_ directory: RemoteItem) async
func goUp() async
func goBack() async
func goForward() async
func createFolder(named name: String) async
func upload(_ urls: [URL])
func downloadSelection(to directory: URL)
func deleteSelection() async
func activate(_ row: FileTableRow)
```

Navigation semantics:

- Normal navigation pushes the prior location onto Back and clears Forward.
- Back/Forward moves between stacks without adding a duplicate history entry.
- Up is normal navigation to `parent`.
- Starting a new listing cancels or invalidates the previous listing.
- Apply a listing result only if its path/generation still matches the current request, preventing stale results from replacing a newer directory.
- Navigation clears selection.
- Reload preserves selection only for IDs still present.

### 5.4 Transfer manager

Each active transfer stores:

- Stable UUID.
- Queued/running state.
- Upload/download direction.
- Source and destination summaries.
- Optional transferred/total bytes, speed, and ETA.
- Start time.
- Cancellable operation handle.

`TransferManager`:

- Registers an entry before launching work.
- Enforces the concurrency limit.
- Updates entries from progress events on the main actor.
- Removes completed, failed, and cancelled entries after termination.
- Exposes `cancel(id:)`.
- Keeps transfers alive when their source Files window closes.

The Activity window shows active and queued work only; there is no history in v1.

## 6. Windows and UI

### 6.1 Scene setup

Use a SwiftUI `@main` app with:

- One Connections scene.
- Value-driven Files windows keyed by remote connection identity, with AppModel tracking/focusing an existing window.
- One Activity scene opened by ID.

Suggested sizes:

- Connections: 400 × 500.
- Files: 800 × 500, minimum 600 × 400.
- Activity: 520 × 400.

### 6.2 Connections window

- List configured remote names with a standard remote/server icon.
- Single click selects; Connect button or double-click opens the remote.
- Refresh button reloads `listremotes`.
- Show distinct loading, no-remotes, rclone-unavailable, and command-error states.

Do not display provider labels unless they come from a deliberate later config API; remote names alone are sufficient and avoid parsing secrets from `config dump`.

### 6.3 Files toolbar

Include:

1. Back and Forward.
2. Current folder title; full remote path in tooltip/accessibility text.
3. Activity button with active count.
4. New Folder.
5. Upload.
6. Download Selected.
7. Delete Selected.

Behavior:

- Disable selection commands when no valid data item is selected.
- Disable mutating path commands during navigation/loading where their target would be ambiguous.
- Keep Activity usable at all times.
- New Folder prompts for a validated name, runs `mkdir`, then reloads.
- Upload opens an `NSOpenPanel` accepting files and directories.
- Download resolves the user's Downloads directory via `FileManager`.
- Delete requires confirmation, names the item count, and explicitly warns that selected folders are removed recursively.

V1 uses rclone's normal overwrite/merge behavior. State this where a detected local destination collision would otherwise surprise the user; do not add a partial conflict engine.

### 6.4 Native file table

Implement `FileTableView` as `NSViewRepresentable` wrapping `NSTableView`.

Columns:

- Name with file/folder icon.
- Size, blank for folders.
- Modified date when available.

Native table behavior supplies:

- Single-click selection.
- Cmd-click additive/toggle selection.
- Shift-click contiguous range selection.
- Keyboard arrows.
- Enter/double-click activation.
- Delete key routed to the confirmed delete command.

Activation:

- Up row navigates to parent.
- Folder enters the folder.
- File queues a download of only that file to Downloads.

States:

- Loading indicator without discarding the last successful listing.
- Inline error banner with Retry.
- “This folder is empty” when a successful listing has no items.

After uploads, folder creation, or deletion complete, reload if the window is still showing the affected path. Downloads preserve listing and selection.

## 7. Finder drag and drop

### 7.1 Finder to Remo

Register the table as a destination for `NSPasteboard.PasteboardType.fileURL`.

- Accept every top-level local URL in the drop.
- Upload files with `copyto` and folders with `copy`, preserving each top-level name.
- Queue work through `TransferManager`.
- Highlight the table while a valid drop is targeted.
- Reject drops when no valid remote path is loaded.
- Reload the same remote directory after successful uploads.
- Report failures per transfer without claiming the whole drop succeeded.

### 7.2 Remo to Finder

Create one `NSFilePromiseProvider` per selected `RemoteItem`.

- Finder supplies the destination directory.
- Download each file/folder directly into that destination under its original name.
- Register every promise as an Activity transfer.
- Fulfil the promise only when rclone succeeds; fail it with the real operation error otherwise.
- Support multi-item drag by returning one provider per selected item.
- Do not advertise arbitrary drag destinations until tested; Finder is the v1 contract.

`NSItemProvider.registerFileRepresentation` alone is insufficient for Finder-quality destination-aware file creation, so use the AppKit file-promise API.

## 8. Safety and edge cases

- Root has no Up row; Back depends on history, not merely path depth.
- Special characters are safe because every path is one direct process argument.
- A stale list request cannot overwrite a newer directory.
- Listing thousands of items may initially load in one batch; pagination/search is deferred.
- Remote auth/network failures keep previous contents visible and offer Retry.
- Local Downloads resolution failure is explicit.
- Delete chooses `deletefile` versus `purge` from typed current-listing data only.
- Selection never includes the synthetic Up row.
- Closing a window during a listing prevents stale UI updates.
- Closing a Files window does not stop transfers.
- Quitting does not leave orphan rclone processes.
- Standard controls, SF Symbols, and system colors provide dark-mode and accessibility support.
- All icon-only buttons have labels, help text, and accessibility descriptions.

## 9. Implementation phases

### Phase 1 — Scaffold

- Create package, plist, app entry, and shared build/release scripts.
- Configure a regular macOS application and icon.
- Verify `swift build` and `./build.sh` before feature work.

### Phase 2 — Rclone foundation

- Implement executable lookup and `rclone version` validation.
- Implement argument-safe process execution and typed errors.
- Add `RemotePath`, `RemoteItem`, `listremotes`, and `lsjson` decoding.
- Test root/nested/special-character paths and JSON/error decoding.

### Phase 3 — Connections and navigation

- Build Connections states and refresh.
- Add one Files window/model per remote.
- Implement listing, folder-first sorting, Up, Back, Forward, reload cancellation, and stale-result protection.

### Phase 4 — Native file browser

- Add the `NSTableView` bridge.
- Implement native selection, keyboard behavior, double-click activation, columns, and empty/loading/error states.
- Wire toolbar enablement and window focus behavior.

### Phase 5 — CRUD and basic transfers

- Add New Folder and confirmed delete.
- Add upload panel and download-to-Downloads.
- Correctly distinguish file `copyto` from folder `copy`.
- Reload only affected paths.

### Phase 6 — Transfer activity

- Route uploads/downloads through `TransferManager`.
- Add queued/running states, conservative progress parsing, three-transfer concurrency, cancellation, and Activity window.
- Verify failures and cancellation races.

### Phase 7 — Finder drag/drop

- Add Finder-to-Remo uploads.
- Add `NSFilePromiseProvider` Remo-to-Finder downloads.
- Test single/multiple files, empty folders, nested folders, destination collisions, failed transfers, and cancellation.

### Phase 8 — Polish and release verification

- Accessibility labels, tooltips, date/size formatting, error copy, and quit warning.
- Test with a local rclone remote and at least one authenticated network remote.
- Verify `swift build`, `./build.sh`, signing, installation, and launch on macOS 15.

## 10. Acceptance checklist

- [ ] Missing rclone produces a blocking installation message, not an empty browser.
- [ ] Every name from `rclone listremotes` appears and opens its root Files window.
- [ ] Reconnecting to an open remote focuses its existing window.
- [ ] Listings decode rclone JSON, sort folders first, and support Up/Back/Forward safely.
- [ ] Slower stale listings cannot replace the current path's results.
- [ ] Native Cmd-click, Shift-click, keyboard selection, and double-click work.
- [ ] New Folder validates names and reloads after success.
- [ ] Upload and download support both files and folders with exact destination names.
- [ ] Double-clicking a file downloads exactly that file to Downloads.
- [ ] Delete is confirmation-gated and uses `purge` only for known directories.
- [ ] Finder drops upload all top-level files/folders into the displayed path.
- [ ] Dragging one or multiple remote items to Finder downloads to Finder's supplied destination.
- [ ] Activity shows queued/running transfers, useful progress when available, and cancellation.
- [ ] Closing a Files window does not cancel its transfers; quitting leaves no orphan processes.
- [ ] Errors include the failed operation and useful rclone stderr.
- [ ] `swift build`, `./build.sh`, signing, and app launch succeed on macOS 15.
