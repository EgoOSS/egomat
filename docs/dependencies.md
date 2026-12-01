# Dependencies

[Back to documentation](README.md) · [Main README](../README.md)

Egomat requires Bash 4.2+ and common GNU/Linux command-line utilities. It does
not bundle image encoders. Install only the backends you need; `egomat formats`
shows which known commands are present. The optional
[`egomat-gui`](https://github.com/EgoOSS/egomat-gui) app requires Go 1.23+ to
build and the [Fyne](https://fyne.io) toolkit, which Go fetches when building.

| Task | Optional tools |
| --- | --- |
| Read and re-encode images | ImageMagick 6 (`convert`) or 7 (`magick`) |
| Additional conversion | FFmpeg, `cwebp`, `avifenc`, `img2pdf` |
| Rasterize SVG input | `rsvg-convert`, Inkscape, or `resvg` |
| Optimize PNG | `oxipng`, `optipng`, `zopflipng`, `pngquant` |
| Optimize JPEG, WebP, GIF, SVG | `jpegoptim`, `jpegtran`, `dwebp`/`cwebp`, `webpmux`, `gifsicle`, `svgo` |
| Desktop dialogs | `kdialog` (KDE) or `zenity` (GTK) |

The `assistant` command needs `kdialog` or `zenity`. The `formats` report
probes codec support from the tools' own capability lists (ImageMagick's
coder list and FFmpeg's encoder/muxer lists) rather than treating tool
presence as proof that every listed target works, and
`egomat formats --from jpg --to avif` narrows it to one exact conversion.
A probe is not a trial encode.
`egomat doctor` checks what is present and suggests what to install for every
problem it finds.
