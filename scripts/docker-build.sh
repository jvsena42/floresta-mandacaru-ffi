#!/usr/bin/env bash
# Build the Android libraries in the pinned image. Same command locally and in CI.
#
#   scripts/docker-build.sh                 build everything into dist/
#   scripts/docker-build.sh cargo tree ...  run any command in the image
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# Tag the image by the inputs that define it, so a change rebuilds it.
IMAGE_TAG="$(cat docker/Dockerfile rust-toolchain.toml | sha256sum | cut -c1-16)"
IMAGE="floresta-mandacaru-ffi-build:${IMAGE_TAG}"
if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    docker build -t "$IMAGE" -f docker/Dockerfile .
fi

# Untracked files count: they can change the build too. Build outputs are ignored.
if [ -z "$(git status --porcelain)" ]; then dirty=false; else dirty=true; fi

if [ "$#" -eq 0 ]; then
    set -- scripts/build-android.sh
fi

tty_flag=()
[ -t 0 ] && tty_flag=(-t)

# Registry and git checkouts are cached in named volumes; they hold sources
# only, so they don't affect the output.
exec docker run --rm -i "${tty_flag[@]}" \
    -v "${ROOT}:/build" \
    -v floresta-ffi-cargo-registry:/opt/cargo/registry \
    -v floresta-ffi-cargo-git:/opt/cargo/git \
    -e SOURCE_DATE_EPOCH="$(git log -1 --format=%ct)" \
    -e FFI_COMMIT="$(git rev-parse HEAD)" \
    -e FFI_DIRTY="$dirty" \
    -e HOST_UID="$(id -u)" \
    -e HOST_GID="$(id -g)" \
    "$IMAGE" sh -c '"$@"; status=$?; chown -R "$HOST_UID:$HOST_GID" /build/Cargo.lock /build/target /build/dist 2>/dev/null; exit $status' sh "$@"
