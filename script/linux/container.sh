#!/bin/bash
# Runs inside the build container started by build.sh; the project is at /src.
# BUILD_PROFILE selects the variant: "standard" or "old_distros".
set -euo pipefail
name=Android-Camera
profile="${BUILD_PROFILE:-standard}"
case "$profile" in
    standard)    suffix="" ;;
    old_distros) suffix="-old_distros" ;;
    *) echo "Unknown BUILD_PROFILE: $profile." >&2; exit 2 ;;
esac
scripts=/src/script/linux
work="/src/build/linux-$profile"
out_dir="/src/dist/linux-$profile"
mkdir -p "$work" "$out_dir"
# The container runs as root: give the results back to the user.
trap 'chown -R "$HOST_UID:$HOST_GID" /src/build /src/dist' EXIT

# Debian 11 (and Debian 10 for the old_distros build) has reached its end of life:
# its packages now live in the archive.
rm -f /etc/apt/sources.list.d/*
. /etc/os-release
if [[ "${VERSION_CODENAME:-}" == buster ]]; then
    cat > /etc/apt/sources.list <<'EOT'
deb http://archive.debian.org/debian buster main
deb http://archive.debian.org/debian-security buster/updates main
EOT
else
    cat > /etc/apt/sources.list <<'EOT'
deb http://archive.debian.org/debian bullseye main
deb http://archive.debian.org/debian-security bullseye-security main
EOT
fi
apt-get update -qq -o Acquire::Check-Valid-Until=false
apt-get install -y -qq --no-install-recommends patchelf squashfs-tools >/dev/null
# The USB driver is built here (against this system's glibc) and bundled.
gcc -O2 -Wall -Wextra -std=c11 -IAndroidCameraUsbDriver/include \
    -o "$work/acus_driver" AndroidCameraUsbDriver/src/acus_driver.c
python -m venv /opt/venv
/opt/venv/bin/pip install -q --disable-pip-version-check --only-binary=:all: \
    --require-hashes -r "$scripts/requirements.txt"
/opt/venv/bin/pyinstaller --noconfirm --clean --log-level WARN \
    --distpath "$work/dist" --workpath "$work/work" /src/script/linux.spec

app="$work/dist/$name"
# Bundled libraries must find their dependencies in the bundle, not in the
# build system's folders.
find "$app/_internal" -name '*.so*' -type f | while read -r lib; do
    if patchelf --print-rpath "$lib" 2>/dev/null | grep -q '^/'; then
        patchelf --set-rpath '$ORIGIN' "$lib"
    fi
done
cp "$scripts/launcher.sh" "$app/$name"
chmod 755 "$app/$name"
cp /src/.env "$app/.env"
cp "$scripts/README.txt" "$app"
echo "${APP_VERSION:-unknown}" > "$app/VERSION"
arch="$(uname -m)"
# Each variant gets its own folder, containing only the archive and the
# AppImage: the unpacked application stays in build/.
rm -rf "$out_dir"
mkdir -p "$out_dir"
tar -czf "$out_dir/$name-linux-$arch$suffix.tar.gz" -C "$work/dist" "$name"
bash "$scripts/appimage.sh" "$app" "$out_dir/$name-linux-$arch$suffix.AppImage" "$work"
echo "dist/linux-$profile/$name-linux-$arch$suffix.tar.gz"
echo "dist/linux-$profile/$name-linux-$arch$suffix.AppImage"
