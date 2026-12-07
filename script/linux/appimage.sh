#!/bin/bash
# Pack the built application folder into a single AppImage file.
# Usage: appimage.sh <application folder> <output file> [cache folder]
# Runs in the build container. An AppImage is the type 2 runtime followed by a
# SquashFS image of the application: the runtime is a pinned download and the
# image is made here, so no other tool is needed.
set -euo pipefail
app="$1"
output="$2"
scripts="$(dirname "$(readlink -f "$0")")"
version=20251108
case "$(uname -m)" in
    x86_64)  arch=x86_64;  sha=2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d ;;
    aarch64) arch=aarch64; sha=00cbdfcf917cc6c0ff6d3347d59e0ca1f7f45a6df1a428a0d6d8a78664d87444 ;;
    *) echo "No AppImage runtime for $(uname -m)." >&2; exit 1 ;;
esac

cache="${3:-/src/build/linux}/appimage"
mkdir -p "$cache"
runtime="$cache/runtime-$arch-$version"
if [[ ! -f "$runtime" ]]; then
    curl --fail --location --retry 2 --output "$runtime.partial" \
        "https://github.com/AppImage/type2-runtime/releases/download/$version/runtime-$arch"
    mv "$runtime.partial" "$runtime"
fi
echo "$sha  $runtime" | sha256sum -c - >/dev/null

appdir="$cache/AppDir"
rm -rf "$appdir"
mkdir -p "$appdir/usr/lib"
cp -a "$app" "$appdir/usr/lib/"
icon="$scripts/../../AndroidCamera/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png"
cp "$icon" "$appdir/android-camera.png"
cp "$icon" "$appdir/.DirIcon"
cat > "$appdir/android-camera.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=AndroidCamera
Comment=Use Android phones as V4L2 webcams (OBS)
Exec=Android-Camera
Icon=android-camera
Categories=AudioVideo;Video;
Terminal=false
EOF
cat > "$appdir/AppRun" <<'EOF'
#!/bin/sh
here="$(dirname "$(readlink -f "$0")")"
exec "$here/usr/lib/Android-Camera/Android-Camera" "$@"
EOF
chmod +x "$appdir/AppRun"

# squashfs-tools 4.3 (Debian 10, CentOS 7) has neither -quiet nor zstd support,
# and the AppImage runtime reads only zlib and zstd, so fall back to gzip.
help="$(mksquashfs -help 2>&1 || true)"
options=(-root-owned -noappend)
[[ "$help" == *-quiet* ]] && options+=(-quiet)
if [[ "$help" == *zstd* ]]; then
    options+=(-comp zstd -Xcompression-level 19)
else
    options+=(-comp gzip)
fi
mksquashfs "$appdir" "$cache/image.squashfs" "${options[@]}"
cat "$runtime" "$cache/image.squashfs" > "$output"
chmod +x "$output"
