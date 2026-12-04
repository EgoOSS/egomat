#!/usr/bin/env bash
# egomat — installer.
#
# Installs the CLI into a private library directory, puts a link on PATH and
# writes the KDE service menu plus the freedesktop file-manager actions.
#
# SPDX-License-Identifier: MIT

set -o pipefail

# SRC is resolved with cd below, through a possibly relative invocation
# ("checkout/install.sh"). Clear CDPATH first: a CDPATH entry that happens to
# hold the same directory name would otherwise send that cd to another tree
# and install that tree's payload instead of this checkout.
unset CDPATH

# Everything this installer creates gets a fixed mode (0755/0644, the
# manifest 0600). Pin the umask anyway so the directories mkdir creates
# do not depend on the caller's: a root install run with umask 000 must
# not leave world-writable directories behind.
umask 022

SRC=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
GUI_MODULE=github.com/egooss/egomat-gui

MODE=user
PREFIX_ARG=""
PREFIX_EXPLICIT=0
DRY=0
DO_KDE=1
DO_FM=1
DO_APP=1
DO_GUI=0
DO_COMPLETIONS=1

have() { command -v -- "$1" >/dev/null 2>&1; }

say() { printf '%s\n' "$*"; }

warn() { printf 'install.sh: %s\n' "$*" >&2; }

capture_path_to() {
  local _capture_var=$1 _capture_value
  shift
  _capture_value=$("$@" && printf '\001') || return 1
  _capture_value=${_capture_value%$'\001'}
  _capture_value=${_capture_value%$'\n'}
  printf -v "$_capture_var" '%s' "$_capture_value"
}

dirname_of() {
  local d
  case $1 in
    */*)
      d=${1%/*}
      [ -n "$d" ] || d=/
      printf '%s\n' "$d"
      ;;
    *) printf '.\n' ;;
  esac
}

usage() {
  cat <<'EOF'
Usage: ./install.sh [options]

  --user              install for the current user (default)
  --system            install into /usr/local (needs write access)
  --prefix DIR        install under DIR (DIR/bin, DIR/lib, DIR/share)
  --no-kde            skip the KDE/Dolphin service menu
  --no-freedesktop    skip the Nautilus, Nemo, Thunar and Caja actions
  --no-app            skip the application-menu entry and the icon
  --no-completions    skip the Bash, Zsh and Fish completions
  --gui               build and install egomat-gui (needs Go and ../egomat-gui)
  -n, --dry-run       print what would be done, change nothing
  -h, --help          show this text

Uninstall with ./uninstall.sh and the same --user/--system/--prefix options.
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
    --no-kde)         DO_KDE=0; shift ;;
    --no-freedesktop) DO_FM=0; shift ;;
    --no-app)         DO_APP=0; shift ;;
    --no-completions) DO_COMPLETIONS=0; shift ;;
    --gui)            DO_GUI=1; shift ;;
    --no-gui)         DO_GUI=0; shift ;;
    -n|--dry-run)     DRY=1; shift ;;
    -h|--help)        usage; exit 0 ;;
    *) warn "unknown option: $1"; usage >&2; exit 2 ;;
  esac
done

# ---------------------------------------------------------------------------
# Layout
# ---------------------------------------------------------------------------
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

if [ "$MODE" = system ] || [ "$PREFIX_EXPLICIT" -eq 1 ]; then
  DATA_HOME="$PREFIX/share"
else
  DATA_HOME="${XDG_DATA_HOME:-$PREFIX/share}"
fi
if [ -z "${XDG_CONFIG_HOME:-}" ] && [ -z "${HOME:-}" ]; then
  if [ "$MODE" = user ] && [ "$PREFIX_EXPLICIT" -eq 0 ]; then
    warn "HOME is not set; pass --prefix DIR"
    exit 1
  fi
  CONFIG_HOME="$PREFIX/config"
else
  CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
fi

capture_path_to PREFIX realpath -m -- "$PREFIX" || { warn "could not resolve install prefix"; exit 1; }
capture_path_to DATA_HOME realpath -m -- "$DATA_HOME" || { warn "could not resolve data directory"; exit 1; }
capture_path_to CONFIG_HOME realpath -m -- "$CONFIG_HOME" || { warn "could not resolve config directory"; exit 1; }
for _chk in "$PREFIX" "$DATA_HOME" "$CONFIG_HOME"; do
  if [ "$(printf '%s' "$_chk" | LC_ALL=C tr -d '\000-\037\177')" != "$_chk" ]; then
    warn "install path must not contain control characters"
    exit 1
  fi
done
unset _chk
BIN="$PREFIX/bin"
LIB="$PREFIX/lib/egomat"
EGOMAT="$BIN/egomat"
EGOMAT_GUI="$BIN/egomat-gui"
MANIFEST="$LIB/.egomat-manifest"

VERSION=$(sed -n 's/^EGOMAT_VERSION="\([^"]*\)".*/\1/p' "$SRC/lib/egomat-common.sh" 2>/dev/null | head -n 1)
# The version ends up in generated menu files; keep it to plain identifier
# characters so a damaged checkout cannot inject control bytes there.
VERSION=${VERSION//[^A-Za-z0-9._+~-]/}
[ -n "$VERSION" ] || VERSION=0.0.0

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
# Escape a path for a double-quoted Exec= line in a .desktop/.nemo_action
# file: "%" becomes "%%" so field codes are not expanded, and shell-style
# specials inside double quotes are backslash-escaped so a prefix cannot break
# out of the quoted string or trigger expansion. Inserted literally.
esc_desktop() {
  local s=$1
  s=${s//\\/\\\\}   # backslash first (a path carrying "/\" must not lose it)
  s=${s//\"/\\\"}  # double quote
  s=${s//\`/\\\`}  # backtick
  s=${s//\$/\\$}    # dollar (no command/variable expansion)
  s=${s//%/%%}       # freedesktop field-code escape
  printf '%s' "$s"
}

# Escape a path for a double-quoted bash string ("@EGOMAT@") in shell scripts:
# backslash, double quote, backtick and "$" are escaped so a prefix cannot
# break out of the quotes or execute "$(...)" / "\`...\`" / "$name".
esc_shell() {
  local s=$1
  s=${s//\\/\\\\}   # backslash first
  s=${s//\"/\\\"}
  s=${s//\`/\\\`}
  s=${s//\$/\\$}
  printf '%s' "$s"
}

# substitute VAR KEY VALUE [KEY VALUE ...]: replace known @KEY@ tokens in VAR
# in a single pass. Values are inserted verbatim, and text inserted for one
# key is never scanned again for a later key: a prefix containing "@ACTION@"
# must stay literal in the generated file.
#
# The result goes back through printf -v instead of a nameref (local -n):
# namerefs need bash 4.3, while egomat supports bash 4.2 and up.
substitute() {
  local _var=$1 rest out="" pre key tail i found
  shift
  local -a keys=() values=()
  while [ $# -gt 1 ]; do
    keys+=("$1")
    values+=("$2")
    shift 2
  done
  rest=${!_var}
  while [ -n "$rest" ]; do
    case $rest in
      *@*) ;;
      *) out+=$rest; break ;;
    esac
    pre=${rest%%@*}
    out+=$pre
    rest=${rest#*@}
    case $rest in
      *@*)
        key=${rest%%@*}
        tail=${rest#*@}
        case $key in
          ''|*[!A-Z0-9_]*)
            # Not a placeholder (for example the @ in files[@]); emit the
            # at sign and keep scanning from the character after it.
            out+='@'
            continue
            ;;
        esac
        found=0
        for i in "${!keys[@]}"; do
          if [ "$key" = "${keys[i]}" ]; then
            out+=${values[i]}
            found=1
            break
          fi
        done
        [ "$found" -eq 1 ] || out+="@$key@"
        rest=$tail
        ;;
      *)
        out+='@'
        out+=$rest
        rest=""
        ;;
    esac
  done
  printf -v "$_var" '%s' "$out"
}

path_within() {
  local path=$1 root=$2
  if [ "$root" = / ]; then
    [[ "$path" = /* ]]
  else
    [[ "$path" = "$root" || "$path" = "$root/"* ]]
  fi
}

managed_path() {
  local path=$1
  path_within "$path" "$PREFIX" || path_within "$path" "$DATA_HOME" || path_within "$path" "$CONFIG_HOME"
}

# When the installer runs as root, every directory it writes through must
# be one that other accounts cannot modify: a directory another account
# can write to or rename entries in lets that account redirect what root
# installs (and what a later root-run uninstall removes). Shared sticky
# directories in the /tmp pattern are tolerated — the sticky bit stops
# other accounts from replacing entries that already exist — but every
# other directory must be owned by root and writable by root alone. This
# also refuses a root-run install into a user-owned tree; run the
# installer without sudo for a user install.
#
# The path is resolved first so a symlinked component is checked as the
# directory it really points at, and the whole resolved chain up to the
# filesystem root is examined. The root directory itself is exempt from
# the ownership rule (it cannot be replaced or renamed), but not from
# the writability rule.
dest_chain_ok() {
  [ "$EUID" -eq 0 ] || return 0
  local cur owner mode m
  capture_path_to cur realpath -m -- "$1" || return 1
  while :; do
    if [ -d "$cur" ]; then
      capture_path_to owner stat -L -c '%u' -- "$cur" || return 1
      capture_path_to mode stat -L -c '%a' -- "$cur" || return 1
      case $owner in ''|*[!0-9]*) warn "could not check the owner of: $cur"; return 1 ;; esac
      case $mode in ''|*[!0-7]*) warn "could not check the mode of: $cur"; return 1 ;; esac
      m=$((8#$mode))
      if [ $((m & 8#1002)) -ne $((8#1002)) ]; then
        # Not sticky and world-writable (the /tmp pattern): root alone
        # may write here.
        if [ $((m & 8#22)) -ne 0 ]; then
          warn "refusing to install as root through a directory other accounts can write: $cur"
          return 1
        fi
        if [ "$owner" != 0 ] && [ "$cur" != / ]; then
          warn "refusing to install as root through a directory owned by another account: $cur"
          return 1
        fi
      fi
    elif [ -e "$cur" ] || [ -L "$cur" ]; then
      warn "not a directory on the install path: $cur"
      return 1
    fi
    [ "$cur" = / ] && break
    cur=$(dirname_of "$cur")
  done
}

manifest_has() {
  local wanted_kind=$1 wanted_path=$2 kind path
  [ -f "$MANIFEST" ] || return 1
  while IFS= read -r -d '' kind && IFS= read -r -d '' path; do
    [ "$kind" = "$wanted_kind" ] && [ "$path" = "$wanted_path" ] && return 0
  done < "$MANIFEST"
  return 1
}

# The manifest tells uninstall which paths it may remove. Keep it private:
# a group- or world-writable manifest would let another account add paths to
# a root-run uninstall.
manifest_secure() {
  [ -f "$MANIFEST" ] && [ ! -L "$MANIFEST" ] || {
    warn "install manifest is not a regular file: $MANIFEST"
    return 1
  }
  chmod 0600 -- "$MANIFEST" 2>/dev/null || {
    warn "could not make the install manifest private: $MANIFEST"
    return 1
  }
}

record_path() {
  local kind=$1 path=$2 existing_kind existing_path
  [ "$DRY" -eq 1 ] && return 0
  if [ ! -e "$MANIFEST" ] && [ ! -L "$MANIFEST" ]; then
    ( umask 077; : > "$MANIFEST" ) || return 1
    printf 'F\0%s\0' "$MANIFEST" >> "$MANIFEST" || return 1
  elif [ -L "$MANIFEST" ] || [ ! -f "$MANIFEST" ]; then
    warn "install manifest is not a regular file: $MANIFEST"
    return 1
  fi
  manifest_secure || return 1
  while IFS= read -r -d '' existing_kind && IFS= read -r -d '' existing_path; do
    [ "$existing_kind" = "$kind" ] && [ "$existing_path" = "$path" ] && return 0
  done < "$MANIFEST"
  printf '%s\0%s\0' "$kind" "$path" >> "$MANIFEST"
}

init_manifest() {
  [ "$DRY" -eq 1 ] && return 0
  if [ ! -e "$MANIFEST" ] && [ ! -L "$MANIFEST" ]; then
    ( umask 077; : > "$MANIFEST" ) || return 1
    printf 'F\0%s\0' "$MANIFEST" >> "$MANIFEST" || return 1
  elif [ -L "$MANIFEST" ] || [ ! -f "$MANIFEST" ]; then
    warn "install manifest is not a regular file: $MANIFEST"
    return 1
  fi
  manifest_secure || return 1
  manifest_has F "$MANIFEST" || printf 'F\0%s\0' "$MANIFEST" >> "$MANIFEST"
}

ensure_dir() {
  local dir=$1 current=$1 parent path canonical i
  dest_chain_ok "$dir" || return 1
  local -a missing=()
  while [ ! -d "$current" ]; do
    if [ -e "$current" ] || [ -L "$current" ]; then
      warn "not a directory: $current"
      return 1
    fi
    missing+=("$current")
    parent=$(dirname_of "$current")
    [ "$parent" != "$current" ] || break
    current=$parent
  done
  [ "$DRY" -eq 1 ] && return 0
  # Resolve before mkdir: with a symlinked parent, mkdir can create the
  # directory outside the install roots before a post-create check notices.
  capture_path_to canonical realpath -m -- "$dir" || return 1
  if ! managed_path "$canonical"; then
    warn "refusing to follow symlink outside install tree: $dir"
    return 1
  fi
  mkdir -p -- "$dir" || return 1
  # Resolve again after creation to catch a path swapped in between.
  capture_path_to canonical realpath -m -- "$dir" || return 1
  if ! managed_path "$canonical"; then
    warn "refusing to follow symlink outside install tree: $dir"
    return 1
  fi
  for ((i=${#missing[@]} - 1; i >= 0; i--)); do
    path=${missing[i]}
    capture_path_to canonical realpath -m -- "$path" || return 1
    if managed_path "$canonical"; then
      record_path D "$canonical" || return 1
    fi
  done
}

record_installed_file() {
  local path=$1
  record_path F "$path"
}

# inst SOURCE DEST [MODE]
inst() {
  local src=$1 dst=$2 mode=${3:-0644}
  if [ "$DRY" -eq 1 ]; then
    printf '   + %s\n' "$dst"
    return 0
  fi
  if [ ! -f "$src" ]; then
    warn "missing file: $src"
    return 1
  fi
  # cp without -T copies *into* an existing directory, and the chmod below
  # would then change that directory's mode. Refuse instead of nesting a
  # second file (or trusting a directory planted where a file belongs).
  if [ -d "$dst" ] && [ ! -L "$dst" ]; then
    warn "refusing to replace a directory: $dst"
    return 1
  fi
  ensure_dir "$(dirname_of "$dst")" || return 1
  record_installed_file "$dst" || return 1
  # "egomat install" from an installed copy runs this script from the library
  # directory, so source and destination are the same file. Leave it in place:
  # cp --remove-destination would delete the source before reading it.
  if [ "$src" -ef "$dst" ] && [ ! -L "$dst" ]; then
    chmod "$mode" -- "$dst" || return 1
    return 0
  fi
  # --remove-destination replaces a symbolic link at the destination
  # instead of following it: a link planted in the install tree must not
  # redirect the write to a file elsewhere. -T keeps a directory at the
  # destination from turning the copy into a write inside that directory.
  cp -fT --remove-destination -- "$src" "$dst" || return 1
  chmod "$mode" -- "$dst" || return 1
}

# render SOURCE DEST [MODE] [KEY=VALUE ...]
render() {
  local src=$1 dst=$2 mode=${3:-0644}
  shift 3
  if [ "$DRY" -eq 1 ]; then
    printf '   + %s\n' "$dst"
    return 0
  fi
  if [ ! -f "$src" ]; then
    warn "missing template: $src"
    return 1
  fi
  if [ -d "$dst" ] && [ ! -L "$dst" ]; then
    warn "refusing to replace a directory: $dst"
    return 1
  fi
  local esc_fn=esc_desktop
  case $src in
    */egomat-script.in) esc_fn=esc_shell ;;
  esac
  # Read the template verbatim and substitute all placeholders in one pass;
  # values containing '&', '\', '|', '$', backticks, quotes, '%' or another
  # placeholder cannot break out, inject, or be rewritten by a later key.
  local content=""
  IFS= read -r -d '' content < "$src" || true
  local -a subst=()
  subst+=("EGOMAT" "$("$esc_fn" "$EGOMAT")")
  subst+=("EGOMAT_GUI" "$("$esc_fn" "$EGOMAT_GUI")")
  subst+=("LIBDIR" "$("$esc_fn" "$LIB")")
  subst+=("VERSION" "$VERSION")
  local kv
  for kv in "$@"; do
    subst+=("${kv%%=*}" "${kv#*=}")
  done
  substitute content "${subst[@]}"
  ensure_dir "$(dirname_of "$dst")" || return 1
  record_installed_file "$dst" || return 1
  # Render into a temporary file and move it into place: writing straight
  # to the destination would follow a symbolic link planted there and
  # write outside the install tree.
  local tmp
  tmp=$(mktemp "$dst.XXXXXX") || return 1
  if ! printf '%s' "$content" >"$tmp"; then
    rm -f -- "$tmp"
    return 1
  fi
  chmod "$mode" -- "$tmp" || { rm -f -- "$tmp"; return 1; }
  # -T treats the destination as the final path, so a symlink planted there
  # is replaced (rename does not follow the last component) instead of the
  # rendered file being dropped under a random name inside the directory
  # the symlink points at.
  mv -fT -- "$tmp" "$dst" || { rm -f -- "$tmp"; return 1; }
}

# ---------------------------------------------------------------------------
# Preflight
# ---------------------------------------------------------------------------
require_file() {
  [ -f "$1" ] || { warn "missing required file: $1"; return 1; }
}

require_command() {
  have "$1" || { warn "required command not found: $1"; return 1; }
}

# True when the Go compiler is 1.23 or newer. "devel" toolchains are
# accepted: they are newer than the last release.
go_version_ok() {
  local v major rest minor
  v=$(go env GOVERSION 2>/dev/null) || return 1
  case $v in
    devel*) return 0 ;;
    go*)    v=${v#go} ;;
    *)      return 1 ;;
  esac
  major=${v%%.*}
  case $major in
    ''|*[!0-9]*) return 1 ;;
  esac
  rest=${v#*.}
  minor=${rest%%.*}
  minor=${minor%%[!0-9]*}
  [ -n "$minor" ] || return 1
  [ "$major" -gt 1 ] || { [ "$major" -eq 1 ] && [ "$minor" -ge 23 ]; }
}

# Fail before the first write when the checkout is incomplete or a path
# that must become a file is already a directory.
preflight() {
  local cmd path canonical f
  for cmd in basename cp chmod find head mkdir mktemp mv readlink realpath rm sed stat tr; do
    require_command "$cmd" || return 1
  done
  for path in "$PREFIX" "$BIN" "$LIB" "$DATA_HOME" "$CONFIG_HOME"; do
    if { [ -e "$path" ] || [ -L "$path" ]; } && [ ! -d "$path" ]; then
      warn "not a directory: $path"
      return 1
    fi
  done
  # Only check the destination roots this run will actually write into:
  # CONFIG_HOME is unused outside the per-user Caja scripts, and checking
  # an unwritten root could refuse an install over nothing.
  dest_chain_ok "$PREFIX" || return 1
  dest_chain_ok "$BIN" || return 1
  dest_chain_ok "$LIB" || return 1
  if [ "$DO_KDE" -eq 1 ] || [ "$DO_APP" -eq 1 ] || [ "$DO_FM" -eq 1 ] || [ "$DO_COMPLETIONS" -eq 1 ]; then
    dest_chain_ok "$DATA_HOME" || return 1
  fi
  if [ "$DO_FM" -eq 1 ] && [ "$MODE" = user ] && [ "$PREFIX_EXPLICIT" -eq 0 ]; then
    dest_chain_ok "$CONFIG_HOME" || return 1
  fi
  for path in "$BIN" "$LIB"; do
    if [ -e "$path" ] || [ -L "$path" ]; then
      capture_path_to canonical realpath -m -- "$path" || return 1
      if ! managed_path "$canonical"; then
        warn "install path resolves outside the managed roots: $path"
        return 1
      fi
    fi
  done
  for f in \
    bin/egomat \
    install.sh \
    uninstall.sh \
    README.md \
    LICENSE \
    lib/egomat-common.sh \
    lib/egomat-tools.sh \
    lib/egomat-ui.sh \
    lib/egomat-convert.sh \
    lib/egomat-optimize.sh \
    lib/egomat-menu.sh; do
    require_file "$SRC/$f" || return 1
  done
  if [ "$DO_KDE" -eq 1 ]; then
    require_file "$SRC/share/kio/egomat.desktop.in" || return 1
  fi
  if [ "$DO_APP" -eq 1 ]; then
    require_file "$SRC/share/applications/egomat.desktop.in" || return 1
    require_file "$SRC/share/icons/egomat.svg" || return 1
  fi
  if [ "$DO_FM" -eq 1 ]; then
    require_file "$SRC/share/nautilus/egomat-script.in" || return 1
    require_file "$SRC/share/nemo/egomat.nemo_action.in" || return 1
    require_file "$SRC/share/thunar/egomat-sendto.desktop.in" || return 1
  fi
  if [ "$DO_COMPLETIONS" -eq 1 ]; then
    require_file "$SRC/share/completions/egomat.bash" || return 1
    require_file "$SRC/share/completions/egomat.zsh" || return 1
    require_file "$SRC/share/completions/egomat.fish" || return 1
  fi
  if [ "$DO_GUI" -eq 1 ]; then
    local gui_src=$SRC/../egomat-gui
    if [ ! -f "$gui_src/go.mod" ] ||
       [ "$(sed -n '1{s/^module //p;}' "$gui_src/go.mod")" != "$GUI_MODULE" ]; then
      warn "--gui needs a sibling egomat-gui checkout at $gui_src"
      return 1
    fi
    if [ "$DO_APP" -eq 1 ]; then
      require_file "$SRC/share/applications/egomat-gui.desktop.in" || return 1
    fi
    if [ "$DRY" -eq 0 ]; then
      if ! have go; then
        warn "--gui needs Go 1.23 or newer to build egomat-gui; install Go or drop --gui"
        return 1
      fi
      if ! go_version_ok; then
        warn "--gui needs Go 1.23 or newer; found: $(go version 2>/dev/null)"
        return 1
      fi
    fi
  fi
  if [ -d "$EGOMAT" ] && [ ! -L "$EGOMAT" ]; then
    warn "launcher path is a directory: $EGOMAT"
    return 1
  fi
  if [ -e "$MANIFEST" ] || [ -L "$MANIFEST" ]; then
    if [ -L "$MANIFEST" ] || [ ! -f "$MANIFEST" ]; then
      warn "install manifest is not a regular file: $MANIFEST"
      return 1
    fi
  fi
}

# ---------------------------------------------------------------------------
# Steps
# ---------------------------------------------------------------------------
step_payload() {
  say "  program files -> $LIB"
  ensure_dir "$LIB" || return 1
  init_manifest || return 1
  inst "$SRC/bin/egomat" "$LIB/bin/egomat" 0755 || return 1
  local f
  for f in "$SRC"/lib/*.sh; do
    inst "$f" "$LIB/lib/$(basename -- "$f")" 0644 || return 1
  done
  while IFS= read -r -d '' f; do
    inst "$f" "$LIB/share/${f#"$SRC/share/"}" 0644 || return 1
  done < <(find "$SRC/share" -type f -print0)
  inst "$SRC/install.sh"   "$LIB/install.sh"   0755 || return 1
  inst "$SRC/uninstall.sh" "$LIB/uninstall.sh" 0755 || return 1
  inst "$SRC/README.md"    "$LIB/README.md"    0644 || return 1
  inst "$SRC/LICENSE"      "$LIB/LICENSE"      0644 || return 1
}

step_link() {
  say "  launcher -> $EGOMAT"
  if [ "$DRY" -eq 1 ]; then
    printf '   + %s -> %s\n' "$EGOMAT" "$LIB/bin/egomat"
    return 0
  fi
  ensure_dir "$BIN" || return 1
  # ln -s with a directory at the destination creates a link *inside* that
  # directory and still exits 0, leaving the launcher broken. Refuse it.
  if [ -d "$EGOMAT" ] && [ ! -L "$EGOMAT" ]; then
    warn "launcher path is a directory: $EGOMAT"
    return 1
  fi
  record_installed_file "$EGOMAT" || return 1
  if ln -sfn -- "$LIB/bin/egomat" "$EGOMAT" 2>/dev/null &&
     [ -L "$EGOMAT" ] &&
     [ "$(readlink -- "$EGOMAT" 2>/dev/null)" = "$LIB/bin/egomat" ]; then
    return 0
  fi
  # Fallback for file systems without symlinks. %q quotes the path so
  # that spaces, quotes and other shell metacharacters stay literal.
  # The launcher is written through a temporary file and moved into
  # place, so a symbolic link at the destination cannot redirect the
  # write somewhere else.
  local tmp
  tmp=$(mktemp "$EGOMAT.XXXXXX") || return 1
  {
    printf '#!/usr/bin/env bash\nexec '
    printf '%q' "$LIB/bin/egomat"
    printf ' "$@"\n'
  } >"$tmp" || { rm -f -- "$tmp"; return 1; }
  chmod 0755 -- "$tmp" || { rm -f -- "$tmp"; return 1; }
  mv -fT -- "$tmp" "$EGOMAT" || { rm -f -- "$tmp"; return 1; }
}

step_kde() {
  say "  KDE service menu -> $DATA_HOME/kio/servicemenus"
  # KDE runs a service-menu .desktop through KRun, so the desktop file itself
  # must carry the executable bit. At 0644 Dolphin shows every Egomat action
  # but clicking one fails with "You are not authorized to execute this file".
  render "$SRC/share/kio/egomat.desktop.in" \
    "$DATA_HOME/kio/servicemenus/egomat.desktop" 0755
}

step_app() {
  say "  application entry -> $DATA_HOME/applications"
  render "$SRC/share/applications/egomat.desktop.in" \
    "$DATA_HOME/applications/egomat.desktop" 0644 || return 1
  inst "$SRC/share/icons/egomat.svg" \
    "$DATA_HOME/icons/hicolor/scalable/apps/egomat.svg" 0644 || return 1
}

step_gui() {
  say "  egomat-gui -> $EGOMAT_GUI"
  if [ "$DRY" -eq 1 ]; then
    printf '   + %s\n' "$EGOMAT_GUI"
    if [ "$DO_APP" -eq 1 ]; then
      printf '   + %s\n' "$DATA_HOME/applications/egomat-gui.desktop"
    fi
    return 0
  fi
  if ! have go; then
    warn "--gui needs Go to build egomat-gui; install Go and rerun, or drop --gui"
    return 1
  fi
  # Build outside the checkout and installed tree so no build output is left
  # behind on reinstall.
  local build_dir built gui_src rc
  build_dir=$(mktemp -d "${TMPDIR:-/tmp}/egomat-build.XXXXXXXX") || {
    warn "could not create a temporary build directory"
    return 1
  }
  built=$build_dir/egomat-gui
  gui_src=$SRC/../egomat-gui
  if ! (cd -- "$gui_src" && go build -trimpath -buildvcs=false -mod=readonly \
        -ldflags='-s -w' -o "$built" .); then
    warn "could not build egomat-gui from $gui_src"
    rm -rf -- "$build_dir"
    return 1
  fi
  if [ ! -f "$built" ]; then
    warn "egomat-gui build did not produce an executable"
    rm -rf -- "$build_dir"
    return 1
  fi
  inst "$built" "$EGOMAT_GUI" 0755
  rc=$?
  rm -rf -- "$build_dir"
  [ "$rc" -eq 0 ] || return 1
  if [ "$DO_APP" -eq 1 ]; then
    render "$SRC/share/applications/egomat-gui.desktop.in" \
      "$DATA_HOME/applications/egomat-gui.desktop" 0644 || return 1
  fi
  return 0
}

step_filemanagers() {
  local id label action

  say "  Nautilus scripts -> $DATA_HOME/nautilus/scripts/Egomat"
  while IFS='|' read -r id label action; do
    [ -n "$id" ] || continue
    render "$SRC/share/nautilus/egomat-script.in" \
      "$DATA_HOME/nautilus/scripts/Egomat/$label" 0755 "ACTION=$action" || return 1
  done <<'ACTIONS'
menu|Egomat...|assistant --
convert-webp|Convert to WebP|menu convert webp
convert-jpeg|Convert to JPEG|menu convert jpeg
optimize-balanced|Optimize (balanced)|menu optimize balanced
ACTIONS

  say "  Nemo actions -> $DATA_HOME/nemo/actions"
  while IFS='|' read -r id label action; do
    [ -n "$id" ] || continue
    render "$SRC/share/nemo/egomat.nemo_action.in" \
      "$DATA_HOME/nemo/actions/egomat-$id.nemo_action" 0644 \
      "NAME=Egomat: $label" "ACTION=$action" || return 1
  done <<'ACTIONS'
menu|Egomat...|assistant
convert-webp|Convert to WebP|menu convert webp
convert-jpeg|Convert to JPEG|menu convert jpeg
optimize-balanced|Optimize (balanced)|menu optimize balanced
ACTIONS

  say "  Thunar send-to -> $DATA_HOME/Thunar/sendto"
  while IFS='|' read -r id label action; do
    [ -n "$id" ] || continue
    render "$SRC/share/thunar/egomat-sendto.desktop.in" \
      "$DATA_HOME/Thunar/sendto/egomat-$id.desktop" 0644 \
      "NAME=Egomat: $label" "ACTION=$action" || return 1
  done <<'ACTIONS'
menu|Egomat...|assistant
convert-webp|Convert to WebP|menu convert webp
convert-jpeg|Convert to JPEG|menu convert jpeg
optimize-balanced|Optimize (balanced)|menu optimize balanced
ACTIONS

  # Caja scripts live in the user's XDG config, so only write them for a
  # normal per-user installation.
  if [ "$MODE" = user ] && [ "$PREFIX_EXPLICIT" -eq 0 ]; then
    say "  Caja scripts -> $CONFIG_HOME/caja/scripts/Egomat"
    while IFS='|' read -r id label action; do
      [ -n "$id" ] || continue
      render "$SRC/share/nautilus/egomat-script.in" \
        "$CONFIG_HOME/caja/scripts/Egomat/$label" 0755 "ACTION=$action" || return 1
    done <<'ACTIONS'
menu|Egomat...|assistant --
convert-webp|Convert to WebP|menu convert webp
convert-jpeg|Convert to JPEG|menu convert jpeg
optimize-balanced|Optimize (balanced)|menu optimize balanced
ACTIONS
  fi
  return 0
}

step_completions() {
  say "  shell completions -> $DATA_HOME/{bash-completion/completions,zsh/site-functions,fish/vendor_completions.d}"
  inst "$SRC/share/completions/egomat.bash" \
    "$DATA_HOME/bash-completion/completions/egomat" 0644 || return 1
  inst "$SRC/share/completions/egomat.zsh" \
    "$DATA_HOME/zsh/site-functions/_egomat" 0644 || return 1
  inst "$SRC/share/completions/egomat.fish" \
    "$DATA_HOME/fish/vendor_completions.d/egomat.fish" 0644 || return 1
}

step_refresh() {
  [ "$DRY" -eq 1 ] && return 0
  if [ -d "$DATA_HOME/applications" ] && have update-desktop-database; then
    update-desktop-database "$DATA_HOME/applications" >/dev/null 2>&1
  fi
  if [ -d "$DATA_HOME/icons/hicolor" ] && have gtk-update-icon-cache; then
    gtk-update-icon-cache -q -t -f "$DATA_HOME/icons/hicolor" >/dev/null 2>&1
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Go
# ---------------------------------------------------------------------------
if ! preflight; then
  warn "preflight checks failed; nothing was changed"
  exit 1
fi

if [ "$DRY" -eq 1 ]; then
  say "Dry run — nothing is written."
fi
say "Installing egomat $VERSION into $PREFIX"

step_payload      || { warn "payload installation failed"; exit 1; }
step_link         || { warn "could not create the launcher"; exit 1; }
if [ "$DO_KDE" -eq 1 ]; then step_kde || exit 1; fi
if [ "$DO_APP" -eq 1 ]; then step_app || exit 1; fi
if [ "$DO_GUI" -eq 1 ]; then step_gui || exit 1; fi
if [ "$DO_COMPLETIONS" -eq 1 ]; then step_completions || exit 1; fi
if [ "$DO_FM"  -eq 1 ]; then step_filemanagers || exit 1; fi
step_refresh

say ""
say "Done."
say "  command : $EGOMAT"
say "  library : $LIB"
if [ "$DO_KDE" -eq 1 ]; then
  say "  Dolphin : right-click an image -> Egomat"
  say "            (if the submenu does not appear, run kbuildsycoca6 or log out and back in)"
fi
case ":$PATH:" in
  *":$BIN:"*) ;;
  *) say ""
     say "Note: $BIN is not in your PATH. Add it, e.g.:"
     say "  echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.profile" ;;
esac
if [ "$DO_COMPLETIONS" -eq 1 ]; then
  say ""
  say "Completions: open a new shell to pick them up. For zsh, if _egomat"
  say "is not found, add the site-functions directory to your fpath first:"
  say "  echo 'fpath=($DATA_HOME/zsh/site-functions \$fpath)' >> ~/.zshrc"
fi
