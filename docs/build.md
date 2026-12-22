# Build Guide

## Scope

This guide covers the reproducible, fully static
`loongarch64-unknown-linux-musl` build of Codex CLI `0.179.0` on a native
LoongArch64 Linux host. The pinned upstream inputs are:

- Codex tag `rust-v0.179.0`
- OpenAI `rusty_v8` 152.2.0 fork at `90a65f887a0c0f048f3784afbcb320b373c8a2e0`
- `seccompiler` crate `0.5.0`
- Codex Rust `1.99.1`
- native V8 Rust compiler `nightly-2026-06-17`, paired with Chromium's exact vendored
  stdlib source snapshot `b998449636a48e2c4a362809085b600a0174e1f2-5`

## Isolation from the host system

Run the repository from a user-owned directory with enough free space. All
downloaded packages, extracted compilers, Rust installations, sysroots, native
libraries, source trees, and build outputs stay below `toolchains/`, `work/`,
and `artifacts/` in this repository. The setup flow uses `apt-get download` and
`dpkg-deb -x`; it does not run `sudo`, install a system package, or modify
`/usr`, `/opt`, the system Rust installation, or the system dynamic loader.

The only host commands assumed by the setup flow are common download/archive
tools plus `gcc`, `make`, `python3`, `protoc`, and `dpkg-deb`. The locally extracted
toolchain then supplies Clang/LLD 21, GN, Ninja, Node.js, ccache, pkgconf, musl,
libcap, Rust, and Cargo.

Package verification generates a temporary Python client from the upstream
Code Mode schema. Install Python 3.9+ with `grpcio` and `protobuf` in the build
environment. The test opens an ephemeral loopback listener, executes JavaScript
and closes the session. Keep the matching Codex source tree for this test.
To use a different Cargo registry, set `CARGO_CONFIG_FILE` to a Cargo
configuration file outside the build cache before running setup.

## Build flow

The current AOSC package pins use LLVM 21.1.8-3, Node.js 26.14.0, Git
2.56.1, and CMake 4.5.1. Git, CMake, jsoncpp, and rhash are extracted locally
as well, so a fresh host need not install these packages globally. Set
`APT_LISTS_DIR` to a separately refreshed APT list directory if the host's
system package index is stale. On a 16 GiB machine, start with
`CARGO_BUILD_JOBS=3` to limit both Cargo and nested V8/Ninja concurrency.

Codex 0.179.0 also pins SQLx, the MCP Rust SDK and HTTP/3 sources. Fetching and
patching preserves these exact revisions while using local paths, including
the Windows-only MXC dependency needed for Cargo workspace resolution.

```bash
scripts/setup-local-toolchains.sh
scripts/fetch-sources.sh
scripts/apply-patches.sh
scripts/build-codex-loongarch64.sh
scripts/build-ripgrep-loongarch64.sh
scripts/package-release.sh
```

The steps do the following:

1. Build an isolated static-musl compiler/sysroot environment under
   `toolchains/`.
2. Fetch the pinned Codex, `rusty_v8`, `seccompiler`, and Cargo Git sources.
3. Apply the LoongArch64 landlock/seccomp patches, prefer the host `PROTOC`
   binary where the vendored protoc crate has no LoongArch64 payload, apply the
   `rusty_v8` source build patches, then use local Cargo path overrides.
4. Build a static bubblewrap resource, embed its SHA-256 digest in Codex, then
   build `codex`, `codex-exec-server` and `codex-code-mode-host` in one Cargo
   invocation using target-only `+crt-static`, `-static`, medium code model,
   and LLD flags.
5. Build static ripgrep and create both bare-binary and canonical package
   archives.

## Loongnix 25 host notes

The default package list targets AOSC. On Loongnix, stage the LoongArch64
AOSC packages in `toolchains/downloads/debs/` before running setup. The
download helper reuses a cached package by name, so keep only one version
per package and verify it against the supplying repository's checksum.
Loongnix's own APT index does not provide all the pinned AOSC packages.
Put a native `protoc` on PATH and make sure its shared libraries are visible.

The native 0.179.0 build used Clang/LLD 21.1.8, CMake 4.5.1, Node.js 26.14.0
and protoc 3.21.12 on a 16 KiB page kernel. For this combination, additional
AOSC packages included `abseil-cpp`, `icu`, `libarchive`, `libuv`, `libxml2`,
`llhttp` and `pcre2`. Check the extracted tools with `ldd` using the same
library path as the build scripts. In particular, the AOSC libedit build
requiring glibc 2.42 could not run on the glibc 2.41 host. The test used
the host's libedit via a local link in the extracted library directory.
Check compatibility before reusing a library from another distribution.

Setup falls back to GCC's multiarch include directory for `asm` and builds
only the static libcap archive. The bindgen patch keeps the inherited
library directories after Chromium's preferred directory so libclang can
load its dependencies. The ripgrep build also passes static linking flags
to jemalloc's configure tests. Run `scripts/verify-release.sh` on the
resulting archive to exercise the CLI and Code Mode host together.

## Why `rusty_v8` needs patches

`rusty_v8` does not publish a LoongArch64 prebuilt archive. Building V8 from
source also exposes Chromium assumptions that are absent from the upstream
LoongArch64 path: a usable GN Clang toolchain label, target-specific unsupported
Clang flags, musl target selection, and an externally supplied native Rust
toolchain. Chromium's generated GN rules additionally name files from its exact
vendored Rust stdlib snapshot; the ordinary `rust-src` component is not a safe
substitute. Setup therefore verifies and extracts only that architecture-neutral
source tree from Chromium's checksummed Linux archive, combines it with a native
LoongArch64 Rust nightly (2026-06-17) under `toolchains/`, and never executes the
archive's x86_64 binaries. The patches in `patches/rusty_v8/152.2.0/` address
only these build-plumbing gaps.

The `codex` entrypoint does not directly link V8, but a complete `0.179.0`
package must also contain `codex-code-mode-host`, whose Code Mode runtime does
depend on `rusty_v8`. Building only `codex` can pass ordinary CLI smoke tests
while still failing as soon as Code Mode is enabled. Release builds therefore
compile, package, and verify the entrypoint and host as one group.

## Expected outputs

- Unstripped build binary:
  `work/build/target-codex-0.179.0/loongarch64-unknown-linux-musl/release/codex`
- Standalone executor: the adjacent `codex-exec-server` file
- Unstripped Code Mode host: the adjacent `codex-code-mode-host` file
- Static bubblewrap resource: the adjacent `bwrap` file
- Static ripgrep: `toolchains/ripgrep/bin/rg`
- Stripped release assets: `artifacts/v0.179.0/`

`scripts/package-release.sh` rejects `codex`, the executor, the Code Mode host, ripgrep, or
bubblewrap if any contains an ELF interpreter or dynamic `NEEDED` dependency.
It then extracts the archive into a temporary directory, checks the canonical
layout, and exercises the host through a gRPC handshake, session creation,
JavaScript execution, and session shutdown.

## Useful overrides

All important directories and versions can be overridden without editing the
scripts, including `TOOLCHAIN_ROOT`, `WORK_ROOT`, `ARTIFACTS_ROOT`,
`MUSL_SYSROOT`, `STABLE_TOOLCHAIN`, `V8_RUST_TOOLCHAIN`, `V8_RUST_SYSROOT`,
`NIGHTLY_SYSROOT`, and `RIPGREP_VERSION`. The defaults are the pinned,
repository-local configuration documented above.
