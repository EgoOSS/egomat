package main

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
)

type job struct {
	action   string // convert | optimize | resize
	files    []string
	format   string
	quality  int
	level    string
	geometry string
	outDir   string
	suffix   string
	backup   bool
}

var geometryRe = regexp.MustCompile(`^[0-9xX!<>%^]+$`)

// validSuffix mirrors the CLI's suffix_is_safe: a suffix becomes part of
// the output file name, so it must not carry a path separator or a
// control character.
func validSuffix(s string) bool {
	return !strings.ContainsAny(s, "/\x00\n\r\t")
}

// validFormat and validLevel keep the values the window offers the same
// ones the CLI accepts; anything else is refused before a job is started.
var validFormats = map[string]bool{
	"png": true, "jpg": true, "webp": true, "avif": true, "gif": true,
	"bmp": true, "tiff": true, "ico": true, "pdf": true,
}

var validLevels = map[string]bool{
	"light": true, "balanced": true, "aggressive": true,
}

// validGeometry mirrors the CLI's check_geometry: only geometry
// characters, at least one digit, and bounded in length, so nonsense
// never reaches the backends.
func validGeometry(g string) bool {
	if len(g) == 0 || len(g) > 32 {
		return false
	}
	if !geometryRe.MatchString(g) {
		return false
	}
	return strings.ContainsAny(g, "0123456789")
}

func defaultQuality(format string) float64 {
	// Match the defaults documented for the CLI backends.
	switch strings.ToLower(format) {
	case "jpg", "jpeg":
		return 88
	case "avif":
		return 60
	default:
		return 82
	}
}

func itoa(i int) string { return fmt.Sprintf("%d", i) }

func findEgomat() (string, string) {
	if exe, err := os.Executable(); err == nil {
		dir := filepath.Dir(exe)
		for _, name := range []string{"egomat", "egomat.exe"} {
			cand := filepath.Join(dir, name)
			if st, err := os.Stat(cand); err == nil && !st.IsDir() {
				return cand, ""
			}
		}
	}
	if p, err := exec.LookPath("egomat"); err == nil {
		return p, ""
	}
	if home, err := os.UserHomeDir(); err == nil {
		cand := filepath.Join(home, ".local", "bin", "egomat")
		if st, err := os.Stat(cand); err == nil && !st.IsDir() {
			return cand, ""
		}
	}
	return "", "egomat is not on PATH. Install the CLI (./install.sh) or place egomat next to egomat-gui."
}

func imagesIn(dir string) []string {
	ents, err := os.ReadDir(dir)
	if err != nil {
		return nil
	}
	var out []string
	for _, e := range ents {
		if e.IsDir() {
			continue
		}
		p := filepath.Join(dir, e.Name())
		if imageExts[strings.ToLower(filepath.Ext(p))] {
			out = append(out, p)
		}
	}
	return out
}

// validate reports the first problem with the job settings, or an empty
// string when they are acceptable.
func (j *job) validate() string {
	switch j.action {
	case "convert":
		if !validFormats[strings.ToLower(j.format)] {
			return "choose a supported target format"
		}
	case "optimize":
		if j.level != "" && !validLevels[strings.ToLower(j.level)] {
			return "choose light, balanced, or aggressive"
		}
	case "resize":
		if j.geometry == "" {
			return "enter a size first, for example 1920 or 1920x1080"
		}
		if !validGeometry(j.geometry) {
			return "size may only contain digits, x, !, <, >, ^ and %"
		}
	default:
		return "choose an action first"
	}
	if !validSuffix(j.suffix) {
		return "the suffix must not contain '/'"
	}
	return ""
}

func (j *job) args() []string {
	switch j.action {
	case "convert":
		args := []string{"convert", "-f", j.format}
		if j.quality > 0 {
			args = append(args, "-q", itoa(j.quality))
		}
		if j.outDir != "" {
			args = append(args, "-o", j.outDir)
		}
		if j.suffix != "" {
			args = append(args, "-s", j.suffix)
		}
		return append(args, append([]string{"--"}, j.files...)...)
	case "optimize":
		args := []string{"optimize"}
		if j.level != "" {
			args = append(args, "-l", j.level)
		}
		if j.backup {
			args = append(args, "--backup")
		}
		if j.outDir != "" {
			args = append(args, "-o", j.outDir)
		}
		if j.suffix != "" {
			args = append(args, "-s", j.suffix)
		}
		return append(args, append([]string{"--"}, j.files...)...)
	case "resize":
		// resize takes GEOMETRY first and only accepts "--" directly after
		// it; the "--" before the file list keeps any file name from being
		// parsed as an option.
		args := []string{"resize", j.geometry}
		if j.outDir != "" {
			args = append(args, "-o", j.outDir)
		}
		if j.suffix != "" {
			args = append(args, "-s", j.suffix)
		}
		return append(args, append([]string{"--"}, j.files...)...)
	default:
		return nil
	}
}

func runJob(ctx context.Context, bin string, j *job, emit func(string)) error {
	args := j.args()
	if len(args) == 0 {
		return errors.New("unknown action")
	}
	cmd := exec.CommandContext(ctx, bin, args...)
	cmd.Env = append(os.Environ(), "NO_COLOR=1")

	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return err
	}
	stderr, err := cmd.StderrPipe()
	if err != nil {
		return err
	}

	if err := cmd.Start(); err != nil {
		return err
	}

	var wg sync.WaitGroup
	stream := func(r *bufio.Scanner) {
		defer wg.Done()
		for r.Scan() {
			emit(r.Text())
		}
		// A line longer than the scanner buffer would otherwise end the
		// stream silently; say so instead.
		if err := r.Err(); err != nil {
			emit(fmt.Sprintf("egomat-gui: output truncated (%v)", err))
		}
	}

	outScan := bufio.NewScanner(stdout)
	errScan := bufio.NewScanner(stderr)
	outScan.Buffer(make([]byte, 64*1024), 1024*1024)
	errScan.Buffer(make([]byte, 64*1024), 1024*1024)
	wg.Add(2)
	go stream(outScan)
	go stream(errScan)
	wg.Wait()

	err = cmd.Wait()
	if errors.Is(ctx.Err(), context.Canceled) {
		return context.Canceled
	}
	if err != nil {
		return fmt.Errorf("egomat %s: %w", j.action, err)
	}
	return nil
}
