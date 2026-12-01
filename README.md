# Wharf

Wharf is a native macOS Docker workbench. The left side shows the containers on
your local Docker Engine — names, images, states, ports and recent logs. The
right side is an LLM chat pane that can inspect and operate the same engine
through agent tools, so you can ask questions — or say "restart the web
container" — instead of clicking around.

Wharf was extracted from [Folio](https://github.com/CofficLab/Folio), which in
turn was extracted from [Lode](https://github.com/CofficLab/Lode) and
[Lumi](https://github.com/CofficLab/Lumi), and keeps the Kernel / Provider /
Plugin architecture: the kernel owns lifecycle and dependency wiring, providers
expose host capabilities, and plugins implement features. Like its sibling apps,
Wharf keeps no Factory package of its own — `WharfApp/WharfHostManifest.swift`
declares the host differences and the shared `LumiFactory` engine interprets
them.

[![Swift](https://img.shields.io/badge/Swift-6.0+-orange.svg)](https://swift.org)
[![macOS](https://img.shields.io/badge/macOS-14.0+-blue.svg)](https://developer.apple.com/macos/)
[![License](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

## Features

- **Container list** — every container on the local engine, running or stopped,
  with state indicator, image, ports and status in the Rail sidebar.
- **Container detail** — short ID, image, created time, port mappings and the
  most recent 400 log lines in the main content area.
- **Read tools** — `docker_list_containers`, `docker_container_logs` and
  `docker_engine_info`, all `.safe` and run in parallel.
- **Write tools** — `docker_start_container` (`.medium`), plus
  `docker_stop_container`, `docker_restart_container` and
  `docker_remove_container` (`.high`, explicit approval required). Writes run
  serially, and the tool reports the container's state after the action.
- **Engine discovery** — connects over the Docker Engine API on a unix socket,
  trying `DOCKER_HOST`, `/var/run/docker.sock`, OrbStack, Docker Desktop and
  Colima default paths in order.
- **Themes** — the shared LumiUI theme system and theme packs.

## Architecture

| Path | Description |
|------|-------------|
| `WharfApp/` | SwiftUI app entry point, host manifest and app-domain provider assembly |
| `Packages/PluginDockerManager/` | The Docker plugin: engine client, models, workspace views, agent tools |
| `Packages/PluginRootView/` | Workbench root view (Rail + content + chat trailing pane) |
| `Packages/Provider*` / `Packages/Plugin*` / `Packages/Kit*` | Minimal dependency closure carried over from Folio |

Shared capabilities (LumiFactory, LumiKernel, LumiProviders, LumiUI and others)
are consumed as remote Swift packages and are not copied into this repository.

## Build

Requirements:

- macOS 14 or later
- Xcode 27.0 or later
- A running Docker Engine (OrbStack, Docker Desktop, Colima or a custom
  `DOCKER_HOST` unix socket)

```sh
xcodebuild -project Wharf.xcodeproj -scheme Wharf -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build
```

Or open `Wharf.xcodeproj` in Xcode and run the **Wharf** scheme (⌘R).

Tests:

```sh
xcodebuild -project Wharf.xcodeproj -scheme Wharf -destination 'platform=macOS,arch=arm64' \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES test
```
