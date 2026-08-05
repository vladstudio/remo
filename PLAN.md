# Remo — MVP Plan

## Goal

A native macOS browser for existing rclone remotes, focused on moving files between a remote and Finder with full keyboard and mouse operation.

## Assumptions

- `rclone` is already installed and available on the Mac.
- Remo uses rclone's active configuration; it does not create or edit remotes.
- Remo may create folders, rename items, upload or replace files, and delete items. Support ultimately depends on the selected rclone backend.

## Minimal user journey

1. Launch Remo.
2. Choose an existing remote from a read-only list.
3. Browse its folders in a Finder-like list view.
4. Upload local files or folders by dragging them in or choosing them from an upload panel.
5. Rename items, create folders, or delete selected items after confirmation.
6. Download remote files or folders by dragging them into Finder or choosing a destination.
7. See operation progress and clear success or failure feedback.

## MVP features

### Remote selection

- Discover remotes with `rclone listremotes`.
- Show remote names in a sidebar or launch picker.
- Refresh the list.
- Show useful errors when rclone is missing, its config cannot be read, or no remotes exist.

### Remote browser

- Display name, kind, size, and modification date where available.
- Open folders by double-clicking.
- Provide back, forward, refresh, and an explicit **Go Up** control that opens the parent folder.
- Place **Go Up** in the toolbar, support `⌘↑`, and disable it at the remote root.
- Show the current remote path and loading, empty, and error states.
- Sort folders first, then items by name.

### Remote item management

- Create a folder in the current remote path.
- Rename any selected file or folder, with inline validation for empty or conflicting names.
- Delete selected files or folders recursively only after an explicit confirmation dialog.
- Support toolbar, context-menu, and standard keyboard actions where appropriate.
- Refresh the listing after each successful change and show backend errors without hiding the current view.

### Upload

- Accept files and folders dragged from Finder.
- Provide an **Upload…** command and toolbar button that opens a keyboard-accessible file/folder picker.
- Upload into the currently displayed remote folder and support multiple items.
- Show progress, completion, and errors.

### Download

- Make remote files and folders draggable to Finder using macOS file promises.
- Provide a **Download…** command and toolbar button that opens a keyboard-accessible destination picker.
- Download selected items to the chosen destination and support multiple items.
- Show progress, completion, and errors.

### Keyboard and mouse parity

- Every MVP action must be available without dragging and without a context menu.
- Expose actions through the macOS menu bar with visible keyboard shortcuts and through clickable toolbar buttons or dialogs.
- Support full keyboard focus traversal with `Tab`/`Shift-Tab` and a visible focus indicator.
- Navigate and select browser rows with arrow keys; support standard `Shift`/`⌘` multi-selection.
- Use native shortcuts where applicable: `⌘↑` Go Up, `⌘↓` open folder, `Return` rename, `⇧⌘N` new folder, and `⌘Delete` delete.
- Let `Return` confirm and `Escape` cancel rename fields, dialogs, and confirmations.
- Provide mouse selection, double-click folder opening, toolbar controls, context menus, and drag-and-drop transfers.
- Ensure remote selection, browsing, transfers, transfer cancellation, errors, and retries are all operable by either input method.

### Transfers

- Present a compact transfer queue with item name, direction, progress, and status.
- Allow an active transfer to be cancelled.
- Keep browsing responsive while transfers run.
- Use rclone's normal replacement behavior and report conflicts or failures clearly.

## Explicitly out of scope

- Creating, editing, or deleting rclone configurations.
- Moving items between remote folders or remotes; rename within the current folder is supported.
- File preview, Quick Look, search, sync, mounting, sharing links, and offline caching.
- Bandwidth controls, filters, scheduling, checksums UI, and advanced rclone flags.
- Credential storage; rclone remains responsible for authentication.

## Implementation direction

- Native SwiftUI macOS app with AppKit bridging for robust drag-and-drop/file-promise behavior.
- Invoke the installed `rclone` executable through `Process`; do not reimplement remote protocols.
- Use machine-readable rclone output for listings and transfer progress where possible.
- Store only lightweight UI state such as the last selected remote; never modify `rclone.conf`.

## MVP acceptance criteria

- An existing configured remote can be selected and browsed without changing its configuration.
- A file and a folder can be uploaded by drag-and-drop or the **Upload…** command.
- A remote file and folder can be downloaded by drag-and-drop or the **Download…** command.
- Files and folders can be renamed, a folder can be created, and selected items can be deleted after confirmation.
- Every MVP journey can be completed once using only the keyboard and once using only the mouse.
- Failures are visible and actionable, and transfers do not freeze the UI.
