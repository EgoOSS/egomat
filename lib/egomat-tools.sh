# shellcheck shell=bash
# egomat — backend discovery and thin wrappers around the imaging tools.

# ---------------------------------------------------------------------------
# ImageMagick / GraphicsMagick
# ---------------------------------------------------------------------------
_EGOMAT_MAGICK=""
_EGOMAT_MAGICK_PROBED=0

# Print the ImageMagick entry point ("magick" for IM7, "convert" for IM6).
# Returns non-zero when ImageMagick is not installed.
detect_magick() {
  if [ "$_EGOMAT_MAGICK_PROBED" -eq 0 ]; then
    _EGOMAT_MAGICK_PROBED=1
    if have magick; then
      _EGOMAT_MAGICK=magick
    elif have convert; then
      _EGOMAT_MAGICK=convert
    else
      _EGOMAT_MAGICK=""
    fi
  fi
  [ -n "$_EGOMAT_MAGICK" ] || return 1
  printf '%s\n' "$_EGOMAT_MAGICK"
}

# Run ImageMagick with the given arguments.
im() {
  local m
  m=$(detect_magick) || return 127
  if [ "$m" = magick ]; then
    magick "$@"
  else
    "$m" "$@"
  fi
}

# ---------------------------------------------------------------------------
# Image properties (used by `egomat info`)
# ---------------------------------------------------------------------------
# Properties of the image most recently passed to egomat_img_props, as the
# readers expose them. A field no reader exposes stays empty and is never
# printed or guessed at. Values are validated reader output (numbers stay
# numeric, names stay plain), never file-name text:
#   EGOMAT_IMG_W / _H       pixel dimensions
#   EGOMAT_IMG_DEPTH        bit depth
#   EGOMAT_IMG_ALPHA        yes | no | empty (alpha channel present)
#   EGOMAT_IMG_COLOR        color space name
#   EGOMAT_IMG_ORIENT       orientation name, only when the file states one
#   EGOMAT_IMG_FRAMES       frame count
#   EGOMAT_IMG_DURATION_CS  duration in centiseconds (animated or timed media)
#   EGOMAT_IMG_EXIF         yes | no | empty (EXIF profile present)
#   EGOMAT_IMG_ICC          yes | no | empty (ICC profile present)
#   EGOMAT_IMG_LOCATION     yes | no | empty (EXIF GPS location data present)
#   EGOMAT_IMG_READER       which reader reported the properties
#
# Metadata presence is reduced to yes/no markers: profile names and EXIF GPS
# tag pointers are inspected but their values are never kept, printed, or
# logged, so `egomat info` cannot expose private tag contents.
EGOMAT_IMG_W=""
EGOMAT_IMG_H=""
EGOMAT_IMG_DEPTH=""
EGOMAT_IMG_ALPHA=""
EGOMAT_IMG_COLOR=""
EGOMAT_IMG_ORIENT=""
EGOMAT_IMG_FRAMES=""
EGOMAT_IMG_DURATION_CS=""
EGOMAT_IMG_EXIF=""
EGOMAT_IMG_ICC=""
EGOMAT_IMG_LOCATION=""
EGOMAT_IMG_READER=""

# True for a plain non-negative integer of at most 10 digits.
_img_num_ok() {
  case ${1-} in
    ''|*[!0-9]*) return 1 ;;
  esac
  [ "${#1}" -le 10 ]
}

# True for a plain attribute name: at most 32 characters of letters,
# digits, and .+-_, starting with a letter.
_img_name_ok() {
  case ${1-} in
    ''|[!A-Za-z]*|*[!A-Za-z0-9_.+-]*) return 1 ;;
  esac
  [ "${#1}" -le 32 ]
}

# Clear the EGOMAT_IMG_* properties. Every input starts from an empty set:
# a property no reader reports for this image must never be left over from
# the previous one.
egomat_img_props_reset() {
  EGOMAT_IMG_W=""; EGOMAT_IMG_H=""; EGOMAT_IMG_DEPTH=""
  EGOMAT_IMG_ALPHA=""; EGOMAT_IMG_COLOR=""; EGOMAT_IMG_ORIENT=""
  EGOMAT_IMG_FRAMES=""; EGOMAT_IMG_DURATION_CS=""
  EGOMAT_IMG_EXIF=""; EGOMAT_IMG_ICC=""; EGOMAT_IMG_LOCATION=""
  EGOMAT_IMG_READER=""
}

# Fill the EGOMAT_IMG_* properties for one image file from the readers that
# can open it: ImageMagick first (one "identify -format" pass per frame that
# also counts frames and sums the frame delays), then ffprobe. The file is
# read through a safe source name (see im_safe_source). Returns non-zero
# when no reader could open it.
egomat_img_props() {
  local _p=$1 _out="" _m _line _n=0 _ticks=0
  local _wh="" _a="" _chan="" _col="" _ori="" _tick="" _rest="" _prof="" _gps=""
  local _w="" _h="" _z="" _wrest="" _alpha="" _int="" _frac=""
  # One identify pass reports the geometry and the metadata presence fields.
  # ImageMagick lists embedded profile names (%[profiles]) and exposes an EXIF
  # GPS IFD pointer (%[exif:GPSInfo]) when location data is present; both are
  # scalar, so they cannot break the newline-per-frame parsing below.
  local _fmt='%w %h %z|%A|%[channels]|%[colorspace]|%[orientation]|%T|%[profiles]|%[exif:GPSInfo]\n'
  egomat_img_props_reset
  safe_path_to _p "$_p"
  im_safe_source "$_p"
  _p=$EGOMAT_IM_SOURCE
  if _m=$(detect_magick); then
    if [ "$_m" = magick ]; then
      _out=$(magick identify -quiet -format "$_fmt" "$_p" 2>/dev/null)
    elif have identify; then
      _out=$(identify -quiet -format "$_fmt" "$_p" 2>/dev/null)
    else
      _out=$(im "$_p" -format "$_fmt" info: 2>/dev/null)
    fi
  fi
  if [ -n "$_out" ]; then
    EGOMAT_IMG_READER="ImageMagick"
    while IFS= read -r _line; do
      [ -n "$_line" ] || continue
      _n=$((_n + 1))
      IFS='|' read -r _wh _a _chan _col _ori _tick _rest <<EOF
$_line
EOF
      if [ "$_n" -eq 1 ]; then
        read -r _w _h _z _wrest <<EOF
$_wh
EOF
        if _img_num_ok "$_w" && [ "$_w" -gt 0 ]; then EGOMAT_IMG_W=$_w; fi
        if _img_num_ok "$_h" && [ "$_h" -gt 0 ]; then EGOMAT_IMG_H=$_h; fi
        if _img_num_ok "$_z" && [ "$_z" -gt 0 ]; then EGOMAT_IMG_DEPTH=$_z; fi
        # Alpha channel: the reader's alpha trait when it names one, else
        # the channel map ("srgba", "graya", ... end in "a").
        case $_a in
          True|Blend)      _alpha=yes ;;
          False|Undefined) _alpha=no ;;
          *)               _alpha="" ;;
        esac
        case ${_chan%% *} in
          '') ;;
          *a) _alpha=yes ;;
          *)  [ -n "$_alpha" ] || _alpha=no ;;
        esac
        EGOMAT_IMG_ALPHA=$_alpha
        case $_col in
          ''|Undefined) ;;
          *) if _img_name_ok "$_col"; then EGOMAT_IMG_COLOR=$_col; fi ;;
        esac
        # Orientation is shown only when the file states one.
        case $_ori in
          ''|Undefined) ;;
          *) if _img_name_ok "$_ori"; then EGOMAT_IMG_ORIENT=$_ori; fi ;;
        esac
        # Metadata presence, never values: profile names tell us whether EXIF
        # and ICC profiles are embedded, and a GPS IFD pointer tells us about
        # location data. Only these yes/no markers leave this function.
        _prof=${_rest%%|*}
        _gps=${_rest#*|}
        case ",${_prof,,}," in
          *',exif,'*) EGOMAT_IMG_EXIF=yes ;;
          *)          EGOMAT_IMG_EXIF=no ;;
        esac
        case ",${_prof,,}," in
          *',icc,'*) EGOMAT_IMG_ICC=yes ;;
          *)         EGOMAT_IMG_ICC=no ;;
        esac
        if _img_num_ok "$_gps" && [ "$_gps" -gt 0 ]; then
          EGOMAT_IMG_LOCATION=yes
        else
          EGOMAT_IMG_LOCATION=no
        fi
      fi
      if _img_num_ok "$_tick"; then
        _ticks=$((_ticks + 10#$_tick))
      fi
    done <<EOF
$_out
EOF
    if [ "$_n" -gt 0 ]; then
      EGOMAT_IMG_FRAMES=$_n
    fi
    if [ "$_ticks" -gt 0 ]; then
      EGOMAT_IMG_DURATION_CS=$_ticks
    fi
    im_safe_cleanup
    return 0
  fi
  if have ffprobe; then
    _out=$(ffprobe -v error -protocol_whitelist file,pipe -select_streams v:0 \
      -show_entries 'stream=width,height,pix_fmt,nb_frames,duration,bits_per_raw_sample,color_space:format=duration' \
      -of default=noprint_wrappers=1 "$_p" 2>/dev/null)
    if [ -n "$_out" ]; then
      EGOMAT_IMG_READER="ffprobe"
      while IFS= read -r _line; do
        _tick=${_line#*=}
        case $_line in
          width=*)
            if _img_num_ok "$_tick" && [ "$_tick" -gt 0 ]; then EGOMAT_IMG_W=$_tick; fi ;;
          height=*)
            if _img_num_ok "$_tick" && [ "$_tick" -gt 0 ]; then EGOMAT_IMG_H=$_tick; fi ;;
          pix_fmt=*) _chan=$_tick ;;
          bits_per_raw_sample=*)
            if _img_num_ok "$_tick" && [ "$_tick" -gt 0 ]; then EGOMAT_IMG_DEPTH=$_tick; fi ;;
          color_space=*)
            case $_tick in
              unknown|unspecified|N/A) ;;
              *) if _img_name_ok "$_tick"; then EGOMAT_IMG_COLOR=$_tick; fi ;;
            esac ;;
          nb_frames=*)
            if _img_num_ok "$_tick" && [ "$_tick" -gt 0 ]; then EGOMAT_IMG_FRAMES=$_tick; fi ;;
          duration=*)
            # Seconds as "X.YYYYYY" become centiseconds, rounded. The
            # stream duration is listed first and wins over the format's.
            if [ -z "$EGOMAT_IMG_DURATION_CS" ]; then
              _int=${_tick%%.*}
              _frac=000
              case $_tick in *.*) _frac=${_tick#*.} ;; esac
              _frac=${_frac}000
              _frac=${_frac:0:3}
              if _img_num_ok "$_int" && _img_num_ok "$_frac"; then
                _z=$((10#$_int * 100 + 10#${_frac:0:2}))
                case ${_frac:2:1} in
                  [5-9]) _z=$((_z + 1)) ;;
                esac
                if [ "$_z" -gt 0 ]; then EGOMAT_IMG_DURATION_CS=$_z; fi
              fi
            fi ;;
        esac
      done <<EOF
$_out
EOF
      # Alpha from the pixel format: formats carrying an alpha plane.
      case $_chan in
        '') ;;
        *rgba*|*argb*|*abgr*|*bgra*|*yuva*|*ya8*|*ya16*|*ya32*|*gbrap*|*ayuv*)
          EGOMAT_IMG_ALPHA=yes ;;
        pal8) ;;  # palette data may carry transparency; not certain
        *) EGOMAT_IMG_ALPHA=no ;;
      esac
      im_safe_cleanup
      return 0
    fi
  fi
  im_safe_cleanup
  return 1
}

# Print "S.CC" megapixels for positive integer dimensions.
img_megapixels() {
  local _mp100=$(( ($1 * $2 + 5000) / 10000 ))
  printf '%d.%02d\n' "$((_mp100 / 100))" "$((_mp100 % 100))"
}

# Print the reduced WIDTH:HEIGHT aspect ratio for positive integer
# dimensions.
img_aspect() {
  local _a=$1 _b=$2 _t
  while [ "$_b" -ne 0 ]; do
    _t=$_b
    _b=$((_a % _b))
    _a=$_t
  done
  printf '%d:%d\n' "$(( $1 / _a ))" "$(( $2 / _a ))"
}

# Print centiseconds as "S.CC s".
img_duration_text() {
  local _cs=$1
  printf '%d.%02d s\n' "$((_cs / 100))" "$((_cs % 100))"
}

# ---------------------------------------------------------------------------
# ffmpeg geometry helper
# ---------------------------------------------------------------------------

# Translate an ImageMagick-style geometry into an ffmpeg scale filter.
# Prints an empty line when the geometry cannot be expressed (callers then
# refuse the fallback rather than guessing or silently dropping the resize).
ffmpeg_scale() {
  local g=${1-} w="" h="" force=0
  if [ -z "$g" ]; then
    printf '\n'
    return 0
  fi
  case $g in
    *'>'*|*'<'*|*'^'*|*'%'*)
      printf '\n'
      return 0
      ;;
  esac
  case $g in
    *'!'*) force=1; g=${g%'!'} ;;
  esac
  case $g in
    *[!0-9xX]*)
      printf '\n'
      return 0
      ;;
  esac
  case $g in
    *[xX]*)
      w=${g%%[xX]*}
      h=${g#*[xX]}
      ;;
    *) w=$g; h="" ;;
  esac
  if { [ -n "$w" ] && [ "$w" -eq 0 ] 2>/dev/null; } ||
     { [ -n "$h" ] && [ "$h" -eq 0 ] 2>/dev/null; }; then
    printf '\n'
    return 0
  fi
  if [ -n "$w" ] && [ -n "$h" ]; then
    if [ "$force" -eq 1 ]; then
      printf 'scale=%s:%s\n' "$w" "$h"
    else
      printf 'scale=%s:%s:force_original_aspect_ratio=decrease\n' "$w" "$h"
    fi
  elif [ -n "$w" ]; then
    printf 'scale=%s:-2\n' "$w"
  elif [ -n "$h" ]; then
    printf 'scale=-2:%s\n' "$h"
  else
    printf '\n'
  fi
}

# ---------------------------------------------------------------------------
# Tool inventory
# ---------------------------------------------------------------------------

# True when at least one image optimizer is available.
optimizer_available() {
  have oxipng && return 0
  have optipng && return 0
  have zopflipng && return 0
  have pngquant && return 0
  have jpegoptim && return 0
  have jpegtran && return 0
  have gifsicle && return 0
  have svgo && return 0
  have cwebp && return 0
  have webpmux && return 0
  detect_magick >/dev/null 2>&1 && return 0
  return 1
}

# ---------------------------------------------------------------------------
# Codec probes
# ---------------------------------------------------------------------------
# "egomat formats" probes codec support from the tools' own capability
# lists (ImageMagick's "-list format", FFmpeg's -encoders/-decoders/
# -muxers/-demuxers) instead of taking tool presence as proof that every
# listed target works. A probe is not a trial encode: it checks that the
# coder exists and can write (or read), nothing more. Each listing is read
# once per run and cached.

_EGOMAT_IM_FORMATS=""
_EGOMAT_IM_FORMATS_SET=0

# Cache ImageMagick's coder list ("magick -list format" / "convert -list format").
im_format_list() {
  [ "$_EGOMAT_IM_FORMATS_SET" -eq 1 ] && return 0
  _EGOMAT_IM_FORMATS_SET=1
  _EGOMAT_IM_FORMATS=$(im -list format 2>/dev/null)
}

# True when the coder list could be read at all. A missing list is not
# proof that a coder is absent, so callers treat it as unknown instead of
# refusing a format that might work.
im_format_list_ok() {
  im_format_list
  [ -n "$_EGOMAT_IM_FORMATS" ]
}

# Assign to $1 the ImageMagick coder mode ("rw-") of egomat format $2, or
# an empty string when ImageMagick does not list that coder. A file name
# never reaches ImageMagick here; only a known format name does. Locals are
# prefixed so none can shadow a caller's "*_to" target variable.
im_coder_mode_to() {
  local _var=$1 im_want=$2 im_names im_cand
  local im_row_name im_row_module im_row_mode im_row_rest
  im_format_list
  case $im_want in
    jpg) im_names='JPEG JPG' ;;
    ico) im_names='ICO ICON' ;;
    svg) im_names='SVG MSVG' ;;
    *)   im_names=${im_want^^} ;;
  esac
  printf -v "$_var" '%s' ''
  while read -r im_row_name im_row_module im_row_mode im_row_rest; do
    # Rows are "NAME  MODULE  MODE  description" with MODE like "rw-".
    case $im_row_mode in [rw-][rw-][+-]) ;; *) continue ;; esac
    im_row_name=${im_row_name%\*}
    im_row_name=${im_row_name^^}
    for im_cand in $im_names; do
      if [ "$im_row_name" = "$im_cand" ]; then
        printf -v "$_var" '%s' "$im_row_mode"
        return 0
      fi
    done
  done <<EOF
$_EGOMAT_IM_FORMATS
EOF
  return 1
}

# True when ImageMagick's coder list says egomat format $1 can be read.
im_can_read() {
  local mode=""
  im_coder_mode_to mode "$1"
  case $mode in r*) return 0 ;; esac
  return 1
}

# True when ImageMagick's coder list says egomat format $1 can be written.
im_can_write() {
  local mode=""
  im_coder_mode_to mode "$1"
  case $mode in ?w*) return 0 ;; esac
  return 1
}

_EGOMAT_FF_ENC=""
_EGOMAT_FF_DEC=""
_EGOMAT_FF_MUX=""
_EGOMAT_FF_DEMUX=""
_EGOMAT_FF_ENC_SET=0
_EGOMAT_FF_DEC_SET=0
_EGOMAT_FF_MUX_SET=0
_EGOMAT_FF_DEMUX_SET=0

# Fill one cached FFmpeg capability list ($1: encoder|decoder|muxer|demuxer)
# with the space-separated names FFmpeg reports for it. The listing rows are
# "FLAGS NAME description"; header and legend rows are rejected by shape.
_ff_fill() {
  local kind=$1 listvar setvar args line flags name rest out=""
  case $kind in
    encoder)  listvar=_EGOMAT_FF_ENC;  setvar=_EGOMAT_FF_ENC_SET;  args=-encoders ;;
    decoder)  listvar=_EGOMAT_FF_DEC;  setvar=_EGOMAT_FF_DEC_SET;  args=-decoders ;;
    muxer)    listvar=_EGOMAT_FF_MUX;  setvar=_EGOMAT_FF_MUX_SET;  args=-muxers ;;
    demuxer)  listvar=_EGOMAT_FF_DEMUX; setvar=_EGOMAT_FF_DEMUX_SET; args=-demuxers ;;
    *) return 1 ;;
  esac
  [ "${!setvar}" = 1 ] && return 0
  printf -v "$setvar" '%s' 1
  have ffmpeg || return 1
  while read -r flags name rest; do
    case $flags in ''|*[!A-Z.]*) continue ;; esac
    case $name in ''|*[!A-Za-z0-9_.-]*) continue ;; esac
    out="$out$name "
  done <<EOF
$(ffmpeg -hide_banner "$args" 2>/dev/null)
EOF
  printf -v "$listvar" '%s' "$out"
}

# True when the FFmpeg build lists the $1 (encoder|decoder|muxer|demuxer)
# named $2.
ff_has() {
  local kind=$1 want=$2 listvar
  case $kind in
    encoder)  listvar=_EGOMAT_FF_ENC ;;
    decoder)  listvar=_EGOMAT_FF_DEC ;;
    muxer)    listvar=_EGOMAT_FF_MUX ;;
    demuxer)  listvar=_EGOMAT_FF_DEMUX ;;
    *) return 1 ;;
  esac
  _ff_fill "$kind" || return 1
  case " ${!listvar} " in
    *" $want "*) return 0 ;;
  esac
  return 1
}

# True when FFmpeg's encoder and muxer lists could be read at all; the
# same contract as im_format_list_ok. ffmpeg_can_write answers "no" both
# when an encoder is missing and when the listing itself failed, and only
# the first is proof that the target cannot be written.
ffmpeg_lists_ok() {
  _ff_fill encoder || return 1
  _ff_fill muxer || return 1
  [ -n "$_EGOMAT_FF_ENC" ] && [ -n "$_EGOMAT_FF_MUX" ]
}

# True when FFmpeg's encoder and muxer lists say egomat target $1 can be
# written, mirroring rt_try_ffmpeg (which writes only jpg, png, webp, avif,
# and gif, with the encoders named there).
ffmpeg_can_write() {
  have ffmpeg || return 1
  case $1 in
    jpg)  ff_has encoder mjpeg      && ff_has muxer image2 ;;
    png)  ff_has encoder png        && ff_has muxer image2 ;;
    webp) ff_has encoder libwebp    && ff_has muxer webp ;;
    avif) ff_has encoder libaom-av1 && ff_has muxer avif ;;
    gif)  ff_has encoder gif        && ff_has muxer gif ;;
    *) return 1 ;;
  esac
}

# What FFmpeg's decoder and demuxer lists say about reading egomat format
# $1: 0 when the decoder is listed, 1 when it is missing (or cannot be
# read at all, as for pdf and svg), and 2 when no listing mapping is known
# for that format name, so callers can tell "checked and missing" from
# "not checked".
ffmpeg_can_read() {
  have ffmpeg || return 1
  case $1 in
    jpg)  ff_has decoder mjpeg ;;
    png)  ff_has decoder png ;;
    webp) ff_has decoder webp || ff_has decoder webp_anim ;;
    avif) ff_has decoder av1 ;;
    gif)  ff_has decoder gif ;;
    bmp)  ff_has decoder bmp ;;
    tiff) ff_has decoder tiff ;;
    ico)  ff_has demuxer ico && { ff_has decoder png || ff_has decoder bmp; } ;;
    pdf|svg|svgz) return 1 ;;
    *) return 2 ;;
  esac
}
