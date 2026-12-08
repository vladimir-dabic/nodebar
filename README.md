# Nodebar

A tiny macOS menu bar app that shows the Node.js processes you started while developing (dev servers, watchers, MCP servers) and lets you stop them in one click.

![Nodebar panel](docs/screenshot.png)

## Why

Activity Monitor shows dozens of identical `node` rows. Nodebar shows only the ones from your dev folders, sorted by project, and tells you who started each one and how long ago it started. That makes it easy to spot a stuck watcher or MCP servers left behind by old sessions.

## Features

- **Menu bar:** the number of dev processes and their total CPU, next to a gauge. The count turns orange when something was left behind.
- **Three views:** **Projects** (by folder), **Sessions** (by whoever started them, e.g. one Claude Code session), and **All** (a flat list sortable by CPU, memory or age).
- **For each process:** command, CPU history sparkline, CPU, memory, PID, listening port (click to open `localhost`), and origin, e.g. `← Claude · my-app · 3h`.
- **Orphan badge:** marks processes whose launcher has exited.
- **CPU alerts:** a notification (with a Kill button) when one process stays above a CPU limit for a while, e.g. 80% for 30 s. Set the limit or turn it off in Settings.
- **Kill:** stops one process right away, or a whole project/session after a second click. **Force kill** appears if a process ignores SIGTERM.
- **Light on CPU:** no `ps` or `lsof`, only direct system calls. About 0.2% CPU when idle.

## Install

1. Download `Nodebar-vX.Y.Z.dmg` from [Releases](../../releases), open it, and drag **Nodebar** onto **Applications**. (A `.zip` of the app is there too.)
2. The app isn't signed with an Apple Developer ID, so the first launch is blocked. Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway**. You only need to do this once.
3. Optional: in the app's **Settings…**, turn on **Launch at login**.

Requires macOS 13 or later, on Apple Silicon or Intel.

## Which processes are tracked

A `node` process is tracked when its script or working folder is inside a watched folder (default `~/dev`; you can change the list in Settings). Its project is the nearest folder with a `package.json`.

## Build from source

Needs Xcode 14.2+ (or its Command Line Tools).

```sh
git clone <this repo>
cd nodebar
./scripts/install.sh      # build, copy to /Applications, launch
```

Other commands:

```sh
swift test                          # unit tests
swift run nodebar-scan [folder…]    # print what the app would show
./scripts/build-app.sh              # build only, to build/Nodebar.app
./scripts/make-dmg.sh               # pack build/Nodebar.app into build/Nodebar.dmg
```

To publish a release, push a tag such as `v0.2.0`. GitHub Actions then builds a universal app and attaches a DMG and a zip to the release.

## License

[MIT](LICENSE)
