# cpu-tracker

A macOS menu bar app that shows the Node.js processes you run while developing: which project they belong to, CPU, memory, PID and listening port. You can stop them from the menu bar.

- **Menu bar:** the number of dev processes and their total CPU (`10 · 42%`) next to a gauge whose needle follows that CPU. The count turns orange when some processes are orphans. With no dev processes, only a dimmed gauge shows.
- **Views:** **Projects** groups by folder. **Sessions** groups by whoever started the processes (e.g. one Claude session), and stopping a group stops everything that session left running. **All** is a flat list you can sort by CPU, Mem or Age. The panel remembers the last view.
- **Panel:** one row per project, sorted by CPU (the order stays put while the panel is open). Expand a project to see its processes as a tree. Each row has a CPU sparkline of its last 60 samples (2–5 min; red when the latest is 80% or more); hover it for average and max.
- **Origin:** under each command, who started it and how long ago, e.g. `← Claude · bullrun · 7d`. The tracker looks past shells and npm to the app or Claude session, and shows that session's folder. Ages over a day are orange. An `orphan` badge marks a process whose launcher has exited, so it's probably left behind. Generic project folders get their parent for context (`modeler/mcp`).
- **Kill:** stopping one process sends SIGTERM right away. Stopping a whole project needs a second click (`Confirm?`), and children are stopped before parents. A process still running 3 s later gets a **Force kill** button (SIGKILL).
- **Filter:** a `node` process counts as a dev process when its script or working folder is inside a watched folder (default `~/dev`). Its project is the nearest folder with a `package.json`.
- **Light on CPU:** everything is read with in-process libproc calls, with no `ps` or `lsof`. CPU is sampled every 2 s while the panel is open and every 5 s while it's closed; ports are read every 10 s or when a new process appears.

Requires macOS 13+. Built with Swift 5.7 / Xcode 14.2 or newer.

## Build and run

```sh
./scripts/install.sh            # build, replace /Applications/CPU Tracker.app, restart it
```

After that, start it from Spotlight ("CPU Tracker") and turn on **Launch at login** in Settings.
`./scripts/build-app.sh` only builds `build/CPU Tracker.app` without installing it.

## Development

```sh
swift test                              # unit tests (paths, command names, grouping)
swift run cpu-tracker-scan [folder…]    # print what the app would show, plus scan time
```

Layout:

- `Sources/ProcessCore`: scanning (libproc), grouping, command formatting, kill
- `Sources/CPUTracker`: SwiftUI app (MenuBarExtra panel, settings window)
- `Sources/CLibProc`: C shim that exposes `<libproc.h>` to Swift
