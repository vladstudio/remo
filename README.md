# Remo

A native macOS browser for existing [rclone](https://rclone.org/) remotes.

## Features

- Browse configured remotes
- Upload with drag-and-drop or **Upload…**
- Download to Finder with file promises or **Download…**
- Open, Quick Look, reveal, and Open With for remote files via a temporary cache
- Create folders, rename items, and delete with confirmation
- Full keyboard and mouse operation
- Dedicated Transfer Center with filters, persistent history, retry-all, and cancellation
- Optional completion notifications and configurable history/cache retention
- Settings for rclone executable/config, transfer concurrency, notifications, and cache
- Swift 6 build with unit coverage for command construction, paths, conflicts, summaries, and transfer state

## Requirements

- macOS 15 or later
- `rclone` installed in `/opt/homebrew/bin` or `/usr/local/bin`
- At least one remote in the active rclone configuration

## Build

```sh
swift build
```

To build, sign, install, and launch the app:

```sh
./build.sh
```
