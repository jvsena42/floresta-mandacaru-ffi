## Floresta-ffi

This repository contains the code to generate ffi binding for [Floresta](https://github.com/getfloresta/Floresta). This fork builds the node from [Floresta-mandacaru](https://github.com/jvsena42/Floresta-mandacaru) and publishes the Android library that [Mandacaru](https://github.com/jvsena42/mandacaru) uses. The code is generated using [uniffi](https://github.com/mozilla/uniffi-rs) and are curently tested on linux and MacOS, using Python 3. Uniffi supports other languages, but the code generation for those languages are not tested yet.

## Android build (Mandacaru)

The Android libraries are built in a pinned Docker image, so anyone can rebuild a release and get the same bytes:

```bash
scripts/docker-build.sh   # or: just android
```

This writes `dist/`:

| Path | Contents |
| --- | --- |
| `jniLibs/<abi>/libflorestad_ffi.so` | Stripped library for `arm64-v8a` and `x86_64` |
| `symbols/<abi>/libflorestad_ffi.so` | Line tables and symbol table only, for `ndk-stack -sym symbols/<abi>` |
| `kotlin/com/florestad/floresta.kt` | UniFFI Kotlin bindings |
| `build-info.json` | FFI commit, `floresta-node` commit, rustc, NDK, cmake and Boost versions |
| `SHA256SUMS` | Hashes of all of the above |

What is pinned:

- `floresta-node`: a commit `rev` in `Cargo.toml`, locked in `Cargo.lock`; builds use `--locked`.
- Rust: `rust-toolchain.toml`.
- Everything else: `docker/Dockerfile` (base image digest, Debian snapshot date for cmake and Boost, NDK and rustup archive hashes).

Builds run at `/build` with `CARGO_HOME=/opt/cargo` and `RUSTUP_HOME=/opt/rustup`, and remap those paths, so the library holds no build-machine paths. Each library carries a GNU build-id, which ties a crash report to its symbols file.

To run any command in the image: `scripts/docker-build.sh cargo tree -p floresta-node`.

### Android library (AAR)

`android/` packages `dist/` as `io.github.jvsena42:floresta-mandacaru-ffi`: both `.so` files (left untouched, so their hashes still match `SHA256SUMS`), the compiled Kotlin bindings, and R8 rules that apps pick up automatically.

```bash
cd android
./gradlew publishToMavenLocal -PffiVersion=0.0.0-local   # use from an app via mavenLocal()
```

The library doesn't depend on JNA: apps add it themselves as the AAR, which carries JNA's Android natives:

```kotlin
implementation("net.java.dev.jna:jna:5.19.1") { artifact { type = "aar" } }
```

### Using the library

Releases are published to a Maven repository on GitHub Pages. In `settings.gradle.kts`:

```kotlin
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
        // Only this group comes from here, and nothing else may serve it.
        exclusiveContent {
            forRepository { maven("https://jvsena42.github.io/floresta-mandacaru-ffi/maven/") }
            filter { includeGroup("io.github.jvsena42") }
        }
    }
}
```

and in the app module:

```kotlin
implementation("io.github.jvsena42:floresta-mandacaru-ffi:0.1.0") { isTransitive = false }
implementation("net.java.dev.jna:jna:5.19.1") { artifact { type = "aar" } }

android {
    // Keep the .so files as released, so their hashes in the APK match SHA256SUMS.
    packaging { jniLibs.keepDebugSymbols += "**/libflorestad_ffi.so" }
}
```

To pin the library by hash, add its `.aar`, `.module` and `.pom` to Gradle dependency verification (`gradle/verification-metadata.xml`), and check the `.so` files inside against the release's `SHA256SUMS`. [Mandacaru](https://github.com/jvsena42/mandacaru) does both; its CONTRIBUTING.md has the steps.

To verify a downloaded file comes from this repository's release workflow, run for that tag:

```bash
gh attestation verify <file> -R jvsena42/floresta-mandacaru-ffi \
  --signer-workflow jvsena42/floresta-mandacaru-ffi/.github/workflows/release.yml \
  --source-ref refs/tags/<tag> --deny-self-hosted-runners
```

### Releases

Push a `vX.Y.Z` tag on `master`, or `vX.Y.Z-rc.N` for a release candidate (published as a GitHub pre-release; in the Maven repository it is listed but never the `<release>` version). The Release workflow builds `dist/` and the AAR in the pinned image and publishes a GitHub Release with:

- the AAR, both `.so` files and the Kotlin bindings
- `SHA256SUMS` (the hashes of `dist/`) and `build-info.json`
- `-symbols.zip`: line tables, as `<abi>/libflorestad_ffi.so`, for `ndk-stack -sym <abi dir>`; never shipped in the AAR
- `-maven.zip`: the Maven layout of this version
- build provenance attestations for the `.so` files, AAR, `-maven.zip`, `-symbols.zip` and `SHA256SUMS` (see "Using the library" to verify them)

After a successful release, the Pages workflow rebuilds the Maven repository at `https://jvsena42.github.io/floresta-mandacaru-ffi/maven/` from every release's `-maven.zip`. It only accepts a zip that carries a provenance attestation from `release.yml` and holds nothing but its own version's directory. Each version keeps the exact bytes of its release.

To check a release, run the Reproduce workflow with its tag. It rebuilds the tag and fails unless both libraries match the attested `.so` assets and the copies inside the AAR byte for byte.

To cut a release:

1. Merge the change (for a new node version, bump the `floresta-node` `rev` in `Cargo.toml`) and wait for CI on `master`.
2. Tag a candidate, `git tag -a vX.Y.Z-rc.1 && git push origin vX.Y.Z-rc.1`, and wait for the Release and Pages workflows.
3. Check it: verify the assets' attestations, run Reproduce with the tag, and try it in the app.
4. Tag `vX.Y.Z` on the same commit. Its libraries are the same bytes as the candidate's.

Releases are immutable: the Release workflow refuses a tag that already has a release. If a run fails after GitHub created the draft release, delete that draft (`gh release delete <tag>`) before re-running; with immutable releases on, a published release and its tag can never be reused, so a broken release is fixed by tagging the next version.

## How to generate the bindings

The API is defined in [`src/floresta.udl`](src/floresta.udl), which also documents every type and field. Bindings are generated with [uniffi](https://github.com/mozilla/uniffi-rs) in library mode (from the metadata in the compiled library), using the [just](https://github.com/casey/just) recipes in the `justfile`:

| Command | Output |
| --- | --- |
| `just gen-python` | `generated/python/floresta.py`; the library is `target/release/libflorestad_ffi.so` |
| `just gen-tar` | the two above in `<arch>-<os>.tar` |
| `just gen-kotlin` | `generated/kotlin/com/florestad/floresta.kt` (for a desktop JVM; for Android use `just android`, see above) |

These build for the host with your local Rust toolchain (`rust-toolchain.toml` selects the version). The generator is the `uniffi-bindgen` workspace member, so the library itself doesn't depend on uniffi's CLI: `cargo run -p uniffi-bindgen -- generate --help` lists its options.

## Python example

Put `floresta.py` and `libflorestad_ffi.so` in the same folder, then:

```python
from floresta import AssumeValidArg, Config, Florestad, Network

config = Config(
    datadir="/path/to/floresta-data",
    network=Network.SIGNET,
    assume_valid=AssumeValidArg.HARDCODED(),
    json_rpc_address="127.0.0.1:38332",
    log_to_stdout=True,
)
daemon = Florestad.from_config(config)
daemon.start()

# ... use the JSON-RPC (and Electrum, if configured) server

daemon.stop()  # always stop before exiting, so data is flushed to disk
```

`Florestad()` with no arguments also works, but it uses mainnet and the Android per-package data directory, so outside Android use `Florestad.from_config`.

## Configuring the daemon

`Config` has three required fields:

- `datadir`: where chain and wallet data are stored; must be writable.
- `network`: `Network.BITCOIN`, `SIGNET`, `TESTNET`, and so on.
- `assume_valid`: `AssumeValidArg.DISABLED()` (validate every script), `HARDCODED()` (Floresta's built-in block), or `USER_INPUT(block_hash)`.

Every other field is optional with a default. The ones you are most likely to set:

- `wallet_xpub`, `wallet_descriptor`: extended public keys or output descriptors to watch.
- `cfilters`, `filters_start_height`: keep compact block filter headers for wallet rescans, and the height rescans start from.
- `json_rpc_address`, `electrum_address`: where to serve JSON-RPC and Electrum (plus `enable_electrum_tls` and the TLS paths).
- `proxy`, `onion_proxy`: SOCKS5 proxy for all peers, or only for Tor onion peers.
- `connect`, `disable_dns_seeds`: connect only to the given nodes, or skip DNS seeds.
- `assume_utreexo`, `assumeutreexo_value`: start from a Utreexo accumulator instead of syncing from genesis.
- `log_to_stdout`, `log_to_file`, `debug`, `user_agent`.

See `dictionary Config` in [`src/floresta.udl`](src/floresta.udl) for the full list and defaults. `Florestad.dump_utreexo_state()` exports the node's accumulator as JSON, and `validate_utreexo_snapshot_json` checks such a snapshot before importing it.
