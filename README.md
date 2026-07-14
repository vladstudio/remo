# Remo

<img src="remo-1024.png" width="128" alt="Remo icon">

A macOS frontend for [rclone](https://rclone.org). Browse, upload, download, rename, and delete files on any cloud storage you've configured — Google Drive, Dropbox, S3, SFTP, and 50+ other providers.

<img src="web/screenshot.webp" alt="Screenshot" width="800">

Requires macOS 15 (Sequoia) or later and [rclone](https://rclone.org/install/) (`brew install rclone`).

## Install

1. Open **Terminal** (press ⌘Space, type "Terminal", press Enter)
2. Copy and paste this command, then press Enter:

```sh
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/vladstudio/remo/main/install.sh)"
```

3. The app will install to /Applications and open automatically

## What it does

Remo is a native macOS GUI for rclone. It connects to your existing remotes — no config needed beyond `rclone config`.

- **Browse remotes** — see all your configured remotes in one list, double-click to open
- **Navigate directories** — back/forward/up navigation, reload, keyboard shortcuts (⌘[, ⌘], ⌘↑)
- **Upload** — click the Upload button, drag files from Finder into the file list, or drag files from Remo to Finder
- **Download** — select files and click Download, or drag files from Remo to any Finder window
- **Organize** — create folders (⇧⌘N), rename (right-click), delete (⌫)
- **Track transfers** — Activity window shows progress, speed, ETA, and raw rclone output for every transfer
- **Concurrent transfers** — up to 3 at a time by default (configurable in Settings), queues the rest
- **Search** — type to filter files in the current directory
- **Quick navigation** — collapse/expand size and modified columns when the window is narrow

## Keyboard shortcuts

| Shortcut | Context | Action |
|----------|---------|--------|
| ⌘R | File browser | Reload current directory |
| ⌘[ / ⌘] | File browser | Back / Forward |
| ⌘↑ | File browser | Go up |
| ⇧⌘N | File browser | New folder |
| ⌘U | File browser | Upload files |
| ⌘D | File browser | Download selected |
| ⌘A | Any | Open Activity window |
| ⌘. | Activity | Cancel selected transfers |
| ⌘⌫ | Activity | Remove selected transfers from list |
| ⌘⇧⌫ | Activity | Clear completed transfers |
| ↩ | File browser | Open (folder → navigate, file → download) |
| ⌫ | File browser | Delete selected |

## First use

1. Install rclone: `brew install rclone`
2. Configure a remote: `rclone config`
3. Launch Remo, click a remote, browse your files

---

License: MIT
