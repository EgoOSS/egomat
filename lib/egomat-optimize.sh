# shellcheck shell=bash
# egomat — image optimisation engine.
#
# Three levels, applied per format:
#
#   light       never touches pixel data; strips metadata and re-packs the
#               bitstream losslessly (JPEG Huffman tables, PNG deflate, ...)
#   balanced    small, visually invisible quality loss
#   aggressive  larger savings, still reviewable by eye
#
# Every file is optimised into a temporary copy first and only replaces the
# original when the result is actually smaller.

norm_level() {
  case $(printf '%s' "${1-}" | LC_ALL=C tr 'A-Z' 'a-z') in
    light|lossless|fast)         printf 'light\n' ;;
    balanced|normal|default|mid) printf 'balanced\n' ;;
    aggressive|max|maximum|strong|heavy) printf 'aggressive\n' ;;
    *)                           printf '' ;;
  esac
}

# ---------------------------------------------------------------------------
# Per-format passes. Every one of them works on the temporary copy in place
# and returns 0 even when the tool is missing (the file simply stays as it is).
# ---------------------------------------------------------------------------

EGOMAT_TEMP_FILES=()
EGOMAT_TEMP_PATH=""
EGOMAT_WORKDIR=""
EGOMAT_IM_SOURCE=""
EGOMAT_IM_TEMP=""

# Claimed output names: empty placeholders that reserve an output path
# before a slow conversion (see claim_path). They are tracked apart from
# real temporaries so the exit traps can tell them apart — a placeholder
# is removed only while it is still empty. Once the real output has been
# moved in, a signal arriving before the claim is forgotten must not
# delete the finished file.
EGOMAT_CLAIMED_FILES=()

egomat_claim() {
  EGOMAT_CLAIMED_FILES+=("$1")
}

egomat_forget_claim() {
  local remove=$1 path
  local -a keep=()
  for path in "${EGOMAT_CLAIMED_FILES[@]}"; do
    [ "$path" = "$remove" ] || keep+=("$path")
  done
  EGOMAT_CLAIMED_FILES=("${keep[@]}")
}

egomat_remove_claim() {
  local path=$1
  if rm -f -- "$path"; then
    egomat_forget_claim "$path"
  else
    return 1
  fi
}

# Create a private 0700 per-run scratch directory in a path free of backend
# metacharacters (%, [, ], *, ?, :, newlines, leading option characters).
egomat_work_dir() {
  if [ -n "$EGOMAT_WORKDIR" ] && [ -d "$EGOMAT_WORKDIR" ]; then
    return 0
  fi
  local base=${TMPDIR:-/tmp}
  if path_needs_safe_stage "$base"; then
    base=/tmp
  fi
  EGOMAT_WORKDIR=$(mktemp -d "$base/egomat-work.XXXXXXXX" 2>/dev/null) ||
    EGOMAT_WORKDIR=$(mktemp -d "/tmp/egomat-work.XXXXXXXX") || return 1
  chmod 0700 -- "$EGOMAT_WORKDIR" 2>/dev/null || true
}

# True when a path contains characters that image backends expand or
# misparse (ImageMagick/FFmpeg %d, ImageMagick wildcards, newlines, or
# leading option/protocol prefixes).
path_needs_safe_stage() {
  local p=$1 first
  case $p in
    *[?*%'
']* | *'['* | *']'*) return 0 ;;
    -*|+*|!*|\(*|\)*|@*|'|'*) return 0 ;;
  esac
  first=${p%%/*}
  case $first in
    *:*) return 0 ;;
  esac
  return 1
}

egomat_temp_file() {
  local dir=$1 tag=$2 suffix=${3-} template
  safe_path_to dir "$dir"
  template="$dir/.egomat-${tag}.XXXXXXXX"
  if [ -n "$suffix" ]; then
    EGOMAT_TEMP_PATH=$(mktemp --suffix=".$suffix" "$template") || return 1
  else
    EGOMAT_TEMP_PATH=$(mktemp "$template") || return 1
  fi
  EGOMAT_TEMP_FILES+=("$EGOMAT_TEMP_PATH")
}

egomat_cleanup_temps() {
  local path
  for path in "${EGOMAT_TEMP_FILES[@]}"; do
    rm -f -- "$path"
  done
  if [ -n "$EGOMAT_WORKDIR" ]; then
    egomat_rm_scratch "$EGOMAT_WORKDIR"
    EGOMAT_WORKDIR=""
  fi
  for path in "${EGOMAT_CLAIMED_FILES[@]}"; do
    # An empty file is still just the placeholder; anything else is a
    # finished output this run never got around to unregistering.
    [ -s "$path" ] || rm -f -- "$path"
  done
}

egomat_forget_temp() {
  local remove=$1 path
  local -a keep=()
  for path in "${EGOMAT_TEMP_FILES[@]}"; do
    [ "$path" = "$remove" ] || keep+=("$path")
  done
  EGOMAT_TEMP_FILES=("${keep[@]}")
}

egomat_remove_temp() {
  local path=$1
  if rm -f -- "$path"; then
    egomat_forget_temp "$path"
  else
    return 1
  fi
}

im_safe_cleanup() {
  if [ -n "${EGOMAT_IM_TEMP-}" ]; then
    egomat_remove_temp "$EGOMAT_IM_TEMP" || true
    EGOMAT_IM_TEMP=""
  fi
}

# ImageMagick 6 expands the wildcard characters *, ?, [, and ] in file
# names on its own, and ImageMagick / FFmpeg expand printf patterns like %d.
# ImageMagick also picks the coder from the name (extension or prefix).
#
# Set EGOMAT_IM_SOURCE to a safe path inside EGOMAT_WORKDIR when needed:
# - an extensionless copy when the extension is not a known image name
# - a symlink preserving the known extension when the path contains
#   wildcards, %, newlines, or unsafe prefixes
# - the path unchanged otherwise.
#
# Runs in the calling shell so EGOMAT_WORKDIR / EGOMAT_TEMP_FILES stay
# tracked by the main shell's traps. Callers should call im_safe_cleanup
# once done so per-file temporaries do not accumulate across batches.
im_safe_source() {
  local src=$1 target ext
  EGOMAT_IM_SOURCE=$src
  EGOMAT_IM_TEMP=""
  ext=$(file_ext "$src")
  case " $EGOMAT_IMAGE_EXTS " in
    *" $ext "*) ;;
    *)
      if egomat_work_dir &&
         EGOMAT_TEMP_PATH=$(mktemp "$EGOMAT_WORKDIR/srcXXXXXXXX" 2>/dev/null); then
        EGOMAT_TEMP_FILES+=("$EGOMAT_TEMP_PATH")
        if cp -- "$src" "$EGOMAT_TEMP_PATH" 2>/dev/null; then
          EGOMAT_IM_SOURCE=$EGOMAT_TEMP_PATH
          EGOMAT_IM_TEMP=$EGOMAT_TEMP_PATH
        else
          egomat_remove_temp "$EGOMAT_TEMP_PATH"
        fi
      fi
      return 0
      ;;
  esac
  if ! path_needs_safe_stage "$src"; then
    return 0
  fi
  if ! egomat_work_dir; then
    return 0
  fi
  if ! EGOMAT_TEMP_PATH=$(mktemp --suffix=".$ext" "$EGOMAT_WORKDIR/imsrc.XXXXXXXX" 2>/dev/null); then
    return 0
  fi
  EGOMAT_TEMP_FILES+=("$EGOMAT_TEMP_PATH")
  case $src in
    /*) target=$src ;;
    *)  target=${PWD%/}/$src ;;
  esac
  if rm -f -- "$EGOMAT_TEMP_PATH" &&
     ln -s -- "$target" "$EGOMAT_TEMP_PATH" 2>/dev/null; then
    EGOMAT_IM_SOURCE=$EGOMAT_TEMP_PATH
    EGOMAT_IM_TEMP=$EGOMAT_TEMP_PATH
  else
    egomat_forget_temp "$EGOMAT_TEMP_PATH"
  fi
  return 0
}

egomat_install_temp_traps() {
  trap 'egomat_progress_clear; egomat_cleanup_temps' EXIT
  trap 'egomat_progress_clear; egomat_cleanup_temps; exit 129' HUP
  trap 'egomat_progress_clear; egomat_cleanup_temps; exit 130' INT
  trap 'egomat_progress_clear; egomat_cleanup_temps; exit 143' TERM
}

image_readable() {
  local f=$1 m dims rc=1
  safe_path_to f "$f"
  im_safe_source "$f"
  f=$EGOMAT_IM_SOURCE
  # The format is taken from the content of the file, never from a prefix
  # built from its name: a name that selects a scripting coder must not
  # decide how the file is read.
  if m=$(detect_magick); then
    if [ "$m" = magick ]; then
      if dims=$(magick identify -quiet -format '%w %h\n' "$f" 2>/dev/null); then
        [[ $dims =~ ^[1-9][0-9]*[[:space:]]+[1-9][0-9]* ]] && rc=0
      fi
    elif have identify; then
      if dims=$(identify -quiet -format '%w %h\n' "$f" 2>/dev/null); then
        [[ $dims =~ ^[1-9][0-9]*[[:space:]]+[1-9][0-9]* ]] && rc=0
      fi
    else
      if dims=$(im "$f" -format '%w %h\n' info: 2>/dev/null); then
        [[ $dims =~ ^[1-9][0-9]*[[:space:]]+[1-9][0-9]* ]] && rc=0
      fi
    fi
  fi

  if [ "$rc" -ne 0 ] && have ffprobe; then
    dims=$(ffprobe -v error -protocol_whitelist file,pipe -select_streams v:0 \
      -show_entries stream=width,height -of csv=p=0 "$f" 2>/dev/null)
    dims=${dims%%$'\n'*}
    dims=${dims//,/ }
    [[ $dims =~ ^[1-9][0-9]*[[:space:]]+[1-9][0-9]*$ ]] && rc=0
  fi

  if [ "$rc" -ne 0 ] && [ "$(file_ext "$f")" = svg ] && have svgo; then
    svgo -i "$f" -o /dev/null --multipass >/dev/null 2>&1 && rc=0
  fi
  im_safe_cleanup
  return "$rc"
}

_pngquant() {
  local f=$1 range=$2 o
  have pngquant || return 0
  egomat_temp_file "$(dirname_of "$f")" pq png || return 0
  o=$EGOMAT_TEMP_PATH
  if pngquant --force --skip-if-larger --strip --speed 1 \
      --quality="$range" --output "$o" "$f" >/dev/null 2>&1; then
    if [ -s "$o" ]; then mv -f -- "$o" "$f"; fi
  fi
  egomat_remove_temp "$o"
  return 0
}

_png_recompress() {
  local f=$1 level=$2 o
  if have oxipng; then
    case $level in
      aggressive) oxipng -q -o max --strip all  "$f" >/dev/null 2>&1 ;;
      balanced)   oxipng -q -o 4   --strip safe "$f" >/dev/null 2>&1 ;;
      *)          oxipng -q -o 2   --strip safe "$f" >/dev/null 2>&1 ;;
    esac
    return 0
  fi
  if have optipng; then
    optipng -quiet -o2 -strip all "$f" >/dev/null 2>&1
    return 0
  fi
  if have zopflipng; then
    egomat_temp_file "$(dirname_of "$f")" zp png || return 0
    o=$EGOMAT_TEMP_PATH
    if zopflipng -y -q "$f" "$o" >/dev/null 2>&1 && [ -s "$o" ]; then
      mv -f -- "$o" "$f"
    fi
    egomat_remove_temp "$o"
    return 0
  fi
  return 0
}

_opt_png() {
  local f=$1 level=$2
  case $level in
    aggressive) _pngquant "$f" 50-80 ;;
    balanced)   _pngquant "$f" 70-95 ;;
  esac
  _png_recompress "$f" "$level"
}

_opt_jpeg() {
  local f=$1 level=$2 q="" o ext
  ext=$(file_ext "$f")
  case $level in
    aggressive) q=72 ;;
    balanced)   q=85 ;;
  esac
  if have jpegoptim; then
    if [ -n "$q" ]; then
      jpegoptim --strip-all --all-progressive --preserve --quiet \
        --max="$q" "$f" >/dev/null 2>&1
    else
      jpegoptim --strip-all --all-progressive --preserve --quiet \
        "$f" >/dev/null 2>&1
    fi
    return 0
  fi
  if have jpegtran; then
    egomat_temp_file "$(dirname_of "$f")" jt "$ext" || return 0
    o=$EGOMAT_TEMP_PATH
    if jpegtran -optimize -progressive -copy none -outfile "$o" "$f" >/dev/null 2>&1 &&
       [ -s "$o" ]; then
      mv -f -- "$o" "$f"
    fi
    egomat_remove_temp "$o"
    return 0
  fi
  return 0
}

_opt_webp() {
  local f=$1 level=$2 q="" o png
  case $level in
    aggressive) q=68 ;;
    balanced)   q=82 ;;
  esac

  if [ -z "$q" ]; then
    # Light: strip metadata only, pixels untouched.
    if have webpmux; then
      egomat_temp_file "$(dirname_of "$f")" wm webp || return 0
      o=$EGOMAT_TEMP_PATH
      if webpmux -strip all "$f" -o "$o" >/dev/null 2>&1 && [ -s "$o" ]; then
        mv -f -- "$o" "$f"
      fi
      egomat_remove_temp "$o"
    fi
    return 0
  fi

  have cwebp && have dwebp || return 0
  egomat_temp_file "$(dirname_of "$f")" wp-png png || return 0
  png=$EGOMAT_TEMP_PATH
  if ! egomat_temp_file "$(dirname_of "$f")" wp-webp webp; then
    egomat_remove_temp "$png"
    return 0
  fi
  o=$EGOMAT_TEMP_PATH
  if dwebp -quiet "$f" -o "$png" >/dev/null 2>&1; then
    if cwebp -quiet -mt -q "$q" "$png" -o "$o" >/dev/null 2>&1 && [ -s "$o" ]; then
      mv -f -- "$o" "$f"
    fi
  fi
  egomat_remove_temp "$png"
  egomat_remove_temp "$o"
  return 0
}

_opt_gif() {
  local f=$1 level=$2 o ok=0
  have gifsicle || return 0
  egomat_temp_file "$(dirname_of "$f")" gi gif || return 0
  o=$EGOMAT_TEMP_PATH
  case $level in
    aggressive) gifsicle -O3 --careful --lossy=80 "$f" -o "$o" >/dev/null 2>&1 && ok=1 ;;
    *)          gifsicle -O3 --careful "$f" -o "$o" >/dev/null 2>&1 && ok=1 ;;
  esac
  if [ "$ok" -eq 1 ] && [ -s "$o" ]; then mv -f -- "$o" "$f"; fi
  egomat_remove_temp "$o"
  return 0
}

_opt_svg() {
  local f=$1 o
  have svgo || return 0
  egomat_temp_file "$(dirname_of "$f")" sv svg || return 0
  o=$EGOMAT_TEMP_PATH
  if svgo -i "$f" -o "$o" --multipass >/dev/null 2>&1 && [ -s "$o" ]; then
    mv -f -- "$o" "$f"
  fi
  egomat_remove_temp "$o"
  return 0
}

_opt_generic() {
  local f=$1 level=$2 ext=$3 q format o safe ok=0
  case $level in
    aggressive) q=70 ;;
    balanced)   q=85 ;;
    *)          q=95 ;;
  esac
  detect_magick >/dev/null 2>&1 || return 0
  # The format comes from the content of the file, not from its name: a
  # name that selects a scripting coder ("payload.msl") must never decide
  # how the file is read or written. The same goes for page-description,
  # metafile, and any other vector coder: reading one means handing the
  # file to a delegate (Ghostscript, ...) or a bytecode interpreter,
  # which a raster optimizer must never do. Those files stay unchanged.
  im_safe_source "$f"
  safe=$EGOMAT_IM_SOURCE
  format=$(im "${safe}[0]" -format '%m\n' info: 2>/dev/null) || { im_safe_cleanup; return 0; }
  format=${format%%$'\n'*}
  case $format in
    ''|MSL|MVG|CAPTION|LABEL|PANGO|TEXT|XC|PATTERN|GRADIENT|PLASMA|VIDEO|VID|\
    PS|PS2|PS3|EPS|EPSI|PDF|XPS|PCL|PTD|WMF|EMF|WMF2|EMF2|SVG|SVGS|WSVG)
      im_safe_cleanup
      return 0
      ;;
  esac
  egomat_temp_file "$(dirname_of "$f")" gen "$ext" || { im_safe_cleanup; return 0; }
  o=$EGOMAT_TEMP_PATH
  if [ "$format" = TIFF ]; then
    im "$format:$safe" -strip -compress lzw "$format:$o" >/dev/null 2>&1 && ok=1
  else
    im "$format:$safe" -strip -quality "$q" "$format:$o" >/dev/null 2>&1 && ok=1
  fi
  im_safe_cleanup
  if [ "$ok" -eq 1 ] && [ -s "$o" ]; then mv -f -- "$o" "$f"; fi
  egomat_remove_temp "$o"
  return 0
}

optimize_apply() {
  local f=$1 ext=$2 level=$3
  case $ext in
    png)      _opt_png "$f" "$level" ;;
    jpg|jpeg) _opt_jpeg "$f" "$level" ;;
    webp)     _opt_webp "$f" "$level" ;;
    gif)      _opt_gif "$f" "$level" ;;
    svg)      _opt_svg "$f" "$level" ;;
    *)        _opt_generic "$f" "$level" "$ext" ;;
  esac
  return 0
}

# ---------------------------------------------------------------------------
# One file
# ---------------------------------------------------------------------------
backup_of() {
  local src=$1 b stage src_dir
  dirname_to src_dir "$src"
  if ! egomat_temp_file "$src_dir" backup; then
    log_error "cannot create backup for: $src"
    return 1
  fi
  stage=$EGOMAT_TEMP_PATH
  if ! cp --preserve=mode,timestamps -- "$src" "$stage"; then
    egomat_remove_temp "$stage"
    log_error "cannot create backup for: $src"
    return 1
  fi
  while :; do
    if ! unique_path_to b "$src.egomat-orig"; then
      egomat_remove_temp "$stage"
      log_error "cannot create backup for: $src"
      return 1
    fi
    if ln -- "$stage" "$b" 2>/dev/null; then
      break
    fi
    if [ ! -e "$b" ] && [ ! -L "$b" ]; then
      egomat_remove_temp "$stage"
      log_error "cannot create backup: $b"
      return 1
    fi
  done
  egomat_remove_temp "$stage"
  log_verbose "backup: $b"
}

optimize_one() {
  local src
  safe_path_to src "$1"
  local level=$OPT_LEVEL
  local ext dir base stem sfx target work workdir stage_work before after policy claimed tries
  local real write_to mode

  if [ ! -f "$src" ]; then
    log_error "not a file: $src"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi

  # A symbolic link is optimized through its target: writing the result
  # over the link itself would quietly replace it with a regular file.
  real=$src
  if [ -L "$src" ]; then
    capture_path_to real readlink -f -- "$src" 2>/dev/null || real=$src
    [ -f "$real" ] || real=$src
  fi

  ext=$(file_ext "$src")
  dirname_to dir "$src"
  base=${src##*/}
  stem=$base
  case $stem in *.*) stem=${stem%.*} ;; esac
  sfx=${base#"$stem"}

  local od="" note="" conflict_note=""
  if [ -z "$OPT_OUTDIR" ] && [ -z "$OPT_SUFFIX" ]; then
    target=$src
  else
    od=${OPT_OUTDIR:-$dir}
    target="$od/$stem$OPT_SUFFIX$sfx"
    # Never let an optimized copy replace its own source.
    if [ "$target" = "$src" ] || { [ -e "$target" ] && [ "$target" -ef "$src" ]; }; then
      target="$od/$stem$OPT_SUFFIX-egomat$sfx"
      note="renamed to keep the source name free"
    fi
    policy=$OPT_CONFLICT
    if [ -e "$target" ] || [ -L "$target" ]; then
      if [ "$policy" = ask ]; then
        if [ "$EGOMAT_DRY_RUN" -eq 1 ]; then
          policy= # the plan below reports that the decision is pending
          conflict_note="ask at run time (target exists)"
        else
          policy=$(conflict_ask "$target") || policy=skip
        fi
      fi
      case $policy in
        overwrite)
          if [ -d "$target" ]; then
            log_error "cannot overwrite directory: $target"
            EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
            return 1
          fi
          conflict_note="overwrite existing"
          ;;
        skip)
          if [ "$EGOMAT_DRY_RUN" -eq 1 ]; then
            egomat_progress_clear
            printf 'would skip: %s (target exists: %s)\n' \
              "$(sanitize_display "$src")" "$(sanitize_display "$target")"
          else
            log_info "$(basename -- "$src") skipped (target exists: $target)"
            EGOMAT_SKIPPED=$((EGOMAT_SKIPPED + 1))
          fi
          return 0
          ;;
        rename)
          unique_path_to target "$target" || {
            log_error "cannot find a free name for: $src"
            EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
            return 1
          }
          conflict_note="unique rename (target exists)"
          ;;
      esac
    fi
  fi

  if [ "$EGOMAT_DRY_RUN" -eq 1 ]; then
    local op="level $level" decision backup
    if [ "$target" = "$src" ]; then
      if [ "$OPT_FORCE" -eq 1 ]; then
        decision="replace in place, even if not smaller"
      else
        decision="replace in place only if the result is smaller"
      fi
    else
      decision="write optimized copy"
    fi
    if [ -n "$conflict_note" ]; then
      decision="$decision; $conflict_note"
    fi
    if [ -n "$note" ]; then
      decision="$decision; $note"
    fi
    if [ "$OPT_BACKUP" -eq 1 ]; then
      unique_path_to backup "$src.egomat-orig" || backup="$src.egomat-orig"
      decision="backup as $backup first; $decision"
    fi
    if [ -n "$od" ] && [ ! -d "$od" ]; then
      decision="$decision; create directory $od"
    fi
    egomat_progress_clear
    printf 'would optimize: %s -> %s (%s; %s)\n' \
      "$(sanitize_display "$src")" "$(sanitize_display "$target")" \
      "$(sanitize_display "$op")" "$(sanitize_display "$decision")"
    return 0
  fi

  if [ -n "$od" ] && ! mkdir -p -- "$od" 2>/dev/null; then
    log_error "cannot create directory: $od"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi

  # Claim a copy's output name before the (slow) optimization, for the same
  # reason convert claims its output: two parallel runs must not end up
  # writing over each other's unique rename. In-place optimization does not
  # claim (the target is the source itself); overwrite policy means the
  # clobber is what was asked for.
  claimed=0
  if [ "$target" != "$src" ] && [ "$policy" != overwrite ]; then
    tries=0
    while :; do
      if claim_path "$target"; then
        claimed=1
        egomat_claim "$target"
        break
      fi
      if [ -e "$target" ] || [ -L "$target" ]; then
        unique_path_to target "$target" || break
      else
        break
      fi
      tries=$((tries + 1))
      [ "$tries" -lt 100 ] || break
    done
  fi
  if [ "$claimed" -ne 1 ] && [ "$target" != "$src" ] &&
     [ "$policy" != overwrite ] && { [ -e "$target" ] || [ -L "$target" ]; }; then
    # The claim loop gave up on an existing target: writing now would
    # clobber a file this run never claimed.
    log_error "cannot reserve an output name for: $src"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi

  # An in-place run writes to the file the link points at, so the link
  # itself survives. Stage the final temp file in write_to's directory so
  # the replacement mv is an atomic same-filesystem rename and --outdir
  # works even when the source directory is read-only.
  write_to=$target
  if [ "$target" = "$src" ] && [ "$real" != "$src" ]; then
    write_to=$real
  fi
  if [ "$target" != "$src" ] && [ -d "$write_to" ]; then
    [ "$claimed" -eq 1 ] && egomat_remove_claim "$target"
    log_error "cannot overwrite directory: $write_to"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi

  dirname_to workdir "$write_to"
  if ! egomat_temp_file "$workdir" opt "$ext"; then
    [ "$claimed" -eq 1 ] && egomat_remove_claim "$target"
    log_error "cannot create temporary file for: $src"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi
  work=$EGOMAT_TEMP_PATH

  # Remember the mode of the original: the optimizers write a fresh file
  # over the working copy, and a temporary file is readable by its owner
  # only. Ensure the working copy is owner-writable while optimizing so
  # read-only (0444) sources can still be optimized, then restore mode.
  mode=$(stat -L -c '%a' -- "$real" 2>/dev/null) || mode=""
  before=$(fsize "$real")

  stage_work=$work
  if path_needs_safe_stage "$workdir"; then
    if ! egomat_work_dir || ! egomat_temp_file "$EGOMAT_WORKDIR" stage "$ext"; then
      egomat_remove_temp "$work"
      [ "$claimed" -eq 1 ] && egomat_remove_claim "$target"
      log_error "cannot create temporary file for: $src"
      EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
      return 1
    fi
    stage_work=$EGOMAT_TEMP_PATH
  fi

  if ! cp --preserve=mode,timestamps -- "$real" "$stage_work"; then
    [ "$stage_work" != "$work" ] && egomat_remove_temp "$stage_work"
    egomat_remove_temp "$work"
    [ "$claimed" -eq 1 ] && egomat_remove_claim "$target"
    log_error "cannot read: $src"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi
  chmod u+w -- "$stage_work" 2>/dev/null || true

  # The optimization pass follows the format the contents have (see
  # check_input_to), not the name: a JPEG called photo.png gets the JPEG
  # passes. The name is only the fallback for contents no signature
  # covers.
  optimize_apply "$stage_work" "${EGOMAT_INPUT_FORMAT:-$ext}" "$level"
  if [ -n "$mode" ]; then
    chmod "$mode" -- "$stage_work" 2>/dev/null || true
  fi

  after=$(fsize "$stage_work")
  if [ "$after" -eq 0 ]; then
    [ "$stage_work" != "$work" ] && egomat_remove_temp "$stage_work"
    egomat_remove_temp "$work"
    [ "$claimed" -eq 1 ] && egomat_remove_claim "$target"
    log_error "optimization produced an empty file: $src"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi

  if [ "$after" -ge "$before" ] && [ "$OPT_FORCE" -ne 1 ]; then
    [ "$stage_work" != "$work" ] && egomat_remove_temp "$stage_work"
    egomat_remove_temp "$work"
    [ "$claimed" -eq 1 ] && egomat_remove_claim "$target"
    if [ "$target" = "$src" ]; then
      log_info "$(basename -- "$src") is already optimal ($(human "$before"))"
      EGOMAT_ALREADY_OPTIMAL=$((EGOMAT_ALREADY_OPTIMAL + 1))
    else
      log_info "$(basename -- "$src") not smaller (no file written)"
      EGOMAT_NOT_SMALLER=$((EGOMAT_NOT_SMALLER + 1))
    fi
    return 0
  fi

  if ! image_readable "$stage_work" "$ext"; then
    [ "$stage_work" != "$work" ] && egomat_remove_temp "$stage_work"
    egomat_remove_temp "$work"
    [ "$claimed" -eq 1 ] && egomat_remove_claim "$target"
    log_error "cannot verify optimized image is readable: $src"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi

  if [ "$stage_work" != "$work" ]; then
    if ! mv -f -- "$stage_work" "$work"; then
      egomat_remove_temp "$stage_work"
      egomat_remove_temp "$work"
      [ "$claimed" -eq 1 ] && egomat_remove_claim "$target"
      log_error "cannot stage output for: $src"
      EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
      return 1
    fi
    egomat_forget_temp "$stage_work"
    if [ -n "$mode" ]; then
      chmod "$mode" -- "$work" 2>/dev/null || true
    fi
  fi

  if [ "$OPT_BACKUP" -eq 1 ] && ! backup_of "$src"; then
    egomat_remove_temp "$work"
    [ "$claimed" -eq 1 ] && egomat_remove_claim "$target"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi
  if ! safe_mv_file "$work" "$write_to"; then
    egomat_remove_temp "$work"
    [ "$claimed" -eq 1 ] && egomat_remove_claim "$target"
    log_error "cannot write: $write_to"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi
  egomat_forget_temp "$work"
  [ "$claimed" -eq 1 ] && egomat_forget_claim "$target"
  track_sizes "$before" "$after"
  EGOMAT_OPTIMIZED=$((EGOMAT_OPTIMIZED + 1))
  egomat_record_output "$target"
  if [ "$target" = "$src" ]; then
    log_info "$(basename -- "$src") $before -> $after bytes ($(human "$before") -> $(human "$after"))"
  else
    log_info "$(basename -- "$src") -> $target ($(human "$before") -> $(human "$after"))"
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Command
# ---------------------------------------------------------------------------
cmd_optimize() {
  if args_have_help_flag "$@"; then
    usage_optimize
    return 0
  fi
  # Defaults are layered: built-in < configuration file < selected preset,
  # and every explicit flag below overwrites the value it controls. The
  # preset is scanned first because --preset is itself one of those flags.
  args_preset_scan "$@"
  egomat_load_config
  OPT_LEVEL=${CFG_LEVEL:-balanced}
  OPT_OUTDIR=$CFG_OUTDIR
  OPT_SUFFIX=""
  OPT_CONFLICT=${CFG_CONFLICT:-rename}
  OPT_BACKUP=${CFG_BACKUP:-0}
  OPT_FORCE=0
  OPT_RECURSIVE=0
  local -a files=()

  while [ $# -gt 0 ]; do
    case $1 in
      --files-from|--files-from0)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        take_file_list optimize "$1" "$2"; shift 2 ;;
      --files-from=*|--files-from0=*)
        [ -n "${1#*=}" ] || die_usage "option ${1%%=*} needs a value"
        take_file_list optimize "${1%%=*}" "${1#*=}"; shift ;;
      --preset)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        shift 2 ;;
      --preset=*)
        [ -n "${1#*=}" ] || die_usage "option ${1%%=*} needs a value"
        shift ;;
      -l|--level)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        OPT_LEVEL=$(norm_level "$2"); shift 2 ;;
      --level=*)
        [ -n "${1#*=}" ] || die_usage "option --level needs a value"
        OPT_LEVEL=$(norm_level "${1#*=}"); shift ;;
      -o|--outdir|--output-dir)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        OPT_OUTDIR=$2; shift 2 ;;
      --outdir=*|--output-dir=*)
        [ -n "${1#*=}" ] || die_usage "option ${1%%=*} needs a value"
        OPT_OUTDIR=${1#*=}; shift ;;
      -s|--suffix)
        [ $# -ge 2 ] || die_usage "option $1 needs a value"
        OPT_SUFFIX=$2; shift 2 ;;
      --suffix=*)
        OPT_SUFFIX=${1#*=}; shift ;;
      --quiet)  EGOMAT_LOG_LEVEL=quiet; shift ;;
      --verbose) EGOMAT_LOG_LEVEL=verbose; shift ;;
      --backup) OPT_BACKUP=1; shift ;;
      --force)  OPT_FORCE=1; shift ;;
      --recursive) OPT_RECURSIVE=1; shift ;;
      --fail-fast) EGOMAT_FAIL_FAST=1; shift ;;
      --no-progress) EGOMAT_PROGRESS=off; shift ;;
      --on-conflict)
        [ $# -ge 2 ] || die_usage "option $1 needs a value"
        OPT_CONFLICT=$(norm_conflict "$2") ||
          die_usage "optimize: --on-conflict must be one of: rename, skip, overwrite, ask"
        shift 2 ;;
      --on-conflict=*)
        OPT_CONFLICT=$(norm_conflict "${1#*=}") ||
          die_usage "optimize: --on-conflict must be one of: rename, skip, overwrite, ask"
        shift ;;
      --dry-run) EGOMAT_DRY_RUN=1; shift ;;
      --)
        shift
        while [ $# -gt 0 ]; do files+=("$1"); shift; done
        ;;
      -*) die_usage "optimize: unknown option: $1" ;;
      *)  files+=("$1"); shift ;;
    esac
  done

  [ -n "$OPT_LEVEL" ] ||
    die_usage "optimize: --level must be one of: light, balanced, aggressive"
  [ ${#files[@]} -gt 0 ] || die_usage "optimize: no input files"
  if [ -n "$OPT_SUFFIX" ]; then
    suffix_is_safe "$OPT_SUFFIX" || die_usage "optimize: --suffix must not contain '/' or control characters"
  fi
  if [ "$OPT_CONFLICT" = ask ] && ! conflict_ask_available; then
    die_usage "optimize: --on-conflict ask needs an interactive session (a terminal or desktop dialogs); use rename, skip, or overwrite"
  fi

  optimizer_available ||
    die_dependency "optimize: no image optimizer found. Install one of oxipng, optipng, pngquant, jpegoptim, gifsicle, svgo, cwebp/webpmux or ImageMagick."
  expand_inputs optimize "${files[@]}"

  local f rc=0 ok=0 failed=0 in_format irc
  egomat_install_temp_traps
  EGOMAT_BATCH_TOTAL=${#EGOMAT_INPUT_FILES[@]}
  EGOMAT_BATCH_INDEX=0
  egomat_progress_begin
  for f in "${EGOMAT_INPUT_FILES[@]}"; do
    EGOMAT_BATCH_INDEX=$((EGOMAT_BATCH_INDEX + 1))
    egomat_progress_step "$f"
    check_input_to in_format "$f"
    irc=$?
    if [ "$irc" -eq 2 ]; then
      # Reported as not a readable image above; no optimizer is tried on it.
      EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
      failed=$((failed + 1))
      egomat_fail_fast_stop optimize && break
      continue
    fi
    if optimize_one "$f"; then
      ok=$((ok + 1))
    else
      failed=$((failed + 1))
      egomat_fail_fast_stop optimize && break
    fi
  done
  egomat_progress_end
  rc=$(egomat_batch_exit "$failed" "$ok")
  finish "$rc"
}
