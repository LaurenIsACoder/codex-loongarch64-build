#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/common.sh"

require_cmd curl
require_cmd tar
require_cmd git
ensure_dirs

codex_tarball="$CACHE_ROOT/${CODEX_TAG}.tar.gz"
if [[ ! -f "$codex_tarball" ]]; then
  log "Downloading Codex source tarball: $CODEX_TARBALL_URL"
  curl -fL --retry 4 "$CODEX_TARBALL_URL" -o "$codex_tarball"
fi

if [[ ! -d "$CODEX_SRC_DIR" ]]; then
  log "Extracting Codex source to $CODEX_SRC_DIR"
  mkdir -p "$CODEX_SRC_DIR"
  tar -xzf "$codex_tarball" --strip-components=1 -C "$CODEX_SRC_DIR"
fi

if [[ ! -d "$RUSTY_V8_DIR/.git" ]] && \
   ! grep -Fxq "$RUSTY_V8_REVISION" "$RUSTY_V8_DIR/.codex-source-ready" 2>/dev/null; then
  git init -q "$RUSTY_V8_DIR"
  git -C "$RUSTY_V8_DIR" remote add origin "$RUSTY_V8_GIT_URL"
fi

if [[ -d "$RUSTY_V8_DIR/.git" ]]; then
  if ! git -C "$RUSTY_V8_DIR" rev-parse --verify HEAD >/dev/null 2>&1; then
    git -C "$RUSTY_V8_DIR" fetch --depth 1 origin "$RUSTY_V8_REVISION"
    git -C "$RUSTY_V8_DIR" checkout --detach FETCH_HEAD
  fi
  if [[ "$CODEX_VERSION" == "0.179.0" &&
        "$(git -C "$RUSTY_V8_DIR" rev-parse HEAD)" != "$RUSTY_V8_REVISION" ]]; then
    echo "unexpected rusty_v8 checkout in $RUSTY_V8_DIR" >&2
    exit 1
  fi
  log "Initialising rusty_v8 submodules"
  cd "$RUSTY_V8_DIR"
  submodules=(
    build buildtools v8 tools/clang
    third_party/icu third_party/abseil-cpp
    third_party/libc++/src third_party/libc++abi/src third_party/libunwind/src
    third_party/fp16/src third_party/highway/src third_party/dragonbox/src
    third_party/fast_float/src third_party/simdutf third_party/rust
    third_party/jinja2 third_party/markupsafe third_party/partition_alloc
    third_party/llvm-libc/src
  )
  for sm in "${submodules[@]}"; do
    if [[ ! -e "$sm/.codex-source-ready" ]]; then
      if ! git submodule update --init --depth 1 "$sm"; then
        log "Retrying full submodule fetch: $sm"
        git submodule update --init "$sm"
      fi
    fi
  done
  cd "$REPO_ROOT"
fi

seccompiler_tarball="$CACHE_ROOT/seccompiler-${SECCOMPILER_VERSION}.tar.gz"
if [[ ! -f "$seccompiler_tarball" ]]; then
  log "Downloading seccompiler ${SECCOMPILER_VERSION} crate"
  curl -fL --retry 4 "$SECCOMPILER_CRATE_URL" -o "$seccompiler_tarball"
fi

if [[ ! -d "$SECCOMPILER_SRC_DIR" ]]; then
  log "Extracting seccompiler to $SECCOMPILER_SRC_DIR"
  mkdir -p "$SECCOMPILER_SRC_DIR"
  tar -xzf "$seccompiler_tarball" --strip-components=1 -C "$SECCOMPILER_SRC_DIR"
fi

ensure_git_dependency() {
  local path=$1 url=$2 revision=$3
  local marker="$path/.codex-source-ready"
  if [[ -f "$marker" ]] && grep -Fxq "$revision" "$marker"; then
    return
  fi

  # Older build caches used an unversioned marker after stripping .git. Keep
  # that snapshot as a rollback aid, but never silently reuse it for a newer
  # pinned revision.
  if [[ -e "$path" && ! -d "$path/.git" ]]; then
    local stale_path="${path}.stale.$(date -u +%Y%m%dT%H%M%SZ)"
    log "Preserving stale dependency snapshot: $path -> $stale_path"
    mv "$path" "$stale_path"
  fi

  if [[ ! -d "$path/.git" ]]; then
    git init -q "$path"
    git -C "$path" remote add origin "$url"
  fi
  if [[ -n "$(git -C "$path" status --porcelain)" ]]; then
    echo "refusing to replace modified dependency checkout: $path" >&2
    exit 1
  fi
  if ! git -C "$path" cat-file -e "$revision^{commit}" 2>/dev/null; then
    git -C "$path" fetch --depth 1 origin "$revision"
  fi
  git -C "$path" checkout --detach "$revision"
  printf '%s\n' "$revision" > "$marker"
}

if [[ "$CODEX_VERSION" == "0.179.0" ]]; then
  crossterm_revision=dba8a0c326f197ff20ad2653cbecd736eb8374d0
  tokio_revision=7a920470d62138955446b64220c7609e46ad770e
  tungstenite_revision=e19950ef7828cb311e6d51a6bedcebf0192e055c
  mxc_revision=c66201839d63cae2239db5e92f1f1d6076cf5181
  rmcp_revision=3a03a8418e431cea9329c0956e4f680c99e6047b
  ensure_git_dependency "$SQLX_SRC_DIR" https://github.com/transact-rs/sqlx \
    10462fa4414c6c7f1ed1d39bb31678e3b726878c
else
  crossterm_revision=45fecb9508105988f42fe6ff0441783ed3717f92
  if [[ "$CODEX_VERSION" == "0.162.1" ]]; then
    crossterm_revision=ed1cdab335221515706178d68495bba2aed1924f
  fi
  tokio_revision=0e5b2d73aa18dd9f0a50ee9ff199d5aef7594186
  tungstenite_revision=4fffad30fe373adbdcffab9545e9e9bf4f2fc19f
  mxc_revision=6cd3d58f05d3447e67109cfb75e042803b843ca4
  rmcp_revision=3e636cab26c013eca5131103c03d20237f12c4df
fi
ensure_git_dependency "$CROSSTERM_SRC_DIR" \
  https://github.com/openai-oss-forks/crossterm \
  "$crossterm_revision"
ensure_git_dependency "$NUCLEO_SRC_DIR" \
  https://github.com/helix-editor/nucleo.git \
  4253de9faabb4e5c6d81d946a5e35a90f87347ee
ensure_git_dependency "$RULES_RUST_SRC_DIR" \
  https://github.com/dzbarsky/rules_rust \
  b56cbaa8465e74127f1ea216f813cd377295ad81
ensure_git_dependency "$TOKIO_TUNGSTENITE_SRC_DIR" \
  https://github.com/openai-oss-forks/tokio-tungstenite \
  "$tokio_revision"
ensure_git_dependency "$TUNGSTENITE_SRC_DIR" \
  https://github.com/openai-oss-forks/tungstenite-rs \
  "$tungstenite_revision"

if [[ "$CODEX_VERSION" == "0.162.1" || "$CODEX_VERSION" == "0.179.0" ]]; then
  ensure_git_dependency "$MXC_SRC_DIR" https://github.com/microsoft/mxc \
    "$mxc_revision"
  ensure_git_dependency "$H3_SRC_DIR" https://github.com/hyperium/h3 \
    e07e69412876f7e26f026bd75a48b2704d8c8283
  ensure_git_dependency "$RMCP_SRC_DIR" https://github.com/modelcontextprotocol/rust-sdk \
    "$rmcp_revision"
fi

log "Sources ready"
log "  Codex:       $CODEX_SRC_DIR"
log "  rusty_v8:    $RUSTY_V8_DIR"
log "  seccompiler: $SECCOMPILER_SRC_DIR"
log "  git deps:    $GIT_DEPS_ROOT"
