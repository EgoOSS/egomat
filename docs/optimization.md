# Optimization

[Back to documentation](README.md) · [Main README](../README.md)

## Optimization behavior

Optimization works on a temporary copy. Egomat replaces the source, or writes
an output copy, only when the candidate is nonempty, readable as an image, and
smaller than the input. `--force` bypasses only the smaller-file check: the
candidate still must be readable. Without `--force`, a result that is equal in
size or larger is discarded and the source stays unchanged; with `--outdir` or
`--suffix`, no output file is written in that case. Discarded candidates
are counted as `already optimal` for in-place optimization or
`not smaller` for an output copy, never as `optimized`, in the final
summary. When an output copy's name
already exists, `--on-conflict` applies as it does for `convert` (rename by
default). `--dry-run` previews the
plan — target name, level, whether the source would be replaced only if
smaller, and any backup name — and performs none of it.

`--backup` saves the original as `FILE.egomat-orig` before writing a result.
If the backup cannot be created, Egomat stops and does not replace the source
or write the requested output. No backup is made when the candidate is
discarded because it is not smaller.

Validation uses ImageMagick or FFprobe; SVGO can validate SVG output when those
readers are unavailable. If Egomat cannot verify a candidate, it reports an
error and leaves the original in place. Conversion does not use this separate
validation step: its backend must succeed and produce a nonempty output file.

Backend availability is format-specific. If no optimizer is installed at all,
`optimize` stops with an error. If an optimizer exists but none handles the
selected format or level, the candidate may be unchanged and is discarded by
the size check. `egomat formats` lists installed tools; it does not guarantee
that a tool supports every format or that a conversion delegate is available.
`--force` can write an unchanged or larger candidate, but it cannot add a
missing optimizer or reader.

ImageMagick processes run with bounded memory (256 MiB), memory-map (512 MiB),
disk (1 GiB), time (120 seconds), image area (64 megapixels), and dimensions
(100,000 pixels per side) by default. Override these using ImageMagick's
`MAGICK_MEMORY_LIMIT`, `MAGICK_MAP_LIMIT`, `MAGICK_DISK_LIMIT`,
`MAGICK_TIME_LIMIT`, `MAGICK_AREA_LIMIT`, `MAGICK_WIDTH_LIMIT`, and
`MAGICK_HEIGHT_LIMIT` environment variables. These limits apply to ImageMagick
only; other installed backends use their own resource controls.

## Optimization levels

The actual operation depends on the installed tools:

| Format | Light | Balanced | Aggressive |
| --- | --- | --- | --- |
| PNG | Lossless recompression if a PNG optimizer is installed | `pngquant` quality 70–95, if installed, then lossless recompression if available | `pngquant` quality 50–80, if installed, then lossless recompression if available |
| JPEG | Metadata stripping and progressive encoding; pixel data is preserved | `jpegoptim` quality 85; if only `jpegtran` is installed, the pass is lossless | `jpegoptim` quality 72; if only `jpegtran` is installed, the pass is lossless |
| WebP | Strip metadata with `webpmux` | Re-encode at quality 82 using `dwebp` and `cwebp` | Re-encode at quality 68 using `dwebp` and `cwebp` |
| GIF | `gifsicle -O3`, lossless | `gifsicle -O3`, lossless | `gifsicle -O3 --lossy=80` |
| SVG | `svgo --multipass` | `svgo --multipass` | `svgo --multipass` |
| Other ImageMagick-supported formats | Re-encode at quality 95; TIFF uses LZW compression | Re-encode at quality 85; TIFF uses LZW compression | Re-encode at quality 70; TIFF uses LZW compression |

`light` preserves pixel data in the PNG, JPEG, WebP, and GIF paths described as
lossless above. The generic ImageMagick path can re-encode pixels even at
`light`. `balanced` and `aggressive` can reduce quality when a lossy backend is
available; PNG only uses lossy quantization when `pngquant` is installed. Keep
`--backup` enabled when you may need to restore the original. Several
optimization backends strip metadata; removing an ICC profile can affect
color-managed display even when the pixel data is preserved.
