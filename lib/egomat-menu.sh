# shellcheck shell=bash
# egomat — context-menu entry points and the interactive assistant.
# The .desktop actions in share/ all end up calling `egomat menu ...`.

usage() {
  cat <<EOF
$EGOMAT_NAME $EGOMAT_VERSION — convert and optimise images from the command
line or from your file manager's right-click menu.

Usage:
  $EGOMAT_NAME convert [options] FILE...
  $EGOMAT_NAME optimize [options] FILE...
  $EGOMAT_NAME resize GEOMETRY [options] FILE...
  $EGOMAT_NAME info FILE...
  $EGOMAT_NAME formats [--from FMT --to FMT]
  $EGOMAT_NAME doctor
  $EGOMAT_NAME assistant [FILE...]
  $EGOMAT_NAME menu ACTION [PARAM] FILE...
  $EGOMAT_NAME install [options]
  $EGOMAT_NAME uninstall [options]
  $EGOMAT_NAME completion SHELL
  $EGOMAT_NAME version | help [COMMAND]

Every command accepts -h/--help, and "help COMMAND" shows the same text:
  $EGOMAT_NAME help convert
  $EGOMAT_NAME convert --help
Run "$EGOMAT_NAME help COMMAND" for the options and examples of a command.

Convert options:
  -f, --format FMT     target format: $EGOMAT_TARGETS
  -q, --quality N      quality 1-100 for lossy formats
                       (defaults: jpg 88, webp 82, avif 60)
  -r, --resize GEOM    resize; e.g. 1920, 1920x1080, 800x800!
                       (full ImageMagick geometry syntax)
  -o, --outdir DIR     write results into DIR (default: next to the source)
  -s, --suffix SUFFIX  add SUFFIX to the new file name
      --on-conflict P  what to do when the output file exists: rename
                       (default; unique numbered name), skip, overwrite,
                       or ask (interactive sessions only)
      --overwrite      shorthand for --on-conflict overwrite
      --keep-metadata  do not strip EXIF/ICC data
      --delete-source  remove the source after a successful conversion
      --recursive      accept directories; process the image files inside
      --files-from F   read input paths from F, one per line ("-" reads
                       standard input)
      --files-from0 F  like --files-from, but NUL-delimited (for names
                       containing newlines)
      --dry-run        show the plan and write nothing
      --fail-fast      stop the batch after the first failed file
      --no-progress    do not draw the one-line progress display

Optimize options:
  -l, --level LEVEL    light | balanced | aggressive  (default: balanced)
  -o, --outdir DIR     write optimised copies into DIR instead of in place
  -s, --suffix SUFFIX  write to a new name instead of in place
      --on-conflict P  what to do when the output copy exists: rename
                       (default), skip, overwrite, or ask
      --backup         keep a copy of the original as FILE.egomat-orig
      --force          replace the file even when nothing got smaller
      --recursive      accept directories; process the image files inside
      --files-from F   read input paths from F, one per line ("-" reads
                       standard input)
      --files-from0 F  like --files-from, but NUL-delimited (for names
                       containing newlines)
      --dry-run        show the plan and write nothing
      --fail-fast      stop the batch after the first failed file
      --no-progress    do not draw the one-line progress display

Resize options:
  -q, --quality N      quality 1-100 for lossy re-encode (jpg, webp, avif)
  -o, --outdir DIR     write into DIR
  -s, --suffix SUFFIX  file-name suffix (default: -resized)
      --on-conflict P  what to do when the output file exists: rename
                       (default), skip, overwrite, or ask
      --overwrite      shorthand for --on-conflict overwrite
      --recursive      accept directories; process the image files inside
      --files-from F   read input paths from F, one per line ("-" reads
                       standard input)
      --files-from0 F  like --files-from, but NUL-delimited (for names
                       containing newlines)
      --dry-run        show the plan and write nothing
      --fail-fast      stop the batch after the first failed file
      --no-progress    do not draw the one-line progress display

Info options:
      --recursive      accept directories; list the image files inside
      --files-from F   read input paths from F, one per line ("-" reads
                       standard input)
      --files-from0 F  like --files-from, but NUL-delimited (for names
                       containing newlines)
      --quiet           print only errors
      --verbose         print backend decisions and errors

Menu actions (used by the desktop entries):
  convert FORMAT | optimize LEVEL | resize GEOMETRY | info
  The words "custom" (FORMAT), "ask" (LEVEL) and "ask" (GEOMETRY) open a
  prompt instead.

Global options (before the command):
  --quiet   --verbose   --no-ui   --ui   --ui=none|auto|dialog --config FILE
  (--quiet/--verbose also work after convert, optimize, resize, and info.)

Configuration:
  A configuration file can hold the everyday defaults of convert,
  optimize, and resize so they stop being retyped. It is read from
  ~/.config/egomat/config (or under XDG_CONFIG_HOME when that variable
  is set), or from the file given with --config or EGOMAT_CONFIG, one
  "key = value" per line:

    format = webp        target format of convert
    quality = 82         quality for lossy convert/resize output
    level = balanced     optimization level of optimize
    output-dir = ~/web   directory for new outputs (like --outdir)
    on-conflict = rename rename | skip | overwrite | ask
    backup = no          optimize keeps a FILE.egomat-orig copy
    keep-metadata = no   convert keeps EXIF/ICC data
    jobs = 1             parallel workers; accepted and validated,
                         but parallel batches are not built yet
    progress = auto      auto | on | off

  Blank lines and whole-line # comments are ignored. An unknown key or
  invalid value stops the command before any file is touched, with the
  file name and line number in the message. Values are read as data,
  never evaluated, and a leading ~ in output-dir is expanded to the
  home directory.

  The same format holds named presets: one file per preset in
  ~/.config/egomat/presets/NAME (or under XDG_CONFIG_HOME), applied
  with --preset NAME on convert, optimize, or resize. Precedence is
  fixed: command-line flags override the selected preset, which
  overrides the configuration file, which overrides the built-in
  defaults. The EGOMAT_PROGRESS environment variable overrides the
  progress setting of either file.

Batches of more than one file prefix each per-file message with its
position, "[3/12]", and draw a one-line progress display with the file
being worked on while the batch runs on a terminal. The progress line
is hidden when output is redirected or --quiet is given, and
--no-progress turns it off. The closing summary lists every written
output path, the converted/optimized/already optimal/not smaller/
skipped/failed counts with saved bytes and percentage savings, and
the elapsed time for runs that take a second or more.

Exit status (stable; scripts may rely on it):
  0    success, including no-ops and skipped inputs
  1    complete failure: the command failed, or every input failed
  2    invalid usage: bad or missing options and arguments
  3    partial failure: some inputs failed and others did not
  4    missing dependency: a required tool is not installed
  128+SIG  interrupted: 129 (SIGHUP), 130 (SIGINT), 143 (SIGTERM)

Examples:
  $EGOMAT_NAME convert -f webp -q 80 -- *.png
  $EGOMAT_NAME convert -f avif -r 1920 -o "\$HOME/web" -- images/*.jpg
  $EGOMAT_NAME convert -f png --on-conflict skip -- *.jpg
  $EGOMAT_NAME convert -f webp --recursive -- photos/
  $EGOMAT_NAME convert -f webp --files-from list.txt
  $EGOMAT_NAME convert -f webp --files-from0 list0.txt
  $EGOMAT_NAME optimize -l balanced --backup -- photo.jpg
  $EGOMAT_NAME resize 1600 -- photo.jpg
  $EGOMAT_NAME resize 1600 -q 85 -- photo.jpg
  $EGOMAT_NAME info -- shot.png
  $EGOMAT_NAME info --recursive photos/
  $EGOMAT_NAME doctor

Conversion needs ImageMagick, ffmpeg, cwebp/avifenc or img2pdf.
Optimization needs any of oxipng, optipng, pngquant, jpegoptim, gifsicle,
svgo, cwebp/webpmux or ImageMagick. Run "$EGOMAT_NAME formats" to see what
this machine has, or "$EGOMAT_NAME doctor" to check the machine and get a
suggested fix for each problem.
EOF
}

usage_convert() {
  cat <<EOF
$EGOMAT_NAME convert — convert images to a different format.

Usage:
  $EGOMAT_NAME convert -f FORMAT [options] FILE...
  $EGOMAT_NAME convert [options] -- FILE...

Options:
      --preset NAME    apply the named preset's defaults
                       (~/.config/egomat/presets/NAME); an explicit
                       flag always wins over the preset
  -f, --format FMT     target format, required: $EGOMAT_TARGETS
                       ("jpeg", "jpe", and "jfif" mean jpg,
                       "tif" means tiff; a leading dot
                       such as ".webp" is accepted)
  -q, --quality N      quality 1-100 for lossy formats
                       (ImageMagick defaults: jpg 88, webp 82, avif 60,
                       pdf 90; other backends use their own scale)
  -r, --resize GEOM    resize while converting; e.g. 1920, 1920x1080,
      --size GEOM      800x800!, 1920x>, x1080 (ImageMagick geometry;
                       --size is accepted as an alias for --resize)
  -o, --outdir DIR     write results into DIR (default: next to the
      --output-dir DIR source); the directory is created if needed
  -s, --suffix SUFFIX  add SUFFIX to the new file name
      --on-conflict P  what to do when the output file already exists:
                       rename (default) writes a unique numbered name
                       (photo-1.webp, ...), skip writes nothing and
                       reports the file as skipped, overwrite replaces
                       the existing output (never the source), and ask
                       prompts for each file (interactive sessions
                       only: a terminal or desktop dialogs)
      --overwrite      shorthand for --on-conflict overwrite
      --keep-metadata  do not strip EXIF/ICC data where the backend
                       supports keeping it
      --delete-source  remove the source after a successful conversion
      --recursive      accept directories as inputs: each directory is
                       walked and every image file inside is converted;
                       files that do not look like images are skipped and
                       counted as skipped inputs, separately from
                       failures (hidden files and directories are
                       ignored; symlinks to directories are not followed)
      --files-from FILE read input paths from FILE, one per line; the
                       file name "-" reads standard input. Paths are
                       used exactly as listed (no globbing), in list
                       order; blank lines are ignored. Several lists
                       may be given and mix with command-line files;
                       standard input can be listed once
      --files-from0 FILE like --files-from, but paths are separated by
                       NUL bytes, so file names containing newlines
                       survive intact
      --dry-run        print the planned input, output, operation, and
                       conflict decision for each file and write nothing
      --fail-fast      stop the batch after the first failed file;
                       by default every input is attempted, even after a
                       failure, and all failures are reported at the end
      --no-progress    do not draw the one-line progress display
      --quiet          print only errors
      --verbose        print backend decisions and errors (the backend
                       used for each file, and why the others failed or
                       were skipped)
  -h, --help           show this help and exit

Behaviour:
  The defaults of -f, -q, -o, -s, and --on-conflict can be stored in the
  configuration file or in a named preset applied with --preset (see
  Configuration in "egomat help" or docs/usage.md); an explicit flag
  always wins over the preset and the file, and the preset wins over
  the file.
  Conversion never writes over the source. Converting photo.jpg to WebP
  writes photo.webp next to it; converting to the same format writes
  photo-egomat.<fmt>. Existing outputs are handled by --on-conflict:
  unique rename by default, or skip, overwrite, or ask. Metadata is
  stripped by default where the backend supports it. A quality request
  for a lossless target (png, gif, bmp, tiff, ico) is warned about, not
  applied. With several input files, each per-file message is prefixed
  "[i/N]". While the batch runs on a terminal, a one-line progress
  display on standard error shows the file being worked on; it is
  hidden when output is redirected or --quiet is given, and
  --no-progress turns it off. The closing summary lists every written
  output path, the
  converted/skipped/failed counts with saved bytes and percentage
  savings, and the elapsed time. A failure does not stop
  the batch by default: the remaining inputs are attempted and all
  failures appear in the summary. --fail-fast stops after the first
  failure and reports how many inputs were left unprocessed; skipped
  inputs are not failures.
  Every input is identified by its contents before its name is trusted:
  when the two disagree, a warning names both and the contents decide
  how the file is read. An input that nothing here can open is reported
  as not a readable image, counted as a failure, and not handed to any
  backend.
  With --recursive,
  a directory argument is an error without the flag; with it, nested
  images are converted and skipped non-images are reported in the final
  summary as skipped inputs, never as failures. Without --verbose the
  messages stay short and non-technical; --verbose adds the backend that
  handled each file and the reason behind every backend that failed or was
  skipped. Use "--" before
  file names that begin with a dash.
  Before the first file is touched, the requested target is checked
  against the backends installed here (the same codec probe as
  "formats"); when none of them can write it, the batch is refused
  before it starts with exit code 4 (missing dependency) and one
  message, instead of the same failure repeated for every input. The
  check applies to --dry-run as well, so no plan is printed for a job
  that could not run, and under --verbose each checked backend is named
  with the reason it cannot write the target.

Examples:
  $EGOMAT_NAME convert -f webp photo.jpg
  $EGOMAT_NAME convert -f webp -q 80 -- *.png
  $EGOMAT_NAME convert -f avif -r 1920 -o "\$HOME/web" -- images/*.jpg
  $EGOMAT_NAME convert --format png --resize 1200x800 --outdir resized -- photo.jpg
  $EGOMAT_NAME convert -f jpg --keep-metadata photo.png
  $EGOMAT_NAME convert -f webp --on-conflict overwrite photo.jpg
  $EGOMAT_NAME convert -f webp --on-conflict skip -- *.jpg
  $EGOMAT_NAME convert -f webp --delete-source photo.jpg
  $EGOMAT_NAME convert --dry-run -f webp photo.jpg
  $EGOMAT_NAME convert -f webp --fail-fast --files-from list.txt
  $EGOMAT_NAME convert -f webp --no-progress --recursive -- photos/
  $EGOMAT_NAME convert -f webp --recursive -o web -- photos/
  $EGOMAT_NAME convert -f webp --files-from list.txt
  printf '%s\n' photo.jpg | $EGOMAT_NAME convert -f png --files-from -
  $EGOMAT_NAME convert -f webp --files-from0 list0.txt
  $EGOMAT_NAME help convert
EOF
}

usage_optimize() {
  cat <<EOF
$EGOMAT_NAME optimize — shrink images in place or into new files.

Usage:
  $EGOMAT_NAME optimize [options] FILE...
  $EGOMAT_NAME optimize [options] -- FILE...

Options:
      --preset NAME    apply the named preset's defaults
                       (~/.config/egomat/presets/NAME); an explicit
                       flag always wins over the preset
  -l, --level LEVEL    light | balanced | aggressive (default: balanced)
                       (aliases: lossless/fast, normal/mid,
                       max/heavy; light is lossless, balanced makes a
                       small quality trade, aggressive saves the most)
  -o, --outdir DIR     write optimised copies into DIR instead of in
      --output-dir DIR place
  -s, --suffix SUFFIX  write to a new name instead of in place
      --on-conflict P  what to do when the output copy exists: rename
                       (default; unique numbered name), skip, overwrite,
                       or ask (interactive sessions only)
      --backup         keep a copy of the original as FILE.egomat-orig
                       before writing;
                       if the backup fails, nothing is replaced
      --force          replace even when the candidate is not smaller
                       (the candidate must still be a readable image)
      --recursive      accept directories as inputs: each directory is
                       walked and every image file inside is optimized;
                       files that do not look like images are skipped and
                       counted as skipped inputs, separately from
                       failures (hidden files and directories are
                       ignored; symlinks to directories are not followed)
      --files-from FILE read input paths from FILE, one per line; "-"
                       reads standard input. Blank lines are ignored and
                       several lists may be given; standard input can be
                       listed once
      --files-from0 FILE like --files-from, but NUL-separated
      --dry-run        print the planned input, output, and replacement
                       decision for each file and write nothing
      --fail-fast      stop the batch after the first failed file;
                       by default every input is attempted, even after a
                       failure, and all failures are reported at the end
      --no-progress    do not draw the one-line progress display
      --quiet          print only errors
      --verbose        print backend decisions and errors
  -h, --help           show this help and exit

Behaviour:
  The defaults of -l, -o, -s, --on-conflict, and --backup can be stored in
  the configuration file or in a named preset applied with --preset (see
  Configuration in "egomat help" or docs/usage.md); an explicit flag
  always wins over the preset and the file, and the preset wins over
  the file.
  Each file is optimised on a temporary copy first. The source (or the
  requested output copy) is written only when the candidate is nonempty,
  still readable as an image, and smaller than the input. Without
  --force, an empty, unreadable, equal, or larger candidate is discarded
  and the source stays unchanged; with --outdir/--suffix no output file
  is written in that case. A discarded candidate counts as
  "already optimal" for in-place optimization or "not smaller" for
  an output copy, never as optimized. With several input files, each
  per-file message is prefixed "[i/N]". While the batch runs on a
  terminal, a one-line progress display on standard error shows the
  file being worked on; it is hidden when output is redirected or
  --quiet is given, and --no-progress turns it off. The closing summary lists
  every written output path, the optimized/already optimal/not
  smaller/skipped/failed counts with saved bytes and percentage
  savings, and the elapsed time.
  A failure does not stop the batch by default; --fail-fast stops after
  the first failure and reports how many inputs were left unprocessed.
  Every input is identified by its contents before its name is trusted:
  when the two disagree, a warning names both and the optimization pass
  follows the contents. An input that nothing here can open is reported
  as not a readable image, counted as a failure, and not attempted.
  With --recursive, a directory argument is an
  error without the flag; with it, nested images are optimized and
  skipped non-images are reported as skipped inputs, never as failures.
  See "$EGOMAT_NAME help optimize" and the README for what each level
  does per format. Use "--" before file
  names that begin with a dash.

Examples:
  $EGOMAT_NAME optimize photo.jpg
  $EGOMAT_NAME optimize -l balanced --backup -- photo.jpg
  $EGOMAT_NAME optimize -l aggressive --force -- photo.png
  $EGOMAT_NAME optimize -l light -o optimized -- photo.jpg
  $EGOMAT_NAME optimize -l light --backup photo.png photo2.jpg
  $EGOMAT_NAME optimize --dry-run --backup photo.jpg
  $EGOMAT_NAME optimize --fail-fast --files-from list.txt
  $EGOMAT_NAME optimize --no-progress --recursive -- photos/
  $EGOMAT_NAME optimize -l light --recursive -o optimized -- photos/
  $EGOMAT_NAME optimize --files-from list.txt
  $EGOMAT_NAME help optimize
EOF
}

usage_resize() {
  cat <<EOF
$EGOMAT_NAME resize — write a resized copy in the source format.

Usage:
  $EGOMAT_NAME resize GEOMETRY [options] FILE...
  $EGOMAT_NAME resize GEOMETRY -- FILE...

GEOMETRY is ImageMagick size syntax, for example:
  1920       width of 1920 pixels, preserve aspect ratio
  1920x1080  fit within these dimensions
  800x800!   force these exact dimensions
  1920x>     shrink only
  x1080      height of 1080 pixels, preserve aspect ratio

Options:
      --preset NAME    apply the named preset's defaults
                       (~/.config/egomat/presets/NAME); an explicit
                       flag always wins over the preset
  -q, --quality N      quality 1-100 when the copy is re-encoded with a
                       lossy codec (jpg, webp, avif); default: the
                       backend's own (jpg 88, webp 82, avif 60). A
                       quality request for png, gif, bmp, tiff, or ico
                       files is warned about, not applied
  -o, --outdir DIR     write into DIR (default: next to the source)
      --output-dir DIR
  -s, --suffix SUFFIX  file-name suffix (default: -resized)
      --on-conflict P  what to do when the output file already exists:
                       rename (default) writes a unique numbered name,
                       skip writes nothing and reports the file as
                       skipped, overwrite replaces the existing output
                       (never the source), and ask prompts for each file
                       (interactive sessions only)
      --overwrite      shorthand for --on-conflict overwrite
      --recursive      accept directories as inputs: each directory is
                       walked and every image file inside is resized;
                       files that do not look like images are skipped and
                       counted as skipped inputs, separately from
                       failures (hidden files and directories are
                       ignored; symlinks to directories are not followed)
      --files-from FILE read input paths from FILE, one per line; "-"
                       reads standard input. Blank lines are ignored and
                       several lists may be given; standard input can be
                       listed once
      --files-from0 FILE like --files-from, but NUL-separated
      --dry-run        print the planned input, output, and conflict
                       decision for each file and write nothing
      --fail-fast      stop the batch after the first failed file;
                       by default every input is attempted, even after a
                       failure, and all failures are reported at the end
      --no-progress    do not draw the one-line progress display
      --quiet          print only errors
      --verbose        print backend decisions and errors (the backend
                       used for each file, and why the others failed or
                       were skipped)
  -h, --help           show this help and exit

Behaviour:
  The defaults of -q, -o, -s, and --on-conflict can be stored in the
  configuration file or in a named preset applied with --preset (see
  Configuration in "egomat help" or docs/usage.md); an explicit flag
  always wins over the preset and the file, and the preset wins over
  the file.
  Resize writes a new file, e.g. photo.jpg resized to 1600 becomes
  photo-resized.jpg next to the source. The format written is the one
  the contents have, not the one the name claims: a PNG called photo.jpg
  becomes photo-resized.png, with a warning naming both when they
  disagree, and an input that nothing here can open is reported as not
  a readable image and counted as a failure. Use --suffix to change the name
  and --outdir to change the folder. Resizing re-encodes the image, so
  a lossy source (jpg, webp, avif) can lose a little more quality;
  --quality keeps that under control. With several input files, each
  per-file message is prefixed "[i/N]". While the batch runs on a
  terminal, a one-line progress display on standard error shows the
  file being worked on; it is hidden when output is redirected or
  --quiet is given, and --no-progress turns it off. The closing summary lists
  every written output path, the converted/skipped/failed counts with
  saved bytes and percentage savings, and the elapsed time.
  A failure does not stop the batch by default; --fail-fast stops
  after the first failure and reports how many inputs were left
  unprocessed. With --recursive, a directory
  argument is an error without the flag; with it, nested images are
  resized and skipped non-images are reported as skipped inputs, never
  as failures. The FFmpeg fallback translates
  numeric width/height and "!"; modifiers such as ">", "<", "^", and "%"
  may not be honoured by that backend. Use "--" before file names that
  begin with a dash.

Examples:
  $EGOMAT_NAME resize 1600 -- photo.jpg
  $EGOMAT_NAME resize 1600 -q 85 -- photo.jpg
  $EGOMAT_NAME resize 1920x1080 -- photo.jpg
  $EGOMAT_NAME resize 800x800! -- photo.png
  $EGOMAT_NAME resize 1920x\> -- photo.jpg
  $EGOMAT_NAME resize 200 -o thumbs -- photo.png
  $EGOMAT_NAME resize 200 --suffix -small -- photo.png
  $EGOMAT_NAME resize --dry-run 1600 -- photo.jpg
  $EGOMAT_NAME resize 200 --fail-fast --files-from list.txt
  $EGOMAT_NAME resize 200 --no-progress --recursive -- photos/
  $EGOMAT_NAME resize 200 --recursive -o thumbs -- photos/
  $EGOMAT_NAME resize 200 --files-from list.txt
  $EGOMAT_NAME help resize
EOF
}

usage_info() {
  cat <<EOF
$EGOMAT_NAME info — show image properties: format, dimensions, color,
metadata presence, and size.

Usage:
  $EGOMAT_NAME info [options] FILE...
  $EGOMAT_NAME info [options] -- FILE...

Options:
      --recursive      accept directories as inputs: each directory is
                       walked and every image file inside is listed;
                       files that do not look like images are skipped and
                       counted as skipped inputs (hidden files and
                       directories are ignored; symlinks to directories
                       are not followed). Without the flag, a directory
                       argument is an error, as for the other commands
      --files-from FILE read input paths from FILE, one per line; "-"
                       reads standard input. Blank lines are ignored and
                       several lists may be given; standard input can be
                       listed once
      --files-from0 FILE like --files-from, but NUL-separated
      --json            print one JSON document for scripts instead of
                       the text block or table (see below)
      --quiet           print only errors (no total line)
      --verbose         print backend decisions and errors
  -h, --help           show this help and exit

Behaviour:
  Prints one block per file with the properties the installed readers
  expose: the format read from the contents, pixel dimensions,
  megapixels, aspect ratio, color space, bit depth, alpha channel,
  orientation, frame count, duration for animated or timed images, and
  the byte size. When ImageMagick reads the file, a "metadata" line
  shows yes/no markers for EXIF data, an embedded ICC profile, and EXIF
  location data. Only presence is reported: EXIF, ICC, and GPS tag
  values are never printed, so nothing private leaks into a listing or
  log. A property no reader can see is left out instead of guessed at;
  orientation is shown only when the file states one, and the format
  shown is read from the contents; a name that disagrees gets a warning
  naming both. With more than one file the blocks become a compact
  table instead: a header line, one row per readable file with name,
  format, pixels (WIDTHxHEIGHT), and size, and a "N file(s), SIZE
  total" line at the end. A value the readers do not report shows as
  "-", and the table on standard output is only data: a file that
  cannot be read gets no row, and every error, including dimensions no
  reader reports, goes to standard error. --quiet omits the total
  line. A file that nothing here can open is reported as not a
  readable image and counted as a failure. info never modifies a file.
  As for the other commands, exit status 1 means no input could be read
  and 3 means only some could. Use "--" before file names that begin
  with a dash. Global --quiet/--verbose go before the command, e.g.
  "$EGOMAT_NAME --verbose info photo.png".

  With --json, standard output is a single JSON document and nothing
  else: the schema version, one object per input in input order, and a
  summary with the input, readable, failed, and skipped-input counts
  and the total bytes. Every message, warning, and error still goes to
  standard error. Each object always carries the same keys: path (the
  input exactly as given), readable (true or false), error (null, or
  the reason when readable is false), format, bytes, width, height,
  megapixels, aspect, color_space, bit_depth, alpha, orientation,
  frames, duration (seconds), metadata ({exif, icc, location}, each
  "yes", "no", or null), and reader. A property no reader reports is
  null, never guessed at and never missing. Unlike the text table, an
  input that cannot be read still gets its object, so every input can
  be matched to its result. Names are JSON-escaped rather than
  stripped: the document shows the exact input text and, whatever the
  name holds, stays valid UTF-8 JSON with no control character in it.
  The schema version is "egomat.info/1"; within version 1 the keys,
  types, and units do not change, and any change to them publishes a
  new version. The full schema is documented in docs/usage.md. --json
  output is unaffected by --quiet.

Examples:
  $EGOMAT_NAME info photo.png
  $EGOMAT_NAME info -- shot.png
  $EGOMAT_NAME info *.jpg
  $EGOMAT_NAME info --recursive photos/
  $EGOMAT_NAME info --quiet --recursive photos/
  $EGOMAT_NAME info --json photo.png
  $EGOMAT_NAME info --json --recursive photos/ >report.json
  $EGOMAT_NAME info -- -odd-image.png
  $EGOMAT_NAME info --files-from list.txt
  $EGOMAT_NAME help info
EOF
}

usage_formats() {
  cat <<EOF
$EGOMAT_NAME formats — list installed image tools and target formats,
or check one exact conversion.

Usage:
  $EGOMAT_NAME formats
  $EGOMAT_NAME formats --from FORMAT --to FORMAT

Options:
  --from FORMAT        source format of the conversion to check
  --to FORMAT          target format of the conversion to check
  -h, --help           show this help and exit

Behaviour:
  With no options, lists the target formats ($EGOMAT_TARGETS) and which
  known conversion, optimisation, and dialog tools are present on this
  machine. The "Probed encoding support" table goes further than tool
  presence: it reads ImageMagick's own coder list ("magick -list format")
  and FFmpeg's encoder and muxer lists, so an installed tool that cannot
  encode a target is reported as a gap for that target. The single-format
  specialists (cwebp, avifenc, img2pdf) are their own codec, so their
  presence is their probe. A probe is not a trial encode: run "convert"
  with --dry-run first for a concrete job.

  With --from and --to, answers one exact conversion instead: whether it
  is possible with the tools installed here, which backend "convert"
  would attempt first, and the fallback backends it would consider in
  order, with the reason each one would or would not run. The report
  mirrors the backend order of "convert" (ImageMagick, then a format
  specialist such as cwebp or avifenc, then FFmpeg) and probes codec
  support from the tools' own format lists rather than trusting tool
  presence. The two options belong together;
  --to must be one of the target formats. The exit status is 0 when at
  least one backend could handle the conversion and 1 when none can, so
  scripts can check a pair before starting a batch. convert runs the same
  probe for its target before every batch and refuses up front when no
  backend can write it.

Examples:
  $EGOMAT_NAME formats
  $EGOMAT_NAME formats --from jpg --to avif
  $EGOMAT_NAME formats --from=png --to=webp
  $EGOMAT_NAME formats | grep -E "magick|ffmpeg"
  $EGOMAT_NAME help formats
EOF
}

usage_doctor() {
  cat <<EOF
$EGOMAT_NAME doctor — check this machine and suggest fixes.

Usage:
  $EGOMAT_NAME doctor

Options:
  -h, --help           show this help and exit

Behaviour:
  Checks everything Egomat needs: Bash and the core utilities, image
  readers, conversion and optimisation backends, the desktop dialog
  tools, the file-manager actions and shell completions, and the install
  paths of the running copy. Every problem is printed with a "next:"
  line suggesting what to do about it. This is a presence check, not a
  codec probe: an installed tool does not guarantee that every format
  works ("formats --from --to" probes codecs). The report goes to standard
  output. The exit status is 0 when everything required is present
  (optional pieces may be missing; they are suggestions) and 4 when a
  required component is missing, so scripts can use doctor as a health
  check. An unexpected argument exits 2.

Examples:
  $EGOMAT_NAME doctor
  $EGOMAT_NAME doctor | less
  $EGOMAT_NAME help doctor
EOF
}

usage_assistant() {
  cat <<EOF
$EGOMAT_NAME assistant — interactive wizard for file-manager use.

Usage:
  $EGOMAT_NAME assistant [FILE...]
  $EGOMAT_NAME assistant -- FILE...

Options:
  -h, --help           show this help and exit

Behaviour:
  Opens a dialog (kdialog or zenity, whichever is installed) offering
  convert, resize, optimize, and info actions for the given files, or
  a file picker when no files are given. It runs the same commands as
  the command line. "gui" is an alias for "assistant".

Examples:
  $EGOMAT_NAME assistant
  $EGOMAT_NAME assistant -- photo.jpg photo.png
  $EGOMAT_NAME assistant photo.jpg
  $EGOMAT_NAME help assistant
EOF
}

usage_menu() {
  cat <<EOF
$EGOMAT_NAME menu — entry point used by the desktop actions.

Usage:
  $EGOMAT_NAME menu ACTION [PARAM] FILE...

ACTION is one of:
  convert FORMAT | optimize LEVEL | resize GEOMETRY | info

For convert, FORMAT may be "custom" to be prompted for. For optimize,
LEVEL may be "ask" to be prompted for. For resize, GEOMETRY may be
"ask" to be prompted for. Prompts need kdialog or zenity. This command
is what the .desktop entries invoke; most people use convert, optimize,
resize, and info directly.

Options:
  -h, --help           show this help and exit

Examples:
  $EGOMAT_NAME menu convert webp photo.jpg
  $EGOMAT_NAME menu optimize light photo.jpg
  $EGOMAT_NAME menu resize 1920 photo.jpg
  $EGOMAT_NAME menu info photo.jpg
  $EGOMAT_NAME help menu
EOF
}

usage_install() {
  cat <<EOF
$EGOMAT_NAME install — install the command and desktop actions.

Usage:
  $EGOMAT_NAME install [options]

Options (passed to install.sh):
      --user           install for the current user (default):
                       ~/.local/bin/egomat, ~/.local/lib/egomat, and
                       the XDG data directory
      --system         install into /usr/local (needs write access)
      --prefix DIR     install under DIR (DIR/bin, DIR/lib, DIR/share)
      --no-kde         skip the KDE/Dolphin service menu
      --no-freedesktop skip the Nautilus, Nemo, Thunar, and Caja actions
      --no-app         skip the application-menu entry and the icon
      --no-completions skip the Bash, Zsh, and Fish completions
      --gui            also build and install egomat-gui (needs Go 1.23+ and ../egomat-gui)
      --no-gui         do not build egomat-gui (default)
  -n, --dry-run        print what would be done, change nothing
  -h, --help           show this help and exit

Examples:
  $EGOMAT_NAME install
  sudo $EGOMAT_NAME install --system
  $EGOMAT_NAME install --prefix "\$HOME/opt/egomat"
  $EGOMAT_NAME install --no-kde --no-freedesktop --no-app
  $EGOMAT_NAME install --gui
  $EGOMAT_NAME install --dry-run
  $EGOMAT_NAME help install
EOF
}

usage_uninstall() {
  cat <<EOF
$EGOMAT_NAME uninstall — remove an install recorded by install.sh.

Usage:
  $EGOMAT_NAME uninstall [options]

Options (passed to uninstall.sh):
      --user           remove the current user's installation (default)
      --system         remove the /usr/local installation
      --prefix DIR     remove the installation under DIR
  -n, --dry-run        print what would be removed, change nothing
  -h, --help           show this help and exit

Behaviour:
  Removes only files and directories recorded in the install manifest;
  unrelated files (for example other Nautilus/Caja Egomat scripts) are
  preserved. Use the same --user/--system/--prefix as the install.

Examples:
  $EGOMAT_NAME uninstall
  sudo $EGOMAT_NAME uninstall --system
  $EGOMAT_NAME uninstall --prefix "\$HOME/opt/egomat"
  $EGOMAT_NAME uninstall --dry-run
  $EGOMAT_NAME help uninstall
EOF
}

usage_version() {
  cat <<EOF
$EGOMAT_NAME version — print the Egomat version.

Usage:
  $EGOMAT_NAME version
  $EGOMAT_NAME --version
  $EGOMAT_NAME -V

Options:
  -h, --help           show this help and exit

Examples:
  $EGOMAT_NAME version
  $EGOMAT_NAME --version
  $EGOMAT_NAME help version
EOF
}

usage_completion() {
  cat <<EOF
$EGOMAT_NAME completion — print shell completion for Bash, Zsh, or Fish.

Usage:
  $EGOMAT_NAME completion SHELL

SHELL is one of:
  bash  zsh  fish

Options:
  -h, --help           show this help and exit

Behaviour:
  Prints a completion script on standard output. The script completes
  commands, options, format and optimization-level values, and file
  arguments. install.sh installs these automatically; use this command
  when installing by hand or to inspect the script.

Examples:
  $EGOMAT_NAME completion bash
  $EGOMAT_NAME completion bash > ~/.local/share/bash-completion/completions/egomat
  $EGOMAT_NAME completion zsh > ~/.zfunc/_egomat
  $EGOMAT_NAME completion fish > ~/.config/fish/completions/egomat.fish
  $EGOMAT_NAME help completion
EOF
}

usage_help() {
  cat <<EOF
$EGOMAT_NAME help — show help for Egomat or for one command.

Usage:
  $EGOMAT_NAME help [COMMAND]
  $EGOMAT_NAME COMMAND --help
  $EGOMAT_NAME COMMAND -h

COMMAND is one of:
  convert  optimize  resize  info  formats  doctor  assistant  menu
  install  uninstall  completion  version  help

With no COMMAND, the general help is shown. With a COMMAND, that
command's options and examples are shown. Both forms exit 0; an
unknown COMMAND exits non-zero.

Examples:
  $EGOMAT_NAME help
  $EGOMAT_NAME help convert
  $EGOMAT_NAME help optimize
  $EGOMAT_NAME convert --help
  $EGOMAT_NAME help help
EOF
}

# Print the help text for one command (aliases resolved to canonical names).
show_usage_for() {
  case ${1-} in
    convert) usage_convert ;;
    optimize) usage_optimize ;;
    resize) usage_resize ;;
    info) usage_info ;;
    formats|format) usage_formats ;;
    doctor) usage_doctor ;;
    assistant|gui) usage_assistant ;;
    menu) usage_menu ;;
    install) usage_install ;;
    uninstall) usage_uninstall ;;
    completion) usage_completion ;;
    version|-V|--version) usage_version ;;
    help|-h|--help) usage_help ;;
    '') usage ;;
    *)
      log_error "unknown help topic: $1"
      printf "Try '%s help'.\n" "$EGOMAT_NAME" >&2
      return 2
      ;;
  esac
}

cmd_help() {
  show_usage_for "${1-}"
}

# ---------------------------------------------------------------------------
# completion — print the completion script for one shell
# ---------------------------------------------------------------------------
cmd_completion() {
  local shell=${1-} script
  if args_have_help_flag "$@"; then
    usage_completion
    return 0
  fi
  case $shell in
    bash) script=$EGOMAT_ROOT/share/completions/egomat.bash ;;
    zsh)  script=$EGOMAT_ROOT/share/completions/egomat.zsh ;;
    fish) script=$EGOMAT_ROOT/share/completions/egomat.fish ;;
    '')
      log_error "completion: missing shell (bash, zsh, or fish)"
      printf "Try '%s help completion'.\n" "$EGOMAT_NAME" >&2
      return 2
      ;;
    *)
      log_error "completion: unsupported shell: $shell"
      printf "Supported shells: bash zsh fish.\n" >&2
      return 2
      ;;
  esac
  if [ ! -r "$script" ]; then
    log_error "completion: script not found: $script"
    printf "Reinstall with '%s install'.\n" "$EGOMAT_NAME" >&2
    return 1
  fi
  cat "$script"
}

# ---------------------------------------------------------------------------
# menu — what the .desktop actions run
# ---------------------------------------------------------------------------
_menu_convert_custom() {
  local fmt
  fmt=$(ui_prompt "$EGOMAT_NAME" "Target format ($EGOMAT_TARGETS):" "webp") || exit 0
  [ -n "$fmt" ] || exit 0
  fmt=$(norm_format "$fmt")
  if ! format_supported "$fmt"; then
    ui_error "$EGOMAT_NAME" "Unsupported format: $(sanitize_display "$fmt")"
    exit "$EGOMAT_EXIT_USAGE"
  fi
  cmd_convert -f "$fmt" -- "$@"
}

_menu_resize_ask() {
  local geo
  geo=$(ui_prompt "$EGOMAT_NAME" "New size (e.g. 1920, 1920x1080, 800x800!):" "") || exit 0
  [ -n "$geo" ] || exit 0
  if ! check_geometry "$geo"; then
    ui_error "$EGOMAT_NAME" "Invalid size: $(sanitize_display "$geo")"
    exit "$EGOMAT_EXIT_USAGE"
  fi
  cmd_resize "$geo" -- "$@"
}

cmd_menu() {
  if args_have_help_flag "$@"; then
    usage_menu
    return 0
  fi
  local verb=${1-}
  [ $# -gt 0 ] && shift
  [ -n "$verb" ] || die_usage "menu: no action given (try '$EGOMAT_NAME help')"

  local param=""
  case $verb in
    convert|optimize|resize)
      param=${1-}
      [ $# -gt 0 ] && shift
      ;;
  esac

  # Honour a "--" separator before the file list. cmd_menu adds its own "--"
  # when calling cmd_convert/cmd_optimize/cmd_resize/cmd_info; a caller that
  # also passed one would otherwise leave a literal "--" as an input filename.
  [ "${1-}" = "--" ] && shift

  if [ $# -eq 0 ]; then
    ui_error "$EGOMAT_NAME" "No files selected."
    exit "$EGOMAT_EXIT_USAGE"
  fi

  case $verb in
    convert)
      case $param in
        '')
          ui_error "$EGOMAT_NAME" "No target format given."
          exit "$EGOMAT_EXIT_USAGE"
          ;;
        custom)
          _menu_convert_custom "$@"
          ;;
        *)
          param=$(norm_format "$param")
          if ! format_supported "$param"; then
            ui_error "$EGOMAT_NAME" "Unsupported format: $(sanitize_display "$param")"
            exit "$EGOMAT_EXIT_USAGE"
          fi
          cmd_convert -f "$param" -- "$@"
          ;;
      esac
      ;;
    optimize)
      local level
      if [ "$param" = ask ] || [ -z "$param" ]; then
        level=balanced
        level=$(ui_choose "$EGOMAT_NAME" "How hard should I squeeze?" \
          light "Light — lossless, no quality change" \
          balanced "Balanced — small, invisible quality loss" \
          aggressive "Aggressive — largest savings") || exit 0
      else
        level=$(norm_level "$param")
      fi
      if [ -z "$level" ]; then
        ui_error "$EGOMAT_NAME" "Unknown optimization level: $(sanitize_display "$param")"
        exit "$EGOMAT_EXIT_USAGE"
      fi
      cmd_optimize -l "$level" -- "$@"
      ;;
    resize)
      if [ -z "$param" ] || [ "$param" = ask ]; then
        _menu_resize_ask "$@"
      else
        if ! check_geometry "$param"; then
          ui_error "$EGOMAT_NAME" "Invalid size: $(sanitize_display "$param")"
          exit "$EGOMAT_EXIT_USAGE"
        fi
        cmd_resize "$param" -- "$@"
      fi
      ;;
    info)
      cmd_info -- "$@"
      ;;
    *)
      die_usage "menu: unknown action: $verb"
      ;;
  esac
}

# ---------------------------------------------------------------------------
# assistant — the file-manager wizard
# ---------------------------------------------------------------------------
cmd_assistant() {
  if args_have_help_flag "$@"; then
    usage_assistant
    return 0
  fi
  if ! have kdialog && ! have zenity; then
    die_dependency "assistant: needs kdialog or zenity. Use '$EGOMAT_NAME help' for the command line."
  fi
  [ "${1-}" = "--" ] && shift

  local -a files=()
  local line listing action fmt geo

  if [ $# -gt 0 ]; then
    files=("$@")
  else
    listing=$(ui_pick_files) || exit 0
    [ -n "$listing" ] || exit 0
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      # The picker separates names with newlines, so a name that contains one
      # comes back in pieces. Only absolute paths are complete; stop before
      # acting on a fragment that would resolve against the current directory.
      case $line in
        /*) files+=("$line") ;;
        *)
          ui_error "$EGOMAT_NAME" "A picked file name contains a newline, so it cannot be processed here. Use the command line instead."
          exit 1 ;;
      esac
    done <<<"$listing"
    [ ${#files[@]} -gt 0 ] || exit 0
  fi

  action=$(ui_choose "$EGOMAT_NAME" "What should I do with ${#files[@]} file(s)?" \
    convert-webp "Convert to WebP" \
    convert-avif "Convert to AVIF" \
    convert-jpeg "Convert to JPEG" \
    convert-png "Convert to PNG" \
    convert-gif "Convert to GIF" \
    convert-pdf "Convert to PDF" \
    convert-custom "Convert to…" \
    resize "Resize…" \
    optimize-light "Optimize: light (lossless)" \
    optimize-balanced "Optimize: balanced" \
    optimize-aggressive "Optimize: aggressive" \
    info "Show image details") || exit 0
  [ -n "$action" ] || exit 0

  case $action in
    convert-webp)   cmd_convert -f webp -- "${files[@]}" ;;
    convert-avif)   cmd_convert -f avif -- "${files[@]}" ;;
    convert-jpeg)   cmd_convert -f jpg  -- "${files[@]}" ;;
    convert-png)    cmd_convert -f png  -- "${files[@]}" ;;
    convert-gif)    cmd_convert -f gif  -- "${files[@]}" ;;
    convert-pdf)    cmd_convert -f pdf  -- "${files[@]}" ;;
    convert-custom) _menu_convert_custom "${files[@]}" ;;
    resize)         _menu_resize_ask "${files[@]}" ;;
    optimize-light) cmd_optimize -l light -- "${files[@]}" ;;
    optimize-balanced) cmd_optimize -l balanced -- "${files[@]}" ;;
    optimize-aggressive) cmd_optimize -l aggressive -- "${files[@]}" ;;
    info)           cmd_info -- "${files[@]}" ;;
    *)              die_usage "assistant: unknown action: $action" ;;
  esac
}

# ---------------------------------------------------------------------------
# formats — what this machine can actually do, or whether one exact
# conversion is possible and which backend convert would attempt for it.
# ---------------------------------------------------------------------------
cmd_formats() {
  if args_have_help_flag "$@"; then
    usage_formats
    return 0
  fi
  local from="" to=""
  while [ $# -gt 0 ]; do
    case $1 in
      --from)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option --from needs a value"
        from=$2; shift 2 ;;
      --from=*)
        [ -n "${1#*=}" ] || die_usage "option --from needs a value"
        from=${1#*=}; shift ;;
      --to)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "option --to needs a value"
        to=$2; shift 2 ;;
      --to=*)
        [ -n "${1#*=}" ] || die_usage "option --to needs a value"
        to=${1#*=}; shift ;;
      -*) die_usage "formats: unknown option: $1" ;;
      *)  die_usage "formats: unexpected argument: $1" ;;
    esac
  done

  if [ -n "$from" ] || [ -n "$to" ]; then
    { [ -n "$from" ] && [ -n "$to" ]; } ||
      die_usage "formats: --from and --to belong together (they check one exact conversion)"
    from=$(norm_format "$from")
    to=$(norm_format "$to")
    case $from in
      ''|*[!a-z0-9]*)
        die_usage "formats: invalid source format '$from' (use a name like jpg or png)" ;;
    esac
    if [ "${#from}" -gt 12 ]; then
      die_usage "formats: invalid source format '$from' (use a name like jpg or png)"
    fi
    format_supported "$to" ||
      die_usage "formats: unsupported target format '$to' (supported: $EGOMAT_TARGETS)"
    rt_report_conversion "$from" "$to"
    return $?
  fi

  printf 'Target formats: %s\n\n' "$EGOMAT_TARGETS"

  printf 'Probed encoding support (from codec lists, not trial encodes):\n'
  local t enc
  for t in $EGOMAT_TARGETS; do
    enc=""
    if im_can_write "$t"; then
      enc="ImageMagick"
    fi
    case $t in
      webp) if have cwebp;   then enc="${enc:+$enc, }cwebp";   fi ;;
      avif) if have avifenc; then enc="${enc:+$enc, }avifenc"; fi ;;
      pdf)  if have img2pdf; then enc="${enc:+$enc, }img2pdf"; fi ;;
    esac
    if ffmpeg_can_write "$t"; then
      enc="${enc:+$enc, }ffmpeg"
    fi
    [ -n "$enc" ] || enc="none (no backend can encode $t here)"
    printf '  %-5s %s\n' "$t" "$enc"
  done

  printf '\nConversion backends:\n'
  _fmt_row magick          'ImageMagick 7 (recommended)'
  _fmt_row convert         'ImageMagick 6'
  _fmt_row ffmpeg          'ffmpeg'
  _fmt_row cwebp           'WebP encoder'
  _fmt_row avifenc         'AVIF encoder'
  _fmt_row img2pdf         'PDF from JPEG/PNG'
  _fmt_row rsvg-convert    'SVG renderer (librsvg)'
  _fmt_row inkscape        'SVG renderer (Inkscape)'
  _fmt_row resvg           'SVG renderer (resvg)'

  printf '\nOptimisation backends:\n'
  _fmt_row oxipng          'PNG, lossless'
  _fmt_row optipng         'PNG, lossless'
  _fmt_row zopflipng       'PNG, lossless'
  _fmt_row pngquant        'PNG, lossy quantiser'
  _fmt_row jpegoptim       'JPEG'
  _fmt_row jpegtran        'JPEG, lossless'
  _fmt_row gifsicle        'GIF'
  _fmt_row svgo            'SVG'
  _fmt_row webpmux         'WebP metadata'
  _fmt_row dwebp           'WebP decoder'

  printf '\nDialogs:\n'
  _fmt_row kdialog         'KDE dialogs'
  _fmt_row zenity          'GTK dialogs'
  _fmt_row notify-send     'Desktop notifications'
}

_fmt_row() {
  local tool=$1 note=$2 mark=no
  if have "$tool"; then mark=yes; fi
  printf '  %-14s %-3s %s\n' "$tool" "$mark" "$note"
}

# ---------------------------------------------------------------------------
# doctor — check that this machine can run Egomat, with a suggested next
# action for every problem. "ok" means checked and fine, "warn" a missing
# optional piece (the run exits 0), and "FAIL" a missing required component
# (the run exits 4). This is a presence check, not a codec probe.
# ---------------------------------------------------------------------------
_EGOMAT_DOC_FAILURES=0
_EGOMAT_DOC_WARNINGS=0

# Print one check line: status, description, and an optional suggested next
# action. Problem lines are counted toward the closing summary and the exit
# status.
_doc_line() {
  printf '  %-5s %s\n' "$1" "$(sanitize_display "$2")"
  case $1 in
    FAIL) _EGOMAT_DOC_FAILURES=$((_EGOMAT_DOC_FAILURES + 1)) ;;
    warn) _EGOMAT_DOC_WARNINGS=$((_EGOMAT_DOC_WARNINGS + 1)) ;;
  esac
  if [ -n "${3-}" ]; then
    printf '        next: %s\n' "$3"
  fi
}

# Mark the file-manager integration group that an installed path belongs to.
# The ig_* flags are locals of cmd_doctor (bash dynamic scoping, like the
# OPT_* variables).
_doc_ig_mark() {
  case $1 in
    */kio/servicemenus/*)                 ig_kde=1 ;;
    */applications/egomat*.desktop)       ig_app=1 ;;
    */nautilus/scripts/*)                 ig_nautilus=1 ;;
    */nemo/actions/*)                     ig_nemo=1 ;;
    */Thunar/sendto/*)                    ig_thunar=1 ;;
    */caja/scripts/*)                     ig_caja=1 ;;
    */bash-completion/completions/egomat) ig_completions=1 ;;
    */zsh/site-functions/_egomat)         ig_completions=1 ;;
    */fish/vendor_completions.d/*)        ig_completions=1 ;;
  esac
}

# File an integration group as present ("$1" is 1) or missing ("$1" is 0)
# under the caller's _EGOMAT_DOC_IG_HAVE/_EGOMAT_DOC_IG_MISS lists.
_doc_ig_list() {
  if [ "$1" -eq 1 ]; then
    _EGOMAT_DOC_IG_HAVE="${_EGOMAT_DOC_IG_HAVE:+$_EGOMAT_DOC_IG_HAVE, }$2"
  else
    _EGOMAT_DOC_IG_MISS="${_EGOMAT_DOC_IG_MISS:+$_EGOMAT_DOC_IG_MISS, }$2"
  fi
}

cmd_doctor() {
  if args_have_help_flag "$@"; then
    usage_doctor
    return 0
  fi
  if [ $# -gt 0 ]; then
    die_usage "doctor: no arguments expected"
  fi
  _EGOMAT_DOC_FAILURES=0
  _EGOMAT_DOC_WARNINGS=0

  printf '%s %s doctor report\n\n' "$EGOMAT_NAME" "$EGOMAT_VERSION"

  # --- Required utilities --------------------------------------------------
  printf 'Required utilities:\n'
  if [ "${BASH_VERSINFO[0]}" -gt 4 ] ||
     { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -ge 2 ]; }; then
    _doc_line ok "bash $BASH_VERSION"
  else
    _doc_line FAIL "bash $BASH_VERSION (need 4.2 or newer)" \
      "install Bash 4.2 or newer; Egomat is a Bash program"
  fi
  local util missing="" n_utils=0
  for util in awk basename cat chmod cp date dirname find mkdir mktemp \
              mv readlink rm sed sort stat tr wc; do
    n_utils=$((n_utils + 1))
    have "$util" || missing="$missing $util"
  done
  if [ -z "$missing" ]; then
    _doc_line ok "core utilities ($n_utils commands)"
  else
    _doc_line FAIL "missing core utilities:$missing" \
      "install GNU coreutils, findutils, sed, and awk"
  fi

  # --- Image readers -------------------------------------------------------
  printf '\nImage readers:\n'
  local magick="" reader=0
  magick=$(detect_magick 2>/dev/null) || magick=""
  if [ -n "$magick" ]; then
    reader=1
    case $magick in
      magick) _doc_line ok "ImageMagick 7 (magick)" ;;
      *)      _doc_line ok "ImageMagick 6 (convert)" ;;
    esac
  fi
  if have ffprobe; then
    reader=1
    _doc_line ok "ffprobe (FFmpeg)"
  fi
  if [ "$reader" -eq 0 ]; then
    _doc_line FAIL "no image reader (ImageMagick or FFmpeg)" \
      "install ImageMagick 7 ('magick') so egomat can read images"
  fi

  # --- Conversion backends -------------------------------------------------
  printf '\nConversion backends:\n'
  local enc="" svg=""
  [ -n "$magick" ] && enc="$magick"
  have ffmpeg && enc="${enc:+$enc, }ffmpeg"
  have cwebp && enc="${enc:+$enc, }cwebp"
  have avifenc && enc="${enc:+$enc, }avifenc"
  have img2pdf && enc="${enc:+$enc, }img2pdf"
  if [ -n "$enc" ]; then
    _doc_line ok "$enc"
  else
    _doc_line warn "no conversion backend" \
      "install ImageMagick or FFmpeg so convert and resize can run"
  fi
  have rsvg-convert && svg="rsvg-convert"
  have inkscape && svg="${svg:+$svg, }inkscape"
  have resvg && svg="${svg:+$svg, }resvg"
  if [ -n "$svg" ]; then
    _doc_line ok "SVG renderer: $svg"
  elif [ -n "$magick" ]; then
    _doc_line warn "no dedicated SVG renderer; ImageMagick's rasteriser is used for SVG input" \
      "install librsvg (rsvg-convert) for better SVG conversion"
  else
    _doc_line warn "no SVG renderer and no ImageMagick fallback" \
      "install rsvg-convert or ImageMagick to read SVG input"
  fi

  # --- Optimization backends -----------------------------------------------
  printf '\nOptimization backends:\n'
  local opt=""
  for util in oxipng optipng zopflipng pngquant jpegoptim jpegtran \
              gifsicle svgo cwebp webpmux; do
    have "$util" && opt="${opt:+$opt, }$util"
  done
  if [ -n "$magick" ]; then
    opt="${opt:+$opt, }$magick (generic fallback)"
  fi
  if [ -n "$opt" ]; then
    _doc_line ok "$opt"
  else
    _doc_line warn "no optimizer; 'egomat optimize' cannot run" \
      "install one of oxipng, optipng, pngquant, jpegoptim, gifsicle, svgo"
  fi

  # --- Desktop dialogs -----------------------------------------------------
  printf '\nDesktop dialogs:\n'
  local dlg=""
  have kdialog && dlg="kdialog"
  have zenity && dlg="${dlg:+$dlg, }zenity"
  if [ -n "$dlg" ]; then
    _doc_line ok "$dlg"
  else
    _doc_line warn "no dialog program; 'egomat assistant' and --on-conflict ask are unavailable" \
      "install kdialog (KDE) or zenity (GTK); the command line works without them"
  fi
  if have notify-send; then
    _doc_line ok "notify-send (desktop notifications)"
  else
    _doc_line warn "no desktop notifications" \
      "install notify-send (libnotify) for completion notifications"
  fi

  # --- File-manager actions and install paths -------------------------------
  # The install manifest of the running copy and the standard user
  # locations both say what is installed; a recorded path only counts
  # when it still exists.
  local manifest=$EGOMAT_ROOT/.egomat-manifest
  local ig_kde=0 ig_app=0 ig_nautilus=0 ig_nemo=0 ig_thunar=0 ig_caja=0
  local ig_completions=0
  local m_total=0 m_missing=0 first_missing="" kind path data conf
  if [ -f "$manifest" ] && [ ! -L "$manifest" ]; then
    while IFS= read -r -d '' kind && IFS= read -r -d '' path; do
      m_total=$((m_total + 1))
      if [ -e "$path" ] || [ -L "$path" ]; then
        _doc_ig_mark "$path"
      else
        m_missing=$((m_missing + 1))
        [ -n "$first_missing" ] || first_missing=$path
      fi
    done < "$manifest"
  fi
  data=${XDG_DATA_HOME:-${HOME:-}/.local/share}
  conf=${XDG_CONFIG_HOME:-${HOME:-}/.config}
  [ -e "$data/kio/servicemenus/egomat.desktop" ] && ig_kde=1
  [ -e "$data/applications/egomat.desktop" ] && ig_app=1
  [ -d "$data/nautilus/scripts/Egomat" ] && ig_nautilus=1
  [ -e "$data/nemo/actions/egomat-menu.nemo_action" ] && ig_nemo=1
  [ -e "$data/Thunar/sendto/egomat-menu.desktop" ] && ig_thunar=1
  [ -d "$conf/caja/scripts/Egomat" ] && ig_caja=1
  { [ -e "$data/bash-completion/completions/egomat" ] ||
    [ -e "$data/zsh/site-functions/_egomat" ] ||
    [ -e "$data/fish/vendor_completions.d/egomat.fish" ]; } && ig_completions=1

  printf '\nFile-manager actions:\n'
  _EGOMAT_DOC_IG_HAVE=""
  _EGOMAT_DOC_IG_MISS=""
  _doc_ig_list "$ig_kde" "KDE service menu"
  _doc_ig_list "$ig_app" "application entry"
  _doc_ig_list "$ig_nautilus" "Nautilus scripts"
  _doc_ig_list "$ig_nemo" "Nemo actions"
  _doc_ig_list "$ig_thunar" "Thunar send-to"
  _doc_ig_list "$ig_caja" "Caja scripts"
  _doc_ig_list "$ig_completions" "shell completions"
  if [ -n "$_EGOMAT_DOC_IG_HAVE" ]; then
    _doc_line ok "$_EGOMAT_DOC_IG_HAVE"
  fi
  if [ -n "$_EGOMAT_DOC_IG_MISS" ]; then
    _doc_line warn "not installed: $_EGOMAT_DOC_IG_MISS" \
      "run 'egomat install' to add them (--no-kde, --no-freedesktop, --no-app, and --no-completions skip parts)"
  fi

  printf '\nInstall paths:\n'
  _doc_line ok "library: $EGOMAT_ROOT"
  if [ -f "$manifest" ] && [ ! -L "$manifest" ]; then
    if [ "$m_missing" -eq 0 ]; then
      _doc_line ok "install manifest: $m_total recorded path(s), all present"
    else
      _doc_line warn "$m_missing of $m_total recorded install path(s) are missing (e.g. ${first_missing##*/})" \
        "run 'egomat install' again to repair the installation"
    fi
  else
    _doc_line ok "no install manifest (running from a source tree)"
  fi
  local onpath="" resolved="" self=""
  onpath=$(command -v egomat 2>/dev/null) || onpath=""
  case $onpath in
    */*) ;;
    *) onpath="" ;;   # an alias or function, not a file on PATH
  esac
  if [ -n "$onpath" ]; then
    _doc_line ok "egomat on PATH: $onpath"
    capture_path_to resolved readlink -f -- "$onpath" 2>/dev/null || resolved=$onpath
    capture_path_to self readlink -f -- "$EGOMAT_BIN/egomat" 2>/dev/null || self=$EGOMAT_BIN/egomat
    if [ "$resolved" != "$self" ]; then
      _doc_line warn "this run and the 'egomat' on PATH are different copies" \
        "run 'egomat install' from this tree if this is the copy you want on PATH"
    fi
  else
    _doc_line warn "egomat is not on PATH" \
      "run 'egomat install', or add $EGOMAT_BIN to PATH"
  fi

  printf '\n'
  if [ "$_EGOMAT_DOC_FAILURES" -gt 0 ]; then
    printf '%d required and %d optional piece(s) missing; see the next: lines above.\n' \
      "$_EGOMAT_DOC_FAILURES" "$_EGOMAT_DOC_WARNINGS"
    return "$EGOMAT_EXIT_DEPENDENCY"
  fi
  if [ "$_EGOMAT_DOC_WARNINGS" -gt 0 ]; then
    printf 'Nothing required is missing; %d suggestion(s) above.\n' \
      "$_EGOMAT_DOC_WARNINGS"
    return 0
  fi
  printf 'Everything checks out.\n'
  return 0
}

cmd_install() {
  if args_have_help_flag "$@"; then
    usage_install
    return 0
  fi
  if [ ! -f "$EGOMAT_ROOT/install.sh" ]; then
    die_dependency "install: $EGOMAT_ROOT/install.sh is missing"
  fi
  exec bash "$EGOMAT_ROOT/install.sh" "$@"
}

cmd_uninstall() {
  if args_have_help_flag "$@"; then
    usage_uninstall
    return 0
  fi
  if [ ! -f "$EGOMAT_ROOT/uninstall.sh" ]; then
    die_dependency "uninstall: $EGOMAT_ROOT/uninstall.sh is missing"
  fi
  exec bash "$EGOMAT_ROOT/uninstall.sh" "$@"
}
