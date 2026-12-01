# Desktop and GUI

[Back to documentation](README.md) · [Main README](../README.md)

## Desktop actions

The Egomat submenu and assistant provide these actions:

| Action | Result |
| --- | --- |
| Optimize: light, balanced, or aggressive | Optimizes in place by default; see [Optimization](optimization.md). |
| Convert to WebP, AVIF, JPEG, PNG, GIF, or PDF | Writes a new file next to the source. |
| Convert to… | Prompts for a target format. |
| Resize… | Prompts for ImageMagick-style geometry. |
| Show image details | Reports format, dimensions, and file size when a reader is available. |

## File managers

The installer can add actions for:

- **Dolphin / KDE**: service menu under the Egomat submenu.
- **Nautilus**: scripts under `Egomat` in *Scripts*.
- **Nemo**: actions in the context menu.
- **Thunar**: entries under *Send To*.
- **Caja**: scripts under `Egomat`.

The locations follow `XDG_DATA_HOME` and `XDG_CONFIG_HOME` where applicable.
Every action invokes the same `egomat` command.

## Desktop GUI and tray

`egomat-gui` is a small optional companion written in Go. It never edits images
itself: every job is delegated to the installed `egomat` command, so conversion
and optimization keep the same validation, backup, and replacement behavior as
the command line.

The companion is maintained separately in the
[EgoOSS/egomat-gui repository](https://github.com/EgoOSS/egomat-gui). From an
Egomat checkout, clone it beside Egomat and build it (Go 1.23+):

```sh
git clone https://github.com/EgoOSS/egomat-gui.git ../egomat-gui
cd ../egomat-gui
mkdir -p build
go build -o build/egomat-gui .
```

To install it alongside the CLI instead, run `bash ./install.sh --gui` from
the Egomat checkout root. This builds the sibling checkout at `../egomat-gui`,
places the binary at `~/.local/bin/egomat-gui`, and adds an application-menu
entry named **Egomat Tray**. The binary looks for `egomat` next to itself
first, then on `PATH`, then at `~/.local/bin/egomat`.

The window offers:

- **Add images… / Add folder…** plus drag-and-drop, with a remove/clear list.
- **Convert** to any supported target with a quality slider, output folder, and
  suffix.
- **Optimize** at the `light`, `balanced`, or `aggressive` level, with an
  optional original backup.
- **Resize** using the same ImageMagick-style geometry as `egomat resize`.
- Live output and a desktop notification when a run finishes.

The tray icon gives quick access to show/hide the window, repeat the last
action, and quit. Closing the window keeps the app in the tray; use **Quit** in
the window or the tray menu to exit. Pass `--no-tray` to start with only the
window. Files given on the command line (`egomat-gui photo1.png photo2.jpg`) are
loaded into the list at startup. The last-used action and options are remembered
between runs.
