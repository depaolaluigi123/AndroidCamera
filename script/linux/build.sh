#!/bin/bash
# Build the standalone Linux applications (run from the root of the project).
# By default all variants are built:
#   standard:     Debian 11, works on glibc 2.30 or newer;
#   old_distros:  Debian 10, works on glibc 2.28 or newer;
#   manylinux2014: CentOS 7, works on glibc 2.17 or newer (maximum compatibility).
# Pass "standard", "old_distros" or "manylinux2014" to build only one of them.
set -euo pipefail
standard_image="python:3.11-bullseye@sha256:df0bd610af061603b29d63eb82027b64d5a3f15506e39270422b10b2a55079fc"
old_distros_image="python:3.11-buster@sha256:3a19b4d6ce4402d11bb19aa11416e4a262a60a57707a5cda5787a81285df2666"
manylinux2014_image="quay.io/pypa/manylinux2014_x86_64@sha256:e5a06e1a1f3c9a10a9521f5885fda1261e061d41110b74290c35696c1bb83820"

if ! command -v docker >/dev/null; then
    echo "Install Docker to build the Linux application." >&2
    exit 1
fi

# The version comes from the environment (CI), then from the Git tags.
version="${APP_VERSION:-$(git describe --tags --always 2>/dev/null || echo unknown)}"

build_profile() {
    local profile="$1" image="$2" container=container.sh
    [[ "$profile" == manylinux2014 ]] && container=container-manylinux.sh
    echo "Building the $profile Linux application..."
    docker run --rm \
        -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
        -e APP_VERSION="$version" -e BUILD_PROFILE="$profile" \
        -v "$PWD:/src" -w /src "$image" bash "script/linux/$container"
}

case "${1:-all}" in
    all)
        build_profile standard "$standard_image"
        build_profile old_distros "$old_distros_image"
        build_profile manylinux2014 "$manylinux2014_image"
        ;;
    standard)
        build_profile standard "$standard_image"
        ;;
    old_distros)
        build_profile old_distros "$old_distros_image"
        ;;
    manylinux2014)
        build_profile manylinux2014 "$manylinux2014_image"
        ;;
    *)
        echo "Usage: $0 [standard|old_distros|manylinux2014]" >&2
        exit 2
        ;;
esac
