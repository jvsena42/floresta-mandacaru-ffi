# Pinned build environment for the Android libraries. Everything that can
# change the output bytes is fixed here: base image digest, Debian package
# snapshot, NDK archive hash, rustup hash and (via rust-toolchain.toml) rustc.
# Bump one thing per PR and check `reproduce.yml` still matches.
FROM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

# Debian packages come from a fixed snapshot, so cmake and Boost don't drift.
ARG DEBIAN_SNAPSHOT=20261215T000000Z
RUN printf '%s\n' \
      'Types: deb' \
      "URIs: http://snapshot.debian.org/archive/debian/${DEBIAN_SNAPSHOT}" \
      'Suites: trixie trixie-updates' \
      'Components: main' \
      'Check-Valid-Until: no' \
      'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' \
      '' \
      'Types: deb' \
      "URIs: http://snapshot.debian.org/archive/debian-security/${DEBIAN_SNAPSHOT}" \
      'Suites: trixie-security' \
      'Components: main' \
      'Check-Valid-Until: no' \
      'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' \
      > /etc/apt/sources.list.d/debian.sources \
 && apt-get -o Acquire::Retries=5 update \
 && apt-get install -y --no-install-recommends \
      binutils ca-certificates cmake curl gcc git libboost-dev libc6-dev make unzip \
 && rm -rf /var/lib/apt/lists/*
ENV DEBIAN_SNAPSHOT=${DEBIAN_SNAPSHOT}

# Android NDK r27 (27.0.12077973), checked by SHA-256.
ARG NDK_RELEASE=r27
ARG NDK_SHA256=2f17eb8bcbfdc40201c0b36e9a70826fcd2524ab7a2a235e2c71186c302da1dc
RUN curl -fsSL -o /tmp/ndk.zip "https://dl.google.com/android/repository/android-ndk-${NDK_RELEASE}-linux.zip" \
 && echo "${NDK_SHA256}  /tmp/ndk.zip" | sha256sum -c - \
 && unzip -q /tmp/ndk.zip -d /opt \
 && mv "/opt/android-ndk-${NDK_RELEASE}" /opt/ndk \
 && rm /tmp/ndk.zip \
 # The NDK toolchain restricts header lookups to its sysroot; expose Boost there.
 && ln -s /usr/include/boost /opt/ndk/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include/boost
ENV ANDROID_NDK_HOME=/opt/ndk \
    ANDROID_NDK_ROOT=/opt/ndk

# rustup, checked by SHA-256; the toolchain itself comes from rust-toolchain.toml.
ARG RUSTUP_VERSION=1.29.4
ARG RUSTUP_SHA256=dd881cd289f588cae10e098b675fe77e2dc66cba7246a2ef2381f33a0f363c13
ENV CARGO_HOME=/opt/cargo \
    RUSTUP_HOME=/opt/rustup \
    PATH=/opt/cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
RUN curl -fsSL -o /tmp/rustup-init "https://static.rust-lang.org/rustup/archive/${RUSTUP_VERSION}/x86_64-unknown-linux-gnu/rustup-init" \
 && echo "${RUSTUP_SHA256}  /tmp/rustup-init" | sha256sum -c - \
 && chmod +x /tmp/rustup-init \
 && /tmp/rustup-init -y --no-modify-path --profile minimal --default-toolchain none \
 && rm /tmp/rustup-init
COPY rust-toolchain.toml /tmp/toolchain/rust-toolchain.toml
# rustup verifies the toolchain download; also check it is the exact build.
ARG RUSTC_COMMIT=20ddd0171
RUN cd /tmp/toolchain && rustup toolchain install \
 && rustc -Vv | grep -q "^commit-hash: ${RUSTC_COMMIT}" \
 && rustc -V && rm -rf /tmp/toolchain

# Boost's CMake package config, needed by Bitcoin Core's find_package(Boost).
RUN boost_cmake="$(dirname "$(find /usr/lib -name BoostConfig.cmake | head -1)")" \
 && test -f "${boost_cmake}/BoostConfig.cmake" \
 && echo "${boost_cmake}" > /etc/boost_cmake_dir

WORKDIR /build
