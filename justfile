# Monorepo: Android app (app/) is Kotlin + Jetpack Compose; desktop app (desktop/) is Flutter (Linux + Windows).
desktop_id := "gokapi-desktop"
desktop_name := "Files - Gokapi Desktop"
# `<major.minor from desktop/pubspec.yaml>.<commit count>`
desktop_version := replace_regex(read("desktop/pubspec.yaml"), '(?s).*\nversion:\s*([0-9]+\.[0-9]+).*', '$1') + "." + `git rev-list --count HEAD`
commit_count := `git rev-list --count HEAD`
# The APK's versionName, `<versionBase>.<commit count>`, matching app/build.gradle.kts.
apk_version := replace_regex(read("app/build.gradle.kts"), '(?s).*\nval versionBase = "([^"]*)".*', '$1') + "." + `git rev-list --count HEAD`
linux_bundle := "desktop/build/linux/x64/release/bundle"
linux_tarball := "desktop/build/gokapi-desktop-" + desktop_version + "-linux-x64.tar.gz"
flutter_cmd := 'if command -v flutter >/dev/null 2>&1; then flutter "$@"; else mise exec flutter -- flutter "$@"; fi'

# List available recipes
default:
    @just --list

# Build, install, and launch the debug Android app on the connected emulator/device
dev:
    ./gradlew :app:installMainAppDebug
    adb shell monkey -p com.uzukip.gokapi 1

# Full validation: Android debug APKs, lint, unit tests, plus Flutter desktop analyze and tests
check:
    ./gradlew :app:assembleMainAppDebug :app:assembleDevDebug :app:lintMainAppDebug :app:lintDevDebug :app:testMainAppDebugUnitTest :app:testDevDebugUnitTest
    cd desktop && bash -c '{{flutter_cmd}}' _ pub get && bash -c '{{flutter_cmd}}' _ analyze && bash -c '{{flutter_cmd}}' _ test

# Build the signed release APK into _apk/gokapi-android-<version>-<d.mmm-HH-MM>.apk
stage-apk:
    #!/usr/bin/env bash
    set -euo pipefail
    ./gradlew :app:assembleMainAppRelease
    mkdir -p _apk
    ver="{{apk_version}}"
    stamp="$(date +"%-d.%b-%H-%M" | tr 'A-Z' 'a-z')"
    apk="_apk/gokapi-android-${ver}-${stamp}.apk"
    cp app/build/outputs/apk/mainApp/release/app-mainApp-release.apk "$apk"
    echo "Built $apk"

# Build the signed release APK with stage-apk and upload it
build-apk: stage-apk
    #!/usr/bin/env bash
    set -euo pipefail
    apk="$(ls -t _apk/gokapi-android-*.apk | head -1)"
    ~/docker/files/bin/share "$(pwd)/$apk"

# Wait for the GitHub Actions APK build of the pushed HEAD, save it in _apk/, and share it via Gokapi.
[linux]
ci-apk:
    bash scripts/ci-apk

# Build the dev release APK into _apk/DEV-gokapi-android-<version>-dev_<dd-mmm_HH-MM>.apk and upload it
build-apk-dev:
    #!/usr/bin/env bash
    set -euo pipefail
    ./gradlew :app:assembleDevRelease
    mkdir -p _apk
    ver="{{apk_version}}"
    stamp="$(date +"%d-%b_%H-%M" | tr 'A-Z' 'a-z')"
    apk="_apk/DEV-gokapi-android-${ver}-dev_${stamp}.apk"
    cp app/build/outputs/apk/dev/release/app-dev-release.apk "$apk"
    echo "Built $apk"
    ~/docker/files/bin/share "$(pwd)/$apk"

# Run the Flutter desktop app from source on Linux.
[linux]
dev-desktop:
    cd desktop && env -u LD_LIBRARY_PATH bash -c '{{flutter_cmd}}' _ run -d linux --dart-define=APP_VERSION='{{desktop_version}}'

# Run the Flutter desktop app from source on Windows.
[windows]
dev-desktop:
    cd desktop && flutter run -d windows --dart-define=APP_VERSION={{desktop_version}}

# Build the Linux Flutter release bundle and stage a tarball in _apk/.
[linux]
build-linux:
    #!/usr/bin/env bash
    set -euo pipefail
    (cd desktop && bash -c '{{flutter_cmd}}' _ build linux --release --build-name='{{desktop_version}}' --build-number='{{commit_count}}' --dart-define=APP_VERSION='{{desktop_version}}')
    tar -czf '{{linux_tarball}}' -C '{{linux_bundle}}' .
    bash scripts/stage-artifact '{{linux_tarball}}' '{{desktop_id}}' '{{desktop_version}}' _apk

# Install the built Linux Flutter desktop app for this user (~/.local/lib/gokapi-desktop, launcher entry).
[linux]
install:
    #!/usr/bin/env bash
    set -euo pipefail
    [[ -d '{{linux_bundle}}' ]] || just build-linux
    dest="$HOME/.local/lib/{{desktop_id}}"
    rm -rf "$dest"
    mkdir -p "$dest" "$HOME/.local/bin" "$HOME/.local/share/applications" "$HOME/.local/share/icons/hicolor/256x256/apps"
    cp -a '{{linux_bundle}}/.' "$dest/"
    ln -sf "$dest/{{desktop_id}}" "$HOME/.local/bin/{{desktop_id}}"
    cp desktop/assets/gokapi-desktop.png "$HOME/.local/share/icons/hicolor/256x256/apps/{{desktop_id}}.png"
    printf '[Desktop Entry]\nType=Application\nName={{desktop_name}}\nExec=%s\nIcon={{desktop_id}}\nCategories=Utility;Network;\nStartupWMClass=com.uzukip.gokapi.desktop\n' "$HOME/.local/bin/{{desktop_id}}" > "$HOME/.local/share/applications/{{desktop_id}}.desktop"
    echo "Installed {{desktop_name}} ({{desktop_version}}) to $dest"

# Remove the installed Linux desktop app (settings stay).
[linux]
uninstall:
    rm -rf "$HOME/.local/lib/{{desktop_id}}" "$HOME/.local/bin/{{desktop_id}}" "$HOME/.local/share/applications/{{desktop_id}}.desktop" "$HOME/.local/share/icons/hicolor/256x256/apps/{{desktop_id}}.png"

# Build, stage, and install the Linux desktop app.
[linux]
update: build-linux install

# Wait for the GitHub Actions EXE build of the pushed HEAD, save it in _apk/, and share it via Gokapi.
[linux]
ci-exe:
    bash scripts/ci-exe
