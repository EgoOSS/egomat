# shellcheck shell=bash
# egomat — shared helpers: logging, path utilities, size accounting, reporting.
# Sourced by bin/egomat. Requires bash 4.2+.

EGOMAT_VERSION="1.0.0"
EGOMAT_NAME="egomat"

# ---------------------------------------------------------------------------
# Clock, for the elapsed-time line the summary shows.
# ---------------------------------------------------------------------------

# Print the current time in seconds, with a fraction when the shell offers
# it (bash 5) and whole seconds otherwise; awk does the arithmetic either way.
# Normalize decimal commas from non-C LC_NUMERIC locales to dots for awk.
egomat_now() {
  if [ -n "${EPOCHREALTIME:-}" ]; then
    printf '%s\n' "${EPOCHREALTIME/,/.}"
  else
    printf '%s.0\n' "$(date +%s)"
  fi
}

EGOMAT_START=$(egomat_now)

# ---------------------------------------------------------------------------
# Logging. Everything goes to stderr so that stdout stays machine-readable.
# ---------------------------------------------------------------------------
EGOMAT_LOG_LEVEL=${EGOMAT_LOG_LEVEL:-normal}

# Batch progress. The file-processing commands set index and total before
# each file; with more than one file in the run, every log line is prefixed
# with its position ("[3/12] ") so long batches show where they are.
EGOMAT_BATCH_INDEX=0
EGOMAT_BATCH_TOTAL=0

# Set _EGOMAT_TAG to "[i/N] " while a batch of more than one file is in
# progress, and to an empty string otherwise. The log functions call this
# before printing (the tag is set like EGOMAT_TEMP_PATH: the caller reads
# the variable the helper fills in).
egomat_log_tag() {
  if [ "$EGOMAT_BATCH_TOTAL" -gt 1 ]; then
    printf -v _EGOMAT_TAG '[%d/%d] ' "$EGOMAT_BATCH_INDEX" "$EGOMAT_BATCH_TOTAL"
  else
    _EGOMAT_TAG=""
  fi
}

log_info() {
  [ "$EGOMAT_LOG_LEVEL" = quiet ] && return 0
  egomat_progress_clear
  egomat_log_tag
  printf 'egomat: %s%s\n' "$_EGOMAT_TAG" "$(sanitize_display "$*")" >&2
}

log_verbose() {
  [ "$EGOMAT_LOG_LEVEL" = verbose ] || return 0
  egomat_progress_clear
  egomat_log_tag
  printf 'egomat: %s%s\n' "$_EGOMAT_TAG" "$(sanitize_display "$*")" >&2
}

log_warn() {
  egomat_progress_clear
  egomat_log_tag
  printf 'egomat: warning: %s%s\n' "$_EGOMAT_TAG" "$(sanitize_display "$*")" >&2
}

log_error() {
  egomat_progress_clear
  egomat_log_tag
  printf 'egomat: error: %s%s\n' "$_EGOMAT_TAG" "$(sanitize_display "$*")" >&2
}

# ---------------------------------------------------------------------------
# Exit codes. These are stable and documented in README.md and "egomat help";
# scripts may rely on them:
#
#   0                success: every input was processed without failure
#                    (including no-ops and skipped inputs)
#   1                complete failure: the command failed outright, or every
#                    input failed
#   2                invalid usage: bad or missing options and arguments
#   3                partial failure: some inputs failed and others did not
#   4                missing dependency: a required tool or component is
#                    not installed
#   128 + signal    interrupted (129 SIGHUP, 130 SIGINT, 143 SIGTERM)
# ---------------------------------------------------------------------------
EGOMAT_EXIT_SUCCESS=0
EGOMAT_EXIT_FAILURE=1
EGOMAT_EXIT_USAGE=2
EGOMAT_EXIT_PARTIAL=3
EGOMAT_EXIT_DEPENDENCY=4

die() {
  log_error "$@"
  exit "$EGOMAT_EXIT_FAILURE"
}

# A wrong command line: unknown options, missing or invalid values,
# unreadable file lists. Nothing was processed.
die_usage() {
  log_error "$@"
  exit "$EGOMAT_EXIT_USAGE"
}

# A required tool or installation component is missing, so the command
# cannot run at all.
die_dependency() {
  log_error "$@"
  exit "$EGOMAT_EXIT_DEPENDENCY"
}

# Map a finished batch onto the documented exit codes: success when nothing
# failed, partial failure when some inputs failed and others did not, and
# complete failure when every input failed. $1 is the number of failed
# inputs, $2 the number of inputs processed without failure.
egomat_batch_exit() {
  local failed=${1:-0} ok=${2:-0}
  if [ "$failed" -le 0 ]; then
    printf '%d\n' "$EGOMAT_EXIT_SUCCESS"
  elif [ "$ok" -gt 0 ]; then
    printf '%d\n' "$EGOMAT_EXIT_PARTIAL"
  else
    printf '%d\n' "$EGOMAT_EXIT_FAILURE"
  fi
}

# ---------------------------------------------------------------------------
# Dry-run mode. Commands that write files accept --dry-run and print their
# plan instead; nothing is created, replaced, or removed.
# ---------------------------------------------------------------------------
case ${EGOMAT_DRY_RUN:-0} in 1) EGOMAT_DRY_RUN=1 ;; *) EGOMAT_DRY_RUN=0 ;; esac

# ---------------------------------------------------------------------------
# Fail-fast mode. A batch normally attempts every input and reports all
# failures in the final summary. With --fail-fast, the first per-file failure
# stops the batch. Skipped inputs and successful no-ops are not failures.
# ---------------------------------------------------------------------------
case ${EGOMAT_FAIL_FAST:-0} in 1) EGOMAT_FAIL_FAST=1 ;; *) EGOMAT_FAIL_FAST=0 ;; esac

# Call right after a per-file handler records a failure. Returns true when the
# batch should stop, and says how many inputs will be left unprocessed.
egomat_fail_fast_stop() {
  [ "$EGOMAT_FAIL_FAST" -eq 1 ] || return 1
  local remaining=$((EGOMAT_BATCH_TOTAL - EGOMAT_BATCH_INDEX))
  if [ "$remaining" -gt 0 ]; then
    log_error "${1:-batch}: stopping after the first failure (--fail-fast); $remaining input(s) not processed"
  fi
  return 0
}

# ---------------------------------------------------------------------------
# TTY progress line. While a batch of more than one file runs, one concise
# line on standard error shows the file being worked on ("[3/12] photo.jpg"),
# rewritten in place. The line is drawn only when standard error is a
# terminal and --quiet is not in effect, so redirected output keeps its
# plain form; --no-progress (EGOMAT_PROGRESS=off) turns it off explicitly
# and EGOMAT_PROGRESS=on forces it on. Everything else printed during the
# batch — log lines, conflict prompts, dry-run plans, the closing summary —
# erases the line first, so output never interleaves with it.
# EGOMAT_PROGRESS set in the caller's environment outranks the configuration
# file's progress setting, so the origin of the value is remembered here.
# ---------------------------------------------------------------------------
_EGOMAT_PROGRESS_FROM_ENV=0
case ${EGOMAT_PROGRESS+x} in
  x) _EGOMAT_PROGRESS_FROM_ENV=1 ;;
  *) EGOMAT_PROGRESS=auto ;;
esac

_EGOMAT_PROGRESS_ON=0
_EGOMAT_PROGRESS_DRAWN=0

# Decide once per batch whether the progress line is drawn. Call after
# EGOMAT_BATCH_TOTAL is set: one file is not a batch and draws nothing.
egomat_progress_begin() {
  _EGOMAT_PROGRESS_ON=0
  _EGOMAT_PROGRESS_DRAWN=0
  [ "$EGOMAT_PROGRESS" = off ] && return 0
  [ "$EGOMAT_LOG_LEVEL" = quiet ] && return 0
  [ "$EGOMAT_BATCH_TOTAL" -gt 1 ] || return 0
  if [ "$EGOMAT_PROGRESS" = on ] || [ -t 2 ]; then
    _EGOMAT_PROGRESS_ON=1
  fi
}

# Draw "[i/N] name" for the file about to be processed. The name is
# sanitized and kept short so a hostile or very long name cannot wrap the
# line and leave fragments behind on the next redraw.
egomat_progress_step() {
  [ "$_EGOMAT_PROGRESS_ON" -eq 1 ] || return 0
  local name
  name=$(sanitize_display "${1##*/}")
  if [ "${#name}" -gt 60 ]; then
    name=${name:0:57}...
  fi
  printf '\r[%d/%d] %s\033[K' \
    "$EGOMAT_BATCH_INDEX" "$EGOMAT_BATCH_TOTAL" "$name" >&2
  _EGOMAT_PROGRESS_DRAWN=1
}

# Erase the drawn line so the next message gets a clean one. Safe to call
# from every output path: it is a no-op when nothing is drawn.
egomat_progress_clear() {
  [ "$_EGOMAT_PROGRESS_DRAWN" -eq 1 ] || return 0
  printf '\r\033[K' >&2
  _EGOMAT_PROGRESS_DRAWN=0
}

# End the progress display: erase the line and stop drawing.
egomat_progress_end() {
  egomat_progress_clear
  _EGOMAT_PROGRESS_ON=0
}

# ---------------------------------------------------------------------------
# Capability probing
# ---------------------------------------------------------------------------
have() {
  command -v -- "$1" >/dev/null 2>&1
}

# Capture a pathname from a command without command substitution trimming
# trailing newlines from the pathname itself. The command's normal final
# newline is removed separately after a sentinel preserves the full output.
capture_path_to() {
  local _capture_var=$1 _capture_value
  shift
  _capture_value=$("$@" && printf '\001') || return 1
  _capture_value=${_capture_value%$'\001'}
  _capture_value=${_capture_value%$'\n'}
  printf -v "$_capture_var" '%s' "$_capture_value"
}

# Prefix "./" to a path that an external tool could otherwise read as
# something other than a plain local file:
#
#   * an option (ImageMagick treats both "-opt" and "+opt" as flags, and
#     find treats "(", "!", ")" as expression operators)
#   * a protocol or coder prefix in the first path segment ("http:",
#     "https:", "file:", "label:", "msl:", "concat:", ...): ImageMagick
#     and FFmpeg read such a name as a URL, a script, or a stream instead
#     of a file
#   * an ImageMagick file list ("@list") or pipe ("|command")
#
# The prefixed form names the same file, so every backend accepts it.
# safe_path_to writes directly into a caller variable so trailing newlines
# in path names are preserved without command-substitution stripping.
safe_path_to() {
  local _var=$1 p=$2 first
  case $p in
    -*|+*|!*|\(*|\)*|@*|'|'*)
      printf -v "$_var" './%s' "$p"
      return 0
      ;;
  esac
  first=${p%%/*}
  case $first in
    *:*) printf -v "$_var" './%s' "$p" ;;
    *)   printf -v "$_var" '%s' "$p" ;;
  esac
}

safe_path() {
  local _sp
  safe_path_to _sp "$1"
  printf '%s\n' "$_sp"
}

# Remove a private per-run scratch directory created by egomat_work_dir.
# Guard hard: only remove a non-empty, non-root, non-symlink directory whose
# name matches our own "egomat-work.*" mktemp template; never follow links.
egomat_rm_scratch() {
  local d=${1-}
  [ -n "$d" ] || return 0
  [ "$d" != / ] || return 0
  [ -L "$d" ] && return 0
  [ -d "$d" ] || return 0
  case ${d##*/} in
    egomat-work.*) ;;
    *) return 0 ;;
  esac
  rm -rf -- "$d"
}

# Print a string with the control characters removed. File names come from
# the file system and end up in log lines, dry-run plans, and dialogs; a
# name carrying escape sequences or newlines could otherwise rewrite the
# terminal, hide text, or forge log lines.
sanitize_display() {
  # Strip C0 controls and DEL, and also UTF-8-encoded C1 controls
  # (U+0080-U+009F, i.e. C2 80-C2 9F) which a UTF-8 terminal would treat as
  # escape/initiator bytes. Multi-byte UTF-8 in names is left intact.
  printf '%s' "${1-}" |
    LC_ALL=C tr -d '\000-\037\177' |
    LC_ALL=C sed 's/\xc2[\x80-\x9f]//g'
}

# ---------------------------------------------------------------------------
# JSON output. `info --json` prints one JSON document on standard output;
# these helpers turn values into JSON text so a file name can never break
# the document or rewrite a terminal that shows it.
# ---------------------------------------------------------------------------

# Assign to $1 the JSON string body of $2: the exact text of the value with
# quote, backslash, and control characters escaped, ready to sit between the
# quotes of a JSON string. Control characters are escaped here instead of
# stripped (compare sanitize_display), so the reported name keeps its exact
# text while no escape sequence can reach a terminal through the output.
# Bytes that are not part of a well-formed UTF-8 sequence are escaped as
# \u00XX (their Latin-1 reading), and the UTF-8 C1 controls U+0080-U+009F
# the same way, so whatever the name holds the document stays valid UTF-8
# JSON and carries no control character.
json_str_to() {
  local LC_ALL=C
  local _var=$1 _s=${2-}
  local _out='' _i=0 _n _j _len _cp _nb _hex _ok _c
  _n=${#_s}
  while [ "$_i" -lt "$_n" ]; do
    _c=${_s:_i:1}
    case $_c in
      '"') _out+='\"'; _i=$((_i + 1)); continue ;;
      \\) _out+='\\'; _i=$((_i + 1)); continue ;;
      $'\b') _out+='\b'; _i=$((_i + 1)); continue ;;
      $'\t') _out+='\t'; _i=$((_i + 1)); continue ;;
      $'\n') _out+='\n'; _i=$((_i + 1)); continue ;;
      $'\f') _out+='\f'; _i=$((_i + 1)); continue ;;
      $'\r') _out+='\r'; _i=$((_i + 1)); continue ;;
    esac
    printf -v _cp '%d' "'$_c"
    [ "$_cp" -lt 0 ] && _cp=$((_cp + 256))
    # Plain printable ASCII passes through unchanged.
    if [ "$_cp" -ge 32 ] && [ "$_cp" -lt 127 ]; then
      _out+=$_c
      _i=$((_i + 1))
      continue
    fi
    # Anything else is either a well-formed UTF-8 sequence or a stray byte.
    _len=0
    if [ "$_cp" -ge 194 ] && [ "$_cp" -le 244 ]; then
      if [ "$_cp" -lt 224 ]; then _len=2
      elif [ "$_cp" -lt 240 ]; then _len=3
      else _len=4
      fi
    fi
    _ok=0
    if [ "$_len" -gt 0 ] && [ $((_i + _len)) -le "$_n" ]; then
      _ok=1
      for ((_j = 1; _j < _len; _j++)); do
        printf -v _nb '%d' "'${_s:$((_i + _j)):1}"
        [ "$_nb" -lt 0 ] && _nb=$((_nb + 256))
        if [ "$_nb" -lt 128 ] || [ "$_nb" -gt 191 ]; then
          _ok=0
          break
        fi
        # The lead bytes with a restricted second byte: no overlong E0/F0
        # forms and no UTF-16 surrogates, so only real characters pass.
        if [ "$_j" -eq 1 ]; then
          case $_cp in
            224) [ "$_nb" -ge 160 ] || _ok=0 ;;
            237) [ "$_nb" -le 159 ] || _ok=0 ;;
            240) [ "$_nb" -ge 144 ] || _ok=0 ;;
            244) [ "$_nb" -le 143 ] || _ok=0 ;;
          esac
          [ "$_ok" -eq 1 ] || break
        fi
      done
    fi
    if [ "$_ok" -eq 1 ]; then
      if [ "$_len" -eq 2 ] && [ "$_cp" -eq 194 ]; then
        # U+0080-U+009F: a C1 control, escaped like the C0 ones.
        printf -v _nb '%d' "'${_s:$((_i + 1)):1}"
        [ "$_nb" -lt 0 ] && _nb=$((_nb + 256))
        printf -v _hex '%04x' "$_nb"
        _out+="\\u$_hex"
      else
        _out+=${_s:_i:_len}
      fi
      _i=$((_i + _len))
    else
      # C0 controls, DEL, and every stray byte: escaped as \u00XX.
      printf -v _hex '%04x' "$_cp"
      _out+="\\u$_hex"
      _i=$((_i + 1))
    fi
  done
  printf -v "$_var" '%s' "$_out"
}

# Assign to $1 the JSON string literal of $2, quotes included.
json_quote_to() {
  local _var=$1 _body=''
  json_str_to _body "${2-}"
  printf -v "$_var" '"%s"' "$_body"
}

# Assign to $1 the JSON string literal of $2, or null when $2 is empty: a
# value no reader reported is null in the document, never guessed at.
json_opt_to() {
  if [ -n "${2-}" ]; then
    json_quote_to "$1" "$2"
  else
    printf -v "$1" 'null'
  fi
}

# Assign to $1 the JSON number $2, or null when $2 is empty. Values reach
# this helper from validated reader output and printf formats, never from a
# file name.
json_num_to() {
  if [ -n "${2-}" ]; then
    printf -v "$1" '%s' "$2"
  else
    printf -v "$1" 'null'
  fi
}

# True when -h/--help appears before any "--" separator. The separator
# matters: "info -- --help" names a file called --help, it is not a help
# request. Callers check this before any other argument validation so
# that "convert --help" works without a --format value.
args_have_help_flag() {
  local a
  for a in "$@"; do
    case $a in
      --) return 1 ;;
      -h|--help) return 0 ;;
    esac
  done
  return 1
}

# ---------------------------------------------------------------------------
# Path utilities
# ---------------------------------------------------------------------------

# Assign the directory part of $2 ("." when there is none) to variable $1.
dirname_to() {
  local _var=$1 d
  case $2 in
    */*)
      d=${2%/*}
      [ -n "$d" ] || d=/
      printf -v "$_var" '%s' "$d"
      ;;
    *) printf -v "$_var" '.' ;;
  esac
}

# Print the directory part of a path ("." when there is none).
dirname_of() {
  local _d
  dirname_to _d "$1"
  printf '%s\n' "$_d"
}

# Print the lowercase extension of a path, without the dot.
file_ext() {
  local b=$1
  b=${b##*/}
  case $b in
    *.*) printf '%s\n' "${b##*.}" | LC_ALL=C tr 'A-Z' 'a-z' ;;
    *) printf '' ;;
  esac
}

# Assign the base name of $2 without its last extension to variable $1.
file_stem_to() {
  local _var=$1 b=$2
  b=${b##*/}
  case $b in
    *.*) b=${b%.*} ;;
  esac
  printf -v "$_var" '%s' "$b"
}

# Print the base name of a path without its last extension.
file_stem() {
  local _s
  file_stem_to _s "$1"
  printf '%s\n' "$_s"
}

# Print the size of a file in bytes (0 when it cannot be read), following
# symlinks so linked images report their target's byte size.
fsize() {
  local n
  n=$(stat -L -c '%s' -- "$1" 2>/dev/null)
  if [ -z "$n" ]; then
    n=$(wc -c <"$1" 2>/dev/null | LC_ALL=C tr -d '[:space:]')
  fi
  printf '%s\n' "${n:-0}"
}

# Print $1 bytes in a human-readable unit.
human() {
  LC_ALL=C awk -v b="${1:-0}" 'BEGIN {
    split("B KiB MiB GiB TiB", u, " ")
    i = 1
    while (b >= 1024 && i < 5) { b /= 1024; i++ }
    if (i == 1) printf "%d %s\n", b, u[i]
    else        printf "%.1f %s\n", b, u[i]
  }'
}

# Assign a path that does not exist yet, derived from $2, to variable $1.
unique_path_to() {
  local _var=$1 p=$2 n=1 dir base stem ext cand prefix
  if [ ! -e "$p" ] && [ ! -L "$p" ]; then
    printf -v "$_var" '%s' "$p"
    return 0
  fi
  dirname_to dir "$p"
  base=${p##*/}
  case $base in
    *.*) ext=".${base##*.}"; stem=${base%.*} ;;
    *)   ext="";             stem=$base ;;
  esac
  if [ "$dir" = / ]; then prefix=/; else prefix="$dir/"; fi
  # The search is bounded: a directory full of numbered names must not
  # keep the program looking forever.
  while [ "$n" -le 10000 ]; do
    cand="${prefix}$stem-$n$ext"
    if [ ! -e "$cand" ] && [ ! -L "$cand" ]; then
      printf -v "$_var" '%s' "$cand"
      return 0
    fi
    n=$((n + 1))
  done
  printf -v "$_var" ''
  return 1
}

# Print a path that does not exist yet, derived from $1.
unique_path() {
  local _u
  unique_path_to _u "$1" || return 1
  printf '%s\n' "$_u"
}

_EGOMAT_MV_HAS_T=""

# Move file $1 onto $2 without ever moving into a directory or directory symlink.
safe_mv_file() {
  local src=$1 dst=$2
  if [ -d "$dst" ]; then
    return 1
  fi
  if [ -z "$_EGOMAT_MV_HAS_T" ]; then
    case $(mv --help 2>&1) in
      *--no-target-directory*) _EGOMAT_MV_HAS_T=1 ;;
      *)                       _EGOMAT_MV_HAS_T=0 ;;
    esac
  fi
  if [ "$_EGOMAT_MV_HAS_T" = 1 ]; then
    mv -f -T -- "$src" "$dst"
  else
    mv -f -- "$src" "$dst"
  fi
}

# Create $1 as an empty placeholder file, atomically. Fails when the path
# already exists (a concurrent process wins the name) or when the file
# cannot be created. Commands use this to reserve an output name before a
# slow conversion; the real write replaces the placeholder afterwards.
claim_path() {
  # Reserve the name and make it private in one step. noclobber refuses to
  # follow an existing (even dangling) symlink, and the umask applies when the
  # file is created; a separate chmod would follow a link planted in between.
  ( set -o noclobber; umask 077; : > "$1" ) 2>/dev/null
}

# ---------------------------------------------------------------------------
# Conflict policy for existing outputs: rename (default), skip, overwrite,
# ask. Commands that write new files accept --on-conflict; "ask" is reserved
# for interactive sessions (a terminal or desktop dialogs).
# ---------------------------------------------------------------------------

# Print the normalized conflict policy. Returns non-zero for an unknown name.
norm_conflict() {
  local p
  p=$(printf '%s' "${1-}" | LC_ALL=C tr 'A-Z' 'a-z')
  case $p in
    rename|skip|overwrite|ask)
      printf '%s\n' "$p"
      ;;
    *)
      return 1
      ;;
  esac
}

# A --suffix becomes part of the output file name, so a "/" in it would
# turn the name into a path and write outside the intended directory, and
# control characters would garble log and dialog output.
suffix_is_safe() {
  case $1 in
    */*) return 1 ;;
  esac
  local stripped
  stripped=$(sanitize_display "$1")
  [ "$stripped" = "$1" ]
}

# True when someone can answer a conflict prompt: a terminal on stdin, or
# desktop dialogs in an interactive session.
conflict_ask_available() {
  [ -t 0 ] && return 0
  if [ "${EGOMAT_INTERACTIVE:-0}" -eq 1 ] && { have kdialog || have zenity; }; then
    return 0
  fi
  return 1
}

# Ask what to do about an existing output file. Prints one of: rename,
# overwrite, skip. Cancelling or running out of input skips (the safe
# answer: nothing is written).
conflict_ask() {
  local out=$1 ans disp
  egomat_progress_clear
  disp=$(sanitize_display "${out##*/}")
  if [ "${EGOMAT_INTERACTIVE:-0}" -eq 1 ] && { have kdialog || have zenity; }; then
    ans=$(ui_choose "$EGOMAT_NAME" "$disp already exists. What should I do?" \
      rename "Write to a new, unique name" \
      overwrite "Replace the existing file" \
      skip "Leave both files alone") || ans=skip
  elif [ -t 0 ]; then
    while :; do
      printf 'egomat: %s exists. [r]ename (default), [o]verwrite, [s]kip: ' \
        "$disp" >&2
      IFS= read -r ans || { ans=skip; break; }
      case $ans in
        ''|r*|R*) ans=rename ;;
        o*|O*)    ans=overwrite ;;
        s*|S*)    ans=skip ;;
        *)        continue ;;
      esac
      break
    done
  else
    ans=skip
  fi
  case $ans in
    rename|overwrite|skip) printf '%s\n' "$ans" ;;
    *) printf 'skip\n' ;;
  esac
}

# ---------------------------------------------------------------------------
# Input expansion. With --recursive, directory arguments are walked and the
# image files inside are processed. Non-image files are skipped and counted
# as skipped inputs, reported separately from failures. Hidden entries (names
# starting with a dot) are ignored and directory symlinks are not followed.
# ---------------------------------------------------------------------------
EGOMAT_INPUT_FILES=()
EGOMAT_IMAGE_EXTS="png jpg jpeg jpe jfif webp avif gif bmp tif tiff ico svg svgz"

# True when a format name is one of the image formats Egomat reads.
is_image_format() {
  case " $EGOMAT_IMAGE_EXTS " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

# True when a file name looks like an image Egomat can read.
is_image_name() {
  is_image_format "$(file_ext "$1")"
}

# ---------------------------------------------------------------------------
# Content detection. A file name says what somebody called the file; the
# contents say what it is. Inputs are identified from their contents and the
# name is only a hint: when the two disagree the contents win and a warning
# says so, and when nothing here can open the file at all it is reported as
# not a readable image before any backend is tried on it.
# ---------------------------------------------------------------------------

# Assign the image format read from the contents of $2 to $1 — one of
# png, jpg, webp, avif, gif, bmp, tiff, ico, pdf, or svg — or an empty
# string when the contents start with no signature this covers. Only the
# first bytes are read (plus, for SVG, the text before the root element);
# the name is never consulted, so a text file called "photo.jpg" is not
# sniffed as a jpg.
img_format_to() {
  local _var=$1 _p=$2 _safe _hex _txt _s _bom _n=0
  local _q='?>' _d='-->' _svg_re='<svg([[:space:]>]|$)'
  printf -v "$_var" '%s' ''
  [ -f "$_p" ] || return 1
  safe_path_to _safe "$_p"
  _hex=$(head -c 16 -- "$_safe" 2>/dev/null | od -An -v -tx1 | LC_ALL=C tr -d ' \n')
  case $_hex in
    89504e470d0a1a0a*)              printf -v "$_var" png;  return 0 ;;
    ffd8ff*)                        printf -v "$_var" jpg;  return 0 ;;
    47494638*)                      printf -v "$_var" gif;  return 0 ;;
    424d*)                          printf -v "$_var" bmp;  return 0 ;;
    52494646????????57454250*)     printf -v "$_var" webp; return 0 ;;
    00000100*)                      printf -v "$_var" ico;  return 0 ;;
    49492a00*|49492b00*|4d4d002a*|4d4d002b*)
                                    printf -v "$_var" tiff; return 0 ;;
    25504446*)                      printf -v "$_var" pdf;  return 0 ;;
    ????????6674797061766966*|????????6674797061766973*)
                                    printf -v "$_var" avif; return 0 ;;
  esac
  # SVG has no magic bytes: it is text, and its root element says what it
  # is. NUL bytes are stripped before bash can see the text, so a binary
  # file cannot trip the shell's null-byte handling.
  _txt=$(head -c 1024 -- "$_safe" 2>/dev/null | LC_ALL=C tr -d '\000')
  _s=$_txt
  _bom=$'\xef\xbb\xbf'
  case $_s in "$_bom"*) _s=${_s#"$_bom"} ;; esac
  # Skip white space and the prolog (XML declaration, comments, doctype)
  # until the root element is at the front. XML is case-sensitive, so only
  # a lowercase <svg root counts.
  while [ "$_n" -lt 8 ]; do
    case $_s in
      [[:space:]]*)
        _s=${_s#?}
        continue
        ;;
    esac
    case $_s in
      \<\?xml*)    _s=${_s#*"$_q"} ;;
      \<!--*)      _s=${_s#*"$_d"} ;;
      \<!DOCTYPE*) _s=${_s#*'>'} ;;
      *) break ;;
    esac
    _n=$((_n + 1))
  done
  if [[ $_s =~ $_svg_re ]]; then
    printf -v "$_var" svg
    return 0
  fi
  return 1
}

# The format Egomat treats the input as: the format read from the contents,
# or the normalized name extension when the contents carry no signature
# img_format_to covers but a reader here can still open the file.
EGOMAT_INPUT_FORMAT=""

# Examine one input before it is processed. Assigns the format to $1 (and
# to EGOMAT_INPUT_FORMAT for the per-file handlers) and returns 0 when a
# backend may work on the file. Warns when the contents disagree with the
# name. Returns 1 when the input is not a regular file (the caller reports
# it) and 2 when nothing here can open it (reported here as not a readable
# image).
check_input_to() {
  local _var=$1 _p=$2 _fmt="" _extfmt=""
  printf -v "$_var" '%s' ''
  EGOMAT_INPUT_FORMAT=""
  [ -f "$_p" ] || return 1
  img_format_to _fmt "$_p"
  _extfmt=$(norm_format "$(file_ext "$_p")")
  if [ -n "$_fmt" ]; then
    if [ -n "$_extfmt" ] && [ "$_extfmt" != "$_fmt" ]; then
      log_warn "contents are $_fmt but the name says $_extfmt: $_p (treating it as $_fmt)"
    fi
    EGOMAT_INPUT_FORMAT=$_fmt
    printf -v "$_var" '%s' "$_fmt"
    return 0
  fi
  # The contents start with no signature this covers. A reader here may
  # still open the file (ImageMagick reads many more formats than the ones
  # above), and for those the name carries the last hint the reader needs.
  if [ ! -r "$_p" ]; then
    log_warn "cannot read: $_p"
    return 2
  fi
  if image_readable "$_p"; then
    log_verbose "no image signature matched: $_p (readers can still open it)"
    EGOMAT_INPUT_FORMAT=$_extfmt
    printf -v "$_var" '%s' "$_extfmt"
    return 0
  fi
  log_warn "not a readable image: $_p"
  return 2
}

# ---------------------------------------------------------------------------
# Configuration file. A plain "key = value" file can hold the everyday
# defaults of the file-processing commands so they stop being retyped:
#
#   format        target format of convert (png, jpg, webp, avif, ...)
#   quality       1-100, used by convert and resize for lossy output
#   level         light | balanced | aggressive, used by optimize
#   output-dir    directory for new outputs (the --outdir default)
#   on-conflict   rename | skip | overwrite | ask
#   backup        yes | no: optimize keeps a FILE.egomat-orig copy
#   keep-metadata yes | no: convert keeps EXIF/ICC data where it can
#   jobs          worker count for parallel batches; accepted and
#                 validated, but parallel batches are not built yet
#   progress      auto | on | off, like EGOMAT_PROGRESS and --no-progress
#
# The file is read as data: values are matched against fixed words and
# patterns and never reach a shell parser, so a value cannot execute
# anything. An unknown key or invalid value stops the command before any
# file is touched (exit 2), with the file name and line number in the
# message.
#
# The file lives at ${XDG_CONFIG_HOME:-$HOME/.config}/egomat/config, or
# wherever --config (or EGOMAT_CONFIG) points. A missing file at the default
# location is not an error; a file named explicitly must exist and be
# readable. Values may be wrapped in one pair of double or single quotes,
# and a leading ~ in output-dir is expanded to the home directory; nothing
# else in a value is expanded or interpreted.
#
# The same format holds named presets: one file per preset in
# ${XDG_CONFIG_HOME:-$HOME/.config}/egomat/presets/NAME, selected with
# --preset NAME on convert, optimize, or resize and read on top of the
# configuration file, so a favourite combination of settings is one short
# flag away. Precedence is fixed and predictable: command-line flags
# override the selected preset, which overrides the user defaults in the
# configuration file, which override the built-in defaults. The
# environment keeps its own precedence where it already applied:
# EGOMAT_PROGRESS beats the progress setting of either file, because the
# files are the ones that may set it.
# ---------------------------------------------------------------------------
CFG_FORMAT=""
CFG_QUALITY=""
CFG_LEVEL=""
CFG_OUTDIR=""
CFG_CONFLICT=""
CFG_BACKUP=""
CFG_KEEP_METADATA=""
CFG_JOBS=""

# Print the configuration file this run reads.
egomat_config_path() {
  if [ -n "${EGOMAT_CONFIG:-}" ]; then
    printf '%s\n' "$EGOMAT_CONFIG"
  else
    printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/egomat/config"
  fi
}

# ---------------------------------------------------------------------------
# Presets. A named preset is a "key = value" file beside the configuration
# file, in ${XDG_CONFIG_HOME:-~/.config}/egomat/presets/NAME, taking the
# same settings the configuration file takes. --preset NAME reads it on
# top of the configuration file and below the command-line flags.
# ---------------------------------------------------------------------------
EGOMAT_PRESET=""

# Print the directory named presets are read from.
egomat_preset_dir() {
  printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/egomat/presets"
}

# Fill EGOMAT_PRESET with the name given to --preset in the arguments,
# before the real option loop runs: the preset supplies defaults that those
# flags overwrite, so it must be loaded first whichever side of the flags
# --preset stands on. The last --preset wins. The value of an option that
# takes one is never mistaken for the flag, and arguments after "--" are
# files. A --preset without a value is left to the option loop, which
# reports it.
args_preset_scan() {
  local a
  EGOMAT_PRESET=""
  while [ $# -gt 0 ]; do
    a=$1
    case $a in
      --)
        break ;;
      --preset=*)
        EGOMAT_PRESET=${a#*=}
        shift ;;
      --preset)
        if [ $# -ge 2 ]; then
          EGOMAT_PRESET=$2
          shift 2
        else
          break
        fi ;;
      --files-from|--files-from0|--config|-f|--format|-q|--quality|-r|--resize|--size|-o|--outdir|--output-dir|-s|--suffix|--on-conflict|-l|--level)
        # Skip this option's value, so a value that spells "--preset" is
        # never read as the flag.
        if [ $# -ge 2 ]; then
          shift 2
        else
          break
        fi ;;
      *)
        shift ;;
    esac
  done
}

# Assign the preset file of the name $2 to the variable $1. A preset name
# is only ever a plain file name — letters, digits, ".", "_", "-" — so a
# name can never reach outside the presets directory.
egomat_preset_file_to() {
  local _var=$1 _name=$2 _dir
  case $_name in
    ''|.|..|*[!A-Za-z0-9._-]*)
      die_usage "invalid preset name '$_name': a preset name uses only letters, digits, '.', '_' and '-'"
      ;;
  esac
  _dir=$(egomat_preset_dir)
  printf -v "$_var" '%s/%s' "$_dir" "$_name"
}

# Accept the usual spellings of a boolean; print 1 or 0.
cfg_bool_to() {
  case $(printf '%s' "${1-}" | LC_ALL=C tr 'A-Z' 'a-z') in
    yes|true|on|1) printf '1\n' ;;
    no|false|off|0) printf '0\n' ;;
    *) return 1 ;;
  esac
}

# Read and validate one "key = value" settings file into the CFG_*
# defaults. $1 is the file and $2 names it in the messages ("configuration
# file" or "preset file"). A key set in a later file replaces the value an
# earlier one wrote: the selected preset is read after the configuration
# file for exactly that reason.
egomat_read_settings_file() {
  local file=$1 desc=$2 line n=0 key value s
  local -a seen=()
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line=${line%$'\r'}
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    case $line in
      ''|'#'*) continue ;;
      *=*)
        key=${line%%=*}
        value=${line#*=}
        ;;
      *)
        die_usage "$desc $file, line $n: expected \"key = value\""
        ;;
    esac
    key=${key#"${key%%[![:space:]]*}"}
    key=${key%"${key##*[![:space:]]}"}
    value=${value#"${value%%[![:space:]]*}"}
    value=${value%"${value##*[![:space:]]}"}
    key=$(printf '%s' "$key" | LC_ALL=C tr 'A-Z' 'a-z')
    case $key in
      output_dir) key=output-dir ;;
      on_conflict) key=on-conflict ;;
      keep_metadata) key=keep-metadata ;;
    esac
    # One pair of matching quotes may wrap the value; only that pair is
    # removed, so a value can keep embedded quotes.
    if [ "${#value}" -ge 2 ]; then
      case $value in
        '"'*'"') value=${value#\"}; value=${value%\"} ;;
        "'"*"'") value=${value#\'}; value=${value%\'} ;;
      esac
    fi
    for s in "${seen[@]}"; do
      [ "$s" = "$key" ] &&
        die_usage "$desc $file, line $n: \"$key\" is set more than once"
    done
    seen+=("$key")
    case $key in
      format)
        CFG_FORMAT=$(norm_format "$value")
        format_supported "$CFG_FORMAT" ||
          die_usage "$desc $file, line $n: format must be one of: $EGOMAT_TARGETS"
        ;;
      quality)
        case $value in
          *[!0-9]*|'')
            die_usage "$desc $file, line $n: quality must be a number between 1 and 100" ;;
          ??????????*)
            die_usage "$desc $file, line $n: quality must be a number between 1 and 100" ;;
        esac
        [ "$value" -ge 1 ] && [ "$value" -le 100 ] ||
          die_usage "$desc $file, line $n: quality must be a number between 1 and 100"
        CFG_QUALITY=$value
        ;;
      level)
        CFG_LEVEL=$(norm_level "$value")
        [ -n "$CFG_LEVEL" ] ||
          die_usage "$desc $file, line $n: level must be one of: light, balanced, aggressive"
        ;;
      output-dir)
        [ -n "$value" ] ||
          die_usage "$desc $file, line $n: output-dir must not be empty"
        [ "$(sanitize_display "$value")" = "$value" ] ||
          die_usage "$desc $file, line $n: output-dir must not contain control characters"
        # A leading ~ means the home directory, the one expansion a text
        # editor's "~/web" expects. Nothing else is expanded.
        case $value in
          '~') [ -n "$HOME" ] && value=$HOME ;;
          '~'/*) [ -n "$HOME" ] && value=$HOME${value#'~'} ;;
        esac
        CFG_OUTDIR=$value
        ;;
      on-conflict)
        CFG_CONFLICT=$(norm_conflict "$value") ||
          die_usage "$desc $file, line $n: on-conflict must be one of: rename, skip, overwrite, ask"
        ;;
      backup)
        CFG_BACKUP=$(cfg_bool_to "$value") ||
          die_usage "$desc $file, line $n: backup expects yes or no"
        ;;
      keep-metadata)
        CFG_KEEP_METADATA=$(cfg_bool_to "$value") ||
          die_usage "$desc $file, line $n: keep-metadata expects yes or no"
        ;;
      jobs)
        case $value in
          *[!0-9]*|'')
            die_usage "$desc $file, line $n: jobs must be a number between 1 and 64" ;;
          ?????*)
            die_usage "$desc $file, line $n: jobs must be a number between 1 and 64" ;;
        esac
        [ "$value" -ge 1 ] && [ "$value" -le 64 ] ||
          die_usage "$desc $file, line $n: jobs must be a number between 1 and 64"
        CFG_JOBS=$value
        ;;
      progress)
        case $(printf '%s' "$value" | LC_ALL=C tr 'A-Z' 'a-z') in
          auto|on|off) value=$(printf '%s' "$value" | LC_ALL=C tr 'A-Z' 'a-z') ;;
          *)
            die_usage "$desc $file, line $n: progress must be one of: auto, on, off" ;;
        esac
        # The environment keeps its precedence: an EGOMAT_PROGRESS that the
        # caller exported is not overridden by the file.
        [ "$_EGOMAT_PROGRESS_FROM_ENV" -eq 1 ] || EGOMAT_PROGRESS=$value
        ;;
      *)
        die_usage "$desc $file, line $n: unknown setting \"$key\" (known settings: format, quality, level, output-dir, on-conflict, backup, keep-metadata, jobs, progress)"
        ;;
    esac
  done <"$file"
}

# Fill the CFG_* variables from the configuration file and the selected
# preset. Called once by each command that consumes defaults, before its
# own option parsing: every explicit flag then overwrites the value it
# controls, so the layers stay predictable (command-line flags > selected
# preset > configuration file > built-in defaults).
egomat_load_config() {
  CFG_FORMAT=""
  CFG_QUALITY=""
  CFG_LEVEL=""
  CFG_OUTDIR=""
  CFG_CONFLICT=""
  CFG_BACKUP=""
  CFG_KEEP_METADATA=""
  CFG_JOBS=""
  local file pfile
  file=$(egomat_config_path)
  if [ -f "$file" ]; then
    [ -r "$file" ] || die_usage "cannot read configuration file: $file"
    egomat_read_settings_file "$file" "configuration file"
  elif [ -n "${EGOMAT_CONFIG:-}" ]; then
    # An explicitly named file must exist and be readable; the default
    # location may simply be absent.
    die_usage "configuration file not found: $file"
  fi
  # The selected preset sits on top of the user defaults: a key it sets
  # replaces the configuration file's value, and the next explicit flag
  # replaces it again.
  if [ -n "${EGOMAT_PRESET:-}" ]; then
    egomat_preset_file_to pfile "$EGOMAT_PRESET"
    if [ ! -f "$pfile" ]; then
      die_usage "preset not found: $EGOMAT_PRESET (expected a file at $pfile)"
    fi
    [ -r "$pfile" ] || die_usage "cannot read preset: $pfile"
    egomat_read_settings_file "$pfile" "preset file"
  fi
}

# ---------------------------------------------------------------------------
# File lists. --files-from FILE reads newline-delimited paths, --files-from0
# FILE reads NUL-delimited paths, and "-" reads standard input. Entries are
# taken literally (no globbing or word splitting), in file order, and empty
# entries are ignored. Each entry is added to the inputs exactly as if it had
# been given on the command line. Standard input can only be listed once per
# run.
# ---------------------------------------------------------------------------
EGOMAT_LIST_ENTRIES=()
EGOMAT_STDIN_LIST_USED=0

# Fill EGOMAT_LIST_ENTRIES from standard input: one path per line when $1
# is a newline, one path per NUL when $1 is empty (bash collapses $'\0' to
# an empty string, and read treats an empty delimiter as NUL).
read_list_stream() {
  local delim=$1 line
  EGOMAT_LIST_ENTRIES=()
  while IFS= read -r -d "$delim" line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    EGOMAT_LIST_ENTRIES+=("$line")
  done
}

# Fill EGOMAT_LIST_ENTRIES with the paths named in the file list $2
# ("-" reads standard input, once per run). $3 is the delimiter as for
# read_list_stream. Dies with $1 as the command name when the list
# cannot be read.
read_file_list() {
  local cmd=$1 src=$2 delim=$3
  EGOMAT_LIST_ENTRIES=()
  if [ "$src" = - ]; then
    if [ "$EGOMAT_STDIN_LIST_USED" -eq 1 ]; then
      die_usage "$cmd: standard input can only be listed once"
    fi
    if [ -t 0 ]; then
      die_usage "$cmd: cannot read the file list from a terminal (pipe it in, or name a file)"
    fi
    EGOMAT_STDIN_LIST_USED=1
    read_list_stream "$delim"
    return 0
  fi
  if [ -d "$src" ]; then
    die_usage "$cmd: file list is a directory: $src"
  fi
  [ -r "$src" ] || die_usage "$cmd: cannot read file list: $src"
  read_list_stream "$delim" <"$src" || die_usage "$cmd: cannot read file list: $src"
}

# Handle the --files-from/--files-from0 options for the command in $1:
# $2 is the option word, $3 its value. The listed paths are appended to
# the caller's files array (bash dynamic scoping, like the OPT_* variables
# read by convert_one).
take_file_list() {
  local cmd=$1 opt=$2 src=$3 delim
  case $opt in
    --files-from0*) delim=$'\0' ;;
    *)              delim=$'\n' ;;
  esac
  read_file_list "$cmd" "$src" "$delim"
  files+=("${EGOMAT_LIST_ENTRIES[@]}")
}

# Fill EGOMAT_INPUT_FILES from the input arguments. Regular files are kept
# as given (their contents are checked later, per file). Directories are
# walked only with OPT_RECURSIVE=1; without it they are a usage error that
# stops the batch before it starts. $1 names the calling command for the
# error message.
expand_inputs() {
  local cmd=$1 item item_safe f
  shift
  EGOMAT_INPUT_FILES=()
  for item in "$@"; do
    if [ -f "$item" ]; then
      EGOMAT_INPUT_FILES+=("$item")
    elif [ -d "$item" ]; then
      if [ "${OPT_RECURSIVE:-0}" -ne 1 ]; then
        die_usage "$cmd: input is a directory (use --recursive): $item"
      fi
      safe_path_to item_safe "$item"
      # GNU find quotes control characters in its own diagnostics, so a
      # hostile directory name cannot reach the terminal through them.
      while IFS= read -r -d '' f; do
        if [ -L "$f" ] && [ ! -f "$f" ]; then
          log_verbose "skipping (unusable link): $f"
          continue
        fi
        if is_image_name "$f"; then
          EGOMAT_INPUT_FILES+=("$f")
        else
          if [ "$EGOMAT_DRY_RUN" -eq 1 ]; then
            printf 'would skip: %s (not an image)\n' "$(sanitize_display "$f")"
          else
            log_info "skipping (not an image): $f"
          fi
          EGOMAT_SKIPPED_INPUTS=$((EGOMAT_SKIPPED_INPUTS + 1))
        fi
      # Hidden entries are pruned, and only regular files and symlinks are
      # candidates; -mindepth keeps the directory itself out of the prune.
      done < <(find -H "$item_safe" -mindepth 1 \( -name '.*' -prune \) -o \
        \( \( -type f -o -type l \) -print0 \) | LC_ALL=C sort -z)
    else
      # Missing, or not a regular file: keep it so the per-file handler
      # reports the failure.
      EGOMAT_INPUT_FILES+=("$item")
    fi
  done
  if [ ${#EGOMAT_INPUT_FILES[@]} -eq 0 ]; then
    # Only directory arguments were given and none held an image: say so
    # instead of finishing silently.
    log_warn "no image files found (nothing to do)"
  fi
}

# ---------------------------------------------------------------------------
# Run accounting, used for the summary the menu actions show when they finish.
# ---------------------------------------------------------------------------
EGOMAT_CONVERTED=0
EGOMAT_OPTIMIZED=0
EGOMAT_ALREADY_OPTIMAL=0
EGOMAT_NOT_SMALLER=0
EGOMAT_SKIPPED=0
EGOMAT_SKIPPED_INPUTS=0
EGOMAT_FAILED=0
EGOMAT_BYTES_IN=0
EGOMAT_BYTES_OUT=0
EGOMAT_OUTPUT_PATHS=()

# Remember the output path of a file that was written, so the final
# summary can list every output without re-scanning the batch.
egomat_record_output() {
  EGOMAT_OUTPUT_PATHS+=("$1")
}

track_sizes() {
  EGOMAT_BYTES_IN=$((EGOMAT_BYTES_IN + ${1:-0}))
  EGOMAT_BYTES_OUT=$((EGOMAT_BYTES_OUT + ${2:-0}))
}

saved_bytes() {
  local s=$((EGOMAT_BYTES_IN - EGOMAT_BYTES_OUT))
  if [ "$s" -gt 0 ]; then printf '%s\n' "$s"; else printf '0\n'; fi
}

# Print the signed integer percent change, (in-out)/in*100, rounded.
# Empty when there is no byte total yet.
saved_percent() {
  if [ "$EGOMAT_BYTES_IN" -le 0 ]; then return 0; fi
  LC_ALL=C awk -v i="$EGOMAT_BYTES_IN" -v o="$EGOMAT_BYTES_OUT" 'BEGIN {
    p = (i - o) * 100.0 / i
    if (p >= 0) printf "%d", int(p + 0.5)
    else        printf "%d", -int(-p + 0.5)
  }'
}

# One no-leading-text size clause for a written-files count: saved bytes
# and percentage when the outputs are smaller, total sizes and growth
# when they are larger, or the totals when the sizes match. The caller
# supplies the count and the verb. Prints nothing when no size total
# has been tracked yet.
size_clause() {
  local _count=$1 _what=$2 s p ap
  if [ "$EGOMAT_BYTES_IN" -le 0 ]; then
    printf '%d file(s) %s' "$_count" "$_what"
    return 0
  fi
  s=$(saved_bytes)
  p=$(saved_percent)
  if [ "$EGOMAT_BYTES_OUT" -lt "$EGOMAT_BYTES_IN" ]; then
    if [ "$p" -gt 0 ]; then
      printf '%d file(s) %s, %s saved (%d%%)' "$_count" "$_what" "$(human "$s")" "$p"
    else
      printf '%d file(s) %s, %s saved (<1%%)' "$_count" "$_what" "$(human "$s")"
    fi
  elif [ "$EGOMAT_BYTES_OUT" -gt "$EGOMAT_BYTES_IN" ]; then
    ap=$((-p))
    if [ "$ap" -gt 0 ]; then
      printf '%d file(s) %s, %s -> %s (%d%% larger)' "$_count" "$_what" "$(human "$EGOMAT_BYTES_IN")" "$(human "$EGOMAT_BYTES_OUT")" "$ap"
    else
      printf '%d file(s) %s, %s -> %s (<1%% larger)' "$_count" "$_what" "$(human "$EGOMAT_BYTES_IN")" "$(human "$EGOMAT_BYTES_OUT")"
    fi
  else
    printf '%d file(s) %s, %s -> %s (same size)' "$_count" "$_what" "$(human "$EGOMAT_BYTES_IN")" "$(human "$EGOMAT_BYTES_OUT")"
  fi
}

report_text() {
  local t="" out
  if [ "$EGOMAT_CONVERTED" -gt 0 ]; then
    t="$t$(size_clause "$EGOMAT_CONVERTED" converted)"$'\n'
  fi
  if [ "$EGOMAT_OPTIMIZED" -gt 0 ]; then
    t="$t$(size_clause "$EGOMAT_OPTIMIZED" optimized)"$'\n'
  fi
  if [ "$EGOMAT_ALREADY_OPTIMAL" -gt 0 ]; then
    t="$t$(printf '%d file(s) already optimal' "$EGOMAT_ALREADY_OPTIMAL")"$'\n'
  fi
  if [ "$EGOMAT_NOT_SMALLER" -gt 0 ]; then
    t="$t$(printf '%d file(s) not smaller' "$EGOMAT_NOT_SMALLER")"$'\n'
  fi
  if [ "$EGOMAT_SKIPPED_INPUTS" -gt 0 ]; then
    t="$t$(printf '%d input(s) skipped (not an image)' "$EGOMAT_SKIPPED_INPUTS")"$'\n'
  fi
  if [ "$EGOMAT_SKIPPED" -gt 0 ]; then
    t="$t$(printf '%d file(s) skipped' "$EGOMAT_SKIPPED")"$'\n'
  fi
  if [ "$EGOMAT_FAILED" -gt 0 ]; then
    t="$t$(printf '%d file(s) failed' "$EGOMAT_FAILED")"$'\n'
  fi
  if [ "${#EGOMAT_OUTPUT_PATHS[@]}" -gt 0 ]; then
    t="$t"'outputs:'$'\n'
    for out in "${EGOMAT_OUTPUT_PATHS[@]}"; do
      t="$t  $(sanitize_display "$out")"$'\n'
    done
  fi
  printf '%s' "$t"
}

# "finished in 42 s" for a run that did something and took at least a
# second; nothing otherwise, so quick jobs stay quiet.
duration_text() {
  local n
  n=$((EGOMAT_CONVERTED + EGOMAT_OPTIMIZED + EGOMAT_ALREADY_OPTIMAL +
       EGOMAT_NOT_SMALLER + EGOMAT_SKIPPED + EGOMAT_SKIPPED_INPUTS + EGOMAT_FAILED))
  [ "$n" -gt 0 ] || return 0
  LC_ALL=C awk -v a="$EGOMAT_START" -v b="$(egomat_now)" 'BEGIN {
    s = b - a
    if (s < 1) exit 0
    h = int(s / 3600)
    m = int((s - 3600 * h) / 60)
    sec = int(s - 3600 * h - 60 * m)
    if (h > 0)      printf "finished in %d h %02d m %02d s\n", h, m, sec
    else if (m > 0) printf "finished in %d m %02d s\n", m, sec
    else            printf "finished in %d s\n", sec
  }'
}

# Show the accumulated result, then return the command's exit status.
finish() {
  local rc=${1:-0} body t
  egomat_progress_clear
  body=$(report_text)
  t=$(duration_text)
  # $() above strips the trailing newline, so the duration line needs one
  # of its own; when t is empty, body keeps its single trailing newline.
  [ -n "$t" ] && body="$body"$'\n'"$t"
  if [ -n "$body" ]; then
    if [ "${EGOMAT_INTERACTIVE:-0}" -eq 1 ]; then
      if [ "$rc" -ne 0 ]; then
        ui_error "$EGOMAT_NAME" "$body"
      else
        ui_msg "$EGOMAT_NAME" "$body"
      fi
    elif [ "$EGOMAT_LOG_LEVEL" != quiet ]; then
      printf '%s\n' "$body" >&2
    fi
  fi
  return "$rc"
}
