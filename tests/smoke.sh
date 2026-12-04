#!/usr/bin/env bash
# egomat — end-to-end smoke test.
#
# Generates test images with ImageMagick and runs the commands the menu uses
# against them, inside a throw-away directory.
#
#   ./tests/smoke.sh
#
# Exits non-zero on the first failed check.

set -o pipefail

ROOT=$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
EGOMAT="$ROOT/bin/egomat"
export EGOMAT_UI=none

# Work whether or not the checked-out files carry the executable bit.
chmod +x "$EGOMAT" "$ROOT/install.sh" "$ROOT/uninstall.sh" 2>/dev/null || true

fails=0
checks=0

pass() { checks=$((checks + 1)); printf '  ok   %s\n' "$1"; }
fail() { checks=$((checks + 1)); fails=$((fails + 1)); printf '  FAIL %s\n' "$1"; }

check() {  # description, command...
  local what=$1
  shift
  if "$@" >/dev/null 2>&1; then pass "$what"; else fail "$what"; fi
}

if ! command -v magick >/dev/null 2>&1 && ! command -v convert >/dev/null 2>&1; then
  echo "smoke: ImageMagick is required to generate the test images" >&2
  exit 77
fi

TMP=$(mktemp -d "${TMPDIR:-/tmp}/egomat-smoke.XXXXXX") || exit 1
trap 'rm -rf -- "$TMP"' EXIT

# The configuration file must not leak the user's real defaults into the
# test run: every command below sees an empty file until a check says
# otherwise with its own EGOMAT_CONFIG.
mkdir -p -- "$TMP/config"
: >"$TMP/config/empty"
export EGOMAT_CONFIG="$TMP/config/empty"

echo "egomat smoke test in $TMP"

# --- fixtures --------------------------------------------------------------
if command -v magick >/dev/null 2>&1; then IM=magick; else IM=convert; fi
"$IM" -size 640x480 gradient:'#3366ff-#ff9933' "$TMP/photo.png" 2>/dev/null
"$IM" "$TMP/photo.png" -quality 92 "$TMP/photo.jpg" 2>/dev/null
"$IM" -size 300x300 gradient:'#00aa88-#004466' "$TMP/anim.png" 2>/dev/null
"$IM" "$TMP/anim.png" -set delay 10 "$TMP/anim.gif" 2>/dev/null
rm -f -- "$TMP/anim.png"
printf '%s\n' '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
  <rect width="100" height="100" fill="#7a4dff"/>
  <circle cx="50" cy="50" r="30" fill="#ffffff"/>
</svg>' >"$TMP/logo.svg"

check "test fixtures created" test -s "$TMP/photo.png"
check "version runs" "$EGOMAT" version

if command -v magick >/dev/null 2>&1; then
  LIMITBIN="$TMP/limitbin"
  mkdir -p -- "$LIMITBIN"
  REAL_MAGICK=$(command -v magick)
  cat >"$LIMITBIN/magick" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$MAGICK_MEMORY_LIMIT" "$MAGICK_MAP_LIMIT" \
  "$MAGICK_DISK_LIMIT" "$MAGICK_TIME_LIMIT" "$MAGICK_AREA_LIMIT" \
  "$MAGICK_WIDTH_LIMIT" "$MAGICK_HEIGHT_LIMIT" >"$MAGICK_LIMIT_LOG"
exec "$EGOMAT_TEST_REAL_MAGICK" "$@"
EOF
  chmod +x "$LIMITBIN/magick"
  check "ImageMagick decoder limits are bounded and caller-overridable" bash -c \
    "env PATH='$LIMITBIN:$PATH' MAGICK_LIMIT_LOG='$TMP/magick-limits' \\
      EGOMAT_TEST_REAL_MAGICK='$REAL_MAGICK' MAGICK_MEMORY_LIMIT=48MiB \\
      '$EGOMAT' convert -f png -o '$TMP/limited' '$TMP/photo.jpg' >/dev/null 2>&1 &&
     printf '48MiB\\n512MiB\\n1GiB\\n120\\n64MP\\n100000\\n100000\\n' | \\
       cmp - '$TMP/magick-limits'"
fi

check "help runs" "$EGOMAT" help
check "formats runs" "$EGOMAT" formats
check "formats lists probed encoding support" bash -c \
  "'$EGOMAT' formats | grep -q 'Probed encoding support'"

# --- per-command help ------------------------------------------------------
check "help convert" "$EGOMAT" help convert
check "help optimize" "$EGOMAT" help optimize
check "help resize" "$EGOMAT" help resize
check "help info" "$EGOMAT" help info
check "help formats" "$EGOMAT" help formats
check "help doctor" "$EGOMAT" help doctor
check "help assistant" "$EGOMAT" help assistant
check "help menu" "$EGOMAT" help menu
check "help install" "$EGOMAT" help install
check "help uninstall" "$EGOMAT" help uninstall
check "help version" "$EGOMAT" help version
check "help help" "$EGOMAT" help help
check "convert --help" "$EGOMAT" convert --help
check "convert -h" "$EGOMAT" convert -h
check "optimize --help" "$EGOMAT" optimize --help
check "optimize -h" "$EGOMAT" optimize -h
check "resize --help" "$EGOMAT" resize --help
check "info --help" "$EGOMAT" info --help
check "formats --help" "$EGOMAT" formats --help
check "doctor --help" "$EGOMAT" doctor --help
check "doctor -h" "$EGOMAT" doctor -h
check "assistant --help" "$EGOMAT" assistant --help
check "menu --help" "$EGOMAT" menu --help
check "install --help" "$EGOMAT" install --help
check "uninstall --help" "$EGOMAT" uninstall --help
check "version --help" "$EGOMAT" version --help
check "--help convert" "$EGOMAT" --help convert
check "help convert mentions --format" bash -c \
  "'$EGOMAT' help convert 2>/dev/null | grep -q -- '--format'"
check "help convert shows examples" bash -c \
  "'$EGOMAT' help convert 2>/dev/null | grep -q 'Examples:'"
check "help optimize shows examples" bash -c \
  "'$EGOMAT' help optimize 2>/dev/null | grep -q 'Examples:'"
check "convert --help shows examples" bash -c \
  "'$EGOMAT' convert --help 2>/dev/null | grep -q 'Examples:'"
check "resize --help shows geometry examples" bash -c \
  "'$EGOMAT' resize --help 2>/dev/null | grep -q '1920x1080'"
check "help unknown topic is refused" bash -c \
  "! '$EGOMAT' help nonsense-topic >/dev/null 2>&1"
check "help flag after -- is a filename, not help" bash -c \
  "cd '$TMP' && ! '$EGOMAT' convert -f webp -- --help >/dev/null 2>&1"

# --- formats conversion check ----------------------------------------------
check "formats query verdict matches its exit status" bash -c "
  out=\$('$EGOMAT' formats --from jpg --to avif 2>/dev/null); rc=\$?
  if printf '%s' \"\$out\" | grep -q 'jpg -> avif: possible'; then
    [ \$rc -eq 0 ]
  else
    [ \$rc -eq 1 ]
  fi"
check "formats query names the first backend when possible" bash -c "
  out=\$('$EGOMAT' formats --from jpg --to avif 2>/dev/null)
  printf '%s' \"\$out\" | grep -q 'jpg -> avif: possible' || exit 0
  printf '%s' \"\$out\" | grep -q 'first backend to attempt:' &&
    ! printf '%s' \"\$out\" | grep -q 'first backend to attempt: none'"
check "formats --from=jpeg --to=AVIF normalizes the names" bash -c \
  "'$EGOMAT' formats --from=jpeg --to=AVIF | grep -q 'jpg -> avif:'"
check "formats query explains svg rasterisation" bash -c \
  "'$EGOMAT' formats --from svg --to png | grep -q 'raster'"
check "formats query explains specialist input limits" bash -c \
  "'$EGOMAT' formats --from gif --to avif | grep -q 'reads png, jpg input only'"
check "formats query lists the pdf specialist" bash -c \
  "'$EGOMAT' formats --from jpg --to pdf | grep -q 'img2pdf'"
check "formats --from without --to is refused" bash -c \
  "'$EGOMAT' formats --from jpg >/dev/null 2>&1; [ \$? -eq 2 ]"
check "formats --to without --from is refused" bash -c \
  "'$EGOMAT' formats --to avif >/dev/null 2>&1; [ \$? -eq 2 ]"
check "formats query rejects an unknown target" bash -c \
  "'$EGOMAT' formats --from jpg --to nonsense >/dev/null 2>&1; [ \$? -eq 2 ]"
check "formats query rejects a bad source format" bash -c \
  "'$EGOMAT' formats --from 'j p g' --to avif >/dev/null 2>&1; [ \$? -eq 2 ]"
check "formats --from without a value is refused" bash -c \
  "'$EGOMAT' formats --from >/dev/null 2>&1; [ \$? -eq 2 ]"
check "formats with an unexpected argument is refused" bash -c \
  "'$EGOMAT' formats extra >/dev/null 2>&1; [ \$? -eq 2 ]"
check "formats query exits 1 when no backend can do it" bash -c "
  MINBIN='$TMP/minbin'
  mkdir -p -- \"\$MINBIN\"
  for t in bash dirname tr date; do ln -s \"\$(command -v \$t)\" \"\$MINBIN/\$t\"; done
  out=\$(env PATH=\"\$MINBIN\" '$EGOMAT' formats --from jpg --to avif 2>/dev/null); rc=\$?
  [ \$rc -eq 1 ] && printf '%s' \"\$out\" | grep -q 'not possible'"

# --- codec probes -----------------------------------------------------------
# A canned "magick -list format" from a stub ImageMagick: the probe must
# trust the coder list, not the presence of the tool.
PROBEBIN="$TMP/probebin"
mkdir -p -- "$PROBEBIN"
for t in bash dirname tr date; do ln -s "$(command -v $t)" "$PROBEBIN/$t"; done
cat >"$PROBEBIN/magick" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = -list ] && [ "$2" = format ]; then
  printf '%s\n' '   Format  Module    Mode  Description' \
    '      JPG* JPEG      rw-   JPEG stub' \
    '      PNG* PNG       rw-   PNG stub' \
    '     WEBP* WEBP      r--   WebP stub' \
    '      GIF* GIF       rw+   GIF stub'
  exit 0
fi
exit 1
EOF
chmod +x "$PROBEBIN/magick"

check "probe: a writable coder makes the conversion possible" bash -c \
  "env PATH='$PROBEBIN' '$EGOMAT' formats --from jpg --to png | grep -q 'jpg -> png: possible'"
check "probe: a read-only coder is reported as cannot write" bash -c \
  "env PATH='$PROBEBIN' '$EGOMAT' formats --from jpg --to webp | grep -q 'webp coder is read-only'"
check "probe: a missing coder beats tool presence" bash -c "
  out=\$(env PATH='$PROBEBIN' '$EGOMAT' formats --from jpg --to avif 2>/dev/null); rc=\$?
  [ \$rc -eq 1 ] && printf '%s' \"\$out\" | grep -q 'no avif coder here'"
check "probe: the listing reports per-target encoding support" bash -c \
  "env PATH='$PROBEBIN' '$EGOMAT' formats | grep -q 'Probed encoding support'"
check "probe: the listing names targets with and without encoders" bash -c "
  out=\$(env PATH='$PROBEBIN' '$EGOMAT' formats)
  printf '%s' \"\$out\" | grep -q '^  png   ImageMagick' &&
    printf '%s' \"\$out\" | grep -q '^  webp  none'"

# --- batch preflight -------------------------------------------------------
# convert refuses a target no installed backend can write before the batch
# starts (one message, exit code 4), instead of repeating the same failure
# for every input. The stub ImageMagick serves the same canned coder list
# as in the probe tests: png and jpg are writable there, webp is read-only,
# and avif is missing. The extra coreutils let a permitted batch reach its
# dry-run plan.
PREBIN="$TMP/prebin"
mkdir -p -- "$PREBIN"
for t in bash dirname tr date sed head od; do ln -s "$(command -v $t)" "$PREBIN/$t"; done
cp "$PROBEBIN/magick" "$PREBIN/magick"

check "preflight: a target with no usable backend stops the batch" bash -c "
  out=\$(env PATH='$PREBIN' '$EGOMAT' convert -f webp '$TMP/photo.png' '$TMP/photo.jpg' 2>&1); rc=\$?
  [ \$rc -eq 4 ] &&
    printf '%s' \"\$out\" | grep -q 'no installed backend can write webp' &&
    ! printf '%s' \"\$out\" | grep -q 'could not convert'"
check "preflight: no output is written for a refused batch" bash -c "
  env PATH='$PREBIN' '$EGOMAT' convert -f webp -o '$TMP/preflight-out' '$TMP/photo.png' >/dev/null 2>&1
  [ \$? -eq 4 ] && ! test -e '$TMP/preflight-out'"
check "preflight: --dry-run refuses a dead target instead of planning" bash -c "
  out=\$(env PATH='$PREBIN' '$EGOMAT' convert --dry-run -f avif '$TMP/photo.png' 2>&1); rc=\$?
  [ \$rc -eq 4 ] && ! printf '%s' \"\$out\" | grep -q 'would'"
check "preflight: --verbose names each checked backend" bash -c "
  out=\$(env PATH='$PREBIN' '$EGOMAT' convert --verbose -f webp '$TMP/photo.png' 2>&1)
  printf '%s' \"\$out\" | grep -q 'webp coder is read-only here' &&
    printf '%s' \"\$out\" | grep -q 'cwebp' &&
    printf '%s' \"\$out\" | grep -q 'ffmpeg'"
check "preflight: a writable target is not refused" bash -c \
  "env PATH='$PREBIN' '$EGOMAT' convert --dry-run -f png '$TMP/photo.png' 2>&1 | grep -q 'would convert'"

# A cwebp-only machine: webp without --resize is the specialist's job, but
# with --resize no backend is left and the batch must be refused.
SPBIN="$TMP/spbin"
mkdir -p -- "$SPBIN"
for t in bash dirname tr date sed head od; do ln -s "$(command -v $t)" "$SPBIN/$t"; done
cat >"$SPBIN/cwebp" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$SPBIN/cwebp"

check "preflight: --resize rules out a specialist-only target" bash -c "
  out=\$(env PATH='$SPBIN' '$EGOMAT' convert --verbose -f webp -r 100 '$TMP/photo.png' 2>&1); rc=\$?
  [ \$rc -eq 4 ] && printf '%s' \"\$out\" | grep -q 'does not support --resize'"
check "preflight: the specialist alone is enough without --resize" bash -c \
  "env PATH='$SPBIN' '$EGOMAT' convert --dry-run -f webp '$TMP/photo.png' 2>&1 | grep -q 'would convert'"

# --- shell completions -----------------------------------------------------
check "help completion" "$EGOMAT" help completion
check "completion --help" "$EGOMAT" completion --help
check "completion without a shell is refused" bash -c \
  "! '$EGOMAT' completion >/dev/null 2>&1"
check "completion with an unknown shell is refused" bash -c \
  "! '$EGOMAT' completion powershell >/dev/null 2>&1"
check "completion bash prints a script" bash -c \
  "'$EGOMAT' completion bash | grep -q 'complete -F _egomat_complete'"
check "completion zsh prints a script" bash -c \
  "'$EGOMAT' completion zsh | grep -q '#compdef egomat'"
check "completion fish prints a script" bash -c \
  "'$EGOMAT' completion fish | grep -q 'complete -c egomat'"
check "bash completion script is valid bash" bash -c \
  "'$EGOMAT' completion bash | bash -n"
check "bash completion suggests commands" bash -c "
  source '$ROOT/share/completions/egomat.bash'
  COMP_WORDS=(egomat con); COMP_CWORD=1
  _egomat_complete
  [[ \" \${COMPREPLY[*]} \" == *convert* ]]"
check "bash completion suggests formats" bash -c "
  source '$ROOT/share/completions/egomat.bash'
  COMP_WORDS=(egomat convert -f we); COMP_CWORD=3
  _egomat_complete
  [[ \" \${COMPREPLY[*]} \" == *webp* ]]"
check "bash completion suggests formats --from values" bash -c "
  source '$ROOT/share/completions/egomat.bash'
  COMP_WORDS=(egomat formats --from j); COMP_CWORD=3
  _egomat_complete
  [[ \" \${COMPREPLY[*]} \" == *jpg* ]]"
check "bash completion suggests formats options" bash -c "
  source '$ROOT/share/completions/egomat.bash'
  COMP_WORDS=(egomat formats --); COMP_CWORD=2
  _egomat_complete
  [[ \" \${COMPREPLY[*]} \" == *--from* ]]"
check "bash completion suggests levels" bash -c "
  source '$ROOT/share/completions/egomat.bash'
  COMP_WORDS=(egomat optimize -l ag); COMP_CWORD=3
  _egomat_complete
  [[ \" \${COMPREPLY[*]} \" == *aggressive* ]]"
check "bash completion suggests doctor" bash -c "
  source '$ROOT/share/completions/egomat.bash'
  COMP_WORDS=(egomat doc); COMP_CWORD=1
  _egomat_complete
  [[ \" \${COMPREPLY[*]} \" == *doctor* ]]"
if command -v zsh >/dev/null 2>&1; then
  check "zsh completion script is valid zsh" bash -c \
    "'$EGOMAT' completion zsh >'$TMP/_egomat' && zsh -n '$TMP/_egomat'"
fi
if command -v fish >/dev/null 2>&1; then
  check "fish completion script is valid fish" bash -c \
    "'$EGOMAT' completion fish | fish -n"
  check "fish completion suggests commands" bash -c \
    "fish -c 'source \"$ROOT/share/completions/egomat.fish\"; complete -C\"egomat con\"' | grep -q convert"
fi
check "installer dry run lists completions" bash -c \
  "'$ROOT/install.sh' --prefix '$TMP/inst' --dry-run | grep -q 'vendor_completions.d'"
check "installer dry run can skip completions" bash -c \
  "! '$ROOT/install.sh' --prefix '$TMP/inst' --no-completions --dry-run | grep -q 'vendor_completions.d'"

# --- dry run ---------------------------------------------------------------
dry="$TMP/dry"
mkdir -p -- "$dry"
cp -- "$TMP/photo.png" "$dry/photo.png"

check "convert dry run shows the plan" bash -c \
  "'$EGOMAT' convert --dry-run -f webp '$dry/photo.png' | grep -q 'would convert'"
check "convert dry run names the output" bash -c \
  "'$EGOMAT' convert --dry-run -f webp '$dry/photo.png' | grep -q 'photo.webp'"
check "convert dry run shows the conflict decision" bash -c \
  "'$EGOMAT' convert --dry-run -f webp '$dry/photo.png' | grep -q 'new file'"
check "convert dry run shows the operation" bash -c \
  "'$EGOMAT' convert --dry-run -f webp -q 80 '$dry/photo.png' | grep -q 'quality 80'"
check "convert dry run writes nothing" bash -c \
  "! test -e '$dry/photo.webp'"
check "convert dry run leaves no temporaries" bash -c \
  "! compgen -G '$dry/.egomat-*' >/dev/null"
check "convert dry run does not create the outdir" bash -c \
  "'$EGOMAT' convert --dry-run -f webp -o '$dry/out' '$dry/photo.png' >/dev/null && ! test -e '$dry/out'"
check "dry run reports a rename when the output exists" bash -c \
  ": > '$dry/photo.webp' && '$EGOMAT' convert --dry-run -f webp '$dry/photo.png' | grep -q 'photo-1.webp'"
check "dry run reports the overwrite decision" bash -c \
  "'$EGOMAT' convert --dry-run -f webp --overwrite '$dry/photo.png' | grep -q 'overwrite existing'"
check "dry run reports the skip decision" bash -c \
  "'$EGOMAT' convert --dry-run -f webp --on-conflict skip '$dry/photo.png' | grep -q 'would skip'"
check "resize dry run shows the geometry" bash -c \
  "'$EGOMAT' resize 800 --dry-run '$dry/photo.png' | grep -q 'resize 800'"
check "resize dry run writes nothing" bash -c \
  "! test -e '$dry/photo-resized.png'"
check "optimize dry run shows the plan" bash -c \
  "'$EGOMAT' optimize --dry-run '$dry/photo.png' | grep -q 'would optimize'"
check "optimize dry run does not touch the source" bash -c \
  "sz=\$(wc -c < '$dry/photo.png') && '$EGOMAT' optimize --dry-run --backup '$dry/photo.png' >/dev/null && [ \"\$sz\" = \"\$(wc -c < '$dry/photo.png')\" ]"
check "optimize dry run mentions the backup" bash -c \
  "'$EGOMAT' optimize --dry-run --backup '$dry/photo.png' | grep -q 'egomat-orig'"
check "optimize dry run creates no backup" bash -c \
  "! compgen -G '$dry/photo.png.egomat-orig*' >/dev/null"
check "optimize dry run writes no copy or outdir" bash -c \
  "'$EGOMAT' optimize --dry-run -o '$dry/opt' '$dry/photo.png' >/dev/null && ! test -e '$dry/opt'"
check "dry run on a missing file fails" bash -c \
  "! '$EGOMAT' convert --dry-run -f webp '$dry/missing.png' >/dev/null 2>&1"
# --- conflict policies -----------------------------------------------------
conf="$TMP/conflict"
mkdir -p -- "$conf"
cp -- "$TMP/photo.png" "$conf/photo.png"

check "on-conflict rename is the default" bash -c \
  "'$EGOMAT' convert -f webp '$conf/photo.png' >/dev/null &&
   '$EGOMAT' convert -f webp '$conf/photo.png' >/dev/null &&
   test -s '$conf/photo.webp' && test -s '$conf/photo-1.webp'"
check "on-conflict rename is explicit" bash -c \
  "'$EGOMAT' convert -f webp --on-conflict rename '$conf/photo.png' >/dev/null &&
   test -s '$conf/photo-2.webp'"
check "on-conflict skip leaves the existing output alone" bash -c \
  "cp '$conf/photo.webp' '$conf/before.webp' &&
   '$EGOMAT' convert -f webp --on-conflict skip '$conf/photo.png' >/dev/null &&
   cmp -s '$conf/photo.webp' '$conf/before.webp'"
check "on-conflict skip writes no new output" bash -c \
  "! compgen -G '$conf/photo-3.webp' >/dev/null"
check "on-conflict skip exits successfully" \
  "$EGOMAT" convert -f webp --on-conflict skip "$conf/photo.png"
check "skipped files are counted separately" bash -c \
  "'$EGOMAT' convert -f webp --on-conflict skip '$conf/photo.png' 2>&1 | grep -q '1 file(s) skipped'"
check "on-conflict overwrite replaces the output" bash -c \
  "'$EGOMAT' convert -f webp --on-conflict overwrite -q 30 '$conf/photo.png' >/dev/null &&
   test -s '$conf/photo.webp' && ! cmp -s '$conf/photo.webp' '$conf/before.webp'"
check "on-conflict overwrite never replaces the source" bash -c \
  "'$EGOMAT' convert -f png --on-conflict overwrite '$conf/photo.png' >/dev/null &&
   test -s '$conf/photo-egomat.png'"
check "unknown conflict policy is refused" bash -c \
  "! '$EGOMAT' convert -f webp --on-conflict nonsense '$conf/photo.png' >/dev/null 2>&1"
check "on-conflict without a value is refused" bash -c \
  "! '$EGOMAT' convert -f webp --on-conflict >/dev/null 2>&1"
check "on-conflict ask is refused without an interactive session" bash -c \
  "! '$EGOMAT' convert -f webp --on-conflict ask '$conf/photo.png' >/dev/null 2>&1 </dev/null"

# Ask is exercised through a fake kdialog: EGOMAT_UI=dialog makes the
# session interactive and ui_choose consults the double, which answers
# with FAKE_DIALOG_ANSWER.
FAKEDIALOG="$TMP/fakedialogs"
mkdir -p -- "$FAKEDIALOG"
cat >"$FAKEDIALOG/kdialog" <<'EOF'
#!/usr/bin/env bash
for arg in "$@"; do
  case $arg in
    --menu) printf '%s\n' "${FAKE_DIALOG_ANSWER:-skip}"; exit 0 ;;
    --getopenfilename) printf '%b' "${FAKE_PICK:-}"; exit 0 ;;
  esac
done
exit 0
EOF
chmod +x "$FAKEDIALOG/kdialog"

# A file picked with a newline in its name comes back split across lines.
# The assistant must stop rather than act on the fragment "name.png", which
# would resolve against the current directory.
NLPICK="$TMP/nlpick"
mkdir -p -- "$NLPICK"
cp "$conf/photo.png" "$NLPICK/name.png"
check "assistant refuses a picked name split by a newline" bash -c \
  "cd '$NLPICK' && ! env EGOMAT_UI=dialog FAKE_DIALOG_ANSWER=convert-webp FAKE_PICK='/nowhere/nl\\nname.png\\n' PATH='$FAKEDIALOG':\"\$PATH\" '$EGOMAT' assistant >/dev/null 2>&1 && ! test -e '$NLPICK/name.webp'"

check "dry run with ask reports the pending decision" bash -c \
  "env EGOMAT_UI=dialog PATH='$FAKEDIALOG':\"\$PATH\" \
     '$EGOMAT' convert --dry-run -f webp --on-conflict ask '$conf/photo.png' | grep -q 'ask at run time'"
check "dry run with ask writes nothing" bash -c \
  "cp '$conf/photo.webp' '$conf/ask-snap.webp' &&
   env EGOMAT_UI=dialog PATH='$FAKEDIALOG':\"\$PATH\" \
     '$EGOMAT' convert --dry-run -f webp --on-conflict ask '$conf/photo.png' >/dev/null &&
   cmp -s '$conf/photo.webp' '$conf/ask-snap.webp'"
check "on-conflict ask honours the skip answer" bash -c \
  "cp '$conf/photo.webp' '$conf/ask-before.webp' &&
   env EGOMAT_UI=dialog FAKE_DIALOG_ANSWER=skip PATH='$FAKEDIALOG':\"\$PATH\" \
     '$EGOMAT' convert -f webp --on-conflict ask '$conf/photo.png' >/dev/null &&
   cmp -s '$conf/photo.webp' '$conf/ask-before.webp' &&
   ! compgen -G '$conf/photo-3.webp' >/dev/null"
check "on-conflict ask honours the rename answer" bash -c \
  "env EGOMAT_UI=dialog FAKE_DIALOG_ANSWER=rename PATH='$FAKEDIALOG':\"\$PATH\" \
     '$EGOMAT' convert -f webp --on-conflict ask '$conf/photo.png' >/dev/null &&
   test -s '$conf/photo-3.webp'"
check "on-conflict ask honours the overwrite answer" bash -c \
  "env EGOMAT_UI=dialog FAKE_DIALOG_ANSWER=overwrite PATH='$FAKEDIALOG':\"\$PATH\" \
     '$EGOMAT' convert -f webp -q 50 --on-conflict ask '$conf/photo.png' >/dev/null &&
   ! cmp -s '$conf/photo.webp' '$conf/ask-before.webp'"
check "resize honours on-conflict skip" bash -c \
  "'$EGOMAT' resize 200 '$conf/photo.png' >/dev/null &&
   '$EGOMAT' resize 200 --on-conflict skip '$conf/photo.png' >/dev/null &&
   test -s '$conf/photo-resized.png' &&
   ! compgen -G '$conf/photo-resized-1.png' >/dev/null"
check "optimize honours on-conflict skip" bash -c \
  "'$EGOMAT' optimize -l light --force -s -opt '$conf/photo.png' >/dev/null &&
   test -s '$conf/photo-opt.png' &&
   '$EGOMAT' optimize -l light --force -s -opt --on-conflict skip '$conf/photo.png' >/dev/null &&
   ! compgen -G '$conf/photo-opt-1.png' >/dev/null"

# --- hardening -------------------------------------------------------------
# An empty option value must be an error, not a silent default.
check "empty --format value is refused" bash -c \
  "! '$EGOMAT' convert --format= '$conf/photo.png' >/dev/null 2>&1"
check "empty --quality value is refused" bash -c \
  "! '$EGOMAT' convert -f webp --quality= '$conf/photo.png' >/dev/null 2>&1"
check "empty --level value is refused" bash -c \
  "! '$EGOMAT' optimize --level= '$conf/photo.png' >/dev/null 2>&1"

# A suffix becomes part of the output name; a "/" in it would turn the
# name into a path and write outside the intended directory, and control
# characters would garble logs and dialogs.
check "convert refuses a suffix containing /" bash -c \
  "! '$EGOMAT' convert -f webp --suffix 'a/b' '$conf/photo.png' >/dev/null 2>&1"
check "optimize refuses a suffix containing /" bash -c \
  "! '$EGOMAT' optimize -l light --suffix 'a/b' '$conf/photo.png' >/dev/null 2>&1"
check "resize refuses a suffix containing /" bash -c \
  "! '$EGOMAT' resize 200 --suffix 'a/b' '$conf/photo.png' >/dev/null 2>&1"
check "convert refuses a suffix with a newline" bash -c \
  "! '$EGOMAT' convert -f webp --suffix \$(printf 'bad\\nname') '$conf/photo.png' >/dev/null 2>&1"
check "optimize refuses a suffix with a control character" bash -c \
  "! '$EGOMAT' optimize -l light --suffix \$(printf 'bad\\tname') '$conf/photo.png' >/dev/null 2>&1"

# A size is handed to the backends verbatim, so it must look like a size:
# at least one digit, only geometry characters, and bounded in length.
check "geometry without a digit is refused" bash -c \
  "! '$EGOMAT' resize '!!!' '$conf/photo.png' >/dev/null 2>&1"
check "overlong geometry is refused" bash -c \
  "! '$EGOMAT' resize \$(printf '9%.0s' {1..300}) '$conf/photo.png' >/dev/null 2>&1"
check "quality with too many digits is refused" bash -c \
  "! '$EGOMAT' convert -f webp --quality \$(printf '9%.0s' {1..40}) '$conf/photo.png' >/dev/null 2>&1"

check "leading-zero quality is not read as octal" bash -c \
  "'$EGOMAT' convert -f webp -q 08 -o '$conf/lz' '$conf/photo.png' >/dev/null 2>&1 &&
   test -s '$conf/lz/photo.webp'"

# resize writes the format the contents have, never the name: a png named
# "odd.exe" resizes to "odd-resized.png", so a non-image name is not
# echoed into a new file of that name.
check "resize does not echo a non-image name into the output" bash -c \
  "cp '$conf/photo.png' '$conf/odd.exe' &&
   '$EGOMAT' resize 100 '$conf/odd.exe' >/dev/null 2>&1 &&
   test -s '$conf/odd-resized.png' && ! test -e '$conf/odd-resized.exe'"
check "resize accepts -- after the options" bash -c \
  "'$EGOMAT' resize 100 -o '$conf/rout' -- '$conf/photo.png' >/dev/null 2>&1 &&
   test -s '$conf/rout/photo-resized.png'"

# The global --ui selector only accepts its documented values.
check "unknown --ui value is refused" bash -c \
  "! '$EGOMAT' --ui=telepathy version >/dev/null 2>&1"
check "empty --ui value is refused" bash -c \
  "! '$EGOMAT' --ui= version >/dev/null 2>&1"
check "--ui=none version runs" bash -c \
  "'$EGOMAT' --ui=none version >/dev/null 2>&1"

# A successful run must not leave egomat temporaries behind.
check "convert leaves no temporaries" bash -c \
  "! ls '$conf'/'.egomat-'* >/dev/null 2>&1"

# Two egomat runs racing for the same output name must both keep their
# output: the second one claims the next free name instead of clobbering.
conc="$TMP/concurrent"
mkdir -p -- "$conc"
cp "$conf/photo.png" "$conc/shared.png"
"$EGOMAT" convert -f webp "$conc/shared.png" >/dev/null 2>&1 &
p1=$!
"$EGOMAT" convert -f webp "$conc/shared.png" >/dev/null 2>&1 &
p2=$!
wait "$p1" "$p2"
check "concurrent converts keep both outputs" bash -c \
  "test -s '$conc/shared.webp' && test -s '$conc/shared-1.webp'"
check "concurrent convert leaves no temporaries" bash -c \
  "! ls '$conc'/'.egomat-'* >/dev/null 2>&1"

# --- untrusted names --------------------------------------------------------
# A file name is data, never a command. ImageMagick reads "@list" as a
# file of image names and takes the coder for a file from its extension
# ("payload.phps"), so a name like that must not decide what is read.
untrusted="$TMP/untrusted"
mkdir -p -- "$untrusted"
cp -- "$TMP/photo.png" "$untrusted/@photo.png"
cp -- "$TMP/photo.png" "$untrusted/msl:photo.png"
cp -- "$TMP/photo.png" "$untrusted/payload.phps"
check "a name starting with @ is read as a file" bash -c \
  "'$EGOMAT' convert -f webp -o '$untrusted/out' '$untrusted/@photo.png' >/dev/null 2>&1 &&
   test -s '$untrusted/out/@photo.webp'"
check "a name with a coder prefix is read as a file" bash -c \
  "'$EGOMAT' convert -f webp -o '$untrusted/out2' '$untrusted/msl:photo.png' >/dev/null 2>&1 &&
   test -s '$untrusted/out2/msl:photo.webp'"
check "a name with a scripting extension is read from its content" bash -c \
  "'$EGOMAT' convert -f webp -o '$untrusted/out3' '$untrusted/payload.phps' >/dev/null 2>&1 &&
   test -s '$untrusted/out3/payload.webp'"
check "info reads a name with a coder prefix" bash -c \
  "'$EGOMAT' info '$untrusted/msl:photo.png' | grep -q 'pixels .*: 640 480'"

# A symbolic link is optimized through its target: the link itself must
# survive the run.
ln -s -- "$TMP/photo.jpg" "$untrusted/link.jpg"
check "optimizing a symlink keeps the link" bash -c \
  "'$EGOMAT' optimize -l light --force '$untrusted/link.jpg' >/dev/null 2>&1 &&
   test -L '$untrusted/link.jpg'"

# A file name may carry escape sequences; they must not reach the
# terminal as escape sequences.
escname="$untrusted/$(printf 'esc\033[31mred.png')"
cp -- "$TMP/photo.png" "$escname"
check "log output drops control characters" bash -c \
  "'$EGOMAT' convert -f webp -o '$untrusted/out4' '$escname' >'$untrusted/log.txt' 2>&1;
   tr -d '\\033' <'$untrusted/log.txt' | cmp -s - '$untrusted/log.txt'"

# UTF-8-encoded C1 controls (e.g. U+009B CSI, U+0085 NEL) are stripped too.
c1name=$'c1\\xc2\\x9bname\\xc2\\x85.png'
cp "$TMP/photo.png" "$untrusted/$c1name"
check "log output drops C1 control characters" bash -c \
  "'$EGOMAT' convert -f webp -o '$untrusted/out-c1' '$untrusted/$c1name' >'$untrusted/c1.log' 2>&1;
   ! LC_ALL=C grep -q $'\\xc2\\x9b' '$untrusted/c1.log' &&
   ! LC_ALL=C grep -q $'\\xc2\\x85' '$untrusted/c1.log'"

# --- content detection -----------------------------------------------------
# What a file is comes from its contents; the name is only a hint. A name
# that disagrees with the contents gets a warning, and the contents win.
ident="$TMP/identity"
mkdir -p -- "$ident"
cp -- "$TMP/photo.png" "$ident/mis.jpg"
cp -- "$TMP/photo.jpg" "$ident/alias.jpeg"
printf 'this is just text, not an image at all\n' >"$ident/junk.jpg"
"$IM" "$TMP/photo.png" "$ident/shot.psd" 2>/dev/null

check "inputs are identified by their contents" bash -c \
  "'$EGOMAT' convert -f webp -o '$ident/out' '$ident/mis.jpg' >'$ident/mis.log' 2>&1 &&
   test -s '$ident/out/mis.webp'"
check "a mismatched name warns about both formats" bash -c \
  "grep -q 'contents are png but the name says jpg' '$ident/mis.log' &&
   grep -q '(treating it as png)' '$ident/mis.log'"
check "a matching alias name is not a mismatch" bash -c \
  "'$EGOMAT' convert -f webp -o '$ident/out2' '$ident/alias.jpeg' >'$ident/alias.log' 2>&1 &&
   ! grep -q 'contents are' '$ident/alias.log'"
check "resize writes the format the contents have" bash -c \
  "'$EGOMAT' resize 100 -o '$ident/rout' '$ident/mis.jpg' >/dev/null 2>&1 &&
   test -s '$ident/rout/mis-resized.png' && ! test -e '$ident/rout/mis-resized.jpg'"
check "info reports the format from the contents" bash -c \
  "'$EGOMAT' info '$ident/mis.jpg' | grep -q 'format .*: png'"
check "optimize warns when the name disagrees" bash -c \
  "cp -- '$ident/mis.jpg' '$ident/mis2.jpg' &&
   '$EGOMAT' optimize -l light '$ident/mis2.jpg' 2>&1 | grep -q 'contents are png'"
check "svg content is recognized behind a non-svg name" bash -c \
  "cp -- '$TMP/logo.svg' '$ident/drawing.txt' &&
   '$EGOMAT' convert -f webp '$ident/drawing.txt' 2>&1 | grep -q 'contents are svg'"
check "a file that is not a readable image is reported clearly" bash -c \
  "! '$EGOMAT' convert -f webp -o '$ident/out4' '$ident/junk.jpg' >'$ident/junk.log' 2>&1 &&
   grep -q 'not a readable image' '$ident/junk.log' &&
   ! test -e '$ident/out4/junk.webp'"
check "an unreadable input counts as a failure in the summary" bash -c \
  "'$EGOMAT' convert -f webp -o '$ident/out5' '$ident/junk.jpg' >'$ident/junk2.log' 2>&1;
   grep -q '1 file(s) failed' '$ident/junk2.log'"
check "dry run reports an unreadable input and writes nothing" bash -c \
  "! '$EGOMAT' convert --dry-run -f webp -o '$ident/out6' '$ident/junk.jpg' >'$ident/dry.log' 2>&1;
   grep -q 'not a readable image' '$ident/dry.log' && ! test -e '$ident/out6'"
check "resize refuses a format it cannot write" bash -c \
  "! '$EGOMAT' resize 100 -o '$ident/rout3' '$ident/shot.psd' >'$ident/psd.log' 2>&1 &&
   grep -q 'psd is not a supported image format' '$ident/psd.log' &&
   ! test -e '$ident/rout3'"

# --- conversion ------------------------------------------------------------
check "png -> webp" "$EGOMAT" convert -f webp "$TMP/photo.png"
check "webp exists" test -s "$TMP/photo.webp"

check "png -> jpg" "$EGOMAT" convert -f jpg "$TMP/photo.png"
check "jpg exists" test -s "$TMP/photo.jpg"

check "jpg -> png (no clobber)" "$EGOMAT" convert -f png "$TMP/photo.jpg"
check "jpg -> png wrote photo-1.png" test -s "$TMP/photo-1.png"

check "convert with resize" "$EGOMAT" convert -f webp -r 320 "$TMP/photo.png" -o "$TMP/out"
check "resized file exists" test -s "$TMP/out/photo.webp"

check "svg -> png" "$EGOMAT" convert -f png "$TMP/logo.svg"
check "svg raster exists" test -s "$TMP/logo.png"

check "same format does not overwrite" "$EGOMAT" convert -f png "$TMP/photo.png"
check "same format wrote -egomat" test -s "$TMP/photo-egomat.png"

check "batch conversion" "$EGOMAT" convert -f webp "$TMP/photo.png" "$TMP/photo.jpg"

# Multi-file runs prefix each log line with its position; a single-file
# run carries no tag.
check "batch convert tags each file" bash -c \
  "cp '$TMP/photo.png' '$TMP/p1.png' && cp '$TMP/photo.png' '$TMP/p2.png' &&
   '$EGOMAT' convert -f webp -o '$TMP/tagout' '$TMP/p1.png' '$TMP/p2.png' 2>&1 | grep -q '\[2/2\]'"
check "single-file convert carries no tag" bash -c \
  "! '$EGOMAT' convert -f webp -o '$TMP/tagout' '$TMP/p1.png' 2>&1 | grep -q '\[1/1\]'"
check "convert warns about quality on png" bash -c \
  "'$EGOMAT' convert --dry-run -f png -q 90 '$TMP/photo.png' 2>&1 | grep -q 'quality has no effect'"
check "convert stays quiet about quality on webp" bash -c \
  "! '$EGOMAT' convert --dry-run -f webp -q 90 '$TMP/photo.png' 2>&1 | grep -q 'quality has no effect'"

check "unknown format is refused" bash -c "! '$EGOMAT' convert -f nonsense '$TMP/photo.png'"
check "bad geometry is refused" bash -c "! '$EGOMAT' convert -f png -r 'abc!' '$TMP/photo.png'"

# --- verbose backend reporting ---------------------------------------------
# --verbose names the backend that handled each file and the reason behind
# every backend that failed or was skipped; without it the messages stay
# short and non-technical.
verb="$TMP/verbose"
mkdir -p -- "$verb"
check "verbose convert names the selected backend" bash -c \
  "'$EGOMAT' convert --verbose -f webp -o '$verb' '$TMP/photo.png' 2>&1 | grep -q 'egomat: .*backend: '"
check "verbose resize names the selected backend" bash -c \
  "'$EGOMAT' resize --verbose 120 -o '$verb' '$TMP/photo.png' 2>&1 | grep -q 'egomat: .*backend: '"
check "default output carries no backend chatter" bash -c \
  "! '$EGOMAT' convert -f webp -o '$verb' '$TMP/photo.png' 2>&1 | grep -q 'backend'"
printf '\211PNG\r\n\032\nthis is not a decodable body\n' >"$verb/broken.png"
# The PNG signature is intact, so the file reaches the backends as a png
# and the failure is theirs to report: a file with no known signature at
# all is reported as not a readable image before any backend runs.
check "verbose convert reports the backend errors" bash -c \
  "'$EGOMAT' convert --verbose -f webp -o '$verb/out' '$verb/broken.png' >'$verb/broken.log' 2>&1; \
   [ \$? -eq 1 ] && grep -q 'failed:' '$verb/broken.log' && \
   grep -q 'could not convert' '$verb/broken.log'"
check "default failure keeps a concise message" bash -c \
  "'$EGOMAT' convert -f webp -o '$verb/out' '$verb/broken.png' >'$verb/broken2.log' 2>&1; \
   [ \$? -eq 1 ] && grep -q 'could not convert' '$verb/broken2.log' && \
   ! grep -q 'backend' '$verb/broken2.log'"

# A backend that runs and fails must hand its own diagnostic to the verbose
# report, and a backend that is not tried must say why.
VBIN="$TMP/verb-bin"
mkdir -p -- "$VBIN"
cat >"$VBIN/magick" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = -list ] && [ "$2" = format ]; then
  printf '%s\n' '   Format  Module    Mode  Description' \
    '      JPG* JPEG      rw-   JPEG stub' \
    '      PNG* PNG       rw-   PNG stub' \
    '     WEBP* WEBP      rw-   WebP stub'
  exit 0
fi
printf '%s\n' 'stub: encode delegate refused this image' >&2
exit 1
EOF
chmod +x "$VBIN/magick"
check "verbose shows the failing backend's own error" bash -c \
  "env PATH='$VBIN:$PATH' '$EGOMAT' convert --verbose -f webp -o '$verb/stub' '$TMP/photo.png' 2>&1 | \
   grep -q 'failed: stub: encode delegate refused this image'"
check "verbose explains why a backend was skipped" bash -c \
  "env PATH='$VBIN:$PATH' '$EGOMAT' convert --verbose -f webp -r 320 -o '$verb/stub2' '$TMP/photo.png' 2>&1 | \
   grep -q 'skipped: does not support --resize'"

# --- unusual paths ---------------------------------------------------------
mkdir -p -- "$TMP/space dir"
unusual="$TMP/space dir/odd [x] 'image'.png"
cp -- "$TMP/photo.png" "$unusual"
check "path with spaces and punctuation converts" "$EGOMAT" convert -f webp -- "$unusual"
check "converted unusual path exists" test -s "$TMP/space dir/odd [x] 'image'.webp"
dashdir="$TMP/leading-dash"
mkdir -p -- "$dashdir"
cp -- "$TMP/photo.png" "$dashdir/-odd image.png"
check "leading-dash filename is accepted after --" bash -c \
  "cd '$dashdir' && '$EGOMAT' info -- '-odd image.png'"
check "leading-dash filename converts" bash -c \
  "cd '$dashdir' && '$EGOMAT' convert -f webp -- '-odd image.png'"
check "converted leading-dash file exists" test -s "$dashdir/-odd image.webp"

# --- recursive directory input ---------------------------------------------
tree="$TMP/tree"
mkdir -p -- "$tree/sub/deep" "$tree/only-text" "$tree/.hidden" "$TMP/outside"
cp -- "$TMP/photo.png" "$tree/a.png"
cp -- "$TMP/photo.jpg" "$tree/sub/b.jpg"
cp -- "$TMP/photo.png" "$tree/sub/deep/c.png"
cp -- "$TMP/photo.png" "$tree/sub/with space [x].png"
nlname=$'nl\nname.png'
cp -- "$TMP/photo.png" "$tree/$nlname"
nlout="$TMP/tree-out/nl"$'\n'"name.webp"
printf 'notes\n'  >"$tree/notes.txt"
printf 'readme\n' >"$tree/sub/readme.md"
printf 'info\n'   >"$tree/only-text/info.txt"
cp -- "$TMP/photo.png" "$tree/.hidden/h.png"
cp -- "$TMP/photo.png" "$tree/.h.png"
cp -- "$TMP/photo.png" "$TMP/outside/escape.png"
ln -s -- "$TMP/outside" "$tree/linked-dir"

check "directory without --recursive is refused" bash -c \
  "! '$EGOMAT' convert -f webp '$tree' >/dev/null 2>&1"
check "directory refusal suggests --recursive" bash -c \
  "'$EGOMAT' convert -f webp '$tree' 2>&1 | grep -q 'use --recursive'"
check "recursive convert processes nested images" \
  "$EGOMAT" convert -f webp --recursive -o "$TMP/tree-out" "$tree"
check "recursive convert wrote the nested outputs" bash -c \
  "test -s '$TMP/tree-out/a.webp' && test -s '$TMP/tree-out/b.webp' &&
   test -s '$TMP/tree-out/c.webp' && test -s '$TMP/tree-out/with space [x].webp'"
check "recursive convert handles newlines in file names" test -s "$nlout"
check "recursive convert writes one output per image" bash -c \
  "n=0; for f in '$TMP/tree-out'/*; do [ -f \"\$f\" ] && n=\$((n+1)); done; [ \"\$n\" -eq 5 ]"
check "recursive convert reports skipped inputs in the summary" bash -c \
  "'$EGOMAT' convert -f webp --recursive -o '$TMP/tree-out2' '$tree' 2>&1 | grep -q '3 input(s) skipped'"
check "skipped inputs are reported separately from failures" bash -c \
  "! '$EGOMAT' convert -f webp --recursive -o '$TMP/tree-out3' '$tree' 2>&1 | grep -q 'failed'"
check "skip notices name the skipped file" bash -c \
  "'$EGOMAT' convert -f webp --recursive -o '$TMP/tree-out4' '$tree' 2>&1 | grep -q 'notes.txt'"
check "recursive walk ignores hidden entries" bash -c \
  "! test -e '$TMP/tree-out4/.h.webp' && ! test -e '$TMP/tree-out4/h.webp'"
check "recursive walk does not follow directory symlinks" bash -c \
  "! test -e '$TMP/tree-out4/escape.webp'"

# A wildcard character in a file name must not be handed to ImageMagick 6
# unguarded (it would expand the name itself), and the temporary link
# used instead must resolve from a subdirectory too.
check "info reads pixels for a bracketed name in a subdirectory" bash -c \
  "'$EGOMAT' info '$tree/sub/with space [x].png' | grep -q 'pixels .*: 640 480'"
check "convert handles a bracketed name in a subdirectory" bash -c \
  "'$EGOMAT' convert -f webp -o '$TMP/brackets' '$tree/sub/with space [x].png' >/dev/null 2>&1 &&
   test -s '$TMP/brackets/with space [x].webp'"
check "optimize handles a bracketed name in a subdirectory" bash -c \
  "'$EGOMAT' optimize -l light --force -o '$TMP/brackets-opt' '$tree/sub/with space [x].png' >/dev/null 2>&1 &&
   test -s '$TMP/brackets-opt/with space [x].png'"

# find must not mistake a directory name for the start of an expression.
check "recursive convert walks a find-expression directory name" bash -c \
  "mkdir -p '$TMP/paren/(' && cp '$TMP/photo.png' '$TMP/paren/(/p.png' &&
   '$EGOMAT' convert -f webp --recursive -o '$TMP/paren-out' '$TMP/paren/(' >/dev/null 2>&1 &&
   test -s '$TMP/paren-out/p.webp'"

# --- odd file names ---------------------------------------------------------
# Relative names that begin with a dash must not be parsed as options by the
# backends, and a dashed directory must still be walked with --recursive.
dashdir="$TMP/-dashed"
mkdir -p -- "$dashdir"
cp -- "$TMP/photo.png" "$dashdir/inner.png"
cp -- "$TMP/photo.png" "$TMP/-dash.png"
check "info reads a dashed file name" bash -c \
  "cd '$TMP' && '$EGOMAT' info -- -dash.png | grep -q 'pixels'"
check "convert handles a dashed file name" bash -c \
  "cd '$TMP' && '$EGOMAT' convert -f webp -- -dash.png && test -s -dash.webp"
check "optimize accepts a dashed file name" bash -c \
  "cd '$TMP' && '$EGOMAT' optimize -l light -- -dash.png && test -s -dash.png"
check "recursive convert walks a dashed directory" bash -c \
  "cd '$TMP' && '$EGOMAT' convert -f webp --recursive -- -dashed && test -s -dashed/inner.webp"
check "recursive optimize walks a dashed directory" bash -c \
  "cd '$TMP' && '$EGOMAT' optimize -l light --recursive -- -dashed && test -s -dashed/inner.png"
rm -f -- "$TMP/-dash.png" "$TMP/-dash.webp" "$TMP/-dashed/inner.webp"
check "recursive convert of an all-text directory succeeds" bash -c \
  "'$EGOMAT' convert -f webp --recursive -o '$TMP/tree-text' '$tree/only-text' 2>&1 | grep -q '1 input(s) skipped'"
check "recursive run with no images warns" bash -c \
  "'$EGOMAT' convert -f webp --recursive '$tree/only-text' 2>&1 | grep -q 'no image files found'"
check "explicit non-image file still fails" bash -c \
  "! '$EGOMAT' convert -f webp '$tree/notes.txt' >/dev/null 2>&1"
check "recursive dry run writes nothing" bash -c \
  "'$EGOMAT' convert --dry-run -f webp --recursive -o '$TMP/tree-dry' '$tree' >/dev/null 2>&1 &&
   ! test -e '$TMP/tree-dry'"
check "recursive dry run lists the plan and the skips" bash -c \
  "'$EGOMAT' convert --dry-run -f webp --recursive -o '$TMP/tree-dry' '$tree' | grep -q 'would convert' &&
   '$EGOMAT' convert --dry-run -f webp --recursive -o '$TMP/tree-dry' '$tree' | grep -q 'would skip'"
check "recursive resize processes nested images" bash -c \
  "'$EGOMAT' resize 100 --recursive -o '$TMP/tree-resized' '$tree' >/dev/null 2>&1 &&
   test -s '$TMP/tree-resized/b-resized.jpg' && test -s '$TMP/tree-resized/c-resized.png'"
check "recursive optimize accepts directories" \
  "$EGOMAT" optimize -l light --recursive -o "$TMP/tree-opt" -s -opt "$tree"
check "recursive optimize reports skipped inputs" bash -c \
  "'$EGOMAT' optimize -l light --recursive -o '$TMP/tree-opt2' -s -opt '$tree' 2>&1 | grep -q 'input(s) skipped'"

# --- file lists ------------------------------------------------------------
lists="$TMP/lists"
mkdir -p -- "$lists"
cp -- "$TMP/photo.png" "$lists/a.png"
cp -- "$TMP/photo.jpg" "$lists/b.jpg"
cp -- "$TMP/photo.png" "$lists/c.png"
nulname=$'nul\nlist.png'
cp -- "$TMP/photo.png" "$lists/$nulname"
printf '%s\n' "$lists/a.png" '' "$lists/b.jpg" >"$lists/paths.txt"
printf '%s\0' "$lists/a.png" "$lists/$nulname" >"$lists/paths0.txt"
nulout="$lists/out5/nul"$'\n'"list.webp"

check "files-from converts the listed files" bash -c \
  "'$EGOMAT' convert -f webp --files-from '$lists/paths.txt' -o '$lists/out1' >/dev/null &&
   test -s '$lists/out1/a.webp' && test -s '$lists/out1/b.webp'"
check "files-from ignores blank lines" bash -c \
  "n=0; for f in '$lists/out1'/*; do [ -f \"\$f\" ] && n=\$((n+1)); done; [ \"\$n\" -eq 2 ]"
check "files-from mixes with command-line inputs" bash -c \
  "'$EGOMAT' convert -f webp --files-from '$lists/paths.txt' '$lists/c.png' -o '$lists/out2' >/dev/null &&
   test -s '$lists/out2/a.webp' && test -s '$lists/out2/b.webp' && test -s '$lists/out2/c.webp'"
check "files-from accepts the = form" bash -c \
  "'$EGOMAT' convert -f webp --files-from='$lists/paths.txt' -o '$lists/out3' >/dev/null &&
   test -s '$lists/out3/a.webp'"
check "files-from - reads standard input" bash -c \
  "printf '%s\n' '$lists/a.png' | '$EGOMAT' convert -f webp --files-from - -o '$lists/out4' >/dev/null &&
   test -s '$lists/out4/a.webp'"
check "files-from0 handles newlines in file names" bash -c \
  "'$EGOMAT' convert -f webp --files-from0 '$lists/paths0.txt' -o '$lists/out5' >/dev/null &&
   test -s '$lists/out5/a.webp'"
check "files-from0 output keeps the newline name" test -s "$nulout"
check "file lists work for optimize" bash -c \
  "'$EGOMAT' optimize --dry-run --files-from '$lists/paths.txt' | grep -q 'a.png'"
check "file lists work for resize" bash -c \
  "'$EGOMAT' resize 100 --dry-run --files-from '$lists/paths.txt' | grep -q 'a-resized.png'"
check "file lists work for info" bash -c \
  "'$EGOMAT' info --files-from '$lists/paths.txt' | grep -q 'a.png'"
check "file list entries honour --recursive" bash -c \
  "printf '%s\n' '$tree' >'$lists/dir.txt' &&
   '$EGOMAT' convert -f webp --recursive --dry-run --files-from '$lists/dir.txt' | grep -q 'would convert'"
check "file list dry run writes nothing" bash -c \
  "'$EGOMAT' convert --dry-run -f webp --files-from '$lists/paths.txt' -o '$lists/out8' >/dev/null &&
   ! test -e '$lists/out8'"
check "file list dry run shows every file" bash -c \
  "[ \"\$('$EGOMAT' convert --dry-run -f webp --files-from '$lists/paths.txt' | grep -c 'would convert')\" -eq 2 ]"
printf '%s\n' "$lists/a.png" "$lists/missing.png" >"$lists/mixed.txt"
check "file list keeps going after a missing entry" bash -c \
  "! '$EGOMAT' convert -f webp --files-from '$lists/mixed.txt' -o '$lists/out9' >/dev/null 2>&1 &&
   test -s '$lists/out9/a.webp'"
check "missing file list is refused" bash -c \
  "! '$EGOMAT' convert -f webp --files-from '$lists/nope.txt' -o '$lists/out6' >/dev/null 2>&1"
check "missing file list processes nothing" bash -c \
  "! test -e '$lists/out6'"
check "directory as file list is refused" bash -c \
  "! '$EGOMAT' convert -f webp --files-from '$lists' >/dev/null 2>&1"
check "files-from without a value is refused" bash -c \
  "! '$EGOMAT' convert -f webp --files-from >/dev/null 2>&1"
check "empty files-from value is refused" bash -c \
  "! '$EGOMAT' convert -f webp --files-from= >/dev/null 2>&1"
check "standard input can only be listed once" bash -c \
  "! printf '%s\n' '$lists/a.png' | '$EGOMAT' convert -f webp --files-from - --files-from - -o '$lists/out7' >/dev/null 2>&1"

# --- fail fast -------------------------------------------------------------
ff="$TMP/failfast"
mkdir -p -- "$ff"
cp -- "$TMP/photo.png" "$ff/a.png"
cp -- "$TMP/photo.jpg" "$ff/b.jpg"
printf '%s\n' "$ff/a.png" "$ff/missing.png" "$ff/b.jpg" >"$ff/list.txt"
printf '%s\n' "$ff/missing.png" "$ff/a.png" >"$ff/list-first.txt"

check "batch keeps going after a failure by default" bash -c \
  "! '$EGOMAT' convert -f webp --files-from '$ff/list.txt' -o '$ff/all' >/dev/null 2>&1 &&
   test -s '$ff/all/a.webp' && test -s '$ff/all/b.webp'"
check "fail-fast stops at the first failure" bash -c \
  "! '$EGOMAT' convert -f webp --fail-fast --files-from '$ff/list.txt' -o '$ff/stop' >/dev/null 2>&1 &&
   test -s '$ff/stop/a.webp' && ! test -e '$ff/stop/b.webp'"
check "fail-fast stops before the first success too" bash -c \
  "! '$EGOMAT' convert -f webp --fail-fast --files-from '$ff/list-first.txt' -o '$ff/stop-first' >/dev/null 2>&1 &&
   ! test -e '$ff/stop-first'"
check "fail-fast names the unprocessed inputs" bash -c \
  "'$EGOMAT' convert -f webp --fail-fast --files-from '$ff/list.txt' -o '$ff/msg' >/dev/null 2>'$ff/err.txt';
   grep -q '1 input(s) not processed' '$ff/err.txt'"
check "fail-fast dry run writes nothing" bash -c \
  "! '$EGOMAT' convert --dry-run --fail-fast -f webp --files-from '$ff/list.txt' -o '$ff/dry' >/dev/null 2>&1 &&
   ! test -e '$ff/dry'"
mkdir -p -- "$ff/tree"
cp -- "$TMP/photo.png" "$ff/tree/p.png"
printf 'not an image\n' >"$ff/tree/notes.txt"
check "skipped inputs do not trigger fail-fast" bash -c \
  "'$EGOMAT' convert -f webp --fail-fast --recursive -o '$ff/tree-out' '$ff/tree' >/dev/null 2>&1 &&
   test -s '$ff/tree-out/p.webp'"
check "fail-fast works for optimize" bash -c \
  "! '$EGOMAT' optimize --fail-fast --files-from '$ff/list-first.txt' -o '$ff/opt' >/dev/null 2>&1 &&
   ! test -e '$ff/opt/a.png'"
check "fail-fast works for resize" bash -c \
  "! '$EGOMAT' resize 30 --fail-fast --files-from '$ff/list-first.txt' -o '$ff/rs' >/dev/null 2>&1 &&
   ! test -e '$ff/rs/a.png'"
check "help mentions --fail-fast" bash -c \
  "'$EGOMAT' help convert | grep -q -- '--fail-fast' &&
   '$EGOMAT' help optimize | grep -q -- '--fail-fast' &&
   '$EGOMAT' help resize | grep -q -- '--fail-fast'"
check "bash completion suggests --fail-fast" bash -c "
  source '$ROOT/share/completions/egomat.bash'
  COMP_WORDS=(egomat convert --fail); COMP_CWORD=2
  _egomat_complete
  [[ \" \${COMPREPLY[*]} \" == *--fail-fast* ]]"

# --- progress line ----------------------------------------------------------
# Batches of more than one file draw a one-line progress display on
# standard error while each file is being worked on. It appears on a
# terminal (or with EGOMAT_PROGRESS=on), stays out of redirected output
# and --quiet, and --no-progress turns it off explicitly.
prg="$TMP/progress"
mkdir -p -- "$prg"
cp -- "$TMP/photo.png" "$prg/a.png"
cp -- "$TMP/photo.png" "$prg/b.png"

check "progress is hidden when output is redirected" bash -c \
  "'$EGOMAT' convert -f webp -o '$prg/out1' '$prg/a.png' '$prg/b.png' >/dev/null 2>'$prg/err1.txt' &&
   ! grep -q $'\\033' '$prg/err1.txt' && ! grep -q $'\\r' '$prg/err1.txt'"
check "progress line appears when forced on" bash -c \
  "EGOMAT_PROGRESS=on '$EGOMAT' convert -f webp -o '$prg/out2' '$prg/a.png' '$prg/b.png' >/dev/null 2>'$prg/err2.txt' &&
   out=\$(cat '$prg/err2.txt') &&
   [[ \$out == *\$'\\r'\"[1/2]\"* ]] && [[ \$out == *\$'\\r'\"[2/2]\"* ]] &&
   [[ \$out == *\$'\\033[K'* ]]"
check "progress line is erased before each message" bash -c \
  "out=\$(cat '$prg/err2.txt') && [[ \$out == *\$'\\033'\"[Kegomat: \"* ]]"
check "--no-progress turns the progress line off" bash -c \
  "EGOMAT_PROGRESS=on '$EGOMAT' convert -f webp --no-progress -o '$prg/out3' '$prg/a.png' '$prg/b.png' >/dev/null 2>'$prg/err3.txt' &&
   ! grep -q $'\\033' '$prg/err3.txt'"
check "--quiet suppresses the progress line" bash -c \
  "EGOMAT_PROGRESS=on '$EGOMAT' convert -f webp --quiet -o '$prg/out4' '$prg/a.png' '$prg/b.png' >/dev/null 2>'$prg/err4.txt' &&
   ! grep -q $'\\033' '$prg/err4.txt'"
check "a single file draws no progress line" bash -c \
  "EGOMAT_PROGRESS=on '$EGOMAT' convert -f webp -o '$prg/out5' '$prg/a.png' >/dev/null 2>'$prg/err5.txt' &&
   ! grep -q $'\\033' '$prg/err5.txt'"
check "progress works for optimize and resize" bash -c \
  "EGOMAT_PROGRESS=on '$EGOMAT' optimize -l light -o '$prg/opt' '$prg/a.png' '$prg/b.png' >/dev/null 2>'$prg/eo.txt' &&
   grep -q $'\\033' '$prg/eo.txt' &&
   EGOMAT_PROGRESS=on '$EGOMAT' resize 32 -o '$prg/rs' '$prg/a.png' '$prg/b.png' >/dev/null 2>'$prg/er.txt' &&
   grep -q $'\\033' '$prg/er.txt'"
escname=$'esc\033[31m.png'
cp -- "$TMP/photo.png" "$prg/$escname"
check "progress line sanitizes hostile file names" bash -c \
  "EGOMAT_PROGRESS=on '$EGOMAT' convert -f webp -o '$prg/esc-out' -- '$prg/$escname' >/dev/null 2>'$prg/err6.txt' &&
   out=\$(cat '$prg/err6.txt') && [[ \$out != *\$'\\033'\"[31m\"* ]] && [[ \$out == *\"esc\"* ]]"
check "dry-run plan lines clear the progress line first" bash -c \
  "EGOMAT_PROGRESS=on '$EGOMAT' convert --dry-run -f webp '$prg/a.png' '$prg/b.png' >'$prg/dry.txt' 2>&1 &&
   out=\$(cat '$prg/dry.txt') && [[ \$out == *\$'\\033'\"[Kwould \"* ]]"
if command -v script >/dev/null 2>&1; then
  check "progress appears on a terminal" bash -c \
    "script -qec \"'$EGOMAT' convert -f webp -o '$prg/tty' '$prg/a.png' '$prg/b.png'\" /dev/null >'$prg/tty.txt' 2>&1 &&
     grep -q $'\\033' '$prg/tty.txt'"
  check "--no-progress keeps a terminal clean" bash -c \
    "script -qec \"'$EGOMAT' convert -f webp --no-progress -o '$prg/tty2' '$prg/a.png' '$prg/b.png'\" /dev/null >'$prg/tty2.txt' 2>&1 &&
     ! grep -q $'\\033' '$prg/tty2.txt'"
fi
check "help mentions --no-progress" bash -c \
  "'$EGOMAT' help convert | grep -q -- '--no-progress' &&
   '$EGOMAT' help optimize | grep -q -- '--no-progress' &&
   '$EGOMAT' help resize | grep -q -- '--no-progress'"
check "bash completion suggests --no-progress" bash -c "
  source '$ROOT/share/completions/egomat.bash'
  COMP_WORDS=(egomat convert --no-pro); COMP_CWORD=2
  _egomat_complete
  [[ \" \${COMPREPLY[*]} \" == *--no-progress* ]]"

# --- configuration file ------------------------------------------------------
# The XDG configuration file holds the everyday defaults of convert,
# optimize, and resize: format, quality, level, output-dir, on-conflict,
# backup, keep-metadata, jobs, and progress. Values are read as data (never
# sourced), flags win over the file, and an invalid line stops the command
# with the file name and line number before anything is written.
cfgd="$TMP/config"
cfg="$cfgd/file"
mkdir -p -- "$cfgd/out"
cp -- "$TMP/photo.png" "$cfgd/a.png"

cat >"$cfg" <<'EOF'
# egomat configuration
format = webp
quality = 82

# alias spelling and quotes work
on_conflict = "rename"
jobs = 4
EOF
check "config format supplies the target format" bash -c \
  "env EGOMAT_CONFIG='$cfg' '$EGOMAT' convert '$cfgd/a.png' >/dev/null 2>&1 && test -s '$cfgd/a.webp'"
check "config quality appears in the plan" bash -c \
  "env EGOMAT_CONFIG='$cfg' '$EGOMAT' convert --dry-run '$cfgd/a.png' 2>&1 | grep -q 'quality 82'"
check "a flag overrides the config value" bash -c \
  "env EGOMAT_CONFIG='$cfg' '$EGOMAT' convert --dry-run -q 90 '$cfgd/a.png' 2>&1 | grep -q 'quality 90'"
check "config jobs is accepted" bash -c \
  "env EGOMAT_CONFIG='$cfg' '$EGOMAT' convert --dry-run '$cfgd/a.png' >/dev/null 2>&1"
check "config --config global option works" bash -c \
  "env -u EGOMAT_CONFIG '$EGOMAT' --config '$cfg' convert --dry-run '$cfgd/a.png' 2>&1 | grep -q 'quality 82'"

check "config keep-metadata appears in the plan" bash -c \
  "printf 'format = webp\\nkeep-metadata = yes\\n' >'$cfgd/keep' && env EGOMAT_CONFIG='$cfgd/keep' '$EGOMAT' convert --dry-run '$cfgd/a.png' 2>&1 | grep -q 'keep metadata'"
check "config output-dir receives the output" bash -c \
  "printf 'format = webp\\noutput-dir = %s\\n' '$cfgd/cfgout' >'$cfgd/outdir' && env EGOMAT_CONFIG='$cfgd/outdir' '$EGOMAT' convert '$cfgd/a.png' >/dev/null 2>&1 && test -s '$cfgd/cfgout/a.webp'"
check "config output-dir ~ expands to the home directory" bash -c \
  "printf 'format = webp\\noutput-dir = ~/egomat-cfg-test\\n' >'$cfgd/tilde' && plan=\$(env EGOMAT_CONFIG='$cfgd/tilde' '$EGOMAT' convert --dry-run '$cfgd/a.png' 2>&1) && [[ \$plan == *\"\$HOME/egomat-cfg-test/a.webp\"* ]]"

# a.webp already exists from the format test above; a skip policy from the
# file must leave it untouched.
before_ino=$(stat -c %i -- "$cfgd/a.webp")
printf 'format = webp\non-conflict = skip\n' >"$cfgd/skip"
check "config on-conflict skip leaves the target alone" bash -c \
  "env EGOMAT_CONFIG='$cfgd/skip' '$EGOMAT' convert '$cfgd/a.png' 2>&1 | grep -q 'skipped (target exists'"
check "config skip did not replace the output" bash -c \
  "[ \"\$(stat -c %i -- '$cfgd/a.webp')\" = '$before_ino' ]"

check "config level sets the optimization level" bash -c \
  "printf 'level = aggressive\\n' >'$cfgd/level' && env EGOMAT_CONFIG='$cfgd/level' '$EGOMAT' optimize --dry-run '$cfgd/a.png' 2>&1 | grep -q 'level aggressive'"
check "config optimize -l flag overrides the file" bash -c \
  "env EGOMAT_CONFIG='$cfgd/level' '$EGOMAT' optimize --dry-run -l light '$cfgd/a.png' 2>&1 | grep -q 'level light'"

# A no-op optimizer stands in for the real ones so the replacement is
# deterministic (--force replaces even a not-smaller candidate).
cfgfake="$cfgd/fakebin"
mkdir -p -- "$cfgfake"
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$cfgfake/oxipng"
chmod +x "$cfgfake/oxipng"
printf 'backup = yes\n' >"$cfgd/backup"
check "config backup keeps an original copy" bash -c \
  "env PATH='$cfgfake':\"\$PATH\" EGOMAT_CONFIG='$cfgd/backup' '$EGOMAT' optimize -l light --force '$cfgd/a.png' >/dev/null 2>&1 && test -s '$cfgd/a.png.egomat-orig'"

check "config progress=on draws the progress line" bash -c \
  "printf 'progress = on\\n' >'$cfgd/progress' && cp '$TMP/photo.png' '$cfgd/b.png' && env -u EGOMAT_PROGRESS EGOMAT_CONFIG='$cfgd/progress' '$EGOMAT' convert -f webp -o '$cfgd/pout' '$cfgd/a.png' '$cfgd/b.png' >/dev/null 2>'$cfgd/err.txt' && grep -q $'\\033' '$cfgd/err.txt'"
check "the environment beats the config progress setting" bash -c \
  "env EGOMAT_CONFIG='$cfgd/progress' EGOMAT_PROGRESS=off '$EGOMAT' convert -f webp -o '$cfgd/pout2' '$cfgd/a.png' '$cfgd/b.png' >/dev/null 2>'$cfgd/err2.txt' && ! grep -q $'\\033' '$cfgd/err2.txt'"

# Invalid settings stop the run before any file is touched.
cfgbad="$cfgd/bad"
printf 'frobnicate = 1\n' >"$cfgbad"
check "unknown config key exits 2 with file and line" bash -c \
  "env EGOMAT_CONFIG='$cfgbad' '$EGOMAT' convert '$cfgd/a.png' >/dev/null 2>'$cfgd/e1.txt'; [ \$? -eq 2 ] && grep -q 'configuration file $cfgbad, line 1' '$cfgd/e1.txt' && grep -q 'frobnicate' '$cfgd/e1.txt'"
printf 'quality = abc\n' >"$cfgbad"
check "invalid config quality exits 2 with the line number" bash -c \
  "env EGOMAT_CONFIG='$cfgbad' '$EGOMAT' convert '$cfgd/a.png' >/dev/null 2>'$cfgd/e2.txt'; [ \$? -eq 2 ] && grep -q 'line 1: quality must be a number' '$cfgd/e2.txt'"
printf 'level = maximum force\n' >"$cfgbad"
check "invalid config level exits 2" bash -c \
  "env EGOMAT_CONFIG='$cfgbad' '$EGOMAT' optimize '$cfgd/a.png' >/dev/null 2>'$cfgd/e3.txt'; [ \$? -eq 2 ] && grep -q 'line 1: level must be one of' '$cfgd/e3.txt'"
printf 'backup = maybe\n' >"$cfgbad"
check "invalid config boolean exits 2" bash -c \
  "env EGOMAT_CONFIG='$cfgbad' '$EGOMAT' optimize '$cfgd/a.png' >/dev/null 2>'$cfgd/e4.txt'; [ \$? -eq 2 ] && grep -q 'line 1: backup expects yes or no' '$cfgd/e4.txt'"
printf 'progress = sometimes\n' >"$cfgbad"
check "invalid config progress exits 2" bash -c \
  "env EGOMAT_CONFIG='$cfgbad' '$EGOMAT' convert '$cfgd/a.png' >/dev/null 2>'$cfgd/e5.txt'; [ \$? -eq 2 ] && grep -q 'line 1: progress must be one of' '$cfgd/e5.txt'"
printf 'format = webp\nformat = jpg\n' >"$cfgbad"
check "a config key set twice exits 2" bash -c \
  "env EGOMAT_CONFIG='$cfgbad' '$EGOMAT' convert '$cfgd/a.png' >/dev/null 2>'$cfgd/e6.txt'; [ \$? -eq 2 ] && grep -q 'line 2: \"format\" is set more than once' '$cfgd/e6.txt'"
printf 'format = \$(touch $cfgd/pwned)\n' >"$cfgbad"
check "config values are data, never shell code" bash -c \
  "env EGOMAT_CONFIG='$cfgbad' '$EGOMAT' convert '$cfgd/a.png' >/dev/null 2>'$cfgd/e7.txt'; [ \$? -eq 2 ] && ! test -e '$cfgd/pwned' && grep -q 'line 1' '$cfgd/e7.txt'"
printf 'format webp\n' >"$cfgbad"
check "a config line without = exits 2" bash -c \
  "env EGOMAT_CONFIG='$cfgbad' '$EGOMAT' convert '$cfgd/a.png' >/dev/null 2>'$cfgd/e8.txt'; [ \$? -eq 2 ] && grep -q 'line 1: expected \"key = value\"' '$cfgd/e8.txt'"
check "an explicitly named missing config file exits 2" bash -c \
  "env EGOMAT_CONFIG='$cfgd/nope' '$EGOMAT' convert '$cfgd/a.png' >/dev/null 2>'$cfgd/e9.txt'; [ \$? -eq 2 ] && grep -q 'configuration file not found' '$cfgd/e9.txt'"
check "help documents the configuration file" bash -c \
  "'$EGOMAT' help | grep -q 'Configuration:' && '$EGOMAT' help convert | grep -q 'configuration file'"
check "bash completion suggests --config" bash -c "
  source '$ROOT/share/completions/egomat.bash'
  COMP_WORDS=(egomat --con); COMP_CWORD=1
  _egomat_complete
  [[ \" \${COMPREPLY[*]} \" == *--config* ]]"

# --- named presets and precedence -------------------------------------------
# A preset is a "key = value" file in $XDG_CONFIG_HOME/egomat/presets/NAME,
# read on top of the configuration file and below the command-line flags
# (flags > preset > user defaults > built-in defaults). Nothing is applied
# without --preset, and a missing or invalid preset stops the run before
# any file is touched.
pdir="$cfgd/xdg/egomat/presets"
mkdir -p -- "$pdir"
printf 'quality = 60\n' >"$pdir/alt"
printf 'format = png\nquality = 55\n' >"$pdir/png55"
printf 'level = aggressive\n' >"$pdir/agg"
cp -- "$TMP/photo.png" "$cfgd/c.png"

check "the preset overrides the configuration file" bash -c \
  "env XDG_CONFIG_HOME='$cfgd/xdg' EGOMAT_CONFIG='$cfg' '$EGOMAT' convert --dry-run --preset alt '$cfgd/c.png' 2>&1 | grep -q 'quality 60'"
check "a flag overrides the preset" bash -c \
  "env XDG_CONFIG_HOME='$cfgd/xdg' EGOMAT_CONFIG='$cfg' '$EGOMAT' convert --dry-run --preset alt -q 90 '$cfgd/c.png' 2>&1 | grep -q 'quality 90'"
check "the preset overrides the configured format" bash -c \
  "env XDG_CONFIG_HOME='$cfgd/xdg' EGOMAT_CONFIG='$cfg' '$EGOMAT' convert --dry-run --preset png55 '$cfgd/c.png' 2>&1 | grep -q 'format png'"
check "nothing is applied without --preset" bash -c "
  plan=\$(env XDG_CONFIG_HOME='$cfgd/xdg' EGOMAT_CONFIG='$cfg' '$EGOMAT' convert --dry-run '$cfgd/c.png' 2>&1)
  [[ \$plan == *'quality 82'* && \$plan != *'quality 60'* ]]"
check "the --preset=NAME form works" bash -c \
  "env XDG_CONFIG_HOME='$cfgd/xdg' EGOMAT_CONFIG='$cfg' '$EGOMAT' convert --dry-run --preset=alt '$cfgd/c.png' 2>&1 | grep -q 'quality 60'"
check "a real conversion uses the preset" bash -c \
  "env XDG_CONFIG_HOME='$cfgd/xdg' EGOMAT_CONFIG='$cfg' '$EGOMAT' convert --preset alt '$cfgd/c.png' >/dev/null 2>&1 && test -s '$cfgd/c.webp'"
check "optimize takes --preset" bash -c \
  "env XDG_CONFIG_HOME='$cfgd/xdg' EGOMAT_CONFIG='$cfg' '$EGOMAT' optimize --dry-run --preset agg '$cfgd/c.png' 2>&1 | grep -q 'level aggressive'"
check "resize takes --preset" bash -c \
  "env XDG_CONFIG_HOME='$cfgd/xdg' EGOMAT_CONFIG='$cfg' '$EGOMAT' resize 64 --dry-run --preset alt '$cfgd/c.png' 2>&1 | grep -q 'quality 60'"

check "a missing preset exits 2 before any file is touched" bash -c \
  "cp '$TMP/photo.png' '$cfgd/d.png' && env XDG_CONFIG_HOME='$cfgd/xdg' EGOMAT_CONFIG='$cfg' '$EGOMAT' convert --preset nope '$cfgd/d.png' >/dev/null 2>'$cfgd/p1.txt'; [ \$? -eq 2 ] && grep -q 'preset not found: nope' '$cfgd/p1.txt' && ! test -e '$cfgd/d.webp'"
check "an invalid preset name exits 2" bash -c \
  "env XDG_CONFIG_HOME='$cfgd/xdg' EGOMAT_CONFIG='$cfg' '$EGOMAT' convert --preset '../evil' '$cfgd/c.png' >/dev/null 2>'$cfgd/p2.txt'; [ \$? -eq 2 ] && grep -q 'invalid preset name' '$cfgd/p2.txt'"
printf 'quality = abc\n' >"$pdir/broken"
check "a broken preset names the file and the line" bash -c \
  "env XDG_CONFIG_HOME='$cfgd/xdg' EGOMAT_CONFIG='$cfg' '$EGOMAT' convert --preset broken '$cfgd/c.png' >/dev/null 2>'$cfgd/p3.txt'; [ \$? -eq 2 ] && grep -q 'preset file $pdir/broken, line 1' '$cfgd/p3.txt'"
check "--preset without a value exits 2" bash -c \
  "env XDG_CONFIG_HOME='$cfgd/xdg' EGOMAT_CONFIG='$cfg' '$EGOMAT' convert --preset >/dev/null 2>'$cfgd/p4.txt'; [ \$? -eq 2 ] && grep -q 'option --preset needs a value' '$cfgd/p4.txt'"
check "help documents --preset and its precedence" bash -c \
  "'$EGOMAT' help convert | grep -q -- '--preset' && '$EGOMAT' help | grep -q 'override the selected preset'"
check "bash completion suggests --preset" bash -c "
  source '$ROOT/share/completions/egomat.bash'
  COMP_WORDS=(egomat convert --pre); COMP_CWORD=2
  _egomat_complete
  [[ \" \${COMPREPLY[*]} \" == *--preset* ]]"
check "bash completion completes preset names" bash -c "
  export XDG_CONFIG_HOME='$cfgd/xdg'
  source '$ROOT/share/completions/egomat.bash'
  COMP_WORDS=(egomat convert --preset al); COMP_CWORD=3
  _egomat_complete
  [[ \" \${COMPREPLY[*]} \" == *alt* ]]"

# --- final batch summary -----------------------------------------------------
# The closing summary lists every written output path and the
# converted/optimized/already optimal/not smaller/skipped/failed counts
# with saved bytes and percentage savings; --quiet suppresses it entirely.
sum="$TMP/summary"
mkdir -p -- "$sum/in"
cp -- "$TMP/photo.png" "$sum/in/a.png"
cp -- "$TMP/photo.png" "$sum/in/b.png"
check "summary lists output paths" bash -c \
  "'$EGOMAT' convert -f webp -o '$sum/out' '$sum/in/a.png' '$sum/in/b.png' >'$sum/log.txt' 2>&1; grep -q '^outputs:$' '$sum/log.txt' && grep -q 'a.webp' '$sum/log.txt' && grep -q 'b.webp' '$sum/log.txt'"
check "summary shows percentage savings" bash -c \
  "grep -Eq 'saved \\([0-9]+%\\)' '$sum/log.txt'"
check "summary counts converted files" bash -c \
  "grep -q '2 file(s) converted' '$sum/log.txt'"
check "quiet suppresses the summary and outputs" bash -c \
  "'$EGOMAT' --quiet convert -f webp -o '$sum/outq' '$sum/in/a.png' >'$sum/logq.txt' 2>&1; ! grep -q 'outputs:' '$sum/logq.txt' && test -s '$sum/outq/a.webp'"
check "summary counts failures with outputs" bash -c \
  "printf '%s\\n' '$sum/in/a.png' '$sum/in/missing.png' >'$sum/mixed.txt' && '$EGOMAT' convert -f webp --files-from '$sum/mixed.txt' -o '$sum/outmix' >'$sum/logmix.txt' 2>&1; grep -q '1 file(s) failed' '$sum/logmix.txt' && grep -q '1 file(s) converted' '$sum/logmix.txt' && grep -q '^outputs:$' '$sum/logmix.txt'"
# No-op PNG optimizers so an optimize candidate deterministically stays
# the same size, whatever PNG tools happen to be installed.
sumfake="$sum/fakebin"
mkdir -p -- "$sumfake"
for tool in oxipng optipng zopflipng pngquant; do
  printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$sumfake/$tool"
  chmod +x "$sumfake/$tool"
done
check "not-smaller optimize copy counts as not smaller" bash -c \
  "cp '$TMP/photo.png' '$sum/in/c.png' && env PATH='$sumfake':\"\$PATH\" '$EGOMAT' optimize -l light -o '$sum/optout' '$sum/in/c.png' >'$sum/logopt.txt' 2>&1; grep -q '1 file(s) not smaller' '$sum/logopt.txt' && ! grep -q 'file(s) already optimal' '$sum/logopt.txt' && ! grep -q 'file(s) optimized' '$sum/logopt.txt' && ! test -e '$sum/optout/c.png'"
check "in-place not-smaller optimize counts as already optimal" bash -c \
  "cp '$TMP/photo.png' '$sum/in/e.png' && env PATH='$sumfake':\"\$PATH\" '$EGOMAT' optimize -l light '$sum/in/e.png' >'$sum/logopt3.txt' 2>&1; grep -q '1 file(s) already optimal' '$sum/logopt3.txt' && ! grep -q 'file(s) not smaller' '$sum/logopt3.txt' && ! grep -q 'file(s) optimized' '$sum/logopt3.txt'"
check "forced same-size optimize lists its output" bash -c \
  "cp '$TMP/photo.png' '$sum/in/d.png' && env PATH='$sumfake':\"\$PATH\" '$EGOMAT' optimize -l light --force -o '$sum/optout2' '$sum/in/d.png' >'$sum/logopt2.txt' 2>&1; grep -q 'same size' '$sum/logopt2.txt' && grep -q '^outputs:$' '$sum/logopt2.txt'"
# Enlarging a tiny image must report growth, not savings.
"$IM" -size 10x10 xc:black "$sum/in/tiny.jpg" 2>/dev/null
check "summary reports growth when outputs are larger" bash -c \
  "'$EGOMAT' resize 2000 -o '$sum/outbig' '$sum/in/tiny.jpg' >'$sum/logbig.txt' 2>&1; grep -q 'larger' '$sum/logbig.txt'"

# --- optimisation ----------------------------------------------------------
# grep without -q reads the whole stream; -q exits on the first match,
# the producer then dies of SIGPIPE, and "set -o pipefail" would make the
# whole condition fail and silently skip the checks below.
if "$EGOMAT" formats 2>/dev/null | grep 'oxipng\s*yes\|optipng\s*yes\|pngquant\s*yes' >/dev/null; then
  cp -- "$TMP/photo.png" "$TMP/before.png"
  check "optimize png" "$EGOMAT" optimize -l balanced "$TMP/photo.png"
  check "png still readable after optimize" test -s "$TMP/photo.png"
  check "png did not grow" bash -c \
    "[ \$(stat -c %s '$TMP/photo.png') -le \$(stat -c %s '$TMP/before.png') ]"
else
  echo "  skip png optimisation (no PNG optimiser installed)"
fi

if command -v jpegoptim >/dev/null 2>&1 || command -v jpegtran >/dev/null 2>&1; then
  cp -- "$TMP/photo.jpg" "$TMP/before.jpg"
  check "optimize jpg" "$EGOMAT" optimize -l light "$TMP/photo.jpg"
  check "jpg did not grow" bash -c \
    "[ \$(stat -c %s '$TMP/photo.jpg') -le \$(stat -c %s '$TMP/before.jpg') ]"
else
  echo "  skip jpg optimisation (no JPEG optimiser installed)"
fi

# An in-place optimisation writes a fresh file over the original; the
# mode of the original must survive that.
"$IM" "$TMP/photo.png" "$TMP/mode.bmp" 2>/dev/null
chmod 644 -- "$TMP/mode.bmp"
check "optimize keeps the mode of the original" bash -c \
  "'$EGOMAT' optimize -l aggressive --force '$TMP/mode.bmp' >/dev/null 2>&1 &&
   [ \"\$(stat -c %a '$TMP/mode.bmp')\" = 644 ]"

if "$EGOMAT" formats 2>/dev/null | grep 'oxipng\s*yes\|optipng\s*yes\|zopflipng\s*yes\|pngquant\s*yes' >/dev/null; then
  # --force: the balanced pass above may already have made photo.png
  # optimal, in which case a light pass would rightly write no copy.
  check "optimize to outdir" "$EGOMAT" optimize -l light --force -o "$TMP/opt" "$TMP/photo.png"
  check "optimized copy exists" test -s "$TMP/opt/photo.png"
else
  echo "  skip optimize to outdir (no PNG optimiser installed)"
fi

if "$EGOMAT" formats 2>/dev/null | grep 'oxipng\s*yes\|optipng\s*yes\|zopflipng\s*yes\|pngquant\s*yes\|jpegoptim\s*yes\|jpegtran\s*yes\|gifsicle\s*yes\|svgo\s*yes\|cwebp\s*yes\|webpmux\s*yes\|ImageMagick\s*yes' >/dev/null; then
  cp -- "$TMP/photo.png" "$TMP/concurrent.png"
  "$EGOMAT" optimize -l light --force "$TMP/concurrent.png" >/dev/null 2>&1 &
  optimize_pid_1=$!
  "$EGOMAT" optimize -l light --force "$TMP/concurrent.png" >/dev/null 2>&1 &
  optimize_pid_2=$!
  if wait "$optimize_pid_1" && wait "$optimize_pid_2"; then
    pass "concurrent optimization completes"
  else
    fail "concurrent optimization completes"
  fi
  check "concurrently optimized image remains readable" "$EGOMAT" info "$TMP/concurrent.png"
  check "concurrent optimization leaves no temporary files" bash -c \
    "! compgen -G '$TMP/.egomat-*' >/dev/null"
else
  echo "  skip concurrent optimisation (no optimiser installed)"
fi

# Force the PNG optimizer path through controllable test doubles.
FAKEBIN="$TMP/fakebin"
mkdir -p -- "$FAKEBIN"
cat >"$FAKEBIN/oxipng" <<'EOF'
#!/usr/bin/env bash
file=${!#}
case ${OXIPNG_MODE:-success} in
  fail) exit 1 ;;
  empty) : >"$file" ;;
  invalid) printf 'not an image\n' >"$file" ;;
esac
EOF
chmod +x "$FAKEBIN/oxipng"
cat >"$FAKEBIN/cp" <<'EOF'
#!/usr/bin/env bash
for arg in "$@"; do
  case $arg in */.egomat-backup.*) exit 1 ;; esac
done
exec /bin/cp "$@"
EOF
chmod +x "$FAKEBIN/cp"

cp -- "$TMP/photo.png" "$TMP/failure.png"
check "optimizer failure preserves source" env PATH="$FAKEBIN:$PATH" OXIPNG_MODE=fail \
  "$EGOMAT" optimize -l light --force "$TMP/failure.png"
check "source remains readable after optimizer failure" "$EGOMAT" info "$TMP/failure.png"

for bad_output in empty invalid; do
  cp -- "$TMP/photo.png" "$TMP/$bad_output.png"
  if env PATH="$FAKEBIN:$PATH" OXIPNG_MODE="$bad_output" \
    "$EGOMAT" optimize -l light --force "$TMP/$bad_output.png" >/dev/null 2>&1; then
    fail "$bad_output optimizer output is rejected"
  else
    pass "$bad_output optimizer output is rejected"
  fi
  check "$bad_output output leaves original unchanged" cmp -s "$TMP/photo.png" "$TMP/$bad_output.png"
done

cp -- "$TMP/photo.png" "$TMP/no-backup.png"
if env PATH="$FAKEBIN:$PATH" OXIPNG_MODE=success \
  "$EGOMAT" optimize -l light --force --backup "$TMP/no-backup.png" >/dev/null 2>&1; then
  fail "backup write failure stops replacement"
else
  pass "backup write failure stops replacement"
fi
check "backup write failure preserves source" cmp -s "$TMP/photo.png" "$TMP/no-backup.png"

# Command substitution normally removes trailing newlines. A symlink target
# whose actual name ends in one must still be updated through the target.
nl_target="$TMP/newline-target.png"$'\n'
nl_link="$TMP/newline-link.png"
cp -- "$TMP/photo.png" "$nl_target"
ln -s -- "$nl_target" "$nl_link"
nl_inode=$(stat -c %i -- "$nl_target")
check "optimizing a symlink preserves a trailing-newline target path" bash -c \
  "env PATH='$FAKEBIN:$PATH' OXIPNG_MODE=success '$EGOMAT' optimize -l light --force '$nl_link' >/dev/null 2>&1 &&
   test -L '$nl_link' && test -s '$nl_target' && [ \"\$(stat -c %i -- '$nl_target')\" != '$nl_inode' ]"

# --- resize ----------------------------------------------------------------
check "resize command" "$EGOMAT" resize 200 "$TMP/photo.png"
check "resized file exists" test -s "$TMP/photo-resized.png"

check "resize accepts --quality" bash -c \
  "'$EGOMAT' resize 100 -q 70 -o '$TMP/rq' '$TMP/photo.png' >/dev/null 2>&1 &&
   test -s '$TMP/rq/photo-resized.png'"
check "resize --quality also accepts the = form" bash -c \
  "'$EGOMAT' resize 100 --quality=70 --dry-run '$TMP/photo.png' | grep -q 'quality 70'"
check "resize dry run shows the quality" bash -c \
  "'$EGOMAT' resize 100 --dry-run -q 70 '$TMP/photo.png' | grep -q 'quality 70'"
check "resize refuses an out-of-range quality" bash -c \
  "! '$EGOMAT' resize 100 -q 0 '$TMP/photo.png' >/dev/null 2>&1"
check "resize warns about quality on png" bash -c \
  "'$EGOMAT' resize 100 --dry-run -q 70 '$TMP/photo.png' 2>&1 | grep -q 'quality has no effect'"

# ICO output normally regenerates the usual multi-size icon; a requested
# resize must win instead of being upscaled back to 256 px by the writer.
if "$IM" -size 16x16 xc:black "$TMP/ico-probe.ico" 2>/dev/null; then
  check "ico conversion honours a requested size" \
    "$EGOMAT" convert -f ico -r 40 -o "$TMP/ico40" "$TMP/photo.png"
  check "ico output keeps the requested size" bash -c \
    '[ "$("$1" identify -format "%w %h" "$2")" = "40 30" ]' _ "$IM" "$TMP/ico40/photo.ico"
  check "ico conversion keeps its multi-size default without -r" \
    "$EGOMAT" convert -f ico -o "$TMP/icoauto" "$TMP/photo.png"
  check "ico default output has multiple frames" bash -c \
    '[ "$("$1" identify "$2" | wc -l)" -gt 1 ]' _ "$IM" "$TMP/icoauto/photo.ico"
fi

# --- info ------------------------------------------------------------------
check "info runs" "$EGOMAT" info "$TMP/photo.png"

# --- info properties -------------------------------------------------------
# The properties the readers expose are reported; the ones they cannot see
# are left out instead of guessed at.
check "info reports dimensions and megapixels" bash -c \
  "'$EGOMAT' info '$TMP/photo.png' | grep -q 'megapixels .*: 0.31'"
check "info reports the aspect ratio" bash -c \
  "'$EGOMAT' info '$TMP/photo.png' | grep -q 'aspect .*: 4:3'"
check "info reports color space and bit depth" bash -c \
  "'$EGOMAT' info '$TMP/photo.png' >'$TMP/info-props.txt' &&
   grep -q 'color space .*: ' '$TMP/info-props.txt' &&
   grep -q 'bit depth .*: [1-9]' '$TMP/info-props.txt'"
check "info reports one frame and no duration for a still image" bash -c \
  "'$EGOMAT' info '$TMP/photo.png' >'$TMP/info-still.txt' &&
   grep -q 'frames .*: 1' '$TMP/info-still.txt' &&
   ! grep -q 'duration' '$TMP/info-still.txt'"
check "info reports no alpha channel for an opaque image" bash -c \
  "'$EGOMAT' info '$TMP/photo.png' | grep -q 'alpha .*: no'"
"$IM" -size 32x32 xc:none "$TMP/info-alpha.png"
check "info reports an alpha channel" bash -c \
  "'$EGOMAT' info '$TMP/info-alpha.png' | grep -q 'alpha .*: yes'"
"$IM" -delay 50 xc:red -delay 100 xc:blue -delay 25 xc:green \
  -loop 0 "$TMP/info-multi.gif"
check "info reports the frame count of an animation" bash -c \
  "'$EGOMAT' info '$TMP/info-multi.gif' | grep -q 'frames .*: 3'"
check "info reports the duration of an animation" bash -c \
  "'$EGOMAT' info '$TMP/info-multi.gif' | grep -q 'duration .*: 1.75 s'"
# A minimal hand-written EXIF orientation tag (6 = RightTop), so the
# fixture does not depend on an EXIF-capable writer.
{
  printf '\377\330'
  printf '\377\341\000\042'
  printf 'Exif\000\000II\052\000\010\000\000\000\001\000\022\001\003\000\001\000\000\000\006\000\000\000\000\000\000\000'
  tail -c +3 "$TMP/photo.jpg"
} >"$TMP/info-oriented.jpg"
check "info reports the orientation the file states" bash -c \
  "'$EGOMAT' info '$TMP/info-oriented.jpg' | grep -q 'orientation .*: RightTop'"
check "info omits orientation the file does not state" bash -c \
  "! '$EGOMAT' info '$TMP/photo.png' | grep -q 'orientation'"

# --- info metadata presence --------------------------------------------------
check "info reports no metadata for a plain image" bash -c \
  "'$EGOMAT' info '$TMP/photo.png' | grep -q 'metadata .*: exif: no, icc: no, location: no'"
# A hand-written EXIF block with a GPS IFD and a distinctive Make value: no
# EXIF-capable writer is needed, and the value must never reach the output.
{
  printf '\377\330'
  printf '\377\341\000\113'
  printf 'Exif\000\000'
  printf 'II\052\000\010\000\000\000'
  printf '\002\000'
  printf '\017\001\002\000\013\000\000\000\046\000\000\000'
  printf '\045\210\004\000\001\000\000\000\061\000\000\000'
  printf '\000\000\000\000'
  printf 'SECRETMAKE\000'
  printf '\001\000'
  printf '\001\000\002\000\002\000\000\000\116\000\000\000'
  printf '\000\000\000\000'
  tail -c +3 "$TMP/photo.jpg"
} >"$TMP/info-meta.jpg"
check "info reports EXIF and location presence" bash -c \
  "'$EGOMAT' info '$TMP/info-meta.jpg' | grep -q 'metadata .*: exif: yes, icc: .*, location: yes'"
check "info never prints EXIF tag values" bash -c \
  "! '$EGOMAT' info '$TMP/info-meta.jpg' 2>&1 | grep -q 'SECRETMAKE'"
icc_profile=""
for candidate in /usr/share/color/icc/colord/sRGB.icc \
  /usr/share/color/icc/sRGB.icc /usr/share/color/icc/ghostscript/srgb.icc; do
  if [ -f "$candidate" ]; then icc_profile=$candidate; break; fi
done
if [ -n "$icc_profile" ]; then
  "$IM" -size 4x4 xc:red -profile "$icc_profile" "$TMP/info-icc.png" 2>/dev/null
  check "info reports an embedded ICC profile" bash -c \
    "'$EGOMAT' info '$TMP/info-icc.png' | grep -q 'metadata .*: exif: no, icc: yes, location: no'"
else
  echo "  skip ICC fixture (no sRGB ICC profile installed)"
fi

# --- info directories and totals --------------------------------------------
check "info accepts --recursive" bash -c \
  "'$EGOMAT' info --recursive '$tree' | grep -q 'a.png'"
check "info --recursive skips non-images" bash -c \
  "'$EGOMAT' info --recursive '$tree' 2>&1 | grep -q 'notes.txt'"
check "info --recursive prints a total" bash -c \
  "'$EGOMAT' info --recursive '$tree' 2>&1 | grep -q 'file(s), .* total'"
check "info --quiet prints no total" bash -c \
  "! '$EGOMAT' info --quiet --recursive '$tree' 2>&1 | grep -q 'total'"
check "single-file info prints no total" bash -c \
  "! '$EGOMAT' info '$TMP/photo.png' 2>&1 | grep -q 'total'"
check "info directory without --recursive is refused" bash -c \
  "! '$EGOMAT' info '$tree' >/dev/null 2>&1"
check "info refusal suggests --recursive" bash -c \
  "'$EGOMAT' info '$tree' 2>&1 | grep -q 'use --recursive'"

# --- info multi-file table ---------------------------------------------------
# More than one input is listed as one compact table; a single input keeps
# the detailed block. The table on stdout is only data: errors, including
# dimensions no reader reports, go to stderr.
check "multi-file info prints a table header" bash -c \
  '"$1" info "$2" "$3" | grep -q "^file  *format  *pixels  *size"' \
  _ "$EGOMAT" "$TMP/photo.png" "$TMP/photo.jpg"
check "multi-file info prints one row per file" bash -c \
  '[ "$("$1" info "$2" "$3" | grep -c "640x480")" -eq 2 ]' \
  _ "$EGOMAT" "$TMP/photo.png" "$TMP/photo.jpg"
check "single-file info prints a block, not a table" bash -c \
  '! "$1" info "$2" | grep -q "^file "' _ "$EGOMAT" "$TMP/photo.png"
check "multi-file table totals the bytes" bash -c \
  'sum=$(( $(stat -c %s -- "$2") + $(stat -c %s -- "$3") )) &&
   "$1" info "$2" "$3" | grep -q "^2 file(s), $sum ("' \
  _ "$EGOMAT" "$TMP/photo.png" "$TMP/photo.jpg"
check "quiet multi-file table keeps the rows and drops the total" bash -c \
  'out=$("$1" info --quiet "$2" "$3") &&
   printf "%s\n" "$out" | grep -q "640x480" &&
   ! printf "%s\n" "$out" | grep -q "total"' \
  _ "$EGOMAT" "$TMP/photo.png" "$TMP/photo.jpg"
check "multi-file table keeps errors off the table" bash -c \
  '"$1" info "$2" "$3" >"$4/info-table.txt" 2>"$4/info-table.err"; [ $? -eq 3 ] &&
   grep -q "640x480" "$4/info-table.txt" &&
   ! grep -q "egomat:" "$4/info-table.txt" &&
   grep -q "no-such.png" "$4/info-table.err"' \
  _ "$EGOMAT" "$TMP/photo.png" "$TMP/no-such.png" "$TMP"
# A file with a valid signature but no decodable body: the row shows "-" for
# its dimensions and the reason is a stderr warning, never a table cell.
{ head -c 8 "$TMP/photo.png"; printf 'not really a png body'; } >"$TMP/info-broken.png"
check "multi-file table marks missing dimensions with -" bash -c \
  '"$1" info "$2" "$3" >"$4" 2>"$5" &&
   grep -q "info-broken.png  *png  *-" "$4" &&
   grep -q "cannot read dimensions" "$5" &&
   ! grep -q "cannot read" "$4"' \
  _ "$EGOMAT" "$TMP/photo.png" "$TMP/info-broken.png" \
    "$TMP/info-broken.txt" "$TMP/info-broken.err"
# A newline in a name must not split a row: the tree holds five images, so
# the table is a header, five rows, and the total line.
check "multi-file table keeps a newline name on one row" bash -c \
  '[ "$("$1" info --recursive "$2" | wc -l)" -eq 7 ]' \
  _ "$EGOMAT" "$tree"

# The documented exit contract applies to info too: it reads inputs, so a
# batch where nothing could be read is a failure and a partial batch is 3.
check "info exits 1 when every input is missing" bash -c \
  '"$1" info "$2" >/dev/null 2>&1; [ $? -eq 1 ]' _ "$EGOMAT" "$TMP/no-such.png"
check "info exits 3 when only some inputs are readable" bash -c \
  '"$1" info "$2" "$3" >/dev/null 2>&1; [ $? -eq 3 ]' \
  _ "$EGOMAT" "$TMP/no-such.png" "$TMP/photo.png"
check "info exits 0 when the inputs are readable" bash -c \
  '"$1" info "$2" >/dev/null 2>&1' _ "$EGOMAT" "$TMP/photo.png"
if [ "$(id -u)" -ne 0 ]; then
  check "info reports an unreadable file as a failure" bash -c \
    'cp -- "$1" "$2" && chmod 000 "$2" &&
     { "$3" info "$2" >/dev/null 2>&1; rc=$?; } && chmod 644 "$2" && [ "$rc" -eq 1 ]' \
    _ "$TMP/photo.png" "$TMP/unreadable.png" "$EGOMAT"
fi

# --- info JSON -------------------------------------------------------------
# --json prints one JSON document for scripts: a schema version, one stable
# object per input in input order, and the summary counts. Messages stay on
# stderr, so standard output is only data.
check "info --json names the schema version" bash -c \
  '"$1" info --json "$2" | grep -q "\"schema\": \"egomat.info/1\""' \
  _ "$EGOMAT" "$TMP/photo.png"
check "info --json prints one object per input" bash -c \
  '[ "$("$1" info --json "$2" "$3" | grep -c "\"path\":")" -eq 2 ]' \
  _ "$EGOMAT" "$TMP/photo.png" "$TMP/photo.jpg"
check "info --json reports the properties" bash -c \
  '"$1" info --json "$2" >"$3" &&
   grep -q "\"format\": \"png\"" "$3" &&
   grep -q "\"width\": 640" "$3" &&
   grep -q "\"height\": 480" "$3" &&
   grep -q "\"megapixels\": 0.31" "$3" &&
   grep -q "\"aspect\": \"4:3\"" "$3"' \
  _ "$EGOMAT" "$TMP/photo.png" "$TMP/info-one.json"
check "info --json leaves unknown properties as null" bash -c \
  '"$1" info --json "$2" | grep -q "\"orientation\": null"' \
  _ "$EGOMAT" "$TMP/photo.png"
# A file with a valid signature but no decodable body: the dimensions are
# null in the object and the reason is a stderr warning, never lost.
check "info --json marks unreadable dimensions as null" bash -c \
  '"$1" info --json "$2" >"$3" 2>"$4" &&
   grep -q "\"width\": null" "$3" &&
   grep -q "cannot read dimensions" "$4"' \
  _ "$EGOMAT" "$TMP/info-broken.png" "$TMP/info-broken.json" \
    "$TMP/info-broken-json.err"
# Every input gets exactly one object, including one that cannot be read,
# so a script can match each input to its result.
check "info --json gives every input an object, even a failure" bash -c \
  '"$1" info --json "$2" "$3" >"$4" 2>/dev/null; [ $? -eq 3 ] &&
   [ "$(grep -c "\"path\":" "$4")" -eq 2 ] &&
   grep -q "\"readable\": false" "$4" &&
   grep -q "\"error\": \"not a readable image\"" "$4"' \
  _ "$EGOMAT" "$TMP/photo.png" "$ident/junk.jpg" "$TMP/info-mixed.json"
check "info --json reports a missing input as not a readable file" bash -c \
  '"$1" info --json "$2" "$3" >"$4" 2>/dev/null; [ $? -eq 3 ] &&
   grep -q "\"error\": \"not a readable file\"" "$4"' \
  _ "$EGOMAT" "$TMP/photo.png" "$TMP/no-such.png" "$TMP/info-missing.json"
check "info --json counts inputs and failures" bash -c \
  '"$1" info --json "$2" "$3" >"$4" 2>/dev/null; [ $? -eq 3 ] &&
   grep -q "\"inputs\": 2" "$4" &&
   grep -q "\"readable\": 1" "$4" &&
   grep -q "\"failed\": 1" "$4"' \
  _ "$EGOMAT" "$TMP/photo.png" "$TMP/no-such.png" "$TMP/info-counts.json"
check "info --json totals the bytes" bash -c \
  'sum=$(( $(stat -c %s -- "$2") + $(stat -c %s -- "$3") )) &&
   [ "$("$1" info --json "$2" "$3" | grep -c "\"bytes\": $sum")" -eq 1 ]' \
  _ "$EGOMAT" "$TMP/photo.png" "$TMP/photo.jpg"
# The document is the only thing on stdout: a name that disagrees with its
# contents warns on stderr and leaves stdout clean data.
check "info --json keeps messages off standard output" bash -c \
  '"$1" info --json "$2" >"$3" 2>"$4" &&
   grep -q "\"schema\"" "$3" &&
   ! grep -q "egomat:" "$3" &&
   grep -q "contents are png" "$4"' \
  _ "$EGOMAT" "$ident/mis.jpg" "$TMP/info-clean.json" "$TMP/info-clean.err"
# A name with a newline, a quote, and a backslash must appear as JSON
# escapes: the document shows the exact name, and no control character or
# half-escape reaches whoever reads it.
weird="$TMP/$(printf 'a\nb')\"q\"\\c.png"
cp -- "$TMP/photo.png" "$weird"
check "info --json escapes hostile file names" bash -c \
  '"$1" info --json "$2" | grep -F -q -- "$3"' \
  _ "$EGOMAT" "$weird" 'a\nb\"q\"\\c.png'
mkdir -p -- "$TMP/badnames"
check "info --json escapes a name that is not valid UTF-8" bash -c \
  'cp -- "$2" "$3/$(printf "bad\233name.png")" &&
   "$1" info --json "$3" --recursive | grep -F -q -- "bad\\u009bname.png"' \
  _ "$EGOMAT" "$TMP/photo.png" "$TMP/badnames"
check "info --json keeps a UTF-8 name intact" bash -c \
  'cp -- "$2" "$3/çay ☕.png" &&
   "$1" info --json "$3" --recursive | grep -F -q -- "çay ☕.png"' \
  _ "$EGOMAT" "$TMP/photo.png" "$TMP/badnames"
check "help info documents --json" bash -c \
  "'$EGOMAT' help info | grep -q -- '--json'"
check "bash completion suggests --json" bash -c "
  source '$ROOT/share/completions/egomat.bash'
  COMP_WORDS=(egomat info --js); COMP_CWORD=2
  _egomat_complete
  [[ \" \${COMPREPLY[*]} \" == *--json* ]]"
# The document parses as JSON and every object carries exactly the
# documented keys: the shape scripts rely on. python3 is optional here.
if command -v python3 >/dev/null 2>&1; then
  cat >"$TMP/jsoncheck.py" <<'EOF'
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["schema"] == "egomat.info/1", doc
assert len(doc["files"]) == int(sys.argv[2]), doc
keys = ["path", "readable", "error", "format", "bytes", "width", "height",
        "megapixels", "aspect", "color_space", "bit_depth", "alpha",
        "orientation", "frames", "duration", "metadata", "reader"]
for obj in doc["files"]:
    assert sorted(obj) == sorted(keys), obj
    assert sorted(obj["metadata"]) == ["exif", "icc", "location"], obj
summary = doc["summary"]
assert summary["inputs"] == len(doc["files"]), summary
assert summary["readable"] + summary["failed"] == summary["inputs"], summary
assert summary["bytes"] == sum(o["bytes"] or 0 for o in doc["files"]), summary
EOF
  check "info --json is a valid document with one object per input" bash -c \
    '"$1" info --json "$2" "$3" >"$4" 2>/dev/null; [ $? -eq 3 ] &&
     python3 "$5" "$4" 2' \
    _ "$EGOMAT" "$TMP/photo.png" "$TMP/no-such.png" \
      "$TMP/info-parse.json" "$TMP/jsoncheck.py"
else
  echo " skip JSON parse check (python3 not installed)"
fi

# --- menu entry points -----------------------------------------------------
check "menu convert" "$EGOMAT" menu convert webp "$TMP/photo.png"
check "menu optimize" "$EGOMAT" menu optimize light "$TMP/photo.png"
check "menu info" "$EGOMAT" menu info "$TMP/photo.png"

# --- installer -------------------------------------------------------------
FAKE="$TMP/prefix"
mkdir -p -- "$FAKE/share/nautilus/scripts/Egomat"
printf 'keep me\n' >"$FAKE/share/nautilus/scripts/Egomat/custom-script"
check "install into a prefix" "$ROOT/install.sh" --prefix "$FAKE" --no-kde
check "installed launcher runs" "$FAKE/bin/egomat" version
check "installed launcher converts" "$FAKE/bin/egomat" convert -f webp "$TMP/photo.png" -o "$TMP/inst"
check "an installed copy can reinstall itself" bash -c \
  "'$FAKE/bin/egomat' install --prefix '$FAKE' --no-kde >/dev/null 2>&1 &&
   '$FAKE/bin/egomat' version"
check "install manifest is private" bash -c \
  "test \"\$(stat -c %a '$FAKE/lib/egomat/.egomat-manifest')\" = 600"
check "installer rendered the app entry" test -s "$FAKE/share/applications/egomat.desktop"
check "installer substituted the launcher path into the app entry" bash -c \
  "grep -qF 'Exec=\"$FAKE/bin/egomat\"' '$FAKE/share/applications/egomat.desktop'"
KDEPREFIX="$TMP/kde-prefix"
check "installer renders the KDE service menu" "$ROOT/install.sh" --prefix "$KDEPREFIX" --no-freedesktop
check "KDE service menu is executable" test -x \
  "$KDEPREFIX/share/kio/servicemenus/egomat.desktop"
check "uninstall" "$ROOT/uninstall.sh" --prefix "$FAKE"
check "uninstall removed the launcher" test ! -e "$FAKE/bin/egomat"
check "uninstall preserved pre-existing Egomat script" test -s \
  "$FAKE/share/nautilus/scripts/Egomat/custom-script"

# A symbolic link planted where the installer writes must not redirect
# the write to a file outside the install tree.
LINKED="$TMP/linked"
mkdir -p -- "$LINKED/share/applications" "$LINKED/outside"
printf 'do not touch\n' >"$LINKED/outside/target.txt"
ln -s -- "$LINKED/outside/target.txt" "$LINKED/share/applications/egomat.desktop"
check "installer replaces a symlink at the destination" \
  "$ROOT/install.sh" --prefix "$LINKED" --no-kde --no-freedesktop
check "installer did not write through the symlink" bash -c \
  "grep -q 'do not touch' '$LINKED/outside/target.txt'"
check "installer wrote a real file at the destination" bash -c \
  "test -f '$LINKED/share/applications/egomat.desktop' && ! test -L '$LINKED/share/applications/egomat.desktop'"

# ln -s with a directory at the destination would create a link inside it,
# report success, and leave the launcher unusable. Preflight must refuse.
LAUNCHDIR="$TMP/launcher-dir"
mkdir -p -- "$LAUNCHDIR/bin/egomat"
check "installer refuses a directory at the launcher path" bash -c \
  "! '$ROOT/install.sh' --prefix '$LAUNCHDIR' --no-kde --no-freedesktop --no-app --no-completions >/dev/null 2>&1 &&
   test -d '$LAUNCHDIR/bin/egomat' &&
   ! test -L '$LAUNCHDIR/bin/egomat' &&
   ! test -e '$LAUNCHDIR/bin/egomat/egomat' &&
   ! test -e '$LAUNCHDIR/lib/egomat'"

# A directory where a copied file belongs must not make cp write into it
# (and then chmod the directory) instead of replacing it.
PAYDIR="$TMP/payload-dir"
mkdir -p -- "$PAYDIR/lib/egomat/bin/egomat"
check "installer refuses a directory where a payload file belongs" bash -c \
  "! '$ROOT/install.sh' --prefix '$PAYDIR' --no-kde --no-freedesktop --no-app --no-completions >/dev/null 2>&1 &&
   test -d '$PAYDIR/lib/egomat/bin/egomat' &&
   ! test -e '$PAYDIR/lib/egomat/bin/egomat/egomat'"

# --- extra hardening regressions -------------------------------------------
hard="$TMP/hardening"
mkdir -p -- "$hard"
cp -- "$TMP/photo.png" "$hard/+plus.png"
cp -- "$TMP/photo.png" "$hard/a%d.png"
"$IM" -size 10x10 xc:black "$hard/a0.png" 2>/dev/null

# A prefix containing a placeholder name must survive as literal text:
# substituted values are not scanned again for later keys.
ATPFX="$hard/@ACTION@pfx"
check "installer substitutes placeholders only once in a path" bash -c \
  "'$ROOT/install.sh' --prefix '$ATPFX' --no-kde --no-completions >/dev/null 2>&1 &&
   grep -F -q 'exec \"$ATPFX/bin/egomat\" assistant --' '$ATPFX/share/nautilus/scripts/Egomat/Egomat...' &&
   bash -n '$ATPFX/share/nautilus/scripts/Egomat/Egomat...'"

check "a name starting with + converts safely" bash -c \
  "cd '$hard' && '$EGOMAT' convert -f webp -o '$hard/plusout' -- '+plus.png' >/dev/null 2>&1 &&
   test -s '$hard/plusout/+plus.webp'"
check "a name containing %d reads itself, not a0" bash -c \
  "cd '$hard' && '$EGOMAT' convert -f webp -o '$hard/pctout' -- 'a%d.png' >/dev/null 2>&1 &&
   '$EGOMAT' info '$hard/pctout/a%d.webp' | grep -q 'pixels .*: 640 480'"
check "output directory containing % converts cleanly" bash -c \
  "'$EGOMAT' convert -f webp -o '$hard/100%dir' '$TMP/photo.png' >/dev/null 2>&1 &&
   test -s '$hard/100%dir/photo.webp'"
check "output directory containing % optimizes cleanly" bash -c \
  "'$EGOMAT' optimize -l light --force -o '$hard/100%opt' '$TMP/photo.png' >/dev/null 2>&1 &&
   test -s '$hard/100%opt/photo.png'"

# A relative invocation resolves the program's own location with cd. A CDPATH
# entry that happens to hold the invoked directory name must not be able to
# point that cd at another tree's libraries or payload.
CDTREE="$TMP/cdpath"
mkdir -p -- "$CDTREE/evil/bin" "$CDTREE/evil/lib" "$CDTREE/evil/repo"
printf 'EGOMAT_VERSION="9.9.9"\nEGOMAT_NAME="egomat"\n' \
  >"$CDTREE/evil/lib/egomat-common.sh"
printf 'egomat_detect_ui() { :; }\nargs_have_help_flag() { return 1; }\n' \
  >>"$CDTREE/evil/lib/egomat-common.sh"
for _l in tools ui convert optimize menu; do
  : >"$CDTREE/evil/lib/egomat-$_l.sh"
done
unset _l

EGOMAT_VERSION_REAL=$(sed -n 's/^EGOMAT_VERSION="\([^"]*\)".*/\1/p' \
  "$ROOT/lib/egomat-common.sh" | head -n 1)
check "a hostile CDPATH cannot redirect the launcher library search" bash -c \
  "[ \"\$(cd '$ROOT' && CDPATH='$CDTREE/evil' bash bin/egomat version 2>/dev/null)\" = 'egomat $EGOMAT_VERSION_REAL' ]"

# The installer copies its payload from the tree it resolved above, so a
# redirected cd would install another tree's files. Invoking it through a
# relative path with a hostile CDPATH must still install this checkout.
ln -sfn -- "$ROOT" "$CDTREE/repo"
check "a hostile CDPATH cannot redirect the installer source tree" bash -c \
  "cd '$CDTREE' &&
   CDPATH='$CDTREE/evil' bash repo/install.sh --prefix '$CDTREE/pfx' \
     --no-kde --no-freedesktop --no-app --no-completions >/dev/null 2>&1 &&
   '$CDTREE/pfx/bin/egomat' version >/dev/null"

# A relative path whose first element starts with "-" is a path, not an
# option to dirname or cd: the installer must still find this checkout.
ln -sfn -- "$ROOT" "$CDTREE/-x"
check "a relative install path starting with - resolves" bash -c \
  "cd '$CDTREE' &&
   bash -- -x/install.sh --prefix '$CDTREE/dashpfx' \
     --no-kde --no-freedesktop --no-app --no-completions >/dev/null 2>&1 &&
   '$CDTREE/dashpfx/bin/egomat' version >/dev/null"

check "info leaves no temp files on bracketed or weird names" bash -c \
  "'$EGOMAT' info '$tree/sub/with space [x].png' '$untrusted/payload.phps' >/dev/null &&
   ! compgen -G '$tree/sub/.egomat-*' >/dev/null &&
   ! compgen -G '$untrusted/.egomat-*' >/dev/null"
check "info prints single-line dimensions for multi-frame GIF" bash -c \
  "[ \"\$('$EGOMAT' info '$TMP/anim.gif' | grep -c '300 300')\" -eq 1 ] &&
   ! '$EGOMAT' info '$TMP/anim.gif' | grep -q '300 300300'"
check "info on symlink reports target byte size" bash -c \
  "ln -sf '$TMP/photo.png' '$hard/link.png' &&
   target_sz=\$(stat -c %s '$TMP/photo.png') &&
   '$EGOMAT' info '$hard/link.png' | grep -q \"size .*: \$target_sz \""
check "info refuses unknown options" bash -c \
  "! '$EGOMAT' info --bogus '$TMP/photo.png' >/dev/null 2>&1 &&
   ! '$EGOMAT' info -r '$TMP/photo.png' >/dev/null 2>&1"

check "resize accepts -- before a leading-dash filename" bash -c \
  "cp '$TMP/photo.png' '$hard/-dash.png' &&
   cd '$hard' && '$EGOMAT' resize 100 -- -dash.png >/dev/null 2>&1 &&
   test -s '$hard/-dash-resized.png'"
check "zero and malformed resize geometries are refused" bash -c \
  "! '$EGOMAT' resize 0 '$TMP/photo.png' >/dev/null 2>&1 &&
   ! '$EGOMAT' resize 0x1080 '$TMP/photo.png' >/dev/null 2>&1 &&
   ! '$EGOMAT' resize 1920x0 '$TMP/photo.png' >/dev/null 2>&1 &&
   ! '$EGOMAT' resize 100x200x300 '$TMP/photo.png' >/dev/null 2>&1 &&
   ! '$EGOMAT' resize '<>100' '$TMP/photo.png' >/dev/null 2>&1"

# claim_path reserves an output name before a slow write; it must create the
# placeholder private in the same step (a separate chmod could follow a
# symlink swapped in between) and must refuse an existing link.
check "claim_path sets the mode at creation and does not follow links" bash -c '
  source "$1/lib/egomat-common.sh"
  d=$(mktemp -d) || exit 1
  chmod() { return 99; }
  claim_path "$d/fresh" || exit 1
  [ "$(stat -c %a "$d/fresh")" = 600 ] || exit 1
  printf "keep\n" >"$d/victim"
  ln -s "$d/victim" "$d/out"
  claim_path "$d/out" && exit 1
  [ "$(cat "$d/victim")" = keep ] || exit 1
  rm -rf -- "$d"
' _ "$ROOT"
check "absurd resize geometries are refused" bash -c \
  "! '$EGOMAT' resize 9999999999 '$TMP/photo.png' >/dev/null 2>&1 &&
   ! '$EGOMAT' resize 100001 '$TMP/photo.png' >/dev/null 2>&1 &&
   ! '$EGOMAT' resize 50000% '$TMP/photo.png' >/dev/null 2>&1 &&
   ! '$EGOMAT' convert -f webp -r 9999999999 '$TMP/photo.png' >/dev/null 2>&1"
check "empty --outdir= and --resize= are refused" bash -c \
  "! '$EGOMAT' convert -f webp --outdir= '$TMP/photo.png' >/dev/null 2>&1 &&
   ! '$EGOMAT' convert -f webp --resize= '$TMP/photo.png' >/dev/null 2>&1 &&
   ! '$EGOMAT' optimize --outdir= '$TMP/photo.png' >/dev/null 2>&1 &&
   ! '$EGOMAT' resize 100 --outdir= '$TMP/photo.png' >/dev/null 2>&1"

if command -v ffmpeg >/dev/null 2>&1; then
  FFONLY="$hard/ffonly"
  mkdir -p -- "$FFONLY"
  ln -s "$(command -v ffmpeg)" "$FFONLY/ffmpeg"
  for tool in bash cat chmod cp dirname head ln mkdir mv od printf rm sed stat tr wc awk mktemp realpath readlink basename; do
    tpath=$(command -v "$tool" 2>/dev/null) && [ -n "$tpath" ] && ln -sf "$tpath" "$FFONLY/$tool"
  done
  check "ffmpeg fallback refuses unsupported percentage resize instead of guessing" bash -c \
    "! env PATH='$FFONLY' '$EGOMAT' resize 50% -o '$hard/ffout' '$TMP/photo.png' >/dev/null 2>&1 &&
     ! test -e '$hard/ffout/photo-resized.png'"
fi

if command -v avifenc >/dev/null 2>&1; then
  AVIFONLY="$hard/avifonly"
  mkdir -p -- "$AVIFONLY"
  ln -s "$(command -v avifenc)" "$AVIFONLY/avifenc"
  for tool in bash cat chmod cp dirname head ln mkdir mv od printf rm sed stat tr wc awk mktemp realpath readlink basename grep; do
    tpath=$(command -v "$tool" 2>/dev/null) && [ -n "$tpath" ] && ln -sf "$tpath" "$AVIFONLY/$tool"
  done
  check "avifenc honors quality direction (q90 >= q10)" bash -c \
    "env PATH='$AVIFONLY' '$EGOMAT' convert -f avif -q 90 -s -q90 -o '$hard/avifout' '$TMP/photo.png' >/dev/null 2>&1 &&
     env PATH='$AVIFONLY' '$EGOMAT' convert -f avif -q 10 -s -q10 -o '$hard/avifout' '$TMP/photo.png' >/dev/null 2>&1 &&
     [ \$(stat -c %s '$hard/avifout/photo-q90.avif') -ge \$(stat -c %s '$hard/avifout/photo-q10.avif') ]"
fi

check "convert --overwrite refuses to overwrite an existing directory" bash -c \
  "mkdir -p '$hard/dirclash/photo.webp' &&
   ! '$EGOMAT' convert -f webp --overwrite -o '$hard/dirclash' '$TMP/photo.png' >/dev/null 2>&1 &&
   test -d '$hard/dirclash/photo.webp'"

ro_src="$hard/ro_src"
mkdir -p -- "$ro_src" "$hard/ro_out"
cp -- "$TMP/photo.png" "$ro_src/photo.png"
chmod 555 -- "$ro_src"
check "optimize with --outdir works when source directory is read-only" bash -c \
  "'$EGOMAT' optimize -l light --force -o '$hard/ro_out' '$ro_src/photo.png' >/dev/null 2>&1 &&
   test -s '$hard/ro_out/photo.png'"
chmod 755 -- "$ro_src"

cp -- "$TMP/photo.png" "$hard/readonly.png"
chmod 444 -- "$hard/readonly.png"
check "optimize handles and preserves read-only 0444 files" bash -c \
  "'$EGOMAT' optimize -l light --force '$hard/readonly.png' >/dev/null 2>&1 &&
   [ \"\$(stat -c %a '$hard/readonly.png')\" = 444 ]"
chmod 644 -- "$hard/readonly.png"

nldir=$'dir_nl\n'
mkdir -p -- "$hard/$nldir"
cp -- "$TMP/photo.png" "$hard/$nldir/p.png"
printf '%s\0' "$hard/$nldir/p.png" >"$hard/nl0.list"
check "paths ending in newline survive --files-from0" bash -c \
  "'$EGOMAT' convert -f webp --files-from0 '$hard/nl0.list' >/dev/null 2>&1 &&
   test -s '$hard/$nldir/p.webp'"

check "Turkish locale does not break format or level case folding" bash -c \
  "LC_ALL=tr_TR.UTF-8 '$EGOMAT' convert --dry-run -f WEBP -q 80 '$TMP/photo.png' | grep -q 'would convert' &&
   LC_ALL=tr_TR.UTF-8 '$EGOMAT' optimize --dry-run -l LIGHT '$TMP/photo.png' | grep -q 'level light'"

check "installer and uninstaller refuse empty --prefix" bash -c \
  "! '$ROOT/install.sh' --prefix= --dry-run >/dev/null 2>&1 &&
   ! '$ROOT/uninstall.sh' --prefix= --dry-run >/dev/null 2>&1"

PCTPFX="$hard/100%pfx"
check "installer escapes % in desktop entries and keeps % in shell scripts" bash -c \
  "'$ROOT/install.sh' --prefix '$PCTPFX' --no-kde >/dev/null 2>&1 &&
   grep -q '100%%pfx' '$PCTPFX/share/applications/egomat.desktop' &&
   grep -q '100%pfx' '$PCTPFX/share/nautilus/scripts/Egomat/Egomat...'"

INJPFX="$hard/inj\$(id)"
check "installer escapes shell metacharacters in Nautilus script" bash -c \
  "'$ROOT/install.sh' --prefix '$INJPFX' --no-kde >/dev/null 2>&1 &&
   grep -F -q '\\\$(id)' '$INJPFX/share/nautilus/scripts/Egomat/Egomat...' &&
   bash -n '$INJPFX/share/nautilus/scripts/Egomat/Egomat...'"

BSPFX="$hard/bs\\pfx"   # literal backslash in the prefix
check "installer escapes a backslash in the install prefix" bash -c \
  "'$ROOT/install.sh' --prefix '$BSPFX' --no-kde --no-completions >/dev/null 2>&1 &&
   grep -F -q 'bs\\\\pfx' '$BSPFX/share/nautilus/scripts/Egomat/Egomat...' &&
   bash -n '$BSPFX/share/nautilus/scripts/Egomat/Egomat...'"

SBSPFX="$hard/bs/\\pfx"  # prefix containing the "/\" sequence
check "installer keeps a \"/\\\" sequence in the install prefix" bash -c \
  "'$ROOT/install.sh' --prefix '$SBSPFX' --no-kde --no-completions >/dev/null 2>&1 &&
   grep -F -q 'bs/\\\\pfx' '$SBSPFX/share/nautilus/scripts/Egomat/Egomat...'"

RENDDIR="$hard/rendlink"
mkdir -p -- "$RENDDIR/share/applications/outside"
ln -s -- outside "$RENDDIR/share/applications/egomat.desktop"
check "rendered files replace a symlinked destination instead of following it" bash -c \
  "'$ROOT/install.sh' --prefix '$RENDDIR' --no-kde --no-freedesktop --no-completions >/dev/null 2>&1 &&
   test -f '$RENDDIR/share/applications/egomat.desktop' &&
   test ! -L '$RENDDIR/share/applications/egomat.desktop' &&
   ! compgen -G '$RENDDIR/share/applications/outside/*' >/dev/null"

DIRLINK="$hard/dirlink"
mkdir -p -- "$DIRLINK/share" "$hard/dirlink_outside"
ln -s -- "$hard/dirlink_outside" "$DIRLINK/share/applications"
check "installer refuses directory symlink redirecting outside install tree" bash -c \
  "! '$ROOT/install.sh' --prefix '$DIRLINK' --no-kde --no-freedesktop >/dev/null 2>&1 &&
   test ! -e '$hard/dirlink_outside/egomat.desktop'"

# A symlinked parent must be rejected before mkdir creates any directory
# outside the install tree.
CHILDLINK="$hard/childlink"
mkdir -p -- "$CHILDLINK/share" "$hard/childlink_outside"
ln -s -- "$hard/childlink_outside" "$CHILDLINK/share/nautilus"
check "installer does not create through a symlinked parent" bash -c \
  "! '$ROOT/install.sh' --prefix '$CHILDLINK' --no-kde --no-app --no-completions >/dev/null 2>&1 &&
   ! test -e '$hard/childlink_outside/scripts'"

ROUNINST="$hard/rouninst"
check "uninstaller exits non-zero when a managed file cannot be removed" bash -c \
  "'$ROOT/install.sh' --prefix '$ROUNINST' --no-kde --no-freedesktop --no-completions >/dev/null 2>&1 &&
   chmod 555 '$ROUNINST/bin' &&
   ! '$ROOT/uninstall.sh' --prefix '$ROUNINST' >/dev/null 2>&1 &&
   chmod 755 '$ROUNINST/bin' &&
   '$ROOT/uninstall.sh' --prefix '$ROUNINST' >/dev/null 2>&1"

NL_PREFIX="$hard/prefix-with-newline"$'\n'
check "installer refuses a trailing-newline prefix" bash -c \
  ' ! "$1" --prefix "$2" --no-kde --no-freedesktop --no-completions >/dev/null 2>&1' \
  _ "$ROOT/install.sh" "$NL_PREFIX"
check "installer did not create the truncated prefix" test ! -e "$hard/prefix-with-newline"
PLAIN_PREFIX="$hard/uninstall-prefix-with-newline"
check "install a normal prefix for the uninstaller regression" \
  "$ROOT/install.sh" --prefix "$PLAIN_PREFIX" --no-kde --no-freedesktop --no-completions
check "uninstaller refuses a trailing-newline prefix instead of truncating it" bash -c \
  '! "$1" --prefix "$2"$'\''\n'\'' >/dev/null 2>&1 && test -x "$2/bin/egomat"' \
  _ "$ROOT/uninstall.sh" "$PLAIN_PREFIX"
check "uninstaller removes the exact normal prefix" \
  "$ROOT/uninstall.sh" --prefix "$PLAIN_PREFIX"

# The install result must not depend on the caller's umask: created
# directories, files, and the manifest keep their fixed modes even under
# umask 000.
UMPREFIX="$hard/umask-prefix"
check "installer modes do not depend on the caller's umask" bash -c \
  "umask 000 && '$ROOT/install.sh' --prefix '$UMPREFIX' --no-kde --no-freedesktop --no-completions >/dev/null 2>&1 &&
   [ \"\$(stat -c %a '$UMPREFIX/lib/egomat')\" = 755 ] &&
   [ \"\$(stat -c %a '$UMPREFIX/lib/egomat/.egomat-manifest')\" = 600 ] &&
   [ \"\$(stat -c %a '$UMPREFIX/lib/egomat/bin/egomat')\" = 755 ] &&
   [ \"\$(stat -c %a '$UMPREFIX/lib/egomat/README.md')\" = 644 ]"

# Control characters in install paths are refused by both scripts.
CTRLPFX="$hard/ctrl"$'\t'"pfx"
check "installer refuses a prefix containing control characters" bash -c \
  '! "$1" --prefix "$2" --no-kde --no-freedesktop --no-app --no-completions >/dev/null 2>&1' \
  _ "$ROOT/install.sh" "$CTRLPFX"
check "uninstaller refuses a prefix containing control characters" bash -c \
  '! "$1" --prefix "$2" --dry-run >/dev/null 2>&1' \
  _ "$ROOT/uninstall.sh" "$CTRLPFX"

# A tampered manifest must not point the uninstaller at unexpected names:
# records with control characters in their paths are ignored, and the
# rest of the uninstall still finishes.
TAMPER="$hard/tamper"
ODDNAME='we'$'\033''ird'
check "install for manifest tampering regression" \
  "$ROOT/install.sh" --prefix "$TAMPER" --no-kde --no-freedesktop --no-completions
printf 'keep\n' >"$TAMPER/bin/$ODDNAME"
printf 'F\0%s\0' "$TAMPER/bin/$ODDNAME" >>"$TAMPER/lib/egomat/.egomat-manifest"
check "uninstaller ignores manifest records with control characters" bash -c \
  '"$1" --prefix "$2" >/dev/null 2>&1 && test -e "$3" && test ! -e "$2/bin/egomat"' \
  _ "$ROOT/uninstall.sh" "$TAMPER" "$TAMPER/bin/$ODDNAME"

# As root, the installer must refuse an install path other accounts can
# modify. A user namespace makes EUID 0 available without real root. The
# trees live under /tmp so the namespace (where only the caller's account
# maps to uid 0) sees a clean ownership chain.
if unshare -r true 2>/dev/null; then
  NSTREE=$(mktemp -d /tmp/egomat-ns.XXXXXX) || NSTREE=""
  if [ -n "$NSTREE" ]; then
    WWDIR="$NSTREE/world-writable"
    mkdir -p -- "$WWDIR"
    chmod 777 -- "$WWDIR"
    check "root install refuses a world-writable directory on the install path" bash -c \
      "out=\$(unshare -r '$ROOT/install.sh' --prefix '$WWDIR/pfx' --no-kde --no-freedesktop --no-app --no-completions 2>&1); rc=\$?;
       [ \$rc -ne 0 ] && ! test -e '$WWDIR/pfx' &&
       printf '%s' \"\$out\" | grep -q 'other accounts can write'"
    check "root install into a private directory still works" bash -c \
      "unshare -r '$ROOT/install.sh' --prefix '$NSTREE/private' --no-kde --no-freedesktop --no-completions >/dev/null 2>&1 &&
       test -x '$NSTREE/private/bin/egomat'"
    rm -rf -- "$NSTREE"
  fi
fi

check "bash completion lists --no-completions for install" bash -c \
  "source '$ROOT/share/completions/egomat.bash'
   COMP_WORDS=(egomat install --no-c); COMP_CWORD=2
   _egomat_complete
   [[ \" \${COMPREPLY[*]} \" == *--no-completions* ]]"

# --- exit codes ------------------------------------------------------------
# Documented in README.md and "egomat help"; scripts rely on them:
# 0 success, 1 complete failure, 2 invalid usage, 3 partial failure,
# 4 missing dependency, 128+signal interrupted.
ec="$TMP/exitcodes"
mkdir -p -- "$ec/out"
cp -- "$TMP/photo.png" "$ec/good.png"
printf 'this is not an image\n' >"$ec/bad.png"
cp -- "$ec/bad.png" "$ec/bad2.png"

check "exit 0 on success" bash -c \
  "'$EGOMAT' convert -f webp -o '$ec/out' '$ec/good.png' >/dev/null 2>&1"
check "exit 2 when no command is given" bash -c \
  "'$EGOMAT' >/dev/null 2>&1; [ \$? -eq 2 ]"
check "exit 2 on an unknown command" bash -c \
  "'$EGOMAT' bogus-command >/dev/null 2>&1; [ \$? -eq 2 ]"
check "exit 2 on an unknown option" bash -c \
  "'$EGOMAT' convert --bogus >/dev/null 2>&1; [ \$? -eq 2 ]"
check "exit 2 when no input files are given" bash -c \
  "'$EGOMAT' convert -f webp >/dev/null 2>&1; [ \$? -eq 2 ]"
check "exit 2 on an unreadable file list" bash -c \
  "'$EGOMAT' convert -f webp --files-from '$ec/missing.txt' '$ec/good.png' >/dev/null 2>&1; [ \$? -eq 2 ]"
check "exit 3 when some inputs fail and others succeed" bash -c \
  "'$EGOMAT' convert -f webp -o '$ec/out' '$ec/good.png' '$ec/bad.png' >/dev/null 2>&1; [ \$? -eq 3 ]"
check "exit 1 when every input fails" bash -c \
  "'$EGOMAT' convert -f webp -o '$ec/out' '$ec/bad.png' '$ec/bad2.png' >/dev/null 2>&1; [ \$? -eq 1 ]"
check "help documents the exit codes" bash -c \
  "'$EGOMAT' help | grep -q 'Exit status'"
check "usage docs document the exit codes" bash -c \
  "grep -q '## Exit codes' '$ROOT/docs/usage.md'"

# A minimal PATH with none of the image optimizers: optimize must refuse
# the batch before it starts and report the missing dependency as exit 4.
DEPSBIN="$TMP/depsbin"
mkdir -p -- "$DEPSBIN"
for tool in bash sh basename date dirname readlink tr sed awk mktemp rm mkdir \
            mv cp cat chmod cmp sort find grep head tail stat wc uname sleep touch; do
  _p=$(command -v "$tool" 2>/dev/null) && ln -s -- "$_p" "$DEPSBIN/$tool"
done
unset _p
check "exit 4 when no image optimizer is installed" bash -c \
  "PATH='$DEPSBIN' '$EGOMAT' optimize '$ec/good.png' >/dev/null 2>&1; [ \$? -eq 4 ]"

# --- doctor ----------------------------------------------------------------
# With egomat's required utilities on PATH but no image tools, doctor must
# report the missing reader, suggest a fix, and exit 4.
check "doctor runs and exits 0 on this machine" "$EGOMAT" doctor
check "doctor reports required utilities" bash -c \
  "'$EGOMAT' doctor | grep -q 'Required utilities:'"
check "doctor reports image readers" bash -c \
  "'$EGOMAT' doctor | grep -q 'Image readers:'"
check "doctor reports conversion backends" bash -c \
  "'$EGOMAT' doctor | grep -q 'Conversion backends:'"
check "doctor reports optimization backends" bash -c \
  "'$EGOMAT' doctor | grep -q 'Optimization backends:'"
check "doctor reports desktop dialogs" bash -c \
  "'$EGOMAT' doctor | grep -q 'Desktop dialogs:'"
check "doctor reports file-manager actions" bash -c \
  "'$EGOMAT' doctor | grep -q 'File-manager actions:'"
check "doctor reports install paths" bash -c \
  "'$EGOMAT' doctor | grep -q 'Install paths:'"
check "doctor reports the running copy" bash -c \
  "'$EGOMAT' doctor | grep -q 'library:'"
check "doctor rejects unexpected arguments" bash -c \
  "! '$EGOMAT' doctor nonsense >/dev/null 2>&1"
check "doctor rejects unknown options" bash -c \
  "! '$EGOMAT' doctor --nonsense >/dev/null 2>&1"
check "doctor help topic works" bash -c \
  "'$EGOMAT' help doctor | grep -q 'Examples:'"
check "doctor exits 4 when required tools are missing" bash -c \
  "PATH='$DEPSBIN' '$EGOMAT' doctor >/dev/null 2>&1; [ \$? -eq 4 ]"
check "doctor names the missing reader" bash -c \
  "PATH='$DEPSBIN' '$EGOMAT' doctor | grep -q 'no image reader'"
check "doctor suggests a next action for problems" bash -c \
  "PATH='$DEPSBIN' '$EGOMAT' doctor | grep -q 'next:'"

# Interruption: a converter that hangs lets us signal the whole batch. A
# background job of a shell without job control inherits SIGINT as ignored
# (POSIX), so the batch is started with job control on: it gets its own
# process group and normal signal handling. The signal exits follow
# 128+SIG (130 for SIGINT).
SLOWBIN="$TMP/slowbin"
mkdir -p -- "$SLOWBIN"
printf '#!/usr/bin/env bash\nsleep 30\n' >"$SLOWBIN/magick"
chmod +x "$SLOWBIN/magick"
check "interrupted batch exits 130" bash -c "
  set -m
  PATH='$SLOWBIN:$PATH' '$EGOMAT' convert -f webp -o '$ec/out' '$ec/good.png' >/dev/null 2>&1 &
  pid=\$!
  set +m
  sleep 1
  kill -INT -- -\$pid 2>/dev/null
  wait \$pid
  [ \$? -eq 130 ]"

# Non-numeric EGOMAT_DRY_RUN / EGOMAT_FAIL_FAST from caller environment must
# be normalized to 0 instead of triggering bash integer-expression errors.
check "non-numeric EGOMAT_DRY_RUN and EGOMAT_FAIL_FAST do not break info" bash -c \
  "out=\$(EGOMAT_DRY_RUN=abc EGOMAT_FAIL_FAST=yes '$EGOMAT' info '$ec/good.png' 2>&1) &&
   case \$out in *'integer expression expected'*) false ;; esac"

echo
if [ "$fails" -eq 0 ]; then
  echo "all $checks checks passed"
  exit 0
fi
echo "$fails of $checks checks failed"
exit 1
