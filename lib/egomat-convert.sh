# shellcheck shell=bash
# egomat — conversion engine.

EGOMAT_TARGETS="png jpg webp avif gif bmp tiff ico pdf"

norm_format() {
  local f
  f=$(printf '%s' "${1-}" | tr 'A-Z' 'a-z')
  f=${f#.}
  case $f in
    jpeg) f=jpg ;;
    tif)  f=tiff ;;
  esac
  printf '%s\n' "$f"
}

format_supported() {
  case " $EGOMAT_TARGETS " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

# Accept ImageMagick geometry: 1920, 1920x1080, 800x800!, 1920x>, x1080 ...
# Must carry at least one digit and stay short: a size is handed to the
# backends verbatim, and a 300-character string of punctuation is never a
# size.
check_geometry() {
  local g=${1-} allowed='^[0-9xX!<>^%]+$'
  [ ${#g} -le 32 ] || return 1
  [[ $g =~ $allowed ]] || return 1
  [[ $g =~ [0-9] ]] || return 1
  case $g in x|X) return 1 ;; esac
}

# ---------------------------------------------------------------------------
# Backends. Each returns 0 on success and leaves a complete file at $2.
# ---------------------------------------------------------------------------

# Rasterise an SVG with a real renderer (better than ImageMagick's fallback).
rt_rasterize_svg() {
  local src out w=""
  src=$(safe_path "$1")
  out=$(safe_path "$2")
  case ${OPT_RESIZE-} in
    [0-9]*) w=${OPT_RESIZE%%[!0-9]*} ;;
  esac
  if have rsvg-convert; then
    if [ -n "$w" ]; then
      rsvg-convert -w "$w" -o "$out" "$src" >/dev/null 2>&1 && return 0
    else
      rsvg-convert -o "$out" "$src" >/dev/null 2>&1 && return 0
    fi
  fi
  if have inkscape; then
    inkscape "$src" --export-type=png --export-filename="$out" >/dev/null 2>&1 && return 0
  fi
  if have resvg; then
    resvg "$src" "$out" >/dev/null 2>&1 && return 0
  fi
  return 1
}

rt_try_im() {
  local src out fmt=$3
  local -a a=()
  src=$(safe_path "$1")
  out=$(safe_path "$2")
  detect_magick >/dev/null 2>&1 || return 1
  rm -f -- "$out" 2>/dev/null

  # Still formats get the first frame only, so exactly one file comes out.
  case $fmt in
    png|jpg|bmp|tiff|ico|pdf) a+=("${src}[0]") ;;
    *)                        a+=("$src") ;;
  esac
  # Formats without an alpha channel need the transparency flattened.
  case $fmt in
    jpg|bmp|pdf) a+=(-background white -alpha remove -alpha off) ;;
  esac
  if [ -n "${OPT_RESIZE-}" ]; then
    a+=(-resize "$OPT_RESIZE")
  fi
  if [ "${OPT_KEEP_METADATA:-0}" -eq 0 ]; then
    a+=(-strip)
  fi
  case $fmt in
    jpg)  a+=(-quality "${OPT_QUALITY:-88}" -interlace Plane) ;;
    webp) a+=(-define 'webp:method=6' -quality "${OPT_QUALITY:-82}") ;;
    avif) a+=(-quality "${OPT_QUALITY:-60}") ;;
    png)  a+=(-define 'png:compression-level=9') ;;
    tiff) a+=(-compress lzw) ;;
    ico)  a+=(-define 'icon:auto-resize=256,128,64,48,32,16') ;;
    pdf)  a+=(-quality "${OPT_QUALITY:-90}") ;;
  esac
  a+=("$out")
  im "${a[@]}" >/dev/null 2>&1
}

rt_try_specialist() {
  local src out fmt=$3 ext q
  src=$(safe_path "$1")
  out=$(safe_path "$2")
  ext=$(file_ext "$src")
  rm -f -- "$out" 2>/dev/null
  case $fmt in
    webp)
      [ -z "${OPT_RESIZE-}" ] || return 1
      case $ext in png|jpg|tiff) ;; *) return 1 ;; esac
      have cwebp || return 1
      cwebp -quiet -mt -q "${OPT_QUALITY:-82}" "$src" -o "$out" >/dev/null 2>&1
      ;;
    avif)
      [ -z "${OPT_RESIZE-}" ] || return 1
      case $ext in png|jpg) ;; *) return 1 ;; esac
      have avifenc || return 1
      # avifenc counts down from 63 (the worst) to 0 (the best), while the
      # --quality option counts up from 1 to 100: translate it, otherwise
      # the requested quality is silently ignored.
      q=${OPT_QUALITY:-60}
      case $q in
        ''|*[!0-9]*) q=60 ;;
      esac
      q=$(( (q * 63 + 50) / 100 ))
      [ "$q" -lt 0 ] && q=0
      [ "$q" -gt 63 ] && q=63
      avifenc --min 0 --max "$q" --speed 6 "$src" "$out" >/dev/null 2>&1
      ;;
    pdf)
      have img2pdf || return 1
      img2pdf "$src" -o "$out" >/dev/null 2>&1
      ;;
    *)
      return 1
      ;;
  esac
}

rt_try_ffmpeg() {
  local src out fmt=$3 sc
  local -a a=()
  src=$(safe_path "$1")
  out=$(safe_path "$2")
  have ffmpeg || return 1
  rm -f -- "$out" 2>/dev/null
  # Only local files and pipes: a name must never make FFmpeg fetch a URL
  # or read a device.
  a+=(-nostdin -hide_banner -loglevel error -y
      -protocol_whitelist file,pipe -i "$src")
  if [ "${OPT_KEEP_METADATA:-0}" -eq 0 ]; then
    a+=(-map_metadata -1)
  fi
  sc=$(ffmpeg_scale "${OPT_RESIZE-}")
  if [ -n "$sc" ]; then
    a+=(-vf "$sc")
  fi
  case $fmt in
    jpg)  a+=(-q:v 3) ;;
    webp) a+=(-c:v libwebp -quality "${OPT_QUALITY:-82}") ;;
    avif) a+=(-c:v libaom-av1 -crf 32 -b:v 0) ;;
    gif)  a+=(-loop 0) ;;
    png)  : ;;
    *)    return 1 ;;
  esac
  a+=("$out")
  ffmpeg "${a[@]}" >/dev/null 2>&1
}

# Convert $1 into $2 as $3, trying every backend that could do the job.
rt_convert() {
  local src=$1 out=$2 fmt=$3 ext raster
  ext=$(file_ext "$src")

  case $ext in
    svg|svgz)
      # A random temporary name (registered with the exit traps), not a
      # predictable one: the raster step runs in the user's directories.
      raster=""
      if egomat_temp_file "$(dirname_of "$out")" raster png; then
        raster=$EGOMAT_TEMP_PATH
        if rt_rasterize_svg "$src" "$raster"; then
          src=$raster
        else
          egomat_remove_temp "$raster"
          raster=""
          log_verbose "no dedicated SVG renderer found, using ImageMagick"
        fi
      fi
      ;;
  esac

  # IM 6 expands wildcard characters in file names itself; hand every
  # backend a wildcard-free link when the name needs one. The other
  # backends follow the link without trouble.
  im_safe_source "$src"
  src=$EGOMAT_IM_SOURCE

  local rc=1
  if rt_try_im "$src" "$out" "$fmt"; then
    rc=0
  elif rt_try_specialist "$src" "$out" "$fmt"; then
    rc=0
  elif rt_try_ffmpeg "$src" "$out" "$fmt"; then
    rc=0
  fi

  # Nothing to clean from the raster step or the link above: their
  # temporaries are tracked in EGOMAT_TEMP_FILES and removed by the exit
  # traps.
  return $rc
}

# ---------------------------------------------------------------------------
# One file
# ---------------------------------------------------------------------------
convert_one() {
  local src
  src=$(safe_path "$1")
  local fmt=$OPT_FORMAT
  local dir base out tmp before after policy claimed tries
  local kind=${OPT_KIND:-convert} decision="new file" note=""

  if [ ! -f "$src" ]; then
    log_error "not a file: $src"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi

  dir=${OPT_OUTDIR:-$(dirname_of "$src")}
  base=$(file_stem "$src")
  out="$dir/$base$OPT_SUFFIX.$fmt"
  policy=$OPT_CONFLICT

  # Never let a conversion destroy its own source.
  if [ "$out" = "$src" ] || { [ -e "$out" ] && [ "$out" -ef "$src" ]; }; then
    out="$dir/$base$OPT_SUFFIX-egomat.$fmt"
    note="renamed to keep the source name free"
  fi
  if [ -e "$out" ] || [ -L "$out" ]; then
    if [ "$policy" = ask ]; then
      if [ "$EGOMAT_DRY_RUN" -eq 1 ]; then
        decision="ask at run time (target exists)"
        policy= # keep the colliding name in the plan below
      else
        policy=$(conflict_ask "$out") || policy=skip
      fi
    fi
    case $policy in
      overwrite)
        decision="overwrite existing"
        ;;
      skip)
        if [ "$EGOMAT_DRY_RUN" -eq 1 ]; then
          printf 'would skip: %s (target exists: %s)\n' \
            "$(sanitize_display "$src")" "$(sanitize_display "$out")"
        else
          log_info "$(basename -- "$src") skipped (target exists: $out)"
          EGOMAT_SKIPPED=$((EGOMAT_SKIPPED + 1))
        fi
        return 0
        ;;
      rename)
        out=$(unique_path "$out") || {
          log_error "cannot find a free name for: $src"
          EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
          return 1
        }
        decision="unique rename (target exists)"
        ;;
    esac
  fi
  if [ -n "$note" ]; then
    decision="$decision; $note"
  fi
  if [ -e "$out" ] && [ "$out" -ef "$src" ]; then
    log_error "refusing to overwrite the source file: $src"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi

  if [ "$EGOMAT_DRY_RUN" -eq 1 ]; then
    local op="format $fmt"
    [ -n "$OPT_QUALITY" ] && op="$op, quality $OPT_QUALITY"
    [ -n "$OPT_RESIZE" ] && op="$op, resize $OPT_RESIZE"
    if [ "$kind" = convert ]; then
      [ "$OPT_KEEP_METADATA" -eq 1 ] && op="$op, keep metadata"
      [ "$OPT_DELETE_SOURCE" -eq 1 ] && op="$op, delete source after writing"
    fi
    if [ ! -d "$dir" ]; then
      decision="$decision; create directory $dir"
    fi
    printf 'would %s: %s -> %s (%s; %s)\n' "$kind" \
      "$(sanitize_display "$src")" "$(sanitize_display "$out")" \
      "$(sanitize_display "$op")" "$(sanitize_display "$decision")"
    return 0
  fi

  if ! mkdir -p -- "$dir" 2>/dev/null; then
    log_error "cannot create directory: $dir"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi

  # Claim the output name before the (slow) conversion. Without this, two
  # egomat runs in parallel would both pick the same unique rename and the
  # second mv would silently destroy the first run's output. The claim is a
  # placeholder registered with the exit traps: mv replaces it on success,
  # and any failure or signal removes it.
  claimed=0
  if [ "$policy" != overwrite ]; then
    tries=0
    while :; do
      if claim_path "$out"; then
        claimed=1
        egomat_claim "$out"
        break
      fi
      if [ -e "$out" ] || [ -L "$out" ]; then
        out=$(unique_path "$out")
      else
        # Cannot create the claim (a read-only directory, say): let the
        # real write below report the actual error.
        break
      fi
      tries=$((tries + 1))
      [ "$tries" -lt 100 ] || break
    done
  fi
  if [ "$claimed" -ne 1 ] && [ "$policy" != overwrite ] &&
     { [ -e "$out" ] || [ -L "$out" ]; }; then
    # The claim loop gave up on an existing target: writing now would
    # clobber a file this run never claimed.
    log_error "cannot reserve an output name for: $src"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi

  # Keep the target extension on the temporary file so encoders can sniff
  # it; egomat_temp_file gives a random name and trap-based cleanup.
  if ! egomat_temp_file "$dir" conv "$fmt"; then
    [ "$claimed" -eq 1 ] && egomat_remove_claim "$out"
    log_error "cannot create temporary file for: $src"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi
  tmp=$EGOMAT_TEMP_PATH
  before=$(fsize "$src")

  if ! rt_convert "$src" "$tmp" "$fmt" || [ ! -s "$tmp" ]; then
    egomat_remove_temp "$tmp"
    [ "$claimed" -eq 1 ] && egomat_remove_claim "$out"
    log_error "could not convert: $src"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi
  if ! mv -f -- "$tmp" "$out"; then
    egomat_remove_temp "$tmp"
    [ "$claimed" -eq 1 ] && egomat_remove_claim "$out"
    log_error "cannot write: $out"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi
  [ "$claimed" -eq 1 ] && egomat_forget_claim "$out"

  after=$(fsize "$out")
  track_sizes "$before" "$after"
  EGOMAT_CONVERTED=$((EGOMAT_CONVERTED + 1))
  log_info "$(basename -- "$src") -> $out ($(human "$before") -> $(human "$after"))"

  if [ "$OPT_DELETE_SOURCE" -eq 1 ] && [ "$src" != "$out" ]; then
    rm -f -- "$src"
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Command
# ---------------------------------------------------------------------------
cmd_convert() {
  if args_have_help_flag "$@"; then
    usage_convert
    return 0
  fi
  OPT_FORMAT=""
  OPT_QUALITY=""
  OPT_RESIZE=""
  OPT_OUTDIR=""
  OPT_SUFFIX=""
  OPT_CONFLICT=rename
  OPT_KEEP_METADATA=0
  OPT_DELETE_SOURCE=0
  OPT_RECURSIVE=0
  OPT_KIND=convert
  local -a files=()

  while [ $# -gt 0 ]; do
    case $1 in
      --files-from|--files-from0)
        [ $# -ge 2 ] && [ -n "$2" ] || die "option $1 needs a value"
        take_file_list convert "$1" "$2"; shift 2 ;;
      --files-from=*|--files-from0=*)
        [ -n "${1#*=}" ] || die "option ${1%%=*} needs a value"
        take_file_list convert "${1%%=*}" "${1#*=}"; shift ;;
      -f|--format)
        [ $# -ge 2 ] && [ -n "$2" ] || die "option $1 needs a value"
        OPT_FORMAT=$(norm_format "$2"); shift 2 ;;
      --format=*)
        [ -n "${1#*=}" ] || die "option --format needs a value"
        OPT_FORMAT=$(norm_format "${1#*=}"); shift ;;
      -q|--quality)
        [ $# -ge 2 ] && [ -n "$2" ] || die "option $1 needs a value"
        OPT_QUALITY=$2; shift 2 ;;
      --quality=*)
        [ -n "${1#*=}" ] || die "option --quality needs a value"
        OPT_QUALITY=${1#*=}; shift ;;
      -r|--resize|--size)
        [ $# -ge 2 ] || die "option $1 needs a value"
        OPT_RESIZE=$2; shift 2 ;;
      --resize=*|--size=*)
        OPT_RESIZE=${1#*=}; shift ;;
      -o|--outdir|--output-dir)
        [ $# -ge 2 ] || die "option $1 needs a value"
        OPT_OUTDIR=$2; shift 2 ;;
      --outdir=*|--output-dir=*)
        OPT_OUTDIR=${1#*=}; shift ;;
      -s|--suffix)
        [ $# -ge 2 ] || die "option $1 needs a value"
        OPT_SUFFIX=$2; shift 2 ;;
      --suffix=*)
        OPT_SUFFIX=${1#*=}; shift ;;
      --quiet)         EGOMAT_LOG_LEVEL=quiet; shift ;;
      --verbose)       EGOMAT_LOG_LEVEL=verbose; shift ;;
      --overwrite)     OPT_CONFLICT=overwrite; shift ;;
      --on-conflict)
        [ $# -ge 2 ] || die "option $1 needs a value"
        OPT_CONFLICT=$(norm_conflict "$2") ||
          die "convert: --on-conflict must be one of: rename, skip, overwrite, ask"
        shift 2 ;;
      --on-conflict=*)
        OPT_CONFLICT=$(norm_conflict "${1#*=}") ||
          die "convert: --on-conflict must be one of: rename, skip, overwrite, ask"
        shift ;;
      --keep-metadata) OPT_KEEP_METADATA=1; shift ;;
      --delete-source) OPT_DELETE_SOURCE=1; shift ;;
      --recursive)     OPT_RECURSIVE=1; shift ;;
      --dry-run)       EGOMAT_DRY_RUN=1; shift ;;
      --)
        shift
        while [ $# -gt 0 ]; do files+=("$1"); shift; done
        ;;
      -*) die "convert: unknown option: $1" ;;
      *)  files+=("$1"); shift ;;
    esac
  done

  [ -n "$OPT_FORMAT" ] || die "convert: --format is required (one of: $EGOMAT_TARGETS)"
  format_supported "$OPT_FORMAT" ||
    die "convert: unsupported format '$OPT_FORMAT' (supported: $EGOMAT_TARGETS)"
  if [ "$OPT_CONFLICT" = ask ] && ! conflict_ask_available; then
    die "convert: --on-conflict ask needs an interactive session (a terminal or desktop dialogs); use rename, skip, or overwrite"
  fi
  if [ -n "$OPT_RESIZE" ]; then
    check_geometry "$OPT_RESIZE" || die "convert: invalid size '$OPT_RESIZE'"
  fi
  if [ -n "$OPT_SUFFIX" ]; then
    suffix_is_safe "$OPT_SUFFIX" || die "convert: --suffix must not contain '/'"
  fi
  if [ -n "$OPT_QUALITY" ]; then
    case $OPT_QUALITY in
      *[!0-9]*|'')  die "convert: quality must be a number between 1 and 100" ;;
      ??????*)      die "convert: quality must be a number between 1 and 100" ;;
    esac
    if [ "$OPT_QUALITY" -lt 1 ] || [ "$OPT_QUALITY" -gt 100 ]; then
      die "convert: quality must be between 1 and 100"
    fi
  fi
  case $OPT_FORMAT in
    png|gif|bmp|tiff|ico)
      # These targets are written losslessly (or with the backend's own
      # knobs), so a requested quality would be silently ignored.
      [ -n "$OPT_QUALITY" ] &&
        log_warn "quality has no effect on $OPT_FORMAT output"
      ;;
  esac
  [ ${#files[@]} -gt 0 ] || die "convert: no input files"
  expand_inputs convert "${files[@]}"
  egomat_install_temp_traps

  local f rc=0
  EGOMAT_BATCH_TOTAL=${#EGOMAT_INPUT_FILES[@]}
  EGOMAT_BATCH_INDEX=0
  for f in "${EGOMAT_INPUT_FILES[@]}"; do
    EGOMAT_BATCH_INDEX=$((EGOMAT_BATCH_INDEX + 1))
    convert_one "$f" || rc=1
  done
  finish "$rc"
}

# ---------------------------------------------------------------------------
# Resize: convert each file to its own format with a new pixel size.
# ---------------------------------------------------------------------------
cmd_resize() {
  if args_have_help_flag "$@"; then
    usage_resize
    return 0
  fi
  # --dry-run, --recursive, and --files-from/--files-from0 are also
  # accepted before the geometry.
  OPT_RECURSIVE=0
  local -a files=()
  while :; do
    case ${1-} in
      --dry-run)   EGOMAT_DRY_RUN=1; shift ;;
      --recursive) OPT_RECURSIVE=1; shift ;;
      --files-from|--files-from0)
        [ $# -ge 2 ] && [ -n "$2" ] || die "option $1 needs a value"
        take_file_list resize "$1" "$2"; shift 2 ;;
      --files-from=*|--files-from0=*)
        [ -n "${1#*=}" ] || die "option ${1%%=*} needs a value"
        take_file_list resize "${1%%=*}" "${1#*=}"; shift ;;
      *) break ;;
    esac
  done
  local geo=${1-}
  [ $# -gt 0 ] && shift
  [ -n "$geo" ] || die "resize: a size is required, e.g. 1920 or 1920x1080"
  check_geometry "$geo" || die "resize: invalid size '$geo'"
  [ "${1-}" = "--" ] && shift
  # The suffix is parsed later; validate the parsed form below, after the
  # option loop, so both --suffix and --suffix= forms are covered.

  local outdir="" suffix="-resized" conflict=rename quality=""
  while [ $# -gt 0 ]; do
    case $1 in
      --files-from|--files-from0)
        [ $# -ge 2 ] && [ -n "$2" ] || die "option $1 needs a value"
        take_file_list resize "$1" "$2"; shift 2 ;;
      --files-from=*|--files-from0=*)
        [ -n "${1#*=}" ] || die "option ${1%%=*} needs a value"
        take_file_list resize "${1%%=*}" "${1#*=}"; shift ;;
      -o|--outdir|--output-dir)
        [ $# -ge 2 ] || die "option $1 needs a value"
        outdir=$2; shift 2 ;;
      --outdir=*|--output-dir=*)
        outdir=${1#*=}; shift ;;
      -s|--suffix)
        [ $# -ge 2 ] || die "option $1 needs a value"
        suffix=$2; shift 2 ;;
      --suffix=*)
        suffix=${1#*=}; shift ;;
      -q|--quality)
        [ $# -ge 2 ] && [ -n "$2" ] || die "option $1 needs a value"
        quality=$2; shift 2 ;;
      --quality=*)
        [ -n "${1#*=}" ] || die "option --quality needs a value"
        quality=${1#*=}; shift ;;
      --quiet)     EGOMAT_LOG_LEVEL=quiet; shift ;;
      --verbose)   EGOMAT_LOG_LEVEL=verbose; shift ;;
      --overwrite) conflict=overwrite; shift ;;
      --on-conflict)
        [ $# -ge 2 ] || die "option $1 needs a value"
        conflict=$(norm_conflict "$2") ||
          die "resize: --on-conflict must be one of: rename, skip, overwrite, ask"
        shift 2 ;;
      --on-conflict=*)
        conflict=$(norm_conflict "${1#*=}") ||
          die "resize: --on-conflict must be one of: rename, skip, overwrite, ask"
        shift ;;
      --dry-run)   EGOMAT_DRY_RUN=1; shift ;;
      --recursive) OPT_RECURSIVE=1; shift ;;
      --)
        shift
        while [ $# -gt 0 ]; do files+=("$1"); shift; done
        ;;
      -*) die "resize: unknown option: $1" ;;
      *)  files+=("$1"); shift ;;
    esac
  done
  [ ${#files[@]} -gt 0 ] || die "resize: no input files"
  [ -z "$suffix" ] || suffix_is_safe "$suffix" ||
    die "resize: --suffix must not contain '/'"
  if [ -n "$quality" ]; then
    case $quality in
      *[!0-9]*|'')  die "resize: quality must be a number between 1 and 100" ;;
      ??????*)      die "resize: quality must be a number between 1 and 100" ;;
    esac
    if [ "$quality" -lt 1 ] || [ "$quality" -gt 100 ]; then
      die "resize: quality must be between 1 and 100"
    fi
  fi
  expand_inputs resize "${files[@]}"
  if [ "$conflict" = ask ] && ! conflict_ask_available; then
    die "resize: --on-conflict ask needs an interactive session (a terminal or desktop dialogs); use rename, skip, or overwrite"
  fi
  egomat_install_temp_traps

  OPT_QUALITY=$quality
  OPT_RESIZE=$geo
  OPT_OUTDIR=$outdir
  OPT_SUFFIX=$suffix
  OPT_CONFLICT=$conflict
  OPT_KEEP_METADATA=1
  OPT_DELETE_SOURCE=0
  OPT_KIND=resize

  local f rc=0 lossless_q=0
  EGOMAT_BATCH_TOTAL=${#EGOMAT_INPUT_FILES[@]}
  EGOMAT_BATCH_INDEX=0
  for f in "${EGOMAT_INPUT_FILES[@]}"; do
    EGOMAT_BATCH_INDEX=$((EGOMAT_BATCH_INDEX + 1))
    OPT_FORMAT=$(norm_format "$(file_ext "$f")")
    if [ -z "$OPT_FORMAT" ]; then
      log_error "cannot tell the format of $f"
      EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
      rc=1
      continue
    fi
    # Resize writes the source format back out, so the source name must
    # be a known image name; anything else (a stray .exe, .txt, ...) must
    # not be echoed into a new file of that name.
    if ! is_image_name "$f"; then
      log_error "cannot resize '$f': not a recognized image name"
      EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
      rc=1
      continue
    fi
    case $OPT_FORMAT in
      png|gif|bmp|tiff|ico)
        [ -n "$quality" ] && lossless_q=1
        ;;
    esac
    convert_one "$f" || rc=1
  done
  if [ "$lossless_q" -eq 1 ]; then
    log_warn "quality has no effect on png/gif/bmp/tiff/ico files in this batch"
  fi
  finish "$rc"
}

# ---------------------------------------------------------------------------
# Info
# ---------------------------------------------------------------------------
cmd_info() {
  if args_have_help_flag "$@"; then
    usage_info
    return 0
  fi
  OPT_RECURSIVE=0
  local -a files=()
  while [ $# -gt 0 ]; do
    case $1 in
      --files-from|--files-from0)
        [ $# -ge 2 ] && [ -n "$2" ] || die "option $1 needs a value"
        take_file_list info "$1" "$2"; shift 2 ;;
      --files-from=*|--files-from0=*)
        [ -n "${1#*=}" ] || die "option ${1%%=*} needs a value"
        take_file_list info "${1%%=*}" "${1#*=}"; shift ;;
      --recursive)
        OPT_RECURSIVE=1; shift ;;
      --quiet)
        EGOMAT_LOG_LEVEL=quiet; shift ;;
      --verbose)
        EGOMAT_LOG_LEVEL=verbose; shift ;;
      --)
        shift
        while [ $# -gt 0 ]; do files+=("$1"); shift; done
        ;;
      *) files+=("$1"); shift ;;
    esac
  done
  [ ${#files[@]} -gt 0 ] || die "info: no input files"
  expand_inputs info "${files[@]}"
  # img_dims may need a wildcard-free IM source name (see im_safe_source).
  egomat_install_temp_traps
  local f dims fmt sz count=0 total=0
  for f in "${EGOMAT_INPUT_FILES[@]}"; do
    if [ ! -f "$f" ]; then
      log_warn "not a file: $f"
      continue
    fi
    dims=$(img_dims "$f")
    fmt=$(file_ext "$f")
    sz=$(fsize "$f")
    printf '%s\n' "$(sanitize_display "$f")"
    printf '  format : %s\n' "$(sanitize_display "${fmt:-unknown}")"
    printf '  pixels : %s\n' "$(sanitize_display "${dims:-unknown}")"
    printf '  size   : %s (%s)\n' "$sz" "$(human "$sz")"
    count=$((count + 1))
    total=$((total + sz))
  done
  # The total goes to stderr so that stdout stays a plain per-file listing.
  if [ "$count" -gt 1 ] && [ "$EGOMAT_LOG_LEVEL" != quiet ]; then
    log_info "$count file(s), $(human "$total") total"
  fi
}
