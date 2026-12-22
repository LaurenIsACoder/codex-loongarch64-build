#!/usr/bin/env bash
set -euo pipefail

REPO_SLUG=${CODEX_LOONGARCH_REPO:-LaurenIsACoder/codex-loongarch64-build}
RELEASE=${CODEX_RELEASE:-latest}
INSTALL_ROOT=${CODEX_INSTALL_ROOT:-/opt/codex-loongarch64}
BIN_LINK=${CODEX_BIN_LINK:-/usr/local/bin/codex}
FORCE=${CODEX_FORCE_INSTALL:-0}
PROXY=${CODEX_PROXY:-}

PACKAGE_ASSET=${CODEX_PACKAGE_ASSET:-codex-package-loongarch64-unknown-linux-musl.tar.gz}
CHECKSUM_ASSET=codex-package_SHA256SUMS

tmp_dir=""

step() {
  printf '==> %s
' "$1"
}

fail() {
  printf 'ERROR: %s
' "$1" >&2
  exit 1
}

require_root() {
  if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    fail "Please run this installer as root, for example: curl -fsSL <url> | sudo bash"
  fi
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || fail "missing required command: $1"
}

normalize_release() {
  case "$1" in
    ''|latest)
      printf 'latest
'
      ;;
    v*)
      printf '%s
' "$1"
      ;;
    *)
      printf 'v%s
' "$1"
      ;;
  esac
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --release)
        [[ $# -ge 2 ]] || fail "--release requires a value"
        RELEASE="$2"
        shift 2
        ;;
      --install-root)
        [[ $# -ge 2 ]] || fail "--install-root requires a value"
        INSTALL_ROOT="$2"
        shift 2
        ;;
      --bin-link)
        [[ $# -ge 2 ]] || fail "--bin-link requires a value"
        BIN_LINK="$2"
        shift 2
        ;;
      --repo)
        [[ $# -ge 2 ]] || fail "--repo requires a value"
        REPO_SLUG="$2"
        shift 2
        ;;
      --proxy)
        [[ $# -ge 2 ]] || fail "--proxy requires a value"
        PROXY="$2"
        shift 2
        ;;
      --force)
        FORCE=1
        shift
        ;;
      -h|--help)
        cat <<EOF
Usage: install-system.sh [--release TAG] [--install-root DIR] [--bin-link PATH] [--repo OWNER/REPO] [--proxy URL] [--force]

Options:
  --release TAG       Install a specific GitHub release tag
  --install-root DIR  Installation directory (default: /opt/codex-loongarch64)
  --bin-link PATH     Symlink path for the codex command (default: /usr/local/bin/codex)
  --repo OWNER/REPO   GitHub repository slug (default: LaurenIsACoder/codex-loongarch64-build)
  --proxy URL         HTTP(S) proxy for curl (optional: auto-detected)
  --force             Overwrite existing installation

Examples:
  curl -fsSL https://raw.githubusercontent.com/LaurenIsACoder/codex-loongarch64-build/main/scripts/install-system.sh | sudo bash
  curl -fsSL https://raw.githubusercontent.com/LaurenIsACoder/codex-loongarch64-build/main/scripts/install-system.sh | sudo bash -s -- --release v0.140.0-loongarch64.1
EOF
        exit 0
        ;;
      *)
        fail "unknown argument: $1"
        ;;
    esac
  done
}

check_host() {
  [[ $(uname -s) == Linux ]] || fail "this installer only supports Linux"
  case "$(uname -m)" in
    loongarch64|loong64) ;;
    *) fail "this installer only supports LoongArch64" ;;
  esac
}

resolve_proxy() {
  # --proxy flag takes highest priority.
  if [[ -n "${PROXY:-}" ]]; then
    printf '%s' "$PROXY"
    return
  fi
  # Check current environment (works with sudo -E or env_keep).
  if [[ -n "${https_proxy:-}" ]]; then
    printf '%s' "$https_proxy"
    return
  fi
  if [[ -n "${http_proxy:-}" ]]; then
    printf '%s' "$http_proxy"
    return
  fi
  if [[ -n "${all_proxy:-}" ]]; then
    printf '%s' "$all_proxy"
    return
  fi
  # Running under sudo: environment is stripped. Walk up to the user's
  # original shell via /proc and read its proxy env vars directly.
  if [[ -n "${SUDO_USER:-}" ]]; then
    local user_shell_pid user_proxy
    user_shell_pid=$(awk '/^PPid:/{print $2}' /proc/$PPID/status 2>/dev/null)
    if [[ -n "$user_shell_pid" ]] && [[ -r "/proc/$user_shell_pid/environ" ]]; then
      user_proxy=$(tr '\0' '\n' < "/proc/$user_shell_pid/environ" 2>/dev/null \
        | grep -E '^(https?_proxy|all_proxy)=' | head -1 | cut -d= -f2-)
      if [[ -n "$user_proxy" ]]; then
        printf '%s' "$user_proxy"
        return
      fi
    fi
  fi
}

curl_with_proxy() {
  local proxy
  proxy="$(resolve_proxy)"
  if [[ -n "$proxy" ]]; then
    curl --proxy "$proxy" "$@"
  else
    curl "$@"
  fi
}

latest_release_tag() {
  local url
  url=$(curl_with_proxy -fsSL -o /dev/null -w '%{url_effective}' "https://github.com/$REPO_SLUG/releases/latest")
  [[ -n "$url" ]] || fail "unable to resolve latest release URL"
  basename "$url"
}

release_tag() {
  local requested
  requested=$(normalize_release "$RELEASE")
  if [[ "$requested" == latest ]]; then
    latest_release_tag
  else
    printf '%s
' "$requested"
  fi
}

download_asset() {
  local tag="$1"
  local asset="$2"
  local out="$3"
  curl_with_proxy -fL "https://github.com/$REPO_SLUG/releases/download/$tag/$asset" -o "$out"
}

verify_package_archive() {
  local archive="$1"
  local listing
  listing=$(tar -tzf "$archive")
  if awk 'BEGIN { bad = 0 } /(^\/|(^|\/)\.\.($|\/))/ { print; bad = 1 } END { exit bad ? 0 : 1 }' <<<"$listing"; then
    fail "release package contains an unsafe path"
  fi
  for entry in \
    bin/codex \
    bin/codex-code-mode-host \
    codex-path/rg \
    codex-resources/bwrap \
    codex-package.json
  do
    grep -Fxq "$entry" <<<"$listing" || fail "release package is missing $entry"
  done
}

verify_release_tree() {
  local release_dir="$1"
  for entry in \
    bin/codex \
    bin/codex-code-mode-host \
    codex-path/rg \
    codex-resources/bwrap
  do
    [[ -x "$release_dir/$entry" ]] || fail "installed release has no executable $entry; retry with --force"
  done
  [[ -f "$release_dir/codex-package.json" ]] || fail "installed release has no codex-package.json; retry with --force"
  "$release_dir/bin/codex" --version >/dev/null
  "$release_dir/bin/codex-code-mode-host" --help >/dev/null
  if grep -q '"execServer"' "$release_dir/codex-package.json"; then
    "$release_dir/bin/codex-exec-server" --version >/dev/null
  fi
}

cleanup() {
  if [[ -n "${tmp_dir:-}" && -d "$tmp_dir" ]]; then
    rm -rf "$tmp_dir"
  fi
}

main() {
  parse_args "$@"
  require_root
  check_host
  require_cmd curl
  require_cmd tar
  require_cmd sha256sum
  require_cmd ln
  require_cmd install

  local tag release_dir current_link
  tag=$(release_tag)
  [[ "$tag" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] || fail "unsafe release tag: $tag"
  release_dir="$INSTALL_ROOT/releases/$tag"
  current_link="$INSTALL_ROOT/current"
  tmp_dir=$(mktemp -d)
  trap cleanup EXIT

  step "Installing Codex LoongArch64 release $tag"
  step "Downloading release assets"
  download_asset "$tag" "$PACKAGE_ASSET" "$tmp_dir/$PACKAGE_ASSET"
  download_asset "$tag" "$CHECKSUM_ASSET" "$tmp_dir/$CHECKSUM_ASSET"

  step "Verifying package checksum"
  (cd "$tmp_dir" && sha256sum -c "$CHECKSUM_ASSET")
  step "Checking required package companions"
  verify_package_archive "$tmp_dir/$PACKAGE_ASSET"

  mkdir -p "$INSTALL_ROOT/releases"
  if [[ -d "$release_dir" ]]; then
    if [[ "$FORCE" == 1 ]]; then
      rm -rf "$release_dir"
    else
      step "Release already exists at $release_dir; reusing it"
    fi
  fi

  if [[ ! -d "$release_dir" ]]; then
    mkdir -p "$release_dir"
    step "Extracting package to $release_dir"
    tar --no-same-owner -xzf "$tmp_dir/$PACKAGE_ASSET" -C "$release_dir"
  fi

  step "Verifying installed Codex and Code Mode host"
  verify_release_tree "$release_dir"

  ln -sfn "$release_dir" "$current_link"
  mkdir -p "$(dirname "$BIN_LINK")"
  ln -sfn "$current_link/bin/codex" "$BIN_LINK"

  step "Installed binary"
  "$BIN_LINK" --version

  cat <<EOF
Installed system-wide:
  package root: $release_dir
  current link: $current_link
  command path: $BIN_LINK

You can now run:
  codex --version
  codex

Project repository:
  https://github.com/LaurenIsACoder/codex-loongarch64-build
EOF
}

main "$@"
