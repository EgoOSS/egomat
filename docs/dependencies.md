# Dependencies

[Back to documentation](README.md) · [Main README](../README.md)

Egomat requires Bash 4.2+ and common GNU/Linux command-line utilities. It does
not bundle image encoders. Install only the backends you need; `egomat formats`
shows which known commands are present. The optional `egomat-gui` app requires
Go 1.23+ to build and the [Fyne](https://fyne.io) toolkit, which is fetched by
`go build` automatically.

| Task | Optional tools |
| --- | --- |
| Read and re-encode images | ImageMagick 6 (`convert`) or 7 (`magick`) |
| Additional conversion | FFmpeg, `cwebp`, `avifenc`, `img2pdf` |
| Rasterize SVG input | `rsvg-convert`, Inkscape, or `resvg` |
| Optimize PNG | `oxipng`, `optipng`, `zopflipng`, `pngquant` |
| Optimize JPEG, WebP, GIF, SVG | `jpegoptim`, `jpegtran`, `dwebp`/`cwebp`, `webpmux`, `gifsicle`, `svgo` |
| Desktop dialogs | `kdialog` (KDE) or `zenity` (GTK) |

The `assistant` command needs `kdialog` or `zenity`. The `formats` report is a
tool inventory, not a probe of every codec and source/target combination;
`egomat formats --from jpg --to avif` narrows it to one exact conversion and
still checks tool presence and backend rules, not codecs.
`egomat doctor` checks what is present and suggests what to install for every
problem it finds.
