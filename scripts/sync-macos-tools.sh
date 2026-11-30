#!/bin/bash
set -uo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." > /dev/null && pwd -P)" || exit 1
BREWFILE="$REPO_ROOT/bootstrap/macos.Brewfile"
export PATH="$HOME/.local/bin:$PATH"

if [ "$#" -eq 1 ] && [ "$1" = --dry-run ]; then
  printf 'Would run brew bundle --file=%q --no-upgrade (preserving existing apps)\n' "$BREWFILE"
  cat <<'EOF'
Would check uv tools: scrapling[shell], agent-reach, twitter-cli
Would check Playwright Chromium for Scrapling
Would check pipx tools: bilibili-cli, twscrape
Would check global npm package: @jackwener/opencli
Would check standalone commands: agy, magpie, codegraph
EOF
  exit 0
fi
if [ "$#" -ne 0 ]; then
  echo "Usage: $0 [--dry-run]" >&2
  exit 2
fi
if [ "$(uname -s)" != Darwin ]; then
  echo "Error: tool synchronization requires macOS." >&2
  exit 1
fi

app_path() {
  local app
  for app in "/Applications/$1.app" "$HOME/Applications/$1.app"; do
    if [ -d "$app" ]; then
      printf '%s\n' "$app"
      return 0
    fi
  done
  return 1
}

sync_brew() {
  local entry skip="${HOMEBREW_BUNDLE_CASK_SKIP:-}"
  # Some GUI apps may already be installed outside Homebrew.
  for entry in 'clash-party:Clash Party' 'clash-party:Mihomo Party' 'ghostty:Ghostty' \
    'herdr-app:Herdr' 'magpie:magpie' 'notunes:noTunes' 'obsidian:Obsidian' 'tailscale-app:Tailscale'; do
    if app_path "${entry#*:}" > /dev/null; then
      skip="${skip:+$skip }${entry%%:*}"
    fi
  done
  HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_BUNDLE_CASK_SKIP="$skip" \
    brew bundle --file="$BREWFILE" --no-upgrade
}

sync_chromium() {
  local python locations location
  python="$(uv tool dir)/scrapling/bin/python" || return 1
  locations="$("$python" -m playwright install chromium --dry-run | awk 'sub(/^ *Install location: +/, "")')" || return 1
  if [ -z "$locations" ]; then
    echo "Error: Playwright reported no Chromium installation paths." >&2
    return 1
  fi
  while IFS= read -r location; do
    if [ ! -f "$location/INSTALLATION_COMPLETE" ]; then
      PLAYWRIGHT_SKIP_BROWSER_GC=1 "$python" -m playwright install chromium || return 1
      break
    fi
  done <<< "$locations"
  # Scrapling's installer otherwise tries to provision system dependencies.
  "$python" - <<'PY'
from pathlib import Path
import scrapling

marker = Path(scrapling.__file__).with_name(".scrapling_dependencies_installed")
try:
    marker.touch(exist_ok=False)
except FileExistsError:
    pass
PY
}

sync_uv() {
  local installed status=0
  installed="$(uv tool list)" || return 1
  if ! printf '%s\n' "$installed" | grep -q '^scrapling '; then
    uv tool install 'scrapling[shell]' || status=1
  fi
  if [ "$status" -eq 0 ]; then
    sync_chromium || status=1
  fi
  if ! printf '%s\n' "$installed" | grep -q '^agent-reach '; then
    uv tool install 'https://github.com/Panniantong/Agent-Reach/releases/latest/download/agent-reach.zip' || status=1
  fi
  if ! printf '%s\n' "$installed" | grep -q '^twitter-cli '; then
    uv tool install twitter-cli || status=1
  fi
  return "$status"
}

sync_pipx() {
  local installed package status=0
  installed="$(pipx list --short --skip-maintenance)" || return 1
  for package in bilibili-cli twscrape; do
    if ! printf '%s\n' "$installed" | grep -q "^$package "; then
      pipx install "$package" || status=1
    fi
  done
  return "$status"
}

sync_npm() {
  local installed
  installed="$(npm ls --global --depth=0 --parseable @jackwener/opencli)" || return 1
  if ! printf '%s\n' "$installed" | grep -q '/@jackwener/opencli$'; then
    npm install -g @jackwener/opencli
  fi
}

sync_standalone() {
  local tool="$1" url="$2" shell="$3" installer
  if command -v "$tool" > /dev/null 2>&1; then
    return 0
  fi
  installer="$(curl -fsSL "$url")" || return 1
  "$shell" -c "$installer" || return 1
  command -v "$tool" > /dev/null 2>&1
}

sync_magpie() {
  local app
  if command -v magpie > /dev/null 2>&1; then
    return 0
  fi
  if app="$(app_path magpie)"; then
    # The cask installs the app. Its CLI is the executable inside the bundle.
    [ -x "$app/Contents/MacOS/magpie" ] || return 1
    mkdir -p "$HOME/.local/bin" && ln -s "$app/Contents/MacOS/magpie" "$HOME/.local/bin/magpie"
  else
    sync_standalone magpie https://usemagpie.ai/install.sh /bin/sh
  fi
}

status=0
step() {
  local label="$1"
  shift
  printf '\n>>> %s\n' "$label"
  if ! "$@"; then
    printf '    Failed to synchronize %s.\n' "$label" >&2
    status=1
  fi
}

step 'Homebrew packages' sync_brew
step 'uv tools and Playwright Chromium' sync_uv
step 'pipx tools' sync_pipx
step 'global npm package' sync_npm
step 'Antigravity CLI' sync_standalone agy https://antigravity.google/cli/install.sh /bin/bash
step 'Magpie CLI' sync_magpie
step 'CodeGraph' sync_standalone codegraph https://raw.githubusercontent.com/colbymchenry/codegraph/main/install.sh /bin/sh
exit "$status"
