#!/bin/bash
# Runs inside the manylinux2014 (CentOS 7) build container started by
# build.sh; the project is at /src. The produced bundle needs only glibc 2.17.
set -euo pipefail
name=Android-Camera
profile=manylinux2014
suffix=-manylinux2014
scripts=/src/script/linux
work="/src/build/linux-$profile"
out_dir="/src/dist/linux-$profile"
mkdir -p "$work" "$out_dir"
# The container runs as root: give the results back to the user.
trap 'chown -R "$HOST_UID:$HOST_GID" /src/build /src/dist' EXIT

# Extra packages not part of the manylinux image. EPEL is already configured
# and provides squashfs-tools; the rest are the headers needed to build a
# shared CPython. The image points CentOS 7 at vault.centos.org, which now
# answers 403 for some metadata, so use a working copy of the same release.
centos_vault=https://mirror.rackspace.com/centos-vault/7.9.2009
yum -y -q --disablerepo=centos-sclo-rh \
    --setopt=base.baseurl="$centos_vault/os/x86_64/" \
    --setopt=updates.baseurl="$centos_vault/updates/x86_64/" \
    --setopt=extras.baseurl="$centos_vault/extras/x86_64/" \
    --setopt=centosplus.baseurl="$centos_vault/centosplus/x86_64/" \
    install squashfs-tools \
    libffi-devel bzip2-devel xz-devel readline-devel ncurses-devel gdbm-devel \
    perl-core >/dev/null

# PyInstaller needs a shared libpython, but the manylinux image ships a static
# CPython. Rebuild the same version (3.11.18) with --enable-shared, reusing the
# Tcl/Tk 8.6 that the image provides. The image's OpenSSL has no headers, so
# build the same OpenSSL version (3.5.10) first. Both prefixes are kept in the
# (host-mounted) build folder so later builds skip these steps.
osslver=3.5.10
osslsha=809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03
ossldir="$work/openssl"
osslprefix="$ossldir/prefix"
if [[ ! -f "$osslprefix/.installed" ]]; then
    mkdir -p "$ossldir"
    archive="$ossldir/openssl-$osslver.tar.gz"
    if [[ ! -f "$archive" ]]; then
        curl --fail --location --retry 2 --output "$archive.partial" \
            "https://github.com/openssl/openssl/releases/download/openssl-$osslver/openssl-$osslver.tar.gz"
        mv "$archive.partial" "$archive"
    fi
    echo "$osslsha  $archive" | sha256sum -c -
    rm -rf "$ossldir/openssl-$osslver" "$osslprefix"
    tar xzf "$archive" -C "$ossldir"
    (
        cd "$ossldir/openssl-$osslver"
        ./Configure --prefix="$osslprefix" --openssldir="$osslprefix" \
            --libdir=lib no-afalgeng no-tests shared
        make -j"$(nproc)"
        make install_sw
    )
    touch "$osslprefix/.installed"
fi

pyver=3.11.18
pysha=9120e0a653868f6e3698d36cdd99e5a58903ec9469e448f21d98f7b16d8fa290
pydir="$work/python"
pyprefix="$pydir/prefix"
marker="$pyprefix/.installed-$pyver-$osslver"
if [[ ! -f "$marker" ]]; then
    mkdir -p "$pydir"
    archive="$pydir/Python-$pyver.tar.xz"
    if [[ ! -f "$archive" ]]; then
        curl --fail --location --retry 2 --output "$archive.partial" \
            "https://www.python.org/ftp/python/$pyver/Python-$pyver.tar.xz"
        mv "$archive.partial" "$archive"
    fi
    echo "$pysha  $archive" | sha256sum -c -
    rm -rf "$pydir/Python-$pyver" "$pyprefix"
    tar xf "$archive" -C "$pydir"
    (
        cd "$pydir/Python-$pyver"
        ./configure --prefix="$pyprefix" --enable-shared --with-ensurepip=install \
            --with-openssl="$osslprefix" --with-openssl-rpath=auto \
            PKG_CONFIG_PATH=/usr/local/lib/pkgconfig \
            TCLTK_LIBS="-L/usr/local/lib -ltk8.6 -ltcl8.6" \
            TCLTK_CFLAGS="-I/usr/local/include"
        make -j"$(nproc)"
        make install
    )
    touch "$marker"
fi
export LD_LIBRARY_PATH="$pyprefix/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
python="$pyprefix/bin/python${pyver%.*}"

# The USB driver is built here (against this system's glibc) and bundled.
gcc -O2 -Wall -Wextra -std=c11 -IAndroidCameraUsbDriver/include \
    -o "$work/acus_driver" AndroidCameraUsbDriver/src/acus_driver.c
rm -rf /opt/venv
"$python" -m venv /opt/venv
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
rm -rf "$out_dir"
mkdir -p "$out_dir"
tar -czf "$out_dir/$name-linux-$arch$suffix.tar.gz" -C "$work/dist" "$name"
bash "$scripts/appimage.sh" "$app" "$out_dir/$name-linux-$arch$suffix.AppImage" "$work"
echo "dist/linux-$profile/$name-linux-$arch$suffix.tar.gz"
echo "dist/linux-$profile/$name-linux-$arch$suffix.AppImage"
