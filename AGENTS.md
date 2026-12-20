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

`desktop/` is a Compose Multiplatform desktop app for Linux and Windows. It
compiles the Gokapi client and most Compose components straight from
`app/src/main/java` (the `sharedSources` list in `desktop/build.gradle.kts`),
so keep those files free of Android APIs. When a shared file stops compiling
on desktop, drop it from the list and keep a desktop copy, as `Choices.kt`
does for a material3 API rename. Desktop-only code lives under
`desktop/src/main/kotlin/com/uzukip/gokapi/desktop/`.

The desktop app can keep running in the system tray: closing the window hides it
when a tray icon is showing and the close-to-tray setting is enabled, and Quit
in the tray menu exits. The tray is a StatusNotifierItem over D-Bus on Linux
(`platform/LinuxSniTray.kt`) and AWT `SystemTray` on Windows. A second launch
shows the running app's window instead of starting another
(`platform/SingleInstance.kt`).

On Windows, the installed app adds Upload to Gokapi to Explorer's classic
right-click menu for files (`platform/ExplorerMenu.kt`): a static verb under
`HKCU\Software\Classes\*\shell\GokapiUpload` that runs the jpackage
launcher (`jpackage.app-path`) with the file. Explorer starts one launch per
selected file (15 at most); each hands its path to the running app over the
single-instance socket, and the paths join one upload dialog. The Settings
toggle removes the key; the installer can't, so turn it off before uninstalling.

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
- `just check`: assemble, lint, and unit-test both flavors, plus the desktop
  tests; must pass before finishing a change
- `just build-apk` / `just build-apk-dev`: release APK into `_apk/`, uploaded
  through `~/docker/files/bin/share`
- `just ci-apk` / `just ci-exe`: fetch the GitHub Actions release APK or Windows
  EXE artifact for the pushed `HEAD`, save it in `_apk/`, and share it via Gokapi
- `just dev-desktop`: run the desktop app from source
- `just desktop-mock`: run the desktop app against a fake server with sample
  files and throwaway settings, for checking layouts
- `just update`: build the AppImage, stage it in `_apk/`, and install it to
  `~/apps/gokapi-desktop.AppImage` with a launcher entry (`just uninstall`
  removes it)
- `just update-exe` (Windows): build the EXE installer, stage it, and swap the
  installed app's files in place, or run the installer on first install.
  Desktop recipes pass `-PdesktopOnly=true`, so Windows needs no Android SDK

## Emulator

The headless AVD `Spendr_Headless_API_36` works for this app too; see
spendr-kt's AGENTS.md for boot, install, and screenshot commands. Screenshots
are 788x2000; scale tap coordinates by about 1.2 for the 945x2400 display.

## Conventions

- Do not commit the real tailnet domain. It belongs in `local.properties`
  (git-ignored) or in the app's runtime settings.
- Versioning: both apps are `<versionBase>.<commit count>` (`versionBase` in
  `app/build.gradle.kts` and `desktop/build.gradle.kts`), so every commit raises
  the version; the APK's `versionCode` is the commit count. Commit before
  building a release, or the build reuses the last commit's version. Bump
  `versionBase` by hand for a minor or major release.
