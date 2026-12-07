#!/bin/bash
# Build everything that a release publishes (run it from anywhere):
#   - the OS-neutral Python package dist/Android-Camera-python.zip
#     (run the Linux GUI from source);
#   - the Android APK in dist/apk/: a single universal APK carrying the native
#     code for every ABI (armeabi-v7a, arm64-v8a, x86, x86_64), so it installs
#     on any device, signed with the local debug key;
#   - the standalone Linux GUI in dist/linux-<profile>/ for the standard,
#     old_distros and manylinux2014 profiles, each as tar.gz and AppImage.
# The applications are only created, never started.
# It needs Java 17 and the Android SDK (APKs) and Docker (Linux builds).
set -euo pipefail

cd "$(dirname "$0")/.."
if [[ $# -ne 0 ]]; then
    echo "Usage: $0" >&2
    exit 2
fi

export PYTHON="${PYTHON:-python3}"
read -ra python <<< "$PYTHON"

# Check the tools first, so a missing one does not waste a long build.
if ! command -v java >/dev/null; then
    echo "Install a JDK (17 or newer) to build the Android APK." >&2
    exit 1
fi
if ! command -v unzip >/dev/null; then
    echo "Install unzip to check the Android APK contents." >&2
    exit 1
fi
if [[ -z "${ANDROID_HOME:-}" && -z "${ANDROID_SDK_ROOT:-}" \
        && ! -f AndroidCamera/local.properties ]]; then
    echo "Install the Android SDK and set ANDROID_HOME (or sdk.dir in" \
         "AndroidCamera/local.properties) to build the Android APK." >&2
    exit 1
fi
if ! command -v docker >/dev/null; then
    echo "Install Docker to build the Linux application." >&2
    exit 1
fi

# OS-neutral package to run from source with Python and a venv. Created first,
# so it exists even if a later build fails.
"${python[@]}" script/python/package.py

# Android APK: a single universal APK.
echo "Building the Android APK..."
apk_out=AndroidCamera/app/build/outputs/apk/debug
rm -f "$apk_out"/app-*-debug.apk
(cd AndroidCamera && ./gradlew assembleDebug)
apk="$apk_out/app-debug.apk"
if [[ ! -f "$apk" ]]; then
    echo "Expected $apk, not found" >&2
    exit 1
fi
# It must stay universal: it has to carry the native code of all four ABIs,
# otherwise it would install only on a subset of devices.
unzip -Z1 "$apk" > "$apk_out/apk-entries.txt"
for abi in armeabi-v7a arm64-v8a x86 x86_64; do
    if ! grep -q "^lib/$abi/" "$apk_out/apk-entries.txt"; then
        echo "$apk has no lib/$abi/ entries: it is not a universal APK" >&2
        exit 1
    fi
done
rm -f "$apk_out/apk-entries.txt"
rm -rf dist/apk
mkdir -p dist/apk
cp "$apk" dist/apk/Android-Camera.apk
echo "dist/apk/Android-Camera.apk"

# Standalone Linux GUI: all the profiles.
bash script/linux/build.sh
