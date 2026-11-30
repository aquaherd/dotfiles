#!/bin/sh
# Shared helpers for dotfiles install sub-scripts under .local/lib/install.
# Each flavor script sources this via: . "$(dirname "$0")/common.sh"

log()  { printf '%s\n' "==> $*"; }
warn() { printf '%s\n' "!! $*" >&2; }
die()  { printf '%s\n' "xx $*" >&2; exit 1; }
has()  { command -v "$1" >/dev/null 2>&1; }

# Detect a privilege-escalation command (prefer doas on Alpine, else sudo).
SUDO=""
detect_sudo() {
  [ -n "$SUDO" ] && return 0
  for s in doas sudo; do
    if has "$s"; then
      SUDO="$s"
      export SUDO
      return 0
    fi
  done
  warn "neither doas nor sudo found; assuming root or a sudo-less setup"
  SUDO=""
}

# Run a command as root when needed (no-op when already root).
as_root() {
  if [ "$(id -u)" -eq 0 ] || [ -z "$SUDO" ]; then
    "$@"
  else
    "$SUDO" "$@"
  fi
}

# Install the self-contained Linux release under /opt, outside package-managed
# directories, and expose its executable in the standard local binary directory.
install_neovim_tarball() (
  local os arch name url tmp src dest link stage
  os="$(uname -s)"
  arch="$(uname -m)"

  case "$os/$arch" in
    Linux/x86_64|Linux/amd64) name="nvim-linux-x86_64.tar.gz" ;;
    Linux/arm64|Linux/aarch64) name="nvim-linux-arm64.tar.gz" ;;
    *) die "no prebuilt Neovim tarball for $os/$arch" ;;
  esac

  dest="/opt/dotfiles-neovim"
  link="/usr/local/bin/nvim"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    if [ ! -d "$dest" ] || [ -L "$dest" ] || [ ! -f "$dest/.dotfiles-managed" ]; then
      die "refusing to replace unmanaged $dest"
    fi
  fi
  if [ -e "$link" ] || [ -L "$link" ]; then
    if [ ! -L "$link" ] || [ "$(readlink "$link")" != "$dest/bin/nvim" ]; then
      die "refusing to replace unmanaged $link"
    fi
  fi

  url="https://github.com/neovim/neovim/releases/latest/download/$name"
  tmp="$(mktemp -d)"
  stage=""
  trap 'rm -rf "$tmp"; if [ -n "$stage" ]; then as_root rm -rf "$stage"; fi' EXIT

  log "downloading Neovim ($name)"
  curl -fsSL --retry 3 -o "$tmp/$name" "$url" || die "download failed: $url"

  log "extracting Neovim"
  tar -xzf "$tmp/$name" -C "$tmp"
  src="$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
  [ -n "$src" ] && [ -x "$src/bin/nvim" ] || die "unexpected tarball layout (missing bin/nvim)"

  as_root mkdir -p /opt /usr/local/bin
  stage="$(as_root mktemp -d /opt/dotfiles-neovim.XXXXXX)"
  as_root chmod 755 "$stage"
  as_root cp -R "$src/." "$stage/"
  as_root touch "$stage/.dotfiles-managed"
  if [ -d "$dest" ]; then
    as_root rm -rf "$dest"
  fi
  as_root mv "$stage" "$dest"
  stage=""
  as_root ln -sfn "$dest/bin/nvim" "$link"

  # Remove only the symlink created by the previous per-user installer.
  if [ -L "$HOME/.local/bin/nvim" ] &&
     [ "$(readlink "$HOME/.local/bin/nvim")" = "$HOME/.local/opt/nvim/bin/nvim" ]; then
    rm "$HOME/.local/bin/nvim"
  fi
  log "installed $link -> $dest/bin/nvim"
)

# Login shells inherit these defaults; users can still override them themselves.
configure_neovim_environment() {
  local nvim="$1"
  [ -x "$nvim" ] || die "Neovim executable not found: $nvim"
  as_root mkdir -p /etc/profile.d
  printf "export EDITOR='%s'\nexport VISUAL='%s'\n" "$nvim" "$nvim" |
    as_root tee /etc/profile.d/dotfiles-neovim.sh >/dev/null
  log "configured system-wide login shell editor defaults"
}
