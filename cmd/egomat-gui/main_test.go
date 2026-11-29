package main

import (
	"path/filepath"
	"reflect"
	"testing"
)

func TestParseCLIArgs(t *testing.T) {
	t.Parallel()
	wd, err := filepath.Abs(".")
	if err != nil {
		t.Fatal(err)
	}

	tests := []struct {
		name       string
		args       []string
		wantNoTray bool
		wantFiles  []string
	}{
		{
			name:       "empty args",
			args:       nil,
			wantNoTray: false,
			wantFiles:  []string{},
		},
		{
			name:       "no tray and unknown flag ignored",
			args:       []string{"--no-tray", "--unknown", "photo.png"},
			wantNoTray: true,
			wantFiles:  []string{filepath.Join(wd, "photo.png")},
		},
		{
			name:       "double dash allows leading dash file",
			args:       []string{"--no-tray", "--", "-dashed.png", "--literal.jpg"},
			wantNoTray: true,
			wantFiles: []string{
				filepath.Join(wd, "-dashed.png"),
				filepath.Join(wd, "--literal.jpg"),
			},
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			t.Parallel()
			gotNoTray, gotFiles := parseCLIArgs(tt.args)
			if gotNoTray != tt.wantNoTray {
				t.Errorf("noTray = %v, want %v", gotNoTray, tt.wantNoTray)
			}
			if !reflect.DeepEqual(gotFiles, tt.wantFiles) {
				t.Errorf("files = %v, want %v", gotFiles, tt.wantFiles)
			}
		})
	}
}
