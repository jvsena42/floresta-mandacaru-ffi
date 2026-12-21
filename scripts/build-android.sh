#!/usr/bin/env bash
# Build libflorestad_ffi.so for Android and the Kotlin bindings.
#
# Runs INSIDE the pinned build image (docker/Dockerfile). Use
# scripts/docker-build.sh to call it; on a host, paths and tool versions differ
# and the output is not reproducible.
#
# Output (dist/):
#   jniLibs/<abi>/libflorestad_ffi.so        stripped library, what apps ship
#   symbols/<abi>/libflorestad_ffi.so        line tables + symbol table only, for
#                                            `ndk-stack -sym symbols/<abi>` (same name
#                                            as the shipped library, as ndk-stack needs)
#   kotlin/com/florestad/floresta.kt         UniFFI bindings
#   build-info.json                          sources and tool versions
#   SHA256SUMS                               hashes of everything above
set -euo pipefail

: "${ANDROID_NDK_HOME:?must be set by the build image}"
: "${CARGO_HOME:?must be set by the build image}"
: "${RUSTUP_HOME:?must be set by the build image}"
: "${SOURCE_DATE_EPOCH:?set by scripts/docker-build.sh from the commit time}"

SRC=/build
cd "$SRC"

API_LEVEL="${ANDROID_API_LEVEL:-29}"
PROFILE="release-smaller"
TOOLCHAIN="${ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/linux-x86_64"
READELF="${TOOLCHAIN}/bin/llvm-readelf"
OBJCOPY="${TOOLCHAIN}/bin/llvm-objcopy"
STRIP="${TOOLCHAIN}/bin/llvm-strip"
NM="${TOOLCHAIN}/bin/llvm-nm"
DIST="${SRC}/dist"

export CARGO_TARGET_DIR="${SRC}/target/android"
# libbitcoinkernel-sys reads ANDROID_NDK_HOME for the NDK CMake toolchain file
# and ANDROID_API_LEVEL for the platform (it defaults to 24 otherwise).
export ANDROID_API_LEVEL="$API_LEVEL"
export PATH="${TOOLCHAIN}/bin:${PATH}"
# Bitcoin Core's CMake build uses find_package(Boost) in config mode, so the
# CMake package dir must be discoverable, not just the headers.
BOOST_CMAKE_DIR="$(cat /etc/boost_cmake_dir)"
export Boost_DIR="$BOOST_CMAKE_DIR"
CMAKE_PREFIX_PATH="$(dirname "$BOOST_CMAKE_DIR")"
export CMAKE_PREFIX_PATH

# Map the image's absolute paths to short relative ones, so the binary carries
# no build-machine paths. The paths are fixed by the image anyway; this keeps
# them out of panic messages and line tables.
REMAP_RUST="--remap-path-prefix=${CARGO_HOME}=cargo --remap-path-prefix=${RUSTUP_HOME}=rustup --remap-path-prefix=${SRC}=."
REMAP_C="-ffile-prefix-map=${CARGO_HOME}=cargo -ffile-prefix-map=${SRC}=."

rm -rf "$DIST"
mkdir -p "$DIST"

# Build the cdylib for one Android target.
#   $1 = rust target triple   (e.g. aarch64-linux-android)
#   $2 = jniLibs ABI dir name  (e.g. arm64-v8a)
#   $3 = extra RUSTFLAGS       (e.g. the 16 KB page-size flag; empty for x86_64)
# Runs in a subshell so the per-target CC exports don't leak into the host
# build of uniffi-bindgen. The CC/CXX/AR/CFLAGS variables reach crates built
# with the cc crate (ring, secp256k1-sys, ...); libbitcoinkernel-sys runs CMake
# itself with the NDK toolchain file, so they don't reach Bitcoin Core.
build_target() (
    local target="$1" abi="$2" extra_rustflags="$3"
    local cc="${target}${API_LEVEL}-clang"
    local cxx="${target}${API_LEVEL}-clang++"
    local tenv
    tenv="$(echo "$target" | tr '[:lower:]-' '[:upper:]_')"
    local ndk_lib_dir="${TOOLCHAIN}/sysroot/usr/lib/${target}/${API_LEVEL}"

    export "CC_${target//-/_}=$cc"
    export "CXX_${target//-/_}=$cxx"
    export "AR_${target//-/_}=${TOOLCHAIN}/bin/llvm-ar"
    export "CFLAGS_${target//-/_}=${REMAP_C}"
    export "CXXFLAGS_${target//-/_}=${REMAP_C}"
    export CC="$cc"
    export "CARGO_TARGET_${tenv}_LINKER=$cc"
    # CRITICAL: `-L native=<sysroot libc dir>` makes the cdylib link Bionic libc
    # dynamically (otherwise getauxval/init_have_lse_atomics SIGSEGVs at startup
    # on arm64). Cargo merges this with target rustflags from
    # `.cargo/config.toml`, but never use a global RUSTFLAGS: it takes priority
    # and would silently drop this whole string.
    export "CARGO_TARGET_${tenv}_RUSTFLAGS=-L native=${ndk_lib_dir} -C link-arg=-Wl,--build-id=sha1 ${REMAP_RUST} ${extra_rustflags}"

    echo "==> Building floresta-ffi for ${target} (API ${API_LEVEL}, ${PROFILE})"
    cargo build --locked -p floresta-ffi --lib --profile "$PROFILE" --target "$target"

    local built="${CARGO_TARGET_DIR}/${target}/${PROFILE}/libflorestad_ffi.so"
    mkdir -p "${DIST}/jniLibs/${abi}" "${DIST}/symbols/${abi}"
    "$OBJCOPY" --only-keep-debug "$built" "${DIST}/symbols/${abi}/libflorestad_ffi.so"
    # --strip-unneeded keeps .dynsym, so JNA still finds the uniffi_* exports.
    "$STRIP" --strip-unneeded -o "${DIST}/jniLibs/${abi}/libflorestad_ffi.so" "$built"
)

# arm64-v8a: real devices. Needs 16 KB LOAD alignment (Android 15+, Google Play).
build_target aarch64-linux-android arm64-v8a "-C link-arg=-Wl,-z,max-page-size=16384"
# x86_64: emulators. x86_64 uses 4 KB pages, so no 16 KB flag.
build_target x86_64-linux-android x86_64 ""

echo "==> Generating Kotlin bindings"
# Library mode reads the metadata embedded in the unstripped cdylib and honours
# uniffi.toml (package com.florestad, cdylib florestad_ffi).
cargo run --locked -p uniffi-bindgen -- generate \
    --library "${CARGO_TARGET_DIR}/aarch64-linux-android/${PROFILE}/libflorestad_ffi.so" \
    --language kotlin --out-dir "${DIST}/kotlin" --no-format

echo "==> Checking the libraries"
# An absolute path starts the string or follows a non-path character, so the
# remapped ./target/.../build/<crate>/out paths don't match /build/.
PATH_LEAKS="(^|[^[:alnum:]._-])(/home/|/root/|/tmp/|${CARGO_HOME}/|${RUSTUP_HOME}/|${SRC}/)"
fail=0
for abi in arm64-v8a x86_64; do
    so="${DIST}/jniLibs/${abi}/libflorestad_ffi.so"
    echo "  ${abi}: $(du -h "$so" | cut -f1)"
    if ! "$READELF" -n "$so" | grep -q "Build ID"; then
        echo "    ERROR: no GNU build-id"; fail=1
    fi
    if ! "$READELF" -d "$so" | grep -q "NEEDED.*\[libc\.so\]"; then
        echo "    ERROR: libc.so is not NEEDED (Bionic must be linked dynamically)"; fail=1
    fi
    if [ "$abi" = arm64-v8a ] && "$READELF" -lW "$so" | awk '/LOAD/{print $NF}' | grep -qv '^0x4000$'; then
        echo "    ERROR: LOAD segments are not 16 KB aligned"; fail=1
    fi
    exports="$("$NM" -D --defined-only "$so" | grep -c ' uniffi_' || true)"
    if [ "$exports" -eq 0 ]; then
        echo "    ERROR: no uniffi_* exports left after stripping"; fail=1
    fi
    # Paths this build controls must all be remapped. (The precompiled Rust
    # standard library carries paths from Rust's own CI, such as
    # /cargo/registry/<hash>/gimli-*/; they are the same for every build with
    # this rustc, so they are not checked.)
    leaks="$(strings -a "$so" | grep -cE "$PATH_LEAKS" || true)"
    if [ "$leaks" -ne 0 ]; then
        echo "    ERROR: ${leaks} absolute build paths in the library:"
        strings -a "$so" | grep -E "$PATH_LEAKS" | head -5 | sed 's/^/      /'
        fail=1
    fi
done
[ "$fail" -eq 0 ] || exit 1

echo "==> Writing build-info.json and SHA256SUMS"
floresta_node_rev="$(sed -nE 's|^source = "git\+https://github.com/jvsena42/Floresta-mandacaru\?rev=[0-9a-f]+#([0-9a-f]+)"$|\1|p' Cargo.lock | head -1)"
ndk_revision="$(sed -nE 's/^Pkg.Revision = (.*)$/\1/p' "${ANDROID_NDK_HOME}/source.properties")"
cat > "${DIST}/build-info.json" <<EOF
{
  "ffi_repository": "https://github.com/jvsena42/floresta-mandacaru-ffi",
  "ffi_commit": "${FFI_COMMIT:-unknown}",
  "ffi_dirty": ${FFI_DIRTY:-true},
  "floresta_node_repository": "https://github.com/jvsena42/Floresta-mandacaru",
  "floresta_node_commit": "${floresta_node_rev}",
  "source_date_epoch": ${SOURCE_DATE_EPOCH},
  "android_api_level": ${API_LEVEL},
  "cargo_profile": "${PROFILE}",
  "rustc": "$(rustc -V)",
  "ndk": "${ndk_revision}",
  "cmake": "$(cmake --version | head -1)",
  "boost": "$(dpkg-query -W -f='${Version}' libboost-dev)",
  "debian_snapshot": "${DEBIAN_SNAPSHOT:-unknown}"
}
EOF
sums="$(cd "$DIST" && find . -type f -printf '%P\n' | LC_ALL=C sort | xargs sha256sum)"
printf '%s\n' "$sums" > "${DIST}/SHA256SUMS"
cat "${DIST}/SHA256SUMS"

if [ -n "${HOST_UID:-}" ]; then
    chown -R "${HOST_UID}:${HOST_GID:?}" "$DIST" "${SRC}/target"
fi
echo "==> Done: ${DIST}"
