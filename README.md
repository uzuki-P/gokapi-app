# Files - Gokapi

A native Kotlin and Jetpack Compose client for your private Gokapi server,
shipping as **Files - Gokapi** on Android and **Files - Gokapi Desktop** on
Linux and Windows. Both apps share the Gokapi client and Material 3 Expressive
UI components.

## Screenshots

![Desktop two-pane view with file list, previews, and details](docs/screenshots/desktop-file-details.png)

| Android file list | Android file details |
| --- | --- |
| <img src="docs/screenshots/android-file-list.png" alt="Android file list with filter chips and text previews" width="280"> | <img src="docs/screenshots/android-file-details.png" alt="Android file details with image preview and actions" width="280"> |

## Features

- **Browse, filter, and preview**: Search files, filter with wrapping
  color-coded type chips that show live counts for the current search, and see
  color-matched extension badges plus image and text previews from the server's
  thumbnail service.
- **Responsive layouts**: Android phones open full-screen file details on tap.
  From 840 dp wide, tablets and desktop windows switch to a two-pane list and
  details layout and two-column Settings. Narrow desktop windows download on
  click and offer to open the file.
- **Downloads and file actions**: Android 10+ and desktop save downloads to
  `Downloads/Gokapi` and reuse matching name-and-size copies across restarts
  (on Android, copies saved by the current install). Android 8 and 9 use the
  app cache and the system save picker. **Show in folder** saves the file first
  if needed, then reveals it in Explorer on Windows or the file manager on
  Linux, or opens `Downloads/Gokapi` on Android 10+.
- **Bulk actions**: Long-press a file on Android, or use the selection toggle on
  either platform, to enter multi-select for bulk save, copy links, and delete
  (plus bulk share on Android). Single-file actions live in each row's overflow
  menu and desktop right-click menu.
- **Uploads**: Upload via the document picker or Android share sheet (continuing
  in WorkManager after you leave the screen), or on desktop via the file picker,
  drag-and-drop, and the Windows Explorer right-click menu.
- **Drag files out**: On desktop, drag a file row (or the details preview) into
  another app or a website's upload area. Ticked rows drag together. Files not
  yet downloaded download as the drag starts (up to 32 MB in total); larger or
  encrypted files drag their links. On Android, long-press and drag the details
  preview into another app in split screen, a freeform window, or on a tablet:
  it carries the file once it's on the device, otherwise its link.
- **APK installs (Android)**: Download and install APKs directly from the app.

## Connect your device

1. Connect Tailscale.
2. Create a dedicated API key in Gokapi. Grant `VIEW` and `DOWNLOAD` for
   browsing and opening files, `UPLOAD` for uploads, and `DELETE` for deletion.
   The key's Gokapi user also needs access to files uploaded by other users.
3. Enter the private HTTPS server URL and key under **Settings -> Server** (or
   pair through **Away from Tailscale** below).
4. Tap or click **Test connection**. It checks the server version, `VIEW`, and
   `UPLOAD` access. `DOWNLOAD` and `DELETE` are checked when you use those
   actions.
5. On Android, open an APK if you plan to install apps from Gokapi. If prompted,
   allow Gokapi under Android's **Install unknown apps** settings, return to the
   app, and tap **Install**.

On Android, the first APK installation asks for system confirmation. Compatible
later updates can install silently when Gokapi owns the installation. Android
can still require confirmation for apps owned by another installer or apps with
an older target SDK. A signature mismatch opens an explanation and a separate
uninstall action (uninstalling removes that app's local data).

Credential storage is platform-specific:

- **Android**: API keys and upload passwords use AES-GCM encryption with an
  Android Keystore key. WorkManager receives encrypted upload passwords and
  loads the API key from the credential store. Credential, push registration,
  and worker files are excluded from backups and device transfers.
- **Windows**: Credentials are encrypted with Windows DPAPI.
- **Linux**: Credentials are stored in an owner-only file under the app's config
  directory.

## Away from Tailscale

The server can publish its API, and only its API, through a relay: a Cloudflare
Worker that checks a token for each device and forwards the app's API calls
through a Cloudflare Tunnel. The tunnel has no public hostname. Each device also
gets its own Gokapi key. See `~/docker/files/README.md` for the server setup.

1. On Android 0.2.34 and newer, connect both devices to Tailscale and choose
   **Pair new device** in the T3 Gokapi widget. Enter an unused device name
   and choose **Create QR code**. The code is single-use and expires in two
   minutes. Scan it in the app and confirm the device name and server.
   For desktop or older clients, run `just pair <device>` in `~/docker/files`
   in a private terminal. The CLI link and its QR code contain credentials.
   Keep both private.
2. In the app's **Settings -> Away from Tailscale**:
   - **Android**: Tap **Scan QR code** and point the camera at the code (camera
     permission is requested only then), paste the link into **Pairing link**
     and tap **Use link**, or open the pairing link directly on the phone.
   - **Desktop**: Paste the link into **Pairing link** and choose **Use link**.
3. Check the server and relay hosts, then confirm **Pair**. Pairing replaces the
   saved server URL and API key, then runs **Test connection**. On the tailnet,
   the test also checks the relay.

Requests try the tailnet URL first with a 4-second direct connection timeout.
When it does not answer, requests use the relay for the next 2 minutes, then try
the tailnet again. Share links, saved downloads, and new-file tracking keep
using the tailnet URL, so links you copy never point at the public host.
**Turn off** in Settings removes the relay; `just unpair <device>` on the server
revokes the device.

## Open shared links (Android)

Add this property to the existing, ignored `local.properties` before building:

```properties
gokapi.filesHost=files.your-private-domain
```

Use a hostname without a scheme or path. When `gokapi.filesHost` is absent (even
if `local.properties` exists), Gradle reads the `GOKAPI_FILES_HOST` environment
variable instead; the CI APK workflow sets it from the repo secret of the same
name and fails when it is missing. If neither is set, the build omits the link
intent filter.

**Settings -> Open links** opens Android's **Open by default** page and reports
whether the files host is approved. The Android manifest registers `/d`, `/h/`,
and `/pair` links. File links (`/d?id=...` and `/h/...`) must match the HTTPS
host and port configured in the app; links for a different server are rejected.

## Desktop app (Linux and Windows)

The desktop client lives in `desktop/` and runs as **Files - Gokapi Desktop**.

- **System tray**: Closing the window hides it to the tray when a tray icon is
  available (StatusNotifierItem over D-Bus on Linux, AWT SystemTray on Windows)
  and the tray setting is enabled. After three seconds the app releases the
  file browser window. Transfers and notifications continue. Unsaved settings
  and pending upload forms stay loaded to preserve drafts. Use **Quit** to exit.
- **Returning from Flutter**. The desktop app reads newer Flutter settings and
  credentials from the same config folder, including Windows DPAPI credentials.
  Saving changes writes Kotlin properties files. The Flutter files stay intact.
  On Windows, quit Flutter from the tray and uninstall the 0.3 release in
  Settings > Apps > Installed apps before running the new installer. The two
  installers use different identities and can leave both clients running.
- **Single instance**: Launching a second copy brings up the running window
  instead of starting another instance.
- **Upload from Explorer (Windows)**: The installed app adds **Upload to
  Gokapi** to Explorer's classic right-click menu for files (under **Show more
  options** on Windows 11). Select up to 15 files, right-click, and choose it:
  the app opens, or comes back from the tray, with the files queued in one
  upload dialog. **Settings -> Desktop -> Show in Explorer's right-click menu**
  turns it off. The uninstaller does not remove the registry entry, so turn it
  off before uninstalling.

## Notifications

The private ntfy companion is in `~/dotconfig/_home/docker/ntfy`. Its README
explains installation, read and write accounts, and device endpoints. The Gokapi
upload helper publishes to each registered endpoint after a successful upload. A
notification failure does not fail the upload.

- **Android**: Install ntfy on the phone, configure its private server and
  android account, and select **Instant** under Gokapi's **Notifications**
  settings. Copy the device endpoint into
  `~/docker/files/secrets/ntfy-endpoints` (one endpoint per line, mode `0600`).
  Android asks for notification permission when you turn notifications on.
  **Every 15 min** uses polling without a distributor. The first poll records
  existing files without notifying about the whole list.
- **Desktop**: Notifies while the app runs, including from the tray.
  **Settings -> New file notifications** offers **Every 5 min** (the default) or
  **Instant**. **Instant** subscribes to an ntfy topic with the android account
  (`android:<password>`) or an access token, with a 15-minute polling fallback.
  Use the regular topic set as `NTFY_URL` in the files service's `.env`, such as
  `https://<ntfy host>/gokapi-uploads`, or add a desktop topic URL such as
  `https://<ntfy host>/up<random>` to `ntfy-endpoints`. The first check records
  a baseline, and the app's own uploads are marked seen.

## Build, install, and validate

`mainApp` uses `com.uzukip.gokapi`. The `dev` flavor uses
`com.uzukip.gokapi.dev` and installs alongside it with separate Android data.

Both platforms derive their version from `<versionBase>.<commit count>`
(`versionBase` in [app/build.gradle.kts](app/build.gradle.kts) and
[desktop/build.gradle.kts](desktop/build.gradle.kts)). Android uses the commit
count as `versionCode` and appends `-dev` to the `dev` flavor's `versionName`.
Commit before building a release so the new build gets a new version.

### Common commands

```bash
just dev            # Build, install, and launch mainApp debug on Android
just check          # Assemble, lint, and unit-test both Android flavors + desktop tests
just dev-desktop    # Run the desktop app from source (Linux or Windows)
just desktop-mock   # Run the desktop app against a fake server with sample files (Linux)
```

### Desktop packaging

Desktop recipes pass `-PdesktopOnly=true`, so building desktop targets does not
require an Android SDK.

```bash
# Linux (AppImage)
just build-appimage # Build and stage AppImage in _apk/
just install        # Build and install to ~/apps with a desktop launcher entry
just update         # Build, stage in _apk/, and install/update ~/apps
just uninstall      # Remove AppImage, launcher entry, and icon (keeps settings)

# Windows (EXE installer, run in PowerShell)
just build-exe      # Build and stage EXE installer in _apk/
just update-exe     # Build, stage, and update the installed app in place
```

### Release APKs and CI builds

Release recipes `just build-apk` and `just build-apk-dev` stage APKs in `_apk/`
and upload them through the files helper. Set `keystore.properties` for release
signing; without it, local release builds use debug signing.

GitHub Actions builds the signed release APK (`.github/workflows/android-apk.yml`)
and the Windows EXE installer (`.github/workflows/windows-exe.yml`) on pushes to
`main` that touch non-doc files, as well as on manual workflow dispatch. On
Linux, fetch and share the CI artifact for the pushed `HEAD` with:

```bash
just ci-apk
just ci-exe
```

### Android instrumented tests and release startup check

Run the instrumented tests on an emulator or device with:

```bash
./gradlew :app:connectedDevDebugAndroidTest
```

The tests use a private in-process HTTPS fixture server with a test-only client
trust configuration. They exercise Compose file actions, links, real Keystore
storage, MediaStore, WorkManager uploads, signature mismatches, and a real first
install followed by a silent update. APK fixtures are generated under `build/`
and use `com.uzukip.gokapi.installfixture`. No real server credentials are
needed.

Before publishing a release, build both release APKs and verify cold startup
(including WorkManager database initialization). The script installs an update
and preserves the device's app data:

```bash
./gradlew :app:assembleMainAppRelease :app:assembleDevRelease
python3 scripts/check-release-startup.py --serial emulator-5554
python3 scripts/check-release-startup.py --serial emulator-5554 --flavor dev
```

The roadmap and architecture notes are in [plan.md](plan.md).

## License

MIT, see [LICENSE](LICENSE). Bundled fonts and third-party notices are listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
