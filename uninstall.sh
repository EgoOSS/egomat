#!/usr/bin/env bash
# egomat — uninstaller. Removes only paths recorded by install.sh.
#
# SPDX-License-Identifier: MIT

set -o pipefail

MODE=user
PREFIX_ARG=""
PREFIX_EXPLICIT=0
DRY=0

warn() { printf 'uninstall.sh: %s\n' "$*" >&2; }
say() { printf '%s\n' "$*"; }

capture_path_to() {
  local _capture_var=$1 _capture_value
  shift
  _capture_value=$("$@" && printf '\001') || return 1
  _capture_value=${_capture_value%$'\001'}
  _capture_value=${_capture_value%$'\n'}
  printf -v "$_capture_var" '%s' "$_capture_value"
}

usage() {
  cat <<'EOF'
Usage: ./uninstall.sh [options]

  --user              remove the current user's installation (default)
  --system            remove the /usr/local installation
  --prefix DIR        remove the installation under DIR
  -n, --dry-run       print what would be removed, change nothing
  -h, --help          show this text
EOF
}

while [ $# -gt 0 ]; do
  case $1 in
    --user)   MODE=user; shift ;;
    --system) MODE=system; shift ;;
    --prefix)
      [ $# -ge 2 ] && [ -n "$2" ] || { warn "--prefix needs a value"; exit 2; }
      PREFIX_ARG=$2; PREFIX_EXPLICIT=1; shift 2 ;;
    --prefix=*)
      [ -n "${1#*=}" ] || { warn "--prefix needs a value"; exit 2; }
      PREFIX_ARG=${1#*=}; PREFIX_EXPLICIT=1; shift ;;
    -n|--dry-run) DRY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) warn "unknown option: $1"; usage >&2; exit 2 ;;
  esac
done

if [ "$MODE" = system ]; then
  PREFIX=${PREFIX_ARG:-/usr/local}
else
  if [ -z "$PREFIX_ARG" ] && [ -z "${HOME:-}" ]; then
    warn "HOME is not set; pass --prefix DIR"
    exit 1
  fi
  PREFIX=${PREFIX_ARG:-$HOME/.local}
fi
PREFIX=${PREFIX%/}
[ -n "$PREFIX" ] || PREFIX=/
capture_path_to PREFIX realpath -m -- "$PREFIX" || { warn "could not resolve install prefix"; exit 1; }

if [ "$MODE" = system ] || [ "$PREFIX_EXPLICIT" -eq 1 ]; then
  DATA_HOME="$PREFIX/share"
else
  DATA_HOME="${XDG_DATA_HOME:-$PREFIX/share}"
fi
if [ -z "${XDG_CONFIG_HOME:-}" ] && [ -z "${HOME:-}" ]; then
  CONFIG_HOME="$PREFIX/config"
else
  CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
fi
capture_path_to DATA_HOME realpath -m -- "$DATA_HOME" || { warn "could not resolve data directory"; exit 1; }
capture_path_to CONFIG_HOME realpath -m -- "$CONFIG_HOME" || { warn "could not resolve config directory"; exit 1; }
for _chk in "$PREFIX" "$DATA_HOME" "$CONFIG_HOME"; do
  if [ "$(printf '%s' "$_chk" | LC_ALL=C tr -d '\000-\037\177')" != "$_chk" ]; then
    warn "install path must not contain control characters"
    exit 1
  fi
done
unset _chk

MANIFEST="$PREFIX/lib/egomat/.egomat-manifest"

path_within() {
  local path=$1 root=$2
  if [ "$root" = / ]; then
    [[ "$path" = /* ]]
  else
    [[ "$path" = "$root" || "$path" = "$root/"* ]]
  fi
}

# True when $1 may be removed. On success sets _SAFE_RESOLVED to the
# resolved path to actually remove: the manifest names literal paths, so
# resolving before the removal keeps a symlinked directory swapped in at
# the last moment from redirecting rm or rmdir somewhere else (rm would
# only remove a symlink at the final component, but a redirected parent
# would move the whole removal).
safe_path() {
  local path=$1 parent base resolved_parent candidate root resolved_root
  case "$path" in
    /*) ;;
    *) return 1 ;;
  esac
  parent=${path%/*}
  base=${path##*/}
  [ -n "$parent" ] || parent=/
  case "$base" in
    ''|.|..) return 1 ;;
  esac
  capture_path_to resolved_parent realpath -m -- "$parent" || return 1
  if [ "$resolved_parent" = / ]; then
    candidate="/$base"
  else
    candidate="$resolved_parent/$base"
  fi

  local -a roots=("$PREFIX")
  if [ "$MODE" = user ] && [ "$PREFIX_EXPLICIT" -eq 0 ]; then
    roots+=("$DATA_HOME" "$CONFIG_HOME")
  fi
  for root in "${roots[@]}"; do
    capture_path_to resolved_root realpath -m -- "$root" || continue
    if path_within "$candidate" "$resolved_root"; then
      _SAFE_RESOLVED=$candidate
      return 0
    fi
  done
  return 1
}

say "Uninstalling egomat from $PREFIX"
if [ ! -f "$MANIFEST" ] || [ -L "$MANIFEST" ]; then
  warn "no install manifest found at $MANIFEST; reinstall with install.sh before uninstalling"
  say "Done."
  exit 0
fi

declare -a files=() dirs=()
kind=""
path=""
while IFS= read -r -d '' kind && IFS= read -r -d '' path; do
  case "$kind" in
    F|D) ;;
    *) warn "ignoring an unknown manifest record"; continue ;;
  esac
  # The installer can only record control-character-free paths (it
  # refuses such prefixes), so a record carrying them is tampered or
  # damaged. Ignore it instead of printing a name that could repaint the
  # terminal or forge a log line.
  if [ "$(printf '%s' "$path" | LC_ALL=C tr -d '\000-\037\177')" != "$path" ]; then
    warn "ignoring a manifest record with control characters in its path"
    continue
  fi
  case "$kind" in
    F) files+=("$path") ;;
    D) dirs+=("$path") ;;
  esac
done < "$MANIFEST"

remove_file() {
  local path=$1
  if [ ! -e "$path" ] && [ ! -L "$path" ]; then
    return 0
  fi
  if ! safe_path "$path"; then
    warn "skipping path outside the managed install roots: $path"
    return 1
  fi
  if [ "$DRY" -eq 1 ]; then
    printf '   - %s\n' "$path"
    return 0
  fi
  rm -f -- "$_SAFE_RESOLVED" || { warn "could not remove file: $path"; return 1; }
}

remove_dir() {
  local path=$1
  if [ -L "$path" ] || [ ! -d "$path" ]; then
    return 0
  fi
  if ! safe_path "$path"; then
    warn "skipping directory outside the managed install roots: $path"
    return 1
  fi
  if [ "$DRY" -eq 1 ]; then
    printf '   - %s/\n' "$path"
    return 0
  fi
  rmdir -- "$_SAFE_RESOLVED" 2>/dev/null || :
}

clean=0
for path in "${files[@]}"; do
  [ "$path" = "$MANIFEST" ] && continue
  remove_file "$path" || clean=1
done
if [ "$clean" -eq 0 ]; then
  remove_file "$MANIFEST" || clean=1
fi
if [ "$clean" -eq 0 ] || [ "$DRY" -eq 1 ]; then
  for ((i=${#dirs[@]} - 1; i >= 0; i--)); do
    remove_dir "${dirs[i]}" || :
  done
elif [ "$DRY" -eq 0 ]; then
  warn "keeping the install manifest so uninstall can be retried"
fi

if [ "$DRY" -eq 0 ] && command -v update-desktop-database >/dev/null 2>&1; then
  if path_within "$DATA_HOME/applications" "$PREFIX" || { [ "$MODE" = user ] && [ "$PREFIX_EXPLICIT" -eq 0 ]; }; then
    update-desktop-database "$DATA_HOME/applications" >/dev/null 2>&1
  fi
fi

if [ "$DRY" -eq 0 ] && [ "$clean" -ne 0 ]; then
  exit 1
fi
say "Done."
