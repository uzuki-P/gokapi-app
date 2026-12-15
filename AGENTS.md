# AGENTS.md

Guidance for AI agents (and humans) working in this repository.

## What this project is

gokapi-android is a native Android client (**Files - Gokapi**, Kotlin + Jetpack
Compose, Material 3 Expressive) and desktop client (**Files - Gokapi Desktop**)
for the private Gokapi service in `~/dotconfig/_home/docker/files`. `plan.md`
holds the roadmap and the Gokapi API facts the app depends on.

The project shell, theme, components, and settings screen are copied from
`~/projects/_sandbox/spendr-kt`. When a shared piece needs a fix, check
whether spendr-kt has the same bug.

`desktop/` is a **Flutter** desktop app (`gokapi_desktop`, Material 3) for Linux
and Windows (no JVM required). Its Gokapi API client, pairing/relay logic,
preview cache, settings/credentials persistence, and background new-file
notifier live under `desktop/lib/data/`, with UI under `desktop/lib/ui/` and
state under `desktop/lib/state/`.

On Windows (`desktop/windows/runner/flutter_window.cpp` and `main.cpp`), closing
the window defaults to `hide-trim`: it hides to the native Win32 system tray
(`Shell_NotifyIconW`) and calls `SetProcessWorkingSetSize(-1, -1)` so the app
stays at ~0.2 MB Private Working Set in Task Manager while keeping the Dart
5-min/ntfy background notifier running and restoring the window instantly.
(`--tray-mode=hide` and `--tray-mode=child` are also supported.) On Linux
(`desktop/linux/runner/my_application.cc`), `libayatana-appindicator3` provides
the StatusNotifierItem tray (`--tray-mode=hide` default; `destroy` and `child`
optional).

Windows EXE installers are built on GitHub Actions (`.github/workflows/windows-exe.yml`)
using Flutter + Inno Setup (`desktop/windows/installer.iss`) and fetched locally
by `ci-fetch` / `just ci-exe`.

New-file notifications (`notify/`) run while the desktop app runs, tray
included. Every 5 min polls the file list. Instant also subscribes to an ntfy
topic's JSON stream and checks on each message, with 15-minute polling as a
fallback. `SeenFiles` keeps the announced IDs; the first check only records a
baseline, and the app's own uploads are marked seen.

From 840dp wide (`TwoPaneMinWidth`), tablets and desktop windows show the file
list beside a details pane (`ui/components/FileDetails.kt`, shared by both
apps). Settings switch to two columns at the same width. Narrower Android
screens keep the phone layout (tapping opens full-screen details), while narrow
desktop windows download on click and offer to open the file.
`AppFlowsTest.tabletTapShowsDetailsThenDownloads` forces a 1280x800dp tablet on
any emulator.

File thumbnails and previews come from the server's thumbnail service
(`~/docker/files/thumbs`, design in `~/docker/files/docs/thumbnails.md`):
`GET /api/thumbnail/{id}?size=s|l` with the app's API key, at the server host
with `-thumbs` added to its first label (`thumbsUrl` in
`data/server/Previews.kt`). It answers a WebP image, the first lines of a text
file, or 204 for none. Off the tailnet the same path goes through the relay
Worker, which sends it to the service on a second VPC binding. `PreviewStore`
caches answers on disk by file ID, and `ui/components/FilePreviews.kt` draws
them in both apps through `LocalPreviewSource`. File types also come from the
extension, since uploads often arrive as `application/octet-stream`.

Tapping or clicking a file shows its details: in the pane on wide layouts,
full screen on Android phones. The details' Download saves the file to
Downloads/Gokapi, then asks whether to open it (Install on an APK downloads,
then shows the install sheet). Downloading a file again reuses the copy
already in Downloads/Gokapi when its name and size match, across restarts
too; on Android that only covers copies this install saved. Narrow desktop windows have no pane, so a click there still
downloads right away.

Show in folder (details actions, the desktop right-click menu, the Android
actions sheet) saves the file to Downloads/Gokapi when no copy is there yet,
then reveals it: selected in Explorer on Windows, through the FileManager1
D-Bus service on Linux (opening the folder when that fails), and as the
Downloads/Gokapi folder in the Files app on Android 10 and up.

Files drag out of both apps into other apps and websites. On desktop, rows and
the details preview are drag sources (`dragTransferable` in `FilesModel`): local
copies go as a file list (text/uri-list on Linux, CF_HDROP on Windows), files
not yet local download into the cache as the drag starts and the drop waits on
the UI thread, so those downloads run on `Dispatchers.IO`. Over 32 MB in total,
or encrypted, the drag carries links. `FilesModel.draggingOut` keeps the
window's own upload drop target from taking them. Three Compose desktop traps
here: pass `drawDragDecoration` (the default overload caches the row's drawing
and freezes its ripple and selection), keep rows inside `WithDragSlop` (the
stock mouse slop is 0.125 dp, so any click wobble starts a system drag), and
let `platform/DragPress.kt` send the button release Swing's drag export
swallows. On Android only the details
preview drags (rows already use long-press for selection); it grants a
FileProvider or MediaStore URI when the file is on the device, else the link.

When the tailnet is unreachable, requests fall back to an optional relay: a
Cloudflare Worker in `~/docker/files/relay/` that checks the device's
`X-Relay-Id`/`X-Relay-Secret`, only allows the app's `/api/...` routes, and
forwards through a Workers VPC binding to a tunnel with no public hostname
(`RelayRoute` in `data/server/ServerCredentials.kt`, routing in `GokapiClient`).
The Worker marks its own refusals with an `X-Relay-Error` header.
The server's `just pair <device>` prints a `https://<files host>/pair#<payload>`
link that `data/server/Pairing.kt` parses; the files web UI's Devices page
(`~/projects/_sandbox/gokapi-admin`) shows the same link as a QR code, which
Android scans with CameraX and zxing-cpp (`ui/settings/PairingScanner.kt`, no
Google Play services). The secrets stay in the fragment.
`serverUrl` stays the server's identity whichever route answers. Keep the
Worker's path allowlist (`~/docker/files/relay/src/worker.js`) in step with any
new endpoint `GokapiClient` calls.

The main app uses `com.uzukip.gokapi`. The dev flavor uses
`com.uzukip.gokapi.dev`, has its own Android data, and installs side by side.

## Commands

Use the justfile recipes:

- `just dev`: install and launch the mainApp debug build
- `just check`: assemble, lint, and unit-test both Android flavors, plus
  Flutter desktop `analyze` and `test`; must pass before finishing a change
- `just build-apk` / `just build-apk-dev`: release APK into `_apk/`, uploaded
  through `~/docker/files/bin/share`
- `just ci-apk` / `just ci-exe`: fetch the GitHub Actions release APK or Windows
  EXE artifact for the pushed `HEAD`, save it in `_apk/`, and share it via Gokapi
- `just dev-desktop`: run the Flutter desktop app from source (Linux or Windows)
- `just build-linux`: build the Linux Flutter release bundle and stage a tarball
  in `_apk/`
- `just update`: build, stage, and install the Linux Flutter desktop app into
  `~/.local/lib/gokapi-desktop` with a launcher entry (`just uninstall` removes it)

## Emulator

The headless AVD `Spendr_Headless_API_36` works for this app too; see
spendr-kt's AGENTS.md for boot, install, and screenshot commands. Screenshots
are 788x2000; scale tap coordinates by about 1.2 for the 945x2400 display.

## Conventions

- Do not commit the real tailnet domain. It belongs in `local.properties`
  (git-ignored) or in the app's runtime settings.
- Versioning: both apps are `<versionBase>.<commit count>` (`versionBase` in
  `app/build.gradle.kts` and `<major.minor>` in `desktop/pubspec.yaml`), so
  every commit raises the version; the APK's `versionCode` is the commit count.
  Commit before building a release, or the build reuses the last commit's
  version. Bump the base version by hand for a minor or major release.
