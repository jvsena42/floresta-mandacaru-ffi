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

## How to generate the code

If you want to generate the bindings and use it, you can use the [just command runner](https://github.com/casey/just) to generate the code. The just command runner is a simple command runner that allows you to define commands in a file called `justfile`. The `justfile` in this repository contains the commands to generate the bindings for the supported languages. To generate the bindings, you need to run the following command:

```bash
just gen-<your-language>
```

Where `<your-language>` is the language you want to generate the bindings for. For example, to generate the bindings for python, you need to run the following command:

```bash
just gen-python
```

this will do two things: build the shared library and generate some glue code to use the shared library in python. The generated code will be in the `generated/<language>` folder, while the shared library will be in the `target/release` folder.

## Python example

To use it in Python, you need the generated bindings and the shared-object in the same folder. Then you can start `florestad` with

```python
from floresta import Florestad

daemon = Florestad()
daemon.start()

# do something

#at the end you need to stop the daemon

daemon.stop()
```

after you start it, you'll have a json-rpc server and an Electrum server running on the default ports, you may use them to communicate with the daemon, see your balance, send transactions, etc.

## Customizing the daemon

There's a `Config` object that may be passed to the `Florestad` constructor, it has the following fields:

- `cfilters`(bool) - Required: whether we should use BIP158 filters or not;
- `cfilter_types`(list(FilterType)) - Required: the types of filters we should use;
- `log_to_stdout`(bool) - Required: whether we should log to stdout or not;
- `network`(Network) - Optional: the network we should use, default is `Network::Bitcoin`;
- `data_dir`(str) - Optional: the directory where the daemon should store its data, default is `~/.floresta`;
- `wallet_xpub`(list(str)) - Optional: the xpubs of the wallets we should keep track of;
- `wallet_descriptor`(list(str)) - Optional: a list of output descriptors the wallets we should keep track of;
- `rescan`(int) - Optional: download and check if the blocks after this height have something to our wallet;
- `log_to_file`(bool);
- `assume_valid`(str) - Optional: we assume that all blocks before this have valid signatures;
- `config_file`(str) - Optional: path to a config file, default is inside the `datadir``;
- `proxy`(str) - Optional: a socks5 proxy to use for network connections;
- `connect`(str) - Optional: a node that we should connect exclusively to;
- `json_rpc_address`(str) - Optional: the address to bind the json-rpc server;
- `electrum_address`(str) - Optional: the address to bind the electrum server;

to set them, just create a `Config` object and pass it to the `Florestad` constructor, like this:

```python
from floresta import Florestad, Config, Network, FilterType

config = Config(
        cfilters=True,
        cfilter_types=[FilterType::All],
        log_to_stdout=True,
        network=Network::Bitcoin,
    )
daemon = Florestad(config)
daemon.start()
```