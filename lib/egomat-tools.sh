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

# Assign "WIDTH HEIGHT" for an image into variable $1, or empty when unreadable.
# Avoids spawning a subshell for im_safe_source when called via img_dims_to.
img_dims_to() {
  local _var=$1 f=$2 m out="" im_src
  safe_path_to f "$f"
  im_safe_source "$f"
  im_src=$EGOMAT_IM_SOURCE
  if m=$(detect_magick); then
    if [ "$m" = magick ]; then
      out=$(magick identify -quiet -format '%w %h\n' "$im_src" 2>/dev/null)
    elif have identify; then
      out=$(identify -quiet -format '%w %h\n' "$im_src" 2>/dev/null)
    else
      out=$(im "$im_src" -format '%w %h\n' info: 2>/dev/null)
    fi
    out=${out%%$'\n'*}
  fi
  if [ -z "$out" ] && have ffprobe; then
    out=$(ffprobe -v error -protocol_whitelist file,pipe -select_streams v:0 \
      -show_entries stream=width,height -of csv=p=0 "$im_src" 2>/dev/null)
    out=${out%%$'\n'*}
    out=${out//,/ }
  fi
  im_safe_cleanup
  printf -v "$_var" '%s' "$out"
}

# Print "WIDTH HEIGHT" for an image, or nothing when it cannot be read.
img_dims() {
  local _had_wd=0 _dims=""
  [ -n "${EGOMAT_WORKDIR-}" ] && _had_wd=1
  img_dims_to _dims "$1"
  if [ "$_had_wd" -eq 0 ] && [ -n "${EGOMAT_WORKDIR-}" ]; then
    egomat_rm_scratch "$EGOMAT_WORKDIR"
    EGOMAT_WORKDIR=""
  fi
  printf '%s\n' "$_dims"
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
