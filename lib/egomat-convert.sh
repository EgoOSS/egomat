# shellcheck shell=bash
# egomat — conversion engine.

EGOMAT_TARGETS="png jpg webp avif gif bmp tiff ico pdf"

norm_format() {
  local f
  f=$(printf '%s' "${1-}" | LC_ALL=C tr 'A-Z' 'a-z')
  f=${f#.}
  case $f in
    jpeg|jpe|jfif) f=jpg ;;
    tif)           f=tiff ;;
  esac
  printf '%s\n' "$f"
}

format_supported() {
  case " $EGOMAT_TARGETS " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

# Accept ImageMagick geometry: 1920, 1920x1080, 800x800!, 1920x>, x1080, 50% ...
# Must have valid structure, positive non-zero dimensions, and stay short:
# a size is handed to the backends verbatim, and a 300-character string of
# punctuation is never a size. The magnitude is bounded as well: a
# 20-digit width is never a size, and handing one to a backend would try
# to allocate gigabytes of pixels. 100000 px per side (and 10000% upscale)
# is far beyond any real image.
check_geometry() {
  local g=${1-} core w h
  local shape='^([0-9]+%?([xX]([0-9]+%?)?)?|[xX][0-9]+%?)[!<>^]*$'
  [ ${#g} -le 32 ] || return 1
  [[ $g =~ $shape ]] || return 1
  [[ $g =~ [1-9] ]] || return 1
  core=${g%%[!0-9xX%]*}
  core=${core//%/}
  case $core in
    *[xX]*)
      w=${core%%[xX]*}
      h=${core#*[xX]}
      ;;
    *)
      w=$core
      h=""
      ;;
  esac
  if [ -n "$w" ] && [[ ! $w =~ [1-9] ]]; then return 1; fi
  if [ -n "$h" ] && [[ ! $h =~ [1-9] ]]; then return 1; fi
  local cap=100000 n
  case $g in *%*) cap=10000 ;; esac
  for n in "$w" "$h"; do
    [ -n "$n" ] || continue
    while [ "${n#0}" != "$n" ]; do n=${n#0}; done
    [ -n "$n" ] || n=0
    [ "${#n}" -le 6 ] || return 1
    [ "$((10#$n))" -le "$cap" ] || return 1
  done
  return 0
}

_EGOMAT_AVIFENC_CAPS=""
_detect_avifenc_caps() {
  if [ -z "$_EGOMAT_AVIFENC_CAPS" ]; then
    local help_txt
    help_txt=$(avifenc --help 2>&1)
    _EGOMAT_AVIFENC_CAPS=":"
    case $help_txt in
      *--qcolor*) _EGOMAT_AVIFENC_CAPS="${_EGOMAT_AVIFENC_CAPS}qcolor:" ;;
    esac
    case $help_txt in
      *--ignore-exif*) _EGOMAT_AVIFENC_CAPS="${_EGOMAT_AVIFENC_CAPS}ignore-meta:" ;;
    esac
  fi
}

# ---------------------------------------------------------------------------
# Backends. Each returns 0 on success and leaves a complete file at $2.
#
# Every backend records why it did not produce the file: the reason it was
# not tried at all (missing tool, input or option it cannot handle) in
# _EGOMAT_BACKEND_SKIP, or the first diagnostic line of a tool that ran and
# failed in _EGOMAT_BACKEND_ERR. rt_convert turns both into the --verbose
# report, so the default output keeps its short, non-technical messages.
# ---------------------------------------------------------------------------
_EGOMAT_BACKEND_ERR=""
_EGOMAT_BACKEND_SKIP=""

# Run a backend tool with its standard output discarded, keeping the first
# non-empty line of its standard error in _EGOMAT_BACKEND_ERR as the
# backend's own diagnostic. Returns the tool's exit status. The captured
# line is truncated so a chatty tool cannot flood the verbose report, and
# log_verbose strips control characters before printing it.
rt_run_tool() {
  local _err _line
  _EGOMAT_BACKEND_ERR=""
  if _err=$("$@" 2>&1 >/dev/null); then
    return 0
  fi
  while IFS= read -r _line; do
    if [ -n "$_line" ]; then
      _EGOMAT_BACKEND_ERR=$_line
      break
    fi
  done <<EOF
$_err
EOF
  [ "${#_EGOMAT_BACKEND_ERR}" -le 200 ] ||
    _EGOMAT_BACKEND_ERR=${_EGOMAT_BACKEND_ERR:0:200}
  return 1
}

# Under --verbose, say why a backend did not produce the output: the tool's
# own error when it ran and failed, the recorded reason when it was not
# tried, or "wrote no output" when it reported success with nothing behind
# it. Default mode stays silent here; convert_one reports the concise
# failure.
rt_note_failure() {
  [ "$EGOMAT_LOG_LEVEL" = verbose ] || return 0
  if [ -n "$_EGOMAT_BACKEND_ERR" ]; then
    log_verbose "backend $1 failed: $_EGOMAT_BACKEND_ERR"
  elif [ -n "$_EGOMAT_BACKEND_SKIP" ]; then
    log_verbose "backend $1 skipped: $_EGOMAT_BACKEND_SKIP"
  else
    log_verbose "backend $1 failed: wrote no output"
  fi
}

# How the verbose report names ImageMagick here.
rt_im_label() {
  local m
  if m=$(detect_magick 2>/dev/null); then
    if [ "$m" = magick ]; then
      printf 'ImageMagick 7 (magick)\n'
    else
      printf 'ImageMagick 6 (convert)\n'
    fi
  else
    printf 'ImageMagick\n'
  fi
}

# The format specialist rt_try_specialist would use for target $1, or an
# empty string when the target has none.
rt_specialist_name() {
  case $1 in
    webp) printf 'cwebp\n' ;;
    avif) printf 'avifenc\n' ;;
    pdf)  printf 'img2pdf\n' ;;
    *)    printf '' ;;
  esac
}

# Try one SVG renderer and name it in the verbose report on success.
rt_raster_with() {
  local tool=$1
  shift
  rt_run_tool "$tool" "$@" || return 1
  log_verbose "svg rasteriser: $tool"
}

# Rasterise an SVG with a real renderer (better than ImageMagick's fallback).
# On failure _EGOMAT_BACKEND_ERR holds the first diagnostic line of the last
# renderer that ran (empty when none is installed).
rt_rasterize_svg() {
  local src out w="" h=""
  _EGOMAT_BACKEND_ERR=""
  _EGOMAT_BACKEND_SKIP=""
  safe_path_to src "$1"
  safe_path_to out "$2"
  case ${OPT_RESIZE-} in
    [1-9]*[xX]*|[1-9]*)
      if [[ ${OPT_RESIZE-} =~ ^[1-9][0-9]*([xX][0-9]*)?$ ]]; then
        w=${OPT_RESIZE%%[xX]*}
      fi
      ;;
    [xX][1-9]*)
      if [[ ${OPT_RESIZE-} =~ ^[xX][1-9][0-9]*$ ]]; then
        h=${OPT_RESIZE#[xX]}
      fi
      ;;
  esac
  if have rsvg-convert; then
    if [ -n "$w" ]; then
      rt_raster_with rsvg-convert -w "$w" -o "$out" "$src" && return 0
    elif [ -n "$h" ]; then
      rt_raster_with rsvg-convert -h "$h" -o "$out" "$src" && return 0
    else
      rt_raster_with rsvg-convert -o "$out" "$src" && return 0
    fi
  fi
  if have inkscape; then
    rt_raster_with inkscape "$src" --export-type=png --export-filename="$out" && return 0
  fi
  if have resvg; then
    rt_raster_with resvg "$src" "$out" && return 0
  fi
  return 1
}

rt_try_im() {
  local src out fmt=$3
  local -a a=()
  _EGOMAT_BACKEND_ERR=""
  _EGOMAT_BACKEND_SKIP=""
  safe_path_to src "$1"
  safe_path_to out "$2"
  if ! detect_magick >/dev/null 2>&1; then
    _EGOMAT_BACKEND_SKIP="not installed"
    return 1
  fi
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
    ico)
      # The multi-size default belongs to plain conversions. When a size was
      # requested, honour it: the writer would otherwise upscale the resized
      # image to 256 px and silently ignore the geometry.
      if [ -z "${OPT_RESIZE-}" ]; then
        a+=(-define 'icon:auto-resize=256,128,64,48,32,16')
      fi
      ;;
    pdf)  a+=(-quality "${OPT_QUALITY:-90}") ;;
  esac
  a+=("$out")
  rt_run_tool im "${a[@]}"
}

rt_try_specialist() {
  local src out fmt=$3 ext q
  local -a a=()
  _EGOMAT_BACKEND_ERR=""
  _EGOMAT_BACKEND_SKIP=""
  safe_path_to src "$1"
  safe_path_to out "$2"
  # The input format comes from the contents (see check_input_to), so a
  # specialist is not skipped just because the source is misnamed. Only
  # when the contents were not identified does the name decide.
  ext=${4:-$(file_ext "$src")}
  rm -f -- "$out" 2>/dev/null
  case $fmt in
    webp)
      if [ -n "${OPT_RESIZE-}" ]; then
        _EGOMAT_BACKEND_SKIP="does not support --resize"
        return 1
      fi
      case $ext in png|jpg|tiff) ;; *)
        _EGOMAT_BACKEND_SKIP="reads png, jpg, and tiff input only"
        return 1 ;;
      esac
      if ! have cwebp; then
        _EGOMAT_BACKEND_SKIP="not installed"
        return 1
      fi
      a=(-quiet -mt -q "${OPT_QUALITY:-82}")
      if [ "${OPT_KEEP_METADATA:-0}" -eq 1 ]; then
        a+=(-metadata all)
      fi
      rt_run_tool cwebp "${a[@]}" "$src" -o "$out"
      ;;
    avif)
      if [ -n "${OPT_RESIZE-}" ]; then
        _EGOMAT_BACKEND_SKIP="does not support --resize"
        return 1
      fi
      case $ext in png|jpg) ;; *)
        _EGOMAT_BACKEND_SKIP="reads png and jpg input only"
        return 1 ;;
      esac
      if ! have avifenc; then
        _EGOMAT_BACKEND_SKIP="not installed"
        return 1
      fi
      q=${OPT_QUALITY:-60}
      case $q in
        ''|*[!0-9]*) q=60 ;;
      esac
      [ "$q" -lt 1 ] && q=1
      [ "$q" -gt 100 ] && q=100
      q=$((10#$q))                 # canonical base-10 for arithmetic
      _detect_avifenc_caps
      case $_EGOMAT_AVIFENC_CAPS in
        *:qcolor:*)
          a=(-q "$q" --speed 6)
          ;;
        *)
          # avifenc --min/--max counts down from 63 (worst) to 0 (best),
          # while --quality counts up from 1 to 100.
          local qp=$(( ((100 - q) * 63 + 50) / 100 ))
          [ "$qp" -lt 0 ] && qp=0
          [ "$qp" -gt 63 ] && qp=63
          a=(--min 0 --max "$qp" --speed 6)
          ;;
      esac
      if [ "${OPT_KEEP_METADATA:-0}" -eq 0 ]; then
        case $_EGOMAT_AVIFENC_CAPS in
          *:ignore-meta:*) a+=(--ignore-exif --ignore-xmp --ignore-icc) ;;
        esac
      fi
      rt_run_tool avifenc "${a[@]}" "$src" "$out"
      ;;
    pdf)
      if [ -n "${OPT_RESIZE-}" ]; then
        _EGOMAT_BACKEND_SKIP="does not support --resize"
        return 1
      fi
      if ! have img2pdf; then
        _EGOMAT_BACKEND_SKIP="not installed"
        return 1
      fi
      rt_run_tool img2pdf "$src" -o "$out"
      ;;
    *)
      _EGOMAT_BACKEND_SKIP="no format specialist for $fmt"
      return 1
      ;;
  esac
}

rt_try_ffmpeg() {
  local src out fmt=$3 sc q qv crf
  local -a a=()
  _EGOMAT_BACKEND_ERR=""
  _EGOMAT_BACKEND_SKIP=""
  safe_path_to src "$1"
  safe_path_to out "$2"
  if ! have ffmpeg; then
    _EGOMAT_BACKEND_SKIP="not installed"
    return 1
  fi
  rm -f -- "$out" 2>/dev/null
  # Only local files and pipes: a name must never make FFmpeg fetch a URL
  # or read a device.
  a+=(-nostdin -hide_banner -loglevel error -y
      -protocol_whitelist file,pipe -i "$src")
  if [ "${OPT_KEEP_METADATA:-0}" -eq 0 ]; then
    a+=(-map_metadata -1)
  fi
  if [ -n "${OPT_RESIZE-}" ]; then
    sc=$(ffmpeg_scale "$OPT_RESIZE")
    if [ -z "$sc" ]; then
      _EGOMAT_BACKEND_SKIP="cannot express size '$OPT_RESIZE' as a scale filter"
      return 1
    fi
    a+=(-vf "$sc")
  fi
  case $fmt in
    jpg)
      q=${OPT_QUALITY:-88}
      q=$((10#$q))                 # canonical base-10 for arithmetic
      qv=$((31 - (q * 29 / 100)))
      [ "$qv" -lt 2 ] && qv=2
      [ "$qv" -gt 31 ] && qv=31
      a+=(-frames:v 1 -q:v "$qv")
      ;;
    webp) a+=(-c:v libwebp -quality "${OPT_QUALITY:-82}") ;;
    avif)
      if [ -n "${OPT_QUALITY-}" ]; then
        q=$((10#$OPT_QUALITY))
        crf=$((63 - (q * 63 / 100)))
        [ "$crf" -lt 0 ] && crf=0
        [ "$crf" -gt 63 ] && crf=63
      else
        crf=32
      fi
      a+=(-c:v libaom-av1 -crf "$crf" -b:v 0)
      ;;
    gif)  a+=(-loop 0) ;;
    png)  a+=(-frames:v 1) ;;
    *)
      _EGOMAT_BACKEND_SKIP="cannot write $fmt"
      return 1
      ;;
  esac
  a+=("$out")
  rt_run_tool ffmpeg "${a[@]}"
}

# Convert $1 into $2 as $3, trying every backend that could do the job.
# Under --verbose, report the backend that produced the file and why each
# backend that did not produce it failed or was skipped.
rt_convert() {
  local src=$1 out=$2 fmt=$3 ext raster="" used="" rc=1 sp_name
  # The input format comes from the contents when they were identified
  # (see check_input_to); the name is only the fallback.
  ext=${EGOMAT_INPUT_FORMAT:-$(file_ext "$src")}

  case $ext in
    svg|svgz)
      if egomat_work_dir && egomat_temp_file "$EGOMAT_WORKDIR" raster png; then
        raster=$EGOMAT_TEMP_PATH
        if rt_rasterize_svg "$src" "$raster"; then
          src=$raster
          # The raster is a PNG whatever the source was named, and that is
          # what the backends now read.
          ext=png
        else
          egomat_remove_temp "$raster"
          raster=""
          if [ -n "$_EGOMAT_BACKEND_ERR" ]; then
            log_verbose "svg rasterisation failed: $_EGOMAT_BACKEND_ERR"
          else
            log_verbose "no dedicated SVG renderer found, using ImageMagick"
          fi
        fi
      fi
      ;;
  esac

  # Hand every backend a wildcard-, %, and coder-safe path when needed.
  im_safe_source "$src"
  src=$EGOMAT_IM_SOURCE

  sp_name=$(rt_specialist_name "$fmt")
  if rt_try_im "$src" "$out" "$fmt" && [ -s "$out" ]; then
    rc=0
    used=$(rt_im_label)
  else
    rt_note_failure "$(rt_im_label)"
  fi
  if [ "$rc" -ne 0 ] && [ -n "$sp_name" ]; then
    if rt_try_specialist "$src" "$out" "$fmt" "$ext" && [ -s "$out" ]; then
      rc=0
      used=$sp_name
    else
      rt_note_failure "$sp_name"
    fi
  fi
  if [ "$rc" -ne 0 ]; then
    if rt_try_ffmpeg "$src" "$out" "$fmt" && [ -s "$out" ]; then
      rc=0
      used=ffmpeg
    else
      rt_note_failure ffmpeg
    fi
  fi
  [ "$rc" -eq 0 ] && log_verbose "backend: $used"

  im_safe_cleanup
  [ -n "$raster" ] && egomat_remove_temp "$raster"
  return $rc
}

# ---------------------------------------------------------------------------
# Batch preflight. Before a batch starts, convert checks that some backend
# here could write the requested target at all; when none can, the batch is
# refused up front with one message (exit 4, missing dependency) instead of
# repeating the same failure for every input. The decision mirrors the
# backend order of rt_convert (ImageMagick, then the format specialist,
# then FFmpeg) and probes codec support the way "egomat formats" does,
# rather than taking tool presence as proof. Restrictions that depend on
# the source (a specialist that reads only some input formats) stay with
# the per-file report: this answers only whether the target itself is
# writable here.
#
# Returns 0 when at least one backend could write target $1 with the
# current options (OPT_RESIZE rules out the specialists and any size FFmpeg
# cannot express as a scale filter), 1 when none can. Under --verbose every
# candidate backend is named with the reason it cannot do the job. A
# capability list that cannot be read is treated as unknown, never as proof
# that a backend is missing: the batch then starts and the real error is
# reported per file.
# ---------------------------------------------------------------------------
rt_target_usable() {
  local fmt=$1 sp im_label="" im_mode=""

  # ImageMagick is first, for every target. The coder list decides, not
  # the presence of the tool.
  if detect_magick >/dev/null 2>&1; then
    im_label=$(rt_im_label)
    if ! im_format_list_ok; then
      log_verbose "backend $im_label: cannot read its format list; assuming it can write $fmt"
      return 0
    fi
    if im_can_write "$fmt"; then
      log_verbose "backend $im_label: can write $fmt"
      return 0
    fi
    im_coder_mode_to im_mode "$fmt"
    if [ -n "$im_mode" ]; then
      log_verbose "backend $im_label skipped: $fmt coder is read-only here"
    else
      log_verbose "backend $im_label skipped: no $fmt coder here"
    fi
  else
    log_verbose "backend ImageMagick skipped: not installed"
  fi

  # The format specialist for the target (cwebp, avifenc, img2pdf). Their
  # presence is their codec probe, and none of them resizes.
  sp=$(rt_specialist_name "$fmt")
  if [ -n "$sp" ]; then
    if [ -n "${OPT_RESIZE-}" ]; then
      log_verbose "backend $sp skipped: does not support --resize"
    elif ! have "$sp"; then
      log_verbose "backend $sp skipped: not installed"
    else
      log_verbose "backend $sp: can write $fmt"
      return 0
    fi
  fi

  # FFmpeg is the fallback, and only for the targets rt_try_ffmpeg writes.
  if have ffmpeg; then
    case $fmt in
      jpg|webp|avif|gif|png)
        if [ -n "${OPT_RESIZE-}" ] && [ -z "$(ffmpeg_scale "$OPT_RESIZE")" ]; then
          log_verbose "backend ffmpeg skipped: cannot express size '$OPT_RESIZE' as a scale filter"
        elif ! ffmpeg_lists_ok; then
          log_verbose "backend ffmpeg: cannot read its encoder lists; assuming it can write $fmt"
          return 0
        elif ffmpeg_can_write "$fmt"; then
          log_verbose "backend ffmpeg: can write $fmt"
          return 0
        else
          log_verbose "backend ffmpeg skipped: no encoder or muxer for $fmt here"
        fi
        ;;
      *)
        log_verbose "backend ffmpeg skipped: cannot write $fmt"
        ;;
    esac
  else
    log_verbose "backend ffmpeg skipped: not installed"
  fi
  return 1
}

# ---------------------------------------------------------------------------
# formats --from/--to: report whether one exact conversion is possible with
# the tools installed here, and which backend convert would attempt first.
# The report mirrors the backend order and dispatch rules of rt_convert above
# (ImageMagick, then a format specialist, then FFmpeg), and probes codec
# support from the tools' own format lists ("magick -list format", FFmpeg's
# encoder/decoder/muxer lists) instead of taking tool presence as proof.
# Returns 0 when at least one backend could handle the pair and 1 when none
# can.
# ---------------------------------------------------------------------------

# Print one backend row of the conversion report: number, name, yes/no,
# and an optional note.
_rt_row() {
  printf '    %s. %-24s %s' "$1" "$2" "$3"
  [ -n "${4-}" ] && printf '  %s' "$4"
  printf '\n'
}

rt_report_conversion() {
  local from=$1 to=$2
  local eff=$from readfmt=$from m="" n=0 first="" possible=0
  local im_name im_status im_note=""
  local sp_tool="" sp_label="" sp_exts="" sp_status="" sp_note=""
  local ff_name=ffmpeg ff_status="" ff_note="" ff_rc=0

  # SVG input is rasterised to PNG before the backends see it (rt_convert
  # above), so a specialist that accepts PNG input accepts rasterised SVG
  # as well.
  case $from in
    svg|svgz)
      if have rsvg-convert || have inkscape || have resvg; then
        eff=png
        readfmt=png
      fi
      ;;
  esac

  # ImageMagick is considered first, for every source and target. The probe
  # reads ImageMagick's own coder list, so a build without the coder is
  # reported instead of being taken as proof that every target works.
  local im_mode="" im_src_mode=""
  if m=$(detect_magick 2>/dev/null); then
    case $m in
      magick) im_name='ImageMagick 7 (magick)' ;;
      *)      im_name='ImageMagick 6 (convert)' ;;
    esac
    im_coder_mode_to im_mode "$to"
    case $im_mode in
      '')
        im_status=no; im_note="(no $to coder here)" ;;
      ?w*)
        im_status=yes ;;
      *)
        im_status=no; im_note="($to coder is read-only here)" ;;
    esac
    if [ "$im_status" = yes ]; then
      im_coder_mode_to im_src_mode "$readfmt"
      case $im_src_mode in
        r*) ;;
        '')
          im_status=no; im_note="(no $readfmt coder here)" ;;
        *)
          im_status=no; im_note="($readfmt coder is write-only here)" ;;
      esac
    fi
  else
    im_name='ImageMagick'
    im_status=no
    im_note='(not installed)'
  fi

  # The format specialist for the target: cwebp, avifenc, or img2pdf.
  # Each reads only the source formats listed in rt_try_specialist, and
  # only when no --resize is given.
  case $to in
    webp) sp_tool=cwebp;   sp_label='cwebp (WebP encoder)';   sp_exts='png jpg tiff' ;;
    avif) sp_tool=avifenc; sp_label='avifenc (AVIF encoder)'; sp_exts='png jpg' ;;
    pdf)  sp_tool=img2pdf; sp_label='img2pdf (PDF writer)';   sp_exts='' ;;
  esac
  if [ -n "$sp_tool" ]; then
    local sp_reads=1
    if [ -n "$sp_exts" ]; then
      case " $sp_exts " in
        *" $eff "*) ;;
        *) sp_reads=0 ;;
      esac
    fi
    if [ "$sp_reads" -eq 0 ]; then
      sp_status=no
      sp_note="(reads ${sp_exts// /, } input only)"
    elif have "$sp_tool"; then
      sp_status=yes
      sp_note='(only without --resize)'
    else
      sp_status=no
      sp_note='(not installed)'
    fi
  fi

  # FFmpeg is the last fallback, and only for the targets rt_try_ffmpeg
  # writes. The probe checks FFmpeg's own encoder, decoder, and muxer lists
  # for the exact codec rt_try_ffmpeg would use.
  case $to in
    jpg|webp|avif|gif|png)
      if have ffmpeg; then
        if ffmpeg_can_write "$to"; then
          ffmpeg_can_read "$readfmt"
          ff_rc=$?
          case $ff_rc in
            0)
              ff_status=yes ;;
            2)
              ff_status=yes
              ff_note="($readfmt input is not probed; assuming readable)" ;;
            *)
              ff_status=no; ff_note="(cannot read $readfmt here)" ;;
          esac
        else
          ff_status=no
          ff_note="(no encoder or muxer for $to here)"
        fi
      else
        ff_status=no
        ff_note='(not installed)'
      fi
      ;;
    *)
      ff_status=no
      ff_note="(cannot write $to)"
      ;;
  esac

  # The verdict and the first backend up come from the same order.
  if [ "$im_status" = yes ]; then
    possible=1; first=$im_name
  elif [ -n "$sp_tool" ] && [ "$sp_status" = yes ]; then
    possible=1; first=$sp_label
  elif [ "$ff_status" = yes ]; then
    possible=1; first=$ff_name
  fi

  if [ "$possible" -eq 1 ]; then
    printf '%s -> %s: possible\n' "$from" "$to"
    printf '  first backend to attempt: %s\n' "$first"
  else
    printf '%s -> %s: not possible\n' "$from" "$to"
    printf '  first backend to attempt: none\n'
  fi

  printf '  backends convert would consider, in order:\n'
  n=$((n + 1)); _rt_row "$n" "$im_name" "$im_status" "$im_note"
  if [ -n "$sp_tool" ]; then
    n=$((n + 1)); _rt_row "$n" "$sp_label" "$sp_status" "$sp_note"
  fi
  n=$((n + 1)); _rt_row "$n" "$ff_name" "$ff_status" "$ff_note"

  if [ "$possible" -eq 0 ]; then
    printf '  hint: install one of the missing backends listed above and check again.\n'
  fi
  case $from in
    svg|svgz)
      if [ "$eff" = png ]; then
        printf '  note: svg input is rasterised to png first (rsvg-convert, inkscape, or resvg).\n'
      else
        printf '  note: svg input needs a rasteriser (rsvg-convert, inkscape, resvg) or ImageMagick to be read.\n'
      fi
      ;;
  esac
  printf "  note: codec support is probed from the tools' own format lists\n"
  printf '  ("magick -list format", ffmpeg encoder/decoder/muxer lists); a\n'
  printf '  probe is not a trial encode, so run a one-file --dry-run first.\n'

  if [ "$possible" -eq 1 ]; then
    return 0
  fi
  return 1
}

# ---------------------------------------------------------------------------
# One file
# ---------------------------------------------------------------------------
convert_one() {
  local src
  safe_path_to src "$1"
  local fmt=$OPT_FORMAT
  local dir base out tmp stage_out before after policy claimed tries
  local kind=${OPT_KIND:-convert} decision="new file" note=""

  if [ ! -f "$src" ]; then
    log_error "not a file: $src"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi

  if [ -n "$OPT_OUTDIR" ]; then
    dir=$OPT_OUTDIR
  else
    dirname_to dir "$src"
  fi
  file_stem_to base "$src"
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
        policy= # keep the colliding name in the plan below
        decision="ask at run time (target exists)"
      else
        policy=$(conflict_ask "$out") || policy=skip
      fi
    fi
    case $policy in
      overwrite)
        if [ -d "$out" ]; then
          log_error "cannot overwrite directory: $out"
          EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
          return 1
        fi
        decision="overwrite existing"
        ;;
      skip)
        if [ "$EGOMAT_DRY_RUN" -eq 1 ]; then
          egomat_progress_clear
          printf 'would skip: %s (target exists: %s)\n' \
            "$(sanitize_display "$src")" "$(sanitize_display "$out")"
        else
          log_info "$(basename -- "$src") skipped (target exists: $out)"
          EGOMAT_SKIPPED=$((EGOMAT_SKIPPED + 1))
        fi
        return 0
        ;;
      rename)
        unique_path_to out "$out" || {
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
    egomat_progress_clear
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

  if [ "$policy" = overwrite ] && [ -d "$out" ]; then
    log_error "cannot overwrite directory: $out"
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
        unique_path_to out "$out" || break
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

  stage_out=$tmp
  if path_needs_safe_stage "$dir"; then
    if ! egomat_work_dir || ! egomat_temp_file "$EGOMAT_WORKDIR" conv "$fmt"; then
      egomat_remove_temp "$tmp"
      [ "$claimed" -eq 1 ] && egomat_remove_claim "$out"
      log_error "cannot create temporary file for: $src"
      EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
      return 1
    fi
    stage_out=$EGOMAT_TEMP_PATH
  fi

  if ! rt_convert "$src" "$stage_out" "$fmt" || [ ! -s "$stage_out" ]; then
    [ "$stage_out" != "$tmp" ] && egomat_remove_temp "$stage_out"
    egomat_remove_temp "$tmp"
    [ "$claimed" -eq 1 ] && egomat_remove_claim "$out"
    log_error "could not convert: $src"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi
  if [ "$stage_out" != "$tmp" ]; then
    if ! mv -f -- "$stage_out" "$tmp"; then
      egomat_remove_temp "$stage_out"
      egomat_remove_temp "$tmp"
      [ "$claimed" -eq 1 ] && egomat_remove_claim "$out"
      log_error "cannot write: $out"
      EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
      return 1
    fi
    egomat_forget_temp "$stage_out"
  fi
  if ! safe_mv_file "$tmp" "$out"; then
    egomat_remove_temp "$tmp"
    [ "$claimed" -eq 1 ] && egomat_remove_claim "$out"
    log_error "cannot write: $out"
    EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
    return 1
  fi
  egomat_forget_temp "$tmp"
  [ "$claimed" -eq 1 ] && egomat_forget_claim "$out"

  after=$(fsize "$out")
  track_sizes "$before" "$after"
  EGOMAT_CONVERTED=$((EGOMAT_CONVERTED + 1))
  egomat_record_output "$out"
  log_info "$(basename -- "$src") -> $out ($(human "$before") -> $(human "$after"))"

  if [ "$OPT_DELETE_SOURCE" -eq 1 ] && [ ! "$src" -ef "$out" ]; then
    rm -f -- "$src" || log_warn "cannot remove source: $src"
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
  # Defaults are layered: built-in < configuration file < selected preset,
  # and every explicit flag below overwrites the value it controls. The
  # preset is scanned first because --preset is itself one of those flags.
  args_preset_scan "$@"
  egomat_load_config
  OPT_FORMAT=$CFG_FORMAT
  OPT_QUALITY=$CFG_QUALITY
  OPT_RESIZE=""
  OPT_OUTDIR=$CFG_OUTDIR
  OPT_SUFFIX=""
  OPT_CONFLICT=${CFG_CONFLICT:-rename}
  OPT_KEEP_METADATA=${CFG_KEEP_METADATA:-0}
  OPT_DELETE_SOURCE=0
  OPT_RECURSIVE=0
  OPT_KIND=convert
  local -a files=()

  while [ $# -gt 0 ]; do
    case $1 in
      --files-from|--files-from0)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        take_file_list convert "$1" "$2"; shift 2 ;;
      --files-from=*|--files-from0=*)
        [ -n "${1#*=}" ] || die_usage "option ${1%%=*} needs a value"
        take_file_list convert "${1%%=*}" "${1#*=}"; shift ;;
      --preset)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        shift 2 ;;
      --preset=*)
        [ -n "${1#*=}" ] || die_usage "option ${1%%=*} needs a value"
        shift ;;
      -f|--format)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        OPT_FORMAT=$(norm_format "$2"); shift 2 ;;
      --format=*)
        [ -n "${1#*=}" ] || die_usage "option --format needs a value"
        OPT_FORMAT=$(norm_format "${1#*=}"); shift ;;
      -q|--quality)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        OPT_QUALITY=$2; shift 2 ;;
      --quality=*)
        [ -n "${1#*=}" ] || die_usage "option --quality needs a value"
        OPT_QUALITY=${1#*=}; shift ;;
      -r|--resize|--size)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        OPT_RESIZE=$2; shift 2 ;;
      --resize=*|--size=*)
        [ -n "${1#*=}" ] || die_usage "option ${1%%=*} needs a value"
        OPT_RESIZE=${1#*=}; shift ;;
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
      --quiet)         EGOMAT_LOG_LEVEL=quiet; shift ;;
      --verbose)       EGOMAT_LOG_LEVEL=verbose; shift ;;
      --overwrite)     OPT_CONFLICT=overwrite; shift ;;
      --on-conflict)
        [ $# -ge 2 ] || die_usage "option $1 needs a value"
        OPT_CONFLICT=$(norm_conflict "$2") ||
          die_usage "convert: --on-conflict must be one of: rename, skip, overwrite, ask"
        shift 2 ;;
      --on-conflict=*)
        OPT_CONFLICT=$(norm_conflict "${1#*=}") ||
          die_usage "convert: --on-conflict must be one of: rename, skip, overwrite, ask"
        shift ;;
      --keep-metadata) OPT_KEEP_METADATA=1; shift ;;
      --delete-source) OPT_DELETE_SOURCE=1; shift ;;
      --recursive)     OPT_RECURSIVE=1; shift ;;
      --dry-run)       EGOMAT_DRY_RUN=1; shift ;;
      --fail-fast)     EGOMAT_FAIL_FAST=1; shift ;;
      --no-progress)   EGOMAT_PROGRESS=off; shift ;;
      --)
        shift
        while [ $# -gt 0 ]; do files+=("$1"); shift; done
        ;;
      -*) die_usage "convert: unknown option: $1" ;;
      *)  files+=("$1"); shift ;;
    esac
  done

  [ -n "$OPT_FORMAT" ] ||
    die_usage "convert: --format is required (one of: $EGOMAT_TARGETS); give -f or set format in the configuration file"
  format_supported "$OPT_FORMAT" ||
    die_usage "convert: unsupported format '$OPT_FORMAT' (supported: $EGOMAT_TARGETS)"
  if [ "$OPT_CONFLICT" = ask ] && ! conflict_ask_available; then
    die_usage "convert: --on-conflict ask needs an interactive session (a terminal or desktop dialogs); use rename, skip, or overwrite"
  fi
  if [ -n "$OPT_RESIZE" ]; then
    check_geometry "$OPT_RESIZE" || die_usage "convert: invalid size '$OPT_RESIZE'"
  fi
  if [ -n "$OPT_SUFFIX" ]; then
    suffix_is_safe "$OPT_SUFFIX" || die_usage "convert: --suffix must not contain '/' or control characters"
  fi
  if [ -n "$OPT_QUALITY" ]; then
    case $OPT_QUALITY in
      *[!0-9]*|'')  die_usage "convert: quality must be a number between 1 and 100" ;;
      ??????*)      die_usage "convert: quality must be a number between 1 and 100" ;;
    esac
    if [ "$OPT_QUALITY" -lt 1 ] || [ "$OPT_QUALITY" -gt 100 ]; then
      die_usage "convert: quality must be between 1 and 100"
    fi
    # canonical base-10: a leading-zero value (e.g. 08) must not be read as
    # octal by arithmetic expansion downstream
    OPT_QUALITY=$((10#$OPT_QUALITY))
  fi
  case $OPT_FORMAT in
    png|gif|bmp|tiff|ico)
      # These targets are written losslessly (or with the backend's own
      # knobs), so a requested quality would be silently ignored.
      [ -n "$OPT_QUALITY" ] &&
        log_warn "quality has no effect on $OPT_FORMAT output"
      ;;
  esac
  [ ${#files[@]} -gt 0 ] || die_usage "convert: no input files"
  # Refuse the batch before it starts when no installed backend can write
  # the requested target: one clear message instead of the same failure
  # repeated for every input (optimize refuses a missing optimizer the
  # same way).
  if ! rt_target_usable "$OPT_FORMAT"; then
    die_dependency "convert: no installed backend can write $OPT_FORMAT output here. Run '$EGOMAT_NAME formats' to see what is missing, or use --verbose to see why each backend was rejected."
  fi
  expand_inputs convert "${files[@]}"
  egomat_install_temp_traps

  local f rc=0 ok=0 failed=0 in_format irc
  EGOMAT_BATCH_TOTAL=${#EGOMAT_INPUT_FILES[@]}
  EGOMAT_BATCH_INDEX=0
  egomat_progress_begin
  for f in "${EGOMAT_INPUT_FILES[@]}"; do
    EGOMAT_BATCH_INDEX=$((EGOMAT_BATCH_INDEX + 1))
    egomat_progress_step "$f"
    check_input_to in_format "$f"
    irc=$?
    if [ "$irc" -eq 2 ]; then
      # Reported as not a readable image above; no backend is tried on it.
      EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
      failed=$((failed + 1))
      egomat_fail_fast_stop convert && break
      continue
    fi
    if convert_one "$f"; then
      ok=$((ok + 1))
    else
      failed=$((failed + 1))
      egomat_fail_fast_stop convert && break
    fi
  done
  egomat_progress_end
  rc=$(egomat_batch_exit "$failed" "$ok")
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
  # --dry-run, --recursive, --quiet/--verbose, --preset, and
  # --files-from/--files-from0 are also accepted before the geometry.
  # Defaults are layered: built-in < configuration file < selected preset,
  # and every explicit flag overwrites the value it controls.
  args_preset_scan "$@"
  egomat_load_config
  OPT_RECURSIVE=0
  local -a files=()
  while :; do
    case ${1-} in
      --quiet)     EGOMAT_LOG_LEVEL=quiet; shift ;;
      --verbose)   EGOMAT_LOG_LEVEL=verbose; shift ;;
      --dry-run)   EGOMAT_DRY_RUN=1; shift ;;
      --recursive) OPT_RECURSIVE=1; shift ;;
      --fail-fast) EGOMAT_FAIL_FAST=1; shift ;;
      --no-progress) EGOMAT_PROGRESS=off; shift ;;
      --files-from|--files-from0)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        take_file_list resize "$1" "$2"; shift 2 ;;
      --files-from=*|--files-from0=*)
        [ -n "${1#*=}" ] || die_usage "option ${1%%=*} needs a value"
        take_file_list resize "${1%%=*}" "${1#*=}"; shift ;;
      --preset)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        shift 2 ;;
      --preset=*)
        [ -n "${1#*=}" ] || die_usage "option ${1%%=*} needs a value"
        shift ;;
      *) break ;;
    esac
  done
  local geo=${1-}
  [ $# -gt 0 ] && shift
  [ -n "$geo" ] || die_usage "resize: a size is required, e.g. 1920 or 1920x1080"
  check_geometry "$geo" || die_usage "resize: invalid size '$geo'"
  # Do not strip "--" before the option loop: once "--" is seen, all
  # remaining arguments (including leading-dash file names) are inputs.

  # Configuration-file and preset defaults; explicit flags below overwrite
  # them (flags > preset > configuration file > built-in defaults).
  local outdir=$CFG_OUTDIR suffix="-resized" conflict=${CFG_CONFLICT:-rename} quality=$CFG_QUALITY
  while [ $# -gt 0 ]; do
    case $1 in
      --files-from|--files-from0)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        take_file_list resize "$1" "$2"; shift 2 ;;
      --files-from=*|--files-from0=*)
        [ -n "${1#*=}" ] || die_usage "option ${1%%=*} needs a value"
        take_file_list resize "${1%%=*}" "${1#*=}"; shift ;;
      --preset)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        shift 2 ;;
      --preset=*)
        [ -n "${1#*=}" ] || die_usage "option ${1%%=*} needs a value"
        shift ;;
      -o|--outdir|--output-dir)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        outdir=$2; shift 2 ;;
      --outdir=*|--output-dir=*)
        [ -n "${1#*=}" ] || die_usage "option ${1%%=*} needs a value"
        outdir=${1#*=}; shift ;;
      -s|--suffix)
        [ $# -ge 2 ] || die_usage "option $1 needs a value"
        suffix=$2; shift 2 ;;
      --suffix=*)
        suffix=${1#*=}; shift ;;
      -q|--quality)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        quality=$2; shift 2 ;;
      --quality=*)
        [ -n "${1#*=}" ] || die_usage "option --quality needs a value"
        quality=${1#*=}; shift ;;
      --quiet)     EGOMAT_LOG_LEVEL=quiet; shift ;;
      --verbose)   EGOMAT_LOG_LEVEL=verbose; shift ;;
      --overwrite) conflict=overwrite; shift ;;
      --on-conflict)
        [ $# -ge 2 ] || die_usage "option $1 needs a value"
        conflict=$(norm_conflict "$2") ||
          die_usage "resize: --on-conflict must be one of: rename, skip, overwrite, ask"
        shift 2 ;;
      --on-conflict=*)
        conflict=$(norm_conflict "${1#*=}") ||
          die_usage "resize: --on-conflict must be one of: rename, skip, overwrite, ask"
        shift ;;
      --dry-run)   EGOMAT_DRY_RUN=1; shift ;;
      --recursive) OPT_RECURSIVE=1; shift ;;
      --fail-fast) EGOMAT_FAIL_FAST=1; shift ;;
      --no-progress) EGOMAT_PROGRESS=off; shift ;;
      --)
        shift
        while [ $# -gt 0 ]; do files+=("$1"); shift; done
        ;;
      -*) die_usage "resize: unknown option: $1" ;;
      *)  files+=("$1"); shift ;;
    esac
  done
  [ ${#files[@]} -gt 0 ] || die_usage "resize: no input files"
  [ -z "$suffix" ] || suffix_is_safe "$suffix" ||
    die_usage "resize: --suffix must not contain '/' or control characters"
  if [ -n "$quality" ]; then
    case $quality in
      *[!0-9]*|'')  die_usage "resize: quality must be a number between 1 and 100" ;;
      ??????*)      die_usage "resize: quality must be a number between 1 and 100" ;;
    esac
    if [ "$quality" -lt 1 ] || [ "$quality" -gt 100 ]; then
      die_usage "resize: quality must be between 1 and 100"
    fi
    quality=$((10#$quality))   # canonical base-10, no octal surprises
  fi
  if [ "$conflict" = ask ] && ! conflict_ask_available; then
    die_usage "resize: --on-conflict ask needs an interactive session (a terminal or desktop dialogs); use rename, skip, or overwrite"
  fi
  expand_inputs resize "${files[@]}"
  egomat_install_temp_traps

  OPT_QUALITY=$quality
  OPT_RESIZE=$geo
  OPT_OUTDIR=$outdir
  OPT_SUFFIX=$suffix
  OPT_CONFLICT=$conflict
  OPT_KEEP_METADATA=1
  OPT_DELETE_SOURCE=0
  OPT_KIND=resize

  local f rc=0 ok=0 failed=0 lossless_q=0 in_format irc
  EGOMAT_BATCH_TOTAL=${#EGOMAT_INPUT_FILES[@]}
  EGOMAT_BATCH_INDEX=0
  egomat_progress_begin
  for f in "${EGOMAT_INPUT_FILES[@]}"; do
    EGOMAT_BATCH_INDEX=$((EGOMAT_BATCH_INDEX + 1))
    egomat_progress_step "$f"
    # The format is read from the contents, never trusted from the name:
    # a misnamed image is resized back out in the format it really is.
    check_input_to in_format "$f"
    irc=$?
    if [ "$irc" -eq 2 ]; then
      # Reported as not a readable image above; no backend is tried on it.
      EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
      failed=$((failed + 1))
      egomat_fail_fast_stop resize && break
      continue
    fi
    OPT_FORMAT=$in_format
    if [ "$irc" -eq 0 ]; then
      if [ -z "$OPT_FORMAT" ]; then
        log_error "cannot tell the format of $f"
        EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
        failed=$((failed + 1))
        egomat_fail_fast_stop resize && break
        continue
      fi
      # Resize writes the source format back out, so it must be one Egomat
      # can name; anything else is refused instead of echoed into a new
      # file of that name.
      if ! is_image_format "$OPT_FORMAT"; then
        log_error "cannot resize '$f': $OPT_FORMAT is not a supported image format"
        EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
        failed=$((failed + 1))
        egomat_fail_fast_stop resize && break
        continue
      fi
    fi
    case $OPT_FORMAT in
      png|gif|bmp|tiff|ico)
        [ -n "$quality" ] && lossless_q=1
        ;;
    esac
    if convert_one "$f"; then
      ok=$((ok + 1))
    else
      failed=$((failed + 1))
      egomat_fail_fast_stop resize && break
    fi
  done
  if [ "$lossless_q" -eq 1 ]; then
    log_warn "quality has no effect on png/gif/bmp/tiff/ico files in this batch"
  fi
  egomat_progress_end
  rc=$(egomat_batch_exit "$failed" "$ok")
  finish "$rc"
}

# ---------------------------------------------------------------------------
# Info
# ---------------------------------------------------------------------------

# Build the JSON object for one input of "info --json" and assign it to $1.
# $2 is the input path exactly as given, $3 "true" or "false" for readable,
# $4 the error text (empty when readable), $5 the format read from the
# contents, and $6 the size in bytes. The image properties come from the
# EGOMAT_IMG_* globals egomat_img_props fills in; a property no reader
# reports is null, so every object carries the same keys (the schema is
# documented in "egomat help info" and docs/usage.md).
info_json_record_to() {
  local _var=$1 _path=$2 _readable=$3 _error=$4 _fmt=$5 _bytes=$6
  local _o _l _q _v _w _h _mp _asp _dur
  json_quote_to _q "$_path"
  json_opt_to _v "$_error"
  printf -v _o '    {\n      "path": %s,\n      "readable": %s,\n      "error": %s,\n' \
    "$_q" "$_readable" "$_v"
  json_opt_to _v "$_fmt"
  json_num_to _w "$_bytes"
  printf -v _l '      "format": %s,\n      "bytes": %s,\n' "$_v" "$_w"
  _o+=$_l
  # Everything derived from the dimensions is reported only when both are
  # known, exactly as the text block leaves it out.
  _mp=null
  _asp=null
  if [ -n "$EGOMAT_IMG_W" ] && [ -n "$EGOMAT_IMG_H" ]; then
    _mp=$(img_megapixels "$EGOMAT_IMG_W" "$EGOMAT_IMG_H")
    json_quote_to _asp "$(img_aspect "$EGOMAT_IMG_W" "$EGOMAT_IMG_H")"
  fi
  json_num_to _w "$EGOMAT_IMG_W"
  json_num_to _h "$EGOMAT_IMG_H"
  json_num_to _v "$EGOMAT_IMG_DEPTH"
  printf -v _l \
    '      "width": %s,\n      "height": %s,\n      "megapixels": %s,\n      "aspect": %s,\n      "bit_depth": %s,\n' \
    "$_w" "$_h" "$_mp" "$_asp" "$_v"
  _o+=$_l
  json_opt_to _v "$EGOMAT_IMG_COLOR"
  json_opt_to _w "$EGOMAT_IMG_ALPHA"
  json_opt_to _h "$EGOMAT_IMG_ORIENT"
  printf -v _l \
    '      "color_space": %s,\n      "alpha": %s,\n      "orientation": %s,\n' \
    "$_v" "$_w" "$_h"
  _o+=$_l
  json_num_to _v "$EGOMAT_IMG_FRAMES"
  _dur=null
  if [ -n "$EGOMAT_IMG_DURATION_CS" ]; then
    printf -v _dur '%d.%02d' \
      "$((EGOMAT_IMG_DURATION_CS / 100))" "$((EGOMAT_IMG_DURATION_CS % 100))"
  fi
  printf -v _l '      "frames": %s,\n      "duration": %s,\n' "$_v" "$_dur"
  _o+=$_l
  # Metadata presence only, as in the text block: no tag value is read into
  # the document, so nothing private can leak through it.
  json_opt_to _v "$EGOMAT_IMG_EXIF"
  json_opt_to _w "$EGOMAT_IMG_ICC"
  json_opt_to _h "$EGOMAT_IMG_LOCATION"
  printf -v _l \
    '      "metadata": {"exif": %s, "icc": %s, "location": %s},\n' \
    "$_v" "$_w" "$_h"
  _o+=$_l
  json_opt_to _v "$EGOMAT_IMG_READER"
  printf -v _l '      "reader": %s\n    }' "$_v"
  _o+=$_l
  printf -v "$_var" '%s' "$_o"
}

# Print the "info --json" document: the schema version, one object per input
# in input order, and the summary counts. The records come from the
# json_files array and the counts from the arguments (the array is read by
# dynamic scoping, like the files array take_file_list fills).
info_json_document() {
  local _n=$1 _readable=$2 _failed=$3 _skipped=$4 _bytes=$5
  local _i=0
  printf '{\n'
  printf '  "schema": "egomat.info/1",\n'
  printf '  "egomat_version": "%s",\n' "$EGOMAT_VERSION"
  printf '  "files": [\n'
  while [ "$_i" -lt "${#json_files[@]}" ]; do
    [ "$_i" -gt 0 ] && printf ',\n'
    printf '%s' "${json_files[_i]}"
    _i=$((_i + 1))
  done
  [ "${#json_files[@]}" -gt 0 ] && printf '\n'
  printf '  ],\n'
  printf '  "summary": {\n'
  printf '    "inputs": %d,\n' "$_n"
  printf '    "readable": %d,\n' "$_readable"
  printf '    "failed": %d,\n' "$_failed"
  printf '    "skipped_inputs": %d,\n' "$_skipped"
  printf '    "bytes": %d\n' "$_bytes"
  printf '  }\n'
  printf '}\n'
}

cmd_info() {
  if args_have_help_flag "$@"; then
    usage_info
    return 0
  fi
  OPT_RECURSIVE=0
  OPT_JSON=0
  local -a files=()
  local -a json_files=()
  while [ $# -gt 0 ]; do
    case $1 in
      --files-from|--files-from0)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option $1 needs a value"
        take_file_list info "$1" "$2"; shift 2 ;;
      --files-from=*|--files-from0=*)
        [ -n "${1#*=}" ] || die_usage "option ${1%%=*} needs a value"
        take_file_list info "${1%%=*}" "${1#*=}"; shift ;;
      --recursive)
        OPT_RECURSIVE=1; shift ;;
      --json)
        OPT_JSON=1; shift ;;
      --quiet)
        EGOMAT_LOG_LEVEL=quiet; shift ;;
      --verbose)
        EGOMAT_LOG_LEVEL=verbose; shift ;;
      --)
        shift
        while [ $# -gt 0 ]; do files+=("$1"); shift; done
        ;;
      -*) die_usage "info: unknown option: $1" ;;
      *) files+=("$1"); shift ;;
    esac
  done
  [ ${#files[@]} -gt 0 ] || die_usage "info: no input files"
  expand_inputs info "${files[@]}"
  # egomat_img_props may need a wildcard-free IM source name (see
  # im_safe_source).
  egomat_install_temp_traps
  # More than one input is listed as one compact table; a single input
  # keeps the full block of properties. With --json neither is printed and
  # every input becomes one object of the JSON document instead.
  local table=0
  [ ${#EGOMAT_INPUT_FILES[@]} -gt 1 ] && table=1
  local f fmt sz px i count=0 total=0 ok=0 failed=0 in_format irc
  local w_file=4 w_format=6 w_pixels=6
  local -a row_file=() row_format=() row_pixels=() row_size=()
  local rec
  for f in "${EGOMAT_INPUT_FILES[@]}"; do
    # Each input starts from an empty property set: nothing an earlier file
    # reported may show up in this one's record.
    egomat_img_props_reset
    if [ ! -f "$f" ] || [ ! -r "$f" ]; then
      log_warn "not a readable file: $f"
      EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
      failed=$((failed + 1))
      if [ "$OPT_JSON" -eq 1 ]; then
        info_json_record_to rec "$f" false "not a readable file" "" ""
        json_files+=("$rec")
      fi
      continue
    fi
    # The format shown is read from the contents; a name that disagrees
    # gets a warning from check_input_to.
    check_input_to in_format "$f"
    irc=$?
    if [ "$irc" -eq 2 ]; then
      EGOMAT_FAILED=$((EGOMAT_FAILED + 1))
      failed=$((failed + 1))
      if [ "$OPT_JSON" -eq 1 ]; then
        info_json_record_to rec "$f" false "not a readable image" "" ""
        json_files+=("$rec")
      fi
      continue
    fi
    egomat_img_props "$f"
    [ -n "$EGOMAT_IMG_READER" ] &&
      log_verbose "properties read by $EGOMAT_IMG_READER"
    fmt=$in_format
    sz=$(fsize "$f")
    if [ "$OPT_JSON" -eq 1 ]; then
      # The object reports null for the dimensions; the reason goes to
      # stderr like the table's, so stdout stays only data.
      if [ -z "$EGOMAT_IMG_W" ] || [ -z "$EGOMAT_IMG_H" ]; then
        log_warn "cannot read dimensions: $f"
      fi
      info_json_record_to rec "$f" true "" "$fmt" "$sz"
      json_files+=("$rec")
    elif [ "$table" -eq 1 ]; then
      # One compact row: name, format, dimensions, size. A value the
      # readers do not report is "-", and a dimension error is reported
      # on stderr, so the table on stdout stays clean data.
      px=-
      if [ -n "$EGOMAT_IMG_W" ] && [ -n "$EGOMAT_IMG_H" ]; then
        px="${EGOMAT_IMG_W}x${EGOMAT_IMG_H}"
      else
        log_warn "cannot read dimensions: $f"
      fi
      row_file+=("$(sanitize_display "$f")")
      row_format+=("$(sanitize_display "${fmt:--}")")
      row_pixels+=("$px")
      row_size+=("$sz ($(human "$sz"))")
    else
      printf '%s\n' "$(sanitize_display "$f")"
      printf '  %-11s : %s\n' format "$(sanitize_display "${fmt:-unknown}")"
      if [ -n "$EGOMAT_IMG_W" ] && [ -n "$EGOMAT_IMG_H" ]; then
        printf '  %-11s : %s\n' pixels "$EGOMAT_IMG_W $EGOMAT_IMG_H"
        printf '  %-11s : %s\n' megapixels \
          "$(img_megapixels "$EGOMAT_IMG_W" "$EGOMAT_IMG_H")"
        printf '  %-11s : %s\n' aspect \
          "$(img_aspect "$EGOMAT_IMG_W" "$EGOMAT_IMG_H")"
      else
        printf '  %-11s : %s\n' pixels unknown
      fi
      # A property no reader exposes is left out, never guessed at.
      [ -n "$EGOMAT_IMG_COLOR" ] &&
        printf '  %-11s : %s\n' "color space" \
          "$(sanitize_display "$EGOMAT_IMG_COLOR")"
      [ -n "$EGOMAT_IMG_DEPTH" ] &&
        printf '  %-11s : %s\n' "bit depth" "$EGOMAT_IMG_DEPTH"
      [ -n "$EGOMAT_IMG_ALPHA" ] &&
        printf '  %-11s : %s\n' alpha "$EGOMAT_IMG_ALPHA"
      [ -n "$EGOMAT_IMG_ORIENT" ] &&
        printf '  %-11s : %s\n' orientation \
          "$(sanitize_display "$EGOMAT_IMG_ORIENT")"
      [ -n "$EGOMAT_IMG_FRAMES" ] &&
        printf '  %-11s : %s\n' frames "$EGOMAT_IMG_FRAMES"
      [ -n "$EGOMAT_IMG_DURATION_CS" ] &&
        printf '  %-11s : %s\n' duration \
          "$(img_duration_text "$EGOMAT_IMG_DURATION_CS")"
      # Presence only: egomat never prints EXIF, ICC, or GPS tag values, which
      # can contain private information such as camera serials or coordinates.
      [ -n "$EGOMAT_IMG_EXIF" ] &&
        printf '  %-11s : exif: %s, icc: %s, location: %s\n' metadata \
          "$EGOMAT_IMG_EXIF" "$EGOMAT_IMG_ICC" "$EGOMAT_IMG_LOCATION"
      printf '  %-11s : %s (%s)\n' size "$sz" "$(human "$sz")"
    fi
    count=$((count + 1))
    ok=$((ok + 1))
    total=$((total + sz))
  done
  # The JSON document is printed after the loop so it can close the array
  # and carry the summary; --json output is unaffected by --quiet.
  if [ "$OPT_JSON" -eq 1 ]; then
    info_json_document "${#json_files[@]}" "$count" "$failed" \
      "${EGOMAT_SKIPPED_INPUTS:-0}" "$total"
  fi
  # The table is printed last so its columns can be as wide as the
  # widest value: one row per readable file, then the total line. A
  # file that could not be read gets no row; its message is on stderr.
  if [ "$table" -eq 1 ] && [ "$count" -gt 0 ] && [ "$OPT_JSON" -ne 1 ]; then
    for i in "${!row_file[@]}"; do
      [ "${#row_file[i]}" -gt "$w_file" ] && w_file=${#row_file[i]}
      [ "${#row_format[i]}" -gt "$w_format" ] && w_format=${#row_format[i]}
      [ "${#row_pixels[i]}" -gt "$w_pixels" ] && w_pixels=${#row_pixels[i]}
    done
    printf '%-*s  %-*s  %-*s  %s\n' \
      "$w_file" file "$w_format" format "$w_pixels" pixels size
    for i in "${!row_file[@]}"; do
      printf '%-*s  %-*s  %-*s  %s\n' \
        "$w_file" "${row_file[i]}" "$w_format" "${row_format[i]}" \
        "$w_pixels" "${row_pixels[i]}" "${row_size[i]}"
    done
    # The total line is part of the table; --quiet keeps only the rows.
    if [ "$EGOMAT_LOG_LEVEL" != quiet ]; then
      printf '%d file(s), %s (%s) total\n' "$count" "$total" "$(human "$total")"
    fi
  fi
  # Same exit contract as the commands that write files: all inputs
  # unreadable is a failure, some unreadable a partial failure.
  local rc
  rc=$(egomat_batch_exit "$failed" "$ok")
  return "$rc"
}
