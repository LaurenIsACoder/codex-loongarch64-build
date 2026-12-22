#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/common.sh"

TOOLCHAIN_ROOT=${TOOLCHAIN_ROOT:-$REPO_ROOT/toolchains}
DOWNLOAD_ROOT=$TOOLCHAIN_ROOT/downloads
DEB_ROOT=$DOWNLOAD_ROOT/debs
AOSC_ROOT=$TOOLCHAIN_ROOT/aosc-root
MUSL_PACKAGE_ROOT=$TOOLCHAIN_ROOT/musl-package
MUSL_SYSROOT=${MUSL_SYSROOT:-$TOOLCHAIN_ROOT/musl-sysroot}
LOCAL_BIN=$TOOLCHAIN_ROOT/bin
RUSTUP_HOME=${RUSTUP_HOME:-$TOOLCHAIN_ROOT/rustup}
CARGO_HOME=${CARGO_HOME:-$TOOLCHAIN_ROOT/cargo}
RUSTUP_DIST_SERVER=${RUSTUP_DIST_SERVER:-https://rsproxy.cn}
RUSTUP_UPDATE_ROOT=${RUSTUP_UPDATE_ROOT:-https://rsproxy.cn/rustup}
RUSTUP_INIT=$DOWNLOAD_ROOT/rustup-init-loongarch64-unknown-linux-gnu
LIBCAP_VERSION=2.75
LIBCAP_ROOT=$TOOLCHAIN_ROOT/libcap-$LIBCAP_VERSION
LIBCAP_PREFIX=$LIBCAP_ROOT/prefix
LIBCAP_TARBALL=$DOWNLOAD_ROOT/libcap-$LIBCAP_VERSION.tar.xz
LIBCAP_URL=https://mirrors.edge.kernel.org/pub/linux/libs/security/linux-privs/libcap2/libcap-$LIBCAP_VERSION.tar.xz
LIBCAP_SHA256=de4e7e064c9ba451d5234dd46e897d7c71c96a9ebf9a0c445bc04f4742d83632
CHROMIUM_RUST_ARCHIVE_NAME=rust-toolchain-${CHROMIUM_RUST_REVISION}-${CHROMIUM_RUST_SUB_REVISION}-${CHROMIUM_RUST_LLVM_REVISION}.tar.xz
CHROMIUM_RUST_ARCHIVE=$DOWNLOAD_ROOT/$CHROMIUM_RUST_ARCHIVE_NAME
CHROMIUM_RUST_URL=https://storage.googleapis.com/chromium-browser-clang/Linux_x64/$CHROMIUM_RUST_ARCHIVE_NAME
CHROMIUM_RUST_SHA256=1753392d6fe791a5ce743bfc70f45e151ee27bcccede516fb221b023f2c06a05
CHROMIUM_RUST_SOURCE_ROOT=$TOOLCHAIN_ROOT/chromium-rust-source-${CHROMIUM_RUST_REVISION}-${CHROMIUM_RUST_SUB_REVISION}
CHROMIUM_RUST_VERSION="rustc 1.98.0 ${CHROMIUM_RUST_REVISION} (${CHROMIUM_RUST_REVISION}-${CHROMIUM_RUST_SUB_REVISION}-${CHROMIUM_RUST_LLVM_REVISION} chromium)"

mkdir -p "$DEB_ROOT" "$AOSC_ROOT" "$MUSL_PACKAGE_ROOT" "$LOCAL_BIN" "$RUSTUP_HOME" "$CARGO_HOME"

download_deb() {
  local package_spec=$1 package_name=${1%%=*}
  if ! compgen -G "$DEB_ROOT/${package_name}_*.deb" >/dev/null; then
    local apt_options=()
    if [[ -n "${APT_LISTS_DIR:-}" ]]; then
      apt_options+=(-o "Dir::State::lists=$APT_LISTS_DIR")
    fi
    (cd "$DEB_ROOT" && apt-get "${apt_options[@]}" download "$package_spec")
  fi
}

download_deb llvm-21=21.1.8-3
download_deb llvm-runtime-21=21.1.8-3
download_deb musl=1.2.6
download_deb ninja=1.13.2
download_deb nodejs-26=26.14.0
download_deb ccache=4.14
download_deb pkgconf=3.0.9
download_deb gn=1:0+git20260521-1
download_deb ada=3.4.2
download_deb hdrhistogram-c=0.11.8
download_deb git=2.56.1
download_deb cmake=1:4.5.1-1
download_deb jsoncpp=1.9.6-1
download_deb rhash=1.4.4

for deb in "$DEB_ROOT"/*.deb; do
  marker="$AOSC_ROOT/.extracted-$(basename "$deb")"
  if [[ ! -e "$marker" ]]; then
    dpkg-deb -x "$deb" "$AOSC_ROOT"
    touch "$marker"
  fi
done

if [[ ! -f "$MUSL_PACKAGE_ROOT/opt/musl/lib/libc.a" ]]; then
  musl_deb=$(compgen -G "$DEB_ROOT/musl_*.deb" | head -n 1)
  dpkg-deb -x "$musl_deb" "$MUSL_PACKAGE_ROOT"
fi

if [[ ! -f "$MUSL_SYSROOT/lib/libc.a" ]]; then
  mkdir -p "$MUSL_SYSROOT"
  cp -a "$MUSL_PACKAGE_ROOT/opt/musl/." "$MUSL_SYSROOT/"
fi

for header_dir in linux asm asm-generic; do
  if [[ ! -e "$MUSL_SYSROOT/include/$header_dir" ]]; then
    header_src="/usr/include/$header_dir"
    if [[ "$header_dir" == asm && ! -d "$header_src" ]]; then
      header_src="/usr/include/$(gcc -print-multiarch)/asm"
    fi
    cp -aL "$header_src" "$MUSL_SYSROOT/include/$header_dir"
  fi
done

for pair in \
  "clang:$AOSC_ROOT/usr/bin/clang-21" \
  "clang++:$AOSC_ROOT/usr/bin/clang++-21" \
  "ld.lld:$AOSC_ROOT/usr/bin/ld.lld-21" \
  "lld:$AOSC_ROOT/usr/bin/lld-21" \
  "llvm-ar:$AOSC_ROOT/usr/bin/llvm-ar-21" \
  "llvm-nm:$AOSC_ROOT/usr/bin/llvm-nm-21" \
  "llvm-ranlib:$AOSC_ROOT/usr/bin/llvm-ranlib-21" \
  "llvm-strip:$AOSC_ROOT/usr/bin/llvm-strip-21" \
  "ninja:$AOSC_ROOT/usr/bin/ninja" \
  "gn:$AOSC_ROOT/usr/bin/gn" \
  "node:$AOSC_ROOT/usr/lib/node-26/bin/node" \
  "ccache:$AOSC_ROOT/usr/bin/ccache" \
  "pkgconf:$AOSC_ROOT/usr/bin/pkgconf" \
  "git:$AOSC_ROOT/usr/bin/git" \
  "cmake:$AOSC_ROOT/usr/bin/cmake" \
  "pkg-config:$AOSC_ROOT/usr/bin/pkg-config"; do
  name=${pair%%:*}
  target=${pair#*:}
  [[ -x "$target" ]]
  ln -sfn "$target" "$LOCAL_BIN/$name"
done

export LD_LIBRARY_PATH="$AOSC_ROOT/usr/lib:$AOSC_ROOT/usr/lib/llvm-21/lib:${LD_LIBRARY_PATH:-}"

# AOSC installs the module tree without a version suffix. Relocated CMake
# searches next to its executable using its upstream versioned directory.
cmake_debs=("$DEB_ROOT"/cmake_*.deb)
cmake_version=$(dpkg-deb -f "${cmake_debs[0]}" Version)
cmake_series=$(cut -d. -f1,2 <<<"${cmake_version#*:}")
if [[ ! -e "$AOSC_ROOT/usr/share/cmake-$cmake_series" ]]; then
  ln -s cmake "$AOSC_ROOT/usr/share/cmake-$cmake_series"
fi

if [[ ! -f "$LIBCAP_PREFIX/lib/libcap.a" ]]; then
  if [[ ! -f "$LIBCAP_TARBALL" ]]; then
    curl -fL --retry 5 "$LIBCAP_URL" -o "$LIBCAP_TARBALL"
  fi
  printf '%s  %s\n' "$LIBCAP_SHA256" "$LIBCAP_TARBALL" | sha256sum -c -
  mkdir -p "$LIBCAP_ROOT/src" "$LIBCAP_PREFIX/lib/pkgconfig" \
    "$LIBCAP_PREFIX/include/linux" "$LIBCAP_PREFIX/include/sys"
  tar -xJf "$LIBCAP_TARBALL" -C "$LIBCAP_ROOT/src"
  GCC_RUNTIME_DIR=${GCC_RUNTIME_DIR:-$(dirname "$(gcc -print-libgcc-file-name)")}
  export LOCAL_BIN MUSL_SYSROOT GCC_RUNTIME_DIR TARGET_TRIPLE
  make -C "$LIBCAP_ROOT/src/libcap-$LIBCAP_VERSION/libcap" clean
  make -C "$LIBCAP_ROOT/src/libcap-$LIBCAP_VERSION/libcap" -j"$(nproc)" libcap.a \
    CC="$REPO_ROOT/scripts/loongarch64-musl-clang.sh" \
    BUILD_CC=gcc AR="$LOCAL_BIN/llvm-ar" RANLIB="$LOCAL_BIN/llvm-ranlib"
  cp "$LIBCAP_ROOT/src/libcap-$LIBCAP_VERSION/libcap/libcap.a" "$LIBCAP_PREFIX/lib/libcap.a"
  cp "$LIBCAP_ROOT/src/libcap-$LIBCAP_VERSION/libcap/include/uapi/linux/capability.h" \
    "$LIBCAP_PREFIX/include/linux/capability.h"
  cp "$LIBCAP_ROOT/src/libcap-$LIBCAP_VERSION/libcap/include/sys/capability.h" \
    "$LIBCAP_PREFIX/include/sys/capability.h"
  sed \
    -e "s|@PREFIX@|$LIBCAP_PREFIX|g" \
    "$REPO_ROOT/scripts/libcap.pc.in" > "$LIBCAP_PREFIX/lib/pkgconfig/libcap.pc"
fi

if [[ ! -x "$RUSTUP_INIT" ]]; then
  curl -fL --retry 5 \
    "$RUSTUP_UPDATE_ROOT/dist/loongarch64-unknown-linux-gnu/rustup-init" \
    -o "$RUSTUP_INIT"
  chmod +x "$RUSTUP_INIT"
fi

export RUSTUP_HOME CARGO_HOME RUSTUP_DIST_SERVER RUSTUP_UPDATE_ROOT
export PATH="$CARGO_HOME/bin:$LOCAL_BIN:$PATH"
export LD_LIBRARY_PATH="$AOSC_ROOT/usr/lib:$AOSC_ROOT/usr/lib/llvm-21/lib:${LD_LIBRARY_PATH:-}"
cp "${CARGO_CONFIG_FILE:-$REPO_ROOT/scripts/cargo-config.toml}" "$CARGO_HOME/config.toml"

if [[ ! -x "$CARGO_HOME/bin/rustup" ]]; then
  "$RUSTUP_INIT" -y --no-modify-path --profile minimal --default-toolchain none
fi

rustup set auto-self-update disable
rustup toolchain install "$STABLE_TOOLCHAIN" --profile minimal \
  --component rust-src --no-self-update
rustup target add --toolchain "$STABLE_TOOLCHAIN" "$TARGET_TRIPLE"

# V8 152.2.0's generated GN rules are tied to Chromium's vendored Rust 1.98
# stdlib source snapshot. Chromium publishes no native LoongArch compiler, so
# combine the exact, architecture-independent source snapshot from its Linux
# archive with the 2026-06-17 native nightly that supports its const impl syntax.
# The x86_64 binaries in the archive are never executed.
rustup toolchain install "$V8_RUST_TOOLCHAIN" --profile minimal \
  --component rustfmt --no-self-update
if [[ ! -f "$CHROMIUM_RUST_ARCHIVE" ]]; then
  curl -fL --retry 5 --continue-at - \
    "$CHROMIUM_RUST_URL" -o "$CHROMIUM_RUST_ARCHIVE"
fi
printf '%s  %s\n' "$CHROMIUM_RUST_SHA256" "$CHROMIUM_RUST_ARCHIVE" | sha256sum -c -

if [[ ! -f "$CHROMIUM_RUST_SOURCE_ROOT/VERSION" ]]; then
  mkdir -p "$CHROMIUM_RUST_SOURCE_ROOT"
  tar -xJf "$CHROMIUM_RUST_ARCHIVE" \
    -C "$CHROMIUM_RUST_SOURCE_ROOT" \
    VERSION lib/rustlib/src
fi
[[ "$(<"$CHROMIUM_RUST_SOURCE_ROOT/VERSION")" == "$CHROMIUM_RUST_VERSION" ]] || {
  echo "unexpected Chromium Rust source version in $CHROMIUM_RUST_SOURCE_ROOT/VERSION" >&2
  exit 1
}
[[ -f "$CHROMIUM_RUST_SOURCE_ROOT/lib/rustlib/src/rust/library/vendor/libc-0.2.185/build.rs" ]] || {
  echo "Chromium Rust source snapshot is incomplete: $CHROMIUM_RUST_SOURCE_ROOT" >&2
  exit 1
}

native_v8_rustc=$(rustup which --toolchain "$V8_RUST_TOOLCHAIN" rustc)
native_v8_root=$(cd "$(dirname "$native_v8_rustc")/.." && pwd)
mkdir -p "$V8_RUST_SYSROOT/lib/rustlib"

link_component() {
  local source=$1 destination=$2
  if [[ -L "$destination" && "$(readlink -f "$destination")" == "$(readlink -f "$source")" ]]; then
    return
  fi
  [[ ! -e "$destination" && ! -L "$destination" ]] || {
    echo "conflicting V8 Rust sysroot component: $destination" >&2
    exit 1
  }
  ln -s "$source" "$destination"
}

link_component "$native_v8_root/bin" "$V8_RUST_SYSROOT/bin"
for source in "$native_v8_root/lib"/*; do
  [[ "$(basename "$source")" == rustlib ]] && continue
  link_component "$source" "$V8_RUST_SYSROOT/lib/$(basename "$source")"
done
for source in "$native_v8_root/lib/rustlib"/*; do
  [[ "$(basename "$source")" == src ]] && continue
  link_component "$source" "$V8_RUST_SYSROOT/lib/rustlib/$(basename "$source")"
done
link_component \
  "$CHROMIUM_RUST_SOURCE_ROOT/lib/rustlib/src" \
  "$V8_RUST_SYSROOT/lib/rustlib/src"

[[ "$($V8_RUST_SYSROOT/bin/rustc --sysroot "$V8_RUST_SYSROOT" --print sysroot)" == "$V8_RUST_SYSROOT" ]]

# Chromium's V8 build expects a native bindgen executable, rustfmt, and
# libclang under one toolchain root. Chromium does not publish that bundle for
# LoongArch64, so build the matching bindgen CLI locally and assemble the root
# entirely below this repository.
bindgen_bin="$RUSTY_V8_BINDGEN_ROOT/bin/bindgen"
if [[ ! -x "$bindgen_bin" ]] || \
    ! "$bindgen_bin" --version | grep -q " $BINDGEN_CLI_VERSION$"; then
  LIBCLANG_PATH="$AOSC_ROOT/usr/lib/llvm-21/lib" \
    cargo "+$STABLE_TOOLCHAIN" install bindgen-cli \
      --version "$BINDGEN_CLI_VERSION" \
      --locked \
      --root "$RUSTY_V8_BINDGEN_ROOT"
fi
mkdir -p "$RUSTY_V8_BINDGEN_ROOT/bin" "$RUSTY_V8_BINDGEN_ROOT/lib"
ln -sfn "$(rustup which --toolchain "$V8_RUST_TOOLCHAIN" rustfmt)" \
  "$RUSTY_V8_BINDGEN_ROOT/bin/rustfmt"
ln -sfn "$AOSC_ROOT/usr/lib/llvm-21/lib/libclang.so" \
  "$RUSTY_V8_BINDGEN_ROOT/lib/libclang.so"

log "Local toolchains ready under $TOOLCHAIN_ROOT"
clang --version | head -n 1
ld.lld --version | head -n 1
node --version
rustc "+$STABLE_TOOLCHAIN" --version
"$V8_RUST_SYSROOT/bin/rustc" --sysroot "$V8_RUST_SYSROOT" --version
"$bindgen_bin" --version
