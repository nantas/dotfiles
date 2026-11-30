#!/bin/bash
# Bootstrap a bare Mac with Homebrew already on PATH (https://brew.sh).
#   bash -c "$(curl -fsLS https://raw.githubusercontent.com/nantas/dotfiles/main/bootstrap/macos.sh)"
set -uo pipefail

REPO_SSH="${REPO_SSH:-git@github.com:nantas/dotfiles.git}"
REPO_HTTPS="${REPO_HTTPS:-https://github.com/nantas/dotfiles.git}"
SRC_DIR="${SRC_DIR:-$HOME/projects/dotfiles}"
CONFIG_DIR="$HOME/.config/chezmoi"

FAILED_STEPS=()

step() {
  local name="$1"
  shift
  local rc=0
  echo ""
  echo ">>> $name"
  "$@" || rc=$?
  if [ "$rc" -eq 0 ]; then
    echo "    ok"
  else
    FAILED_STEPS+=("$name")
    echo "    FAILED (exit $rc); continuing" >&2
  fi
  return 0
}

# Hard dependency: without chezmoi nothing after this can run.
step_required() {
  local name="$1"
  shift
  echo ""
  echo ">>> $name"
  if ! "$@"; then
    echo "    FAILED; cannot continue" >&2
    exit 1
  fi
  echo "    ok"
}

summary() {
  echo ""
  echo "=========================================="
  if [ "${#FAILED_STEPS[@]}" -eq 0 ]; then
    echo ">>> All steps completed."
    return 0
  fi
  echo ">>> Finished with ${#FAILED_STEPS[@]} failed step(s):"
  local s
  for s in "${FAILED_STEPS[@]}"; do
    echo "      - $s"
  done
  echo ""
  echo "    Fix these and re-run; every step is idempotent."
  return 1
}

require() {
  local tool
  for tool in "$@"; do
    if ! command -v "$tool" > /dev/null 2>&1; then
      echo "Error: $tool is required but not installed." >&2
      exit 1
    fi
  done
}

# ==========================================
# Steps
# ==========================================

# Homebrew is the package manager and the source of the zsh below; it cannot
# install itself. The two prefixes cover Apple Silicon and Intel.
ensure_brew() {
  if command -v brew > /dev/null 2>&1; then
    echo "    brew: $(command -v brew)"
    return 0
  fi
  local prefix
  for prefix in /opt/homebrew /usr/local; do
    if [ -x "$prefix/bin/brew" ]; then
      echo "    brew found at $prefix/bin/brew; add it to PATH and re-run" >&2
      return 1
    fi
  done
  echo "    brew is not installed; install it from https://brew.sh and re-run." >&2
  return 1
}

install_chezmoi() {
  if command -v chezmoi > /dev/null 2>&1; then
    echo "    chezmoi: $(chezmoi --version | head -1)"
    return 0
  fi
  brew install chezmoi
}

ensure_repo() {
  if [ -d "$SRC_DIR/.git" ]; then
    echo "    updating $SRC_DIR"
    git -C "$SRC_DIR" pull --ff-only || echo "    pull skipped (local changes or no network)"
    return 0
  fi
  mkdir -p "$(dirname "$SRC_DIR")"
  echo "    cloning into $SRC_DIR"
  # Keep SSH non-interactive so HTTPS can take over when SSH fails.
  if GIT_SSH_COMMAND="ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new" \
    git clone "$REPO_SSH" "$SRC_DIR" 2> /dev/null; then
    return 0
  fi
  echo "    SSH clone failed, retrying over HTTPS"
  git clone "$REPO_HTTPS" "$SRC_DIR"
}

write_chezmoi_config() {
  # Point chezmoi at the checkout outside its default source directory.
  mkdir -p "$CONFIG_DIR"
  if [ -f "$CONFIG_DIR/chezmoi.toml" ]; then
    echo "    keeping existing $CONFIG_DIR/chezmoi.toml"
    grep -q '^sourceDir' "$CONFIG_DIR/chezmoi.toml" \
      || echo "    warning: it has no sourceDir; chezmoi may not find $SRC_DIR" >&2
    return 0
  fi
  cat > "$CONFIG_DIR/chezmoi.toml" << EOF
sourceDir = "$SRC_DIR"
EOF
  echo "    wrote $CONFIG_DIR/chezmoi.toml (sourceDir = $SRC_DIR)"
}

# chsh needs a terminal and accepts only shells listed in /etc/shells.
set_default_shell() {
  local zsh
  zsh="$(brew --prefix)/bin/zsh"
  if [ ! -x "$zsh" ]; then
    echo "    $zsh is missing (see the tool synchronization step above); skipping." >&2
    return 1
  fi
  if [ "${SHELL:-}" = "$zsh" ]; then
    echo "    $zsh is already the default shell."
    return 0
  fi
  if ! grep -qx "$zsh" /etc/shells; then
    echo "    Adding $zsh to /etc/shells (needs sudo)..."
    echo "$zsh" | sudo tee -a /etc/shells > /dev/null || return 1
  fi
  echo "    Changing default shell to $zsh..."
  chsh -s "$zsh"
}

# ==========================================
# Run
# ==========================================

echo ">>> dotfiles bootstrap (macOS)"
echo "    repo:      $REPO_SSH"
echo "    sourceDir: $SRC_DIR"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "Error: this bootstrap targets macOS; use bootstrap/arch.sh on Linux." >&2
  exit 1
fi

require git curl

step_required "Homebrew" ensure_brew
step_required "install chezmoi" install_chezmoi
step_required "clone/update dotfiles" ensure_repo
step_required "configure chezmoi sourceDir" write_chezmoi_config

step "synchronize macOS tools" "$SRC_DIR/scripts/sync-macos-tools.sh"
step "default shell (zsh)" set_default_shell

step_required "chezmoi init --apply" chezmoi init --apply

summary || exit 1
echo ""
echo ">>> Restart your terminal for the new login shell and the zsh config."
echo "    From now on 'chezmoi apply' needs no root and works without a terminal."
