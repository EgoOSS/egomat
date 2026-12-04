# Usage

[Back to documentation](README.md) · [Main README](../README.md)

```sh
egomat convert -f webp -q 80 -- *.png
egomat convert -f avif -r 1920 -o "$HOME/web" -- images/*.jpg
egomat convert -f webp --recursive -- photos/
egomat convert -f webp --files-from list.txt
egomat optimize -l balanced --backup -- photo.jpg
egomat optimize -l aggressive --force -- photo.png
egomat optimize -l light -o optimized -- photo.jpg
egomat resize 1600 -- photo.jpg
egomat resize 1600 -q 85 -- photo.jpg
egomat info -- shot.png
egomat info --recursive photos/
egomat formats
egomat formats --from jpg --to avif
egomat doctor
egomat assistant
```

Use `--` before file names that begin with `-`. Run `egomat help` for the full
command synopsis and option list, `egomat help COMMAND` (for example
`egomat help convert` or `egomat help optimize`) or `egomat COMMAND --help`
(for example `egomat convert --help`) for a command's options and examples.
`egomat doctor` checks the machine itself — required utilities, readers,
backends, dialogs, file-manager actions, and install paths — and prints a
suggested next step for every problem it finds.
`egomat formats --from jpg --to avif` answers one exact conversion: whether
it is possible with the tools installed here, which backend `convert` would
attempt first, and the fallback backends it would consider in order with the
reason each one would or would not run. The report mirrors the backend order
of `convert` (ImageMagick, then a format specialist such as `cwebp` or
`avifenc`, then FFmpeg) and probes codec support from the tools' own format
lists (ImageMagick's `magick -list format`, FFmpeg's encoder, decoder, and
muxer lists) instead of trusting tool presence. The plain `egomat formats`
listing does the same in its "Probed encoding support" table, so an
installed tool that cannot encode a target shows up as a gap. A probe is not
a trial encode: run a one-file `--dry-run` first for a concrete job.

Batches of more than one file prefix each per-file message with its position
(`egomat: [3/12] photo.jpg -> photo.webp`) so long runs show where they are,
and draw a one-line progress display with the file being worked on while the
batch runs on a terminal (see [Progress](#progress) below).
The closing summary lists every written output path and the
converted/optimized/already optimal/not smaller/skipped/failed counts with
saved bytes and percentage savings (for example `2 file(s) converted, 3.8 KiB
saved (46%)` followed by an `outputs:` list), and adds the elapsed time for
runs that take a second or more. Optimization candidates that are not
smaller are reported as `already optimal` for in-place optimization or
`not smaller` for an output copy, never as `optimized`.

See also: [Optimization](optimization.md) for how the `optimize` command
decides what to keep.

## Shell completions

The installer places Bash, Zsh, and Fish completions in the standard
completion directories. They cover commands, options, format and
optimization-level values, and file arguments. To install one by hand or to
inspect the script, print it with `egomat completion SHELL`:

```sh
egomat completion bash > ~/.local/share/bash-completion/completions/egomat
egomat completion zsh > ~/.zfunc/_egomat
egomat completion fish > ~/.config/fish/completions/egomat.fish
```

For Zsh, make sure the target directory is on your `fpath` before `compinit`
runs. `egomat help completion` shows the same instructions.

## Convert

Supported targets are `png`, `jpg`/`jpeg`, `webp`, `avif`, `gif`, `bmp`,
`tiff`/`tif`, `ico`, and `pdf`.

```sh
egomat convert --format webp --quality 80 photo.jpg
egomat convert --format png --resize 1200x800 --outdir resized -- photo.jpg
egomat convert --format jpg --keep-metadata photo.png
```

Conversion never writes over the source. By default it leaves the source in
place and writes a new file: `photo.jpg` converted to WebP becomes
`photo.webp`. Converting to the same format uses a `-egomat` name.

When the output name already exists, `--on-conflict POLICY` decides what
happens: `rename` (the default) writes a unique numbered name
(`photo-1.webp`, ...), `skip` writes nothing and reports the file as
skipped, `overwrite` replaces the existing output (never the source), and
`ask` prompts for each file. `ask` is reserved for interactive sessions
(a terminal or desktop dialogs) and is refused otherwise.
`--overwrite` is shorthand for `--on-conflict overwrite`.
`--delete-source` removes the source after a successful conversion.

`--dry-run` shows the plan instead of writing: one line per input with the
source, the planned output name (including any rename or overwrite decision),
the operation, and what would be created. Nothing is written: no outputs,
backups, or temporary files. `resize` and `optimize` accept `--dry-run` as
well.

Metadata is stripped by default where the selected backend supports it.
`--keep-metadata` asks the backend to retain metadata. Backend support varies.
Removing metadata can remove ICC color profiles and change how an image appears
in color-managed applications, even when its pixel data is unchanged.
The conversion command accepts a quality value from 1 to 100 for lossy
formats; the effect and defaults depend on the encoder. ImageMagick defaults
to quality 88 for JPEG, 82 for WebP, and 60 for AVIF. A quality value for a
lossless target (PNG, GIF, BMP, TIFF, ICO) is reported as having no effect
instead of being silently ignored. Egomat tries the
available ImageMagick, format-specific, and FFmpeg backends, whose quality
controls are not equivalent. A target can be listed even when this machine
lacks a backend capable of producing it. Before a batch starts, `convert`
checks its target against the installed backends — the same codec probe as
`egomat formats` — and refuses the whole batch with exit code 4 and one
clear message when none of them can write it, instead of repeating the
failure for every input. The check applies to `--dry-run` too, so a plan is
never printed for a job that could not run; `--verbose` names each checked
backend and why it cannot write the target. If all applicable backends fail,
Egomat reports an error and leaves the source and any existing output file
unchanged. Run with `--verbose` to see which backend handled each file
(ImageMagick, a format specialist such as `cwebp`, or FFmpeg) and why every
backend that did not produce the output failed or was skipped: the failing
tool's own first error line, or the reason it was not tried (not installed,
unsupported `--resize`, and so on). Without `--verbose` the messages stay
short and non-technical.

## Inputs are identified by content

What a file is comes from its contents, not from its name. Every input is
checked against the image signatures Egomat knows before any backend sees
it, and the contents decide how the file is read: a PNG called
`photo.jpg`, or a real JPEG called `picture.dat`, gets a warning naming
both (`contents are png but the name says jpg: ... (treating it as png)`)
and is processed as what it really is. `resize` writes the resized copy
in the format the contents have, `optimize` runs the matching optimization
passes, and `info` reports that format, so a misleading name never turns
into a misleading output. When the name and the contents agree — including
alias spellings such as `.jpeg` for jpg — nothing is printed.

When the contents start with no signature Egomat recognizes, the readers
get the last word: a file they can still open is processed with the name
as a hint (ImageMagick reads many more formats than the signatures cover),
and a file nothing here can open is reported as `not a readable image`,
counted as a failure, and never handed to a backend. The check reads
signatures, not pixels: a truncated JPEG with an intact header is still
treated as a JPEG, and a decode error is reported by the backend that
hits it.

## Directory input

`convert`, `optimize`, `resize`, and `info` accept directories as inputs when
`--recursive` is given. Each directory is walked, subdirectories included,
and every image file inside is processed (for `info`, listed). Files whose
names do not look
like images (anything but PNG, JPEG, WebP, AVIF, GIF, BMP, TIFF, ICO, and
SVG) are skipped by default: they are counted and reported as skipped
inputs in the final summary, separately from failures, so a folder of
mixed content never turns into a wall of errors. A directory that holds
no image at all is reported (`no image files found`), and `info` prints a
`N file(s), SIZE total` line when more than one file is listed. Hidden
files and
directories (names starting with a dot) are ignored, and symbolic links to
directories are not followed. Without `--recursive`, a directory argument
is an error before the batch starts.

Outputs are written next to their sources by default, or flattened into
`--outdir` when one is given; the usual conflict policy then keeps
duplicate names apart (with `rename`, `photo.webp`, `photo-1.webp`, ...).
A later release will add a `--preserve-tree` option that mirrors the
source subdirectory layout.

## File lists

`convert`, `optimize`, `resize`, and `info` can read their input paths from
a file with `--files-from FILE`, one path per line, or with
`--files-from0 FILE`, one path per NUL byte. The file name `-` reads
standard input, so other tools can feed Egomat:

```sh
egomat convert -f webp --files-from list.txt
find photos/ -name '*.jpg' -print0 | egomat convert -f avif --files-from0 -
```

Paths are used exactly as listed, with no globbing or word splitting, in list
order, and blank lines are ignored. Entries are treated exactly like
command-line arguments: each may be a file, or a directory for
`--recursive`, and a missing entry is reported as a failure when its turn
comes. Several `--files-from`/`--files-from0` options may be combined with
each other and with command-line file arguments; standard input can be
listed once per run. Use `--files-from0` when file names may contain
newlines. A missing or unreadable list file stops the run before any file
is processed.

## Fail fast

`convert`, `resize`, and `optimize` keep going after a failed input by
default: every remaining file is attempted and the closing summary reports
all failures. For scripts that need to stop as soon as something goes wrong,
`--fail-fast` ends the batch after the first failed input. The command exits
non-zero, the summary reports only the files handled so far, and a line on
stderr says how many inputs were left unprocessed. Skipped inputs (non-images
found by `--recursive` or outputs skipped by `--on-conflict skip`) and no-op
results such as `already optimal` are not failures and do not stop the batch.

## Progress

While a multi-file batch runs on a terminal, a one-line progress display on
standard error shows the file being worked on (`[3/12] photo.jpg`), rewritten
in place as the batch moves on. The line is erased before every message, so
per-file messages and the closing summary are never garbled by it. The
display is hidden automatically when standard error is redirected to a file
or pipe, when `--quiet` is in effect, and for single-file runs;
`--no-progress` turns it off explicitly. `EGOMAT_PROGRESS=off` does the same
from the environment, and `EGOMAT_PROGRESS=on` forces the display on even
when standard error is not a terminal (handy with `tee`).

## Configuration

`convert`, `optimize`, and `resize` read their everyday defaults from a
configuration file, so a favourite combination stops being retyped. The file
is `~/.config/egomat/config` (or `$XDG_CONFIG_HOME/egomat/config`), one
`key = value` per line, with blank lines and whole-line `#` comments
ignored (a `#` inside a value stays part of the value):

```ini
# Egomat configuration
format = webp
quality = 82
level = balanced
output-dir = ~/web
on-conflict = rename
backup = no
keep-metadata = no
jobs = 1
progress = auto
```

| Key | Sets the default of | Values |
| --- | --- | --- |
| `format` | `convert -f` | a target format: `png`, `jpg`, `webp`, `avif`, `gif`, `bmp`, `tiff`, `ico`, `pdf` |
| `quality` | `-q` on `convert` and `resize` | a number from 1 to 100 |
| `level` | `optimize -l` | `light`, `balanced`, or `aggressive` (aliases accepted) |
| `output-dir` | `-o` on all three commands | a directory; a leading `~` is expanded to the home directory |
| `on-conflict` | `--on-conflict` | `rename`, `skip`, `overwrite`, or `ask` |
| `backup` | `optimize --backup` | `yes` or `no` (`true`/`false`, `on`/`off`, `1`/`0` also accepted) |
| `keep-metadata` | `convert --keep-metadata` | `yes` or `no` |
| `jobs` | parallel batches | a number from 1 to 64; accepted and validated, but parallel batches are not built yet |
| `progress` | `--no-progress` and `EGOMAT_PROGRESS` | `auto`, `on`, or `off` |

Precedence is fixed and predictable: an option given on the command line
wins over the selected preset, which wins over the file, which wins over
the built-in defaults. The environment keeps the precedence it already
had: an exported `EGOMAT_PROGRESS` beats the `progress` setting of either
file.

Values are read as data, never evaluated: nothing in a value is expanded or
sourced, so a value cannot execute shell code. An unknown key or an invalid
value stops the command before any file is touched (exit 2), and the message
names the file and the line number:

```text
egomat: error: configuration file /home/user/.config/egomat/config, line 3: quality must be a number between 1 and 100
```

A missing file at the default location is not an error — without one,
everything behaves as before. Use `--config FILE` (before the command, as a
global option) or the `EGOMAT_CONFIG` environment variable to read a
different file; a file named that way must exist and be readable.

### Presets

The same `key = value` format holds named presets: one file per preset in
`~/.config/egomat/presets/NAME` (or `$XDG_CONFIG_HOME/egomat/presets/NAME`),
taking the same keys as the configuration file. `convert`, `optimize`, and
`resize` apply one with `--preset NAME`. A preset sits between the
configuration file and the command line: a key it sets replaces the file's
value, a key it does not mention keeps the file's value (or the built-in
default), and every explicit flag still wins over the preset.

```console
$ cat ~/.config/egomat/presets/web
format = webp
quality = 82
$ egomat convert --preset web --dry-run -- photo.jpg
would convert: photo.jpg -> photo.webp (format webp, quality 82; ...)
```

A preset name is a plain file name — letters, digits, `.`, `_`, `-` — so it
can never reach outside the presets directory. A name that is not a plain
file name, a name with no preset file, or a preset with an invalid line
stops the command before any file is touched (exit 2), and the message
names the file and the line number. Preset files are read as data exactly
like the configuration file: nothing in them is evaluated, so a value
cannot execute anything. `--dry-run` shows what a preset does without
writing anything.

## Exit codes

Egomat's exit codes are stable; scripts may rely on them. The same list is
in `egomat help`.

| Code | Meaning |
| ---- | ------- |
| 0 | Success, including no-ops and skipped inputs. |
| 1 | Complete failure: the command failed outright, or every input failed. |
| 2 | Invalid usage: bad or missing options and arguments. |
| 3 | Partial failure: some inputs failed and others did not. |
| 4 | Missing dependency: a required tool or installation component is not installed. |
| 128 + signal | Interrupted: 129 (SIGHUP), 130 (SIGINT), 143 (SIGTERM). |

A batch that converts some files and fails on others exits 3; a batch where
nothing succeeded exits 1. Skipped inputs (non-images, `--on-conflict skip`)
are never failures, so a run that only skipped things still exits 0.
`egomat formats --from --to` uses 0 and 1 as its answer: 0 when the
conversion is possible on this machine, 1 when no installed backend can do
it, so scripts can check a pair before starting a batch. `convert` exits 4
before the batch starts when no installed backend can write the requested
target.

## Resize

Resize writes a new file in the source format, with `-resized` added to the
name by default. `--outdir`, `--suffix`, and `--on-conflict` control the
output; `--quality` sets the re-encode quality (1-100) for lossy formats
such as JPEG, WebP, and AVIF, and is reported as ineffective for lossless
ones (PNG, GIF, BMP, TIFF, ICO); `--dry-run` previews the planned output
name and geometry without
writing. Geometry examples include:

```text
1920       width of 1920 pixels, preserve aspect ratio
1920x1080  fit within these dimensions
800x800!   force these exact dimensions
1920x>     shrink only
```

ImageMagick accepts its full geometry syntax. The FFmpeg fallback translates
numeric width and height and `!`; modifiers such as `>`, `<`, `^`, and `%` may
not be honored by that backend. Resize uses the same backend order as
`convert` and the same `--verbose` backend report.

## Info

`egomat info` prints one block per file with the properties the installed
readers expose (ImageMagick first, then FFmpeg's `ffprobe`), read from the
image itself and never from the file name:

```text
photo.jpg
  format      : jpg
  pixels      : 640 480
  megapixels  : 0.31
  aspect      : 4:3
  color space : sRGB
  bit depth   : 8
  alpha       : no
  orientation : RightTop
  frames      : 1
  metadata    : exif: yes, icc: no, location: no
  size        : 13887 (13.6 KiB)
```

Animated and timed images add a `duration` line next to their `frames`
count, and `orientation` is shown only when the file states one (for
example an EXIF rotation on a phone photo). When ImageMagick is the reader,
a `metadata` line reports whether EXIF data, an embedded ICC profile, and
EXIF location (GPS) data are present. It reports presence only: tag values
are never printed, so camera details, coordinates, and other private
fields cannot leak into the listing or logs. Readers differ in what they
can see, so a property no reader exposes is left out instead of guessed
at; `--verbose` names the reader that reported each block. `info` never
modifies a file.

With more than one file the blocks become a compact table instead: one
row per readable file with its name, format, dimensions, and size, and
a total line with the total bytes:

```text
file         format  pixels     size
holiday.jpg  jpg     640x480    13887 (13.6 KiB)
scan.png     png     2480x3508  481231 (470.0 KiB)
2 file(s), 495118 (483.5 KiB) total
```

A value the readers do not report shows as `-`, and the table on
standard output is only data: a file that cannot be read gets no row,
and every error, including dimensions no reader reports, goes to
standard error. `--quiet` omits the total line.

### JSON output

`egomat info --json` prints one JSON document instead of the block or table,
for scripts and other tools (the companion window reads the same document).
The document is the only thing on standard output: every message, warning,
and error goes to standard error, so
`egomat info --json --recursive photos/ >report.json` always leaves a clean
file. The exit codes are the same as for the text listing: 1 when no input
could be read, 3 when only some could.

```json
{
  "schema": "egomat.info/1",
  "egomat_version": "1.0.0",
  "files": [
    {
      "path": "photo.jpg",
      "readable": true,
      "error": null,
      "format": "jpg",
      "bytes": 13887,
      "width": 640,
      "height": 480,
      "megapixels": 0.31,
      "aspect": "4:3",
      "color_space": "sRGB",
      "bit_depth": 8,
      "alpha": "no",
      "orientation": "RightTop",
      "frames": 1,
      "duration": null,
      "metadata": {"exif": "yes", "icc": "no", "location": "no"},
      "reader": "ImageMagick"
    }
  ],
  "summary": {
    "inputs": 1,
    "readable": 1,
    "failed": 0,
    "skipped_inputs": 0,
    "bytes": 13887
  }
}
```

There is one object per input, in input order. Unlike the text listing, an
input that cannot be read still gets its object (`"readable": false` with an
`"error"`), so every input can be matched to its result. A file skipped as a
non-image by `--recursive` is not an input at all and is only counted in
`summary.skipped_inputs`, whose other numbers are the object count, the
readable and failed counts, and the total bytes of the readable inputs.

Every object always carries the same keys, and a property no reader reports
is `null` — never guessed at, and never missing:

| Key | Type | Meaning |
| --- | ---- | ------- |
| `path` | string | The input exactly as given on the command line or in the file list. |
| `readable` | `true`/`false` | Whether this machine could read the input as an image. |
| `error` | string or null | Why the input failed: `not a readable file` or `not a readable image`. |
| `format` | string or null | The format read from the contents, never from the name. |
| `bytes` | number or null | Size of the input in bytes. |
| `width`, `height` | number or null | Pixel dimensions. |
| `megapixels` | number or null | Width x height in megapixels, rounded to two decimals. |
| `aspect` | string or null | The reduced ratio, for example `4:3`. |
| `color_space` | string or null | Color space, named by the reader. |
| `bit_depth` | number or null | Bits per channel. |
| `alpha` | `yes`/`no`/null | Whether an alpha channel is present. |
| `orientation` | string or null | The orientation the file states, only when it states one. |
| `frames` | number or null | Frame count. |
| `duration` | number or null | Duration in seconds, for animated or timed images. |
| `metadata` | object | Presence only: `exif`, `icc`, and `location`, each `yes`/`no`/null. No tag value is ever read into the document. |
| `reader` | `ImageMagick`/`ffprobe`/null | Which reader reported the properties. |

Names are JSON-escaped rather than stripped: the document shows the exact
input text, and whatever a name holds — a newline, a quote, a control
character, a byte that is not valid UTF-8 — the document stays valid UTF-8
JSON with no escape sequence left in it.

The schema version is `egomat.info/1`. Within version 1 the keys, their
types, and their units do not change; a change to any of them publishes a
new version, so a reader of version 1 never sees an unexpected key. `--quiet`
changes nothing in the document.

```sh
egomat info --json --recursive photos/ |
  jq -r '.files[] | select(.readable) | "\(.path) \(.width)x\(.height)"'
```
