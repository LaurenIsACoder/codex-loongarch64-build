# Codex CLI 0.179.0 for LoongArch64 Linux

This unofficial native port builds OpenAI's rust-v0.179.0 with Rust 1.99.1,
Clang/LLD 21.1.8 and a static musl runtime. The V8 build uses the OpenAI
rusty_v8 152.2.0 revision in Cargo.lock and a separate native Rust nightly
from 2026-06-17 for Chromium's standard library sources.

Use the full package archive. It includes the CLI, Code Mode host, standalone
execution server, bubblewrap and ripgrep 16.0.0. Keep the package metadata
and relative paths intact for daemon installation and helper discovery.

## Native validation

The candidate was built on Loongnix 25 with a 16 KiB page kernel. All five
executables passed the static ELF checks. The packaged Code Mode host opened
a gRPC session, ran JavaScript and returned the expected text. The daemon
started from the local package, reported 0.179.0, restarted and stopped.
The interactive CLI opened successfully. A read-only model turn used a shell
command to read a test file and returned its exact contents.

The hash in VERSION.txt identifies the tested build. Verify any published
archive against the checksum distributed with that release.
