# Development

[Back to documentation](README.md) · [Main README](../README.md)

## Tests

```sh
bash ./tests/smoke.sh
bash ./tests/real-images.sh                 # uses JPEGs in sample-images/
bash ./tests/real-images.sh /path/to/photos  # use another sample directory
```

The real-image test stages copies in a temporary directory, checks resized PNG
and optional AVIF conversion, and exercises all JPEG optimization levels. It
does not modify the sample files. ImageMagick is required; AVIF conversion and
JPEG optimization are skipped when their backends are unavailable.

## Repository layout

```text
bin/egomat              CLI entry point
lib/egomat-common.sh    logging, path utilities, and accounting
lib/egomat-tools.sh     backend discovery and image helpers
lib/egomat-ui.sh        dialog helpers
lib/egomat-convert.sh   conversion and resize engine
lib/egomat-optimize.sh  optimization engine
lib/egomat-menu.sh      assistant, usage, and the formats report
share/                  desktop, file-manager, and shell-completion templates
docs/                   user guides (this folder)
install.sh              installer
update.sh               checkout updater and installer
uninstall.sh            uninstaller
tests/smoke.sh          end-to-end smoke script
tests/real-images.sh    real-photo conversion and optimization checks
```

The optional Go window and tray app lives in the separate
[EgoOSS/egomat-gui repository](https://github.com/EgoOSS/egomat-gui).

Run scripts with `bash <script>` if the checkout does not carry executable
bits.
