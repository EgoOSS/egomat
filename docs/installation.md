# Installation

[Back to documentation](README.md) · [Main README](../README.md)

## Before you install

The installer runs local source and does not modify your shell startup files
or start a service. The optional `--gui` build needs a sibling checkout of
[EgoOSS/egomat-gui](https://github.com/EgoOSS/egomat-gui). From the Egomat
checkout root, clone it beside Egomat:

```sh
git clone https://github.com/EgoOSS/egomat-gui.git ../egomat-gui
```

Go may download and compile its module dependencies. Run the installer from a
checkout or release archive you trust, and read `install.sh` first.

Egomat needs Bash 4.2 or newer and the usual GNU coreutils. The command itself
has no build step. Building the optional GUI additionally needs Go 1.23 or
newer; the installer checks both before it writes anything.

Preview every change first:

```sh
bash ./install.sh --dry-run
```

The installer refuses to follow a symlinked directory outside the managed
install roots, replaces rather than follows a symlink at a destination file,
and refuses to put a file where a directory already exists. It also rejects
install paths containing control characters. It records what it owns in a
private (`0600`) manifest under the Egomat library directory, and it never
edits `PATH` or shell startup files.

The installer runs with a fixed `umask 022`, so the modes of the files and
directories it creates never depend on the caller's umask. When it runs as
root, it additionally refuses to write through any directory that other
accounts can modify or that is not root-owned (shared sticky directories
such as `/tmp` are tolerated). A `--system` install therefore cannot be
redirected by an unprivileged account, and a root-run install will not
leave root-owned files in a user-owned tree. Run the installer without
`sudo` for a user install.

## User install

Run the installer from a checkout:

```sh
bash ./install.sh
```

The default user install puts the command at `~/.local/bin/egomat`, the program
files under `~/.local/lib/egomat`, and desktop actions under the XDG data
directory (usually `~/.local/share`). Add `~/.local/bin` to `PATH` if needed.
Bash, Zsh, and Fish completions are installed into the standard completion
directories; open a new shell to pick them up.

## System install

For a system install, use `/usr/local` and its `share` directory:

```sh
sudo bash ./install.sh --system
```

Run a system install as root and keep the prefix root-owned. Do not point
`--system` or `--prefix` at a directory an unprivileged user can modify.

## Options

```sh
bash ./install.sh --prefix "$HOME/opt/egomat"
bash ./install.sh --no-kde --no-freedesktop --no-app
bash ./install.sh --no-completions
bash ./install.sh --gui
```

`--prefix DIR` places the program and its data under `DIR`. `--no-kde`,
`--no-freedesktop`, and `--no-app` skip the corresponding integrations, and
`--no-completions` skips the Bash, Zsh, and Fish completions. The
installer also accepts `--user` and `--system`. `--gui` additionally builds and
installs the `egomat-gui` window and tray app, which needs Go 1.23 or newer and
the sibling checkout described above; see
[Desktop and GUI](desktop-and-gui.md#desktop-gui-and-tray).

Re-running the installer with the same options upgrades or repairs an
existing install. The installed command also carries a copy of the installer,
so `egomat install --prefix DIR` (or `egomat install --system`) can reinstall
from the library directory; pass the options used for the original install.
That copy does not include the GUI sources, so run `--gui` from the Egomat
source checkout with `egomat-gui` checked out next to it.

## Updating

To fetch the current branch's upstream changes and reinstall Egomat, run the
updater from a clean Git checkout:

```sh
bash ./update.sh
bash ./update.sh --system
bash ./update.sh --prefix "$HOME/opt/egomat"
```

It only fast-forwards the current branch and refuses to fetch when the checkout
has changes. Pass `--no-fetch` to reinstall the current local checkout instead.
Installer options such as `--no-kde` and `--no-freedesktop` are passed through;
repeat the options used for the original install. `--dry-run` skips fetching
and previews the install actions. The updater runs Git with everything the
checkout's repository configuration could execute neutralized: hooks
(`core.hooksPath=/dev/null`), the fsmonitor hook, a configured ssh command,
credential helpers, and an external diff, with the pager off.

## Uninstalling

To remove an install, use the same install mode or prefix:

```sh
bash ./uninstall.sh
sudo bash ./uninstall.sh --system
bash ./uninstall.sh --prefix "$HOME/opt/egomat"
```

The installer records its managed files and directories in a manifest under
the Egomat library directory. Uninstall removes only listed files and removes
listed directories only when they are empty, so unrelated scripts in Nautilus
or Caja `Egomat` directories are preserved. A `--prefix` uninstall checks that
each removal stays within that prefix, refuses install paths containing
control characters, resolves every path before removing it, and ignores
manifest records whose paths contain control characters, so a tampered or
damaged manifest cannot redirect a removal or forge terminal output. For installations made before manifests were introduced, run
`install.sh` once with the same options before uninstalling so it can record
the installed paths.

If the Dolphin submenu does not appear right away, log out and back in, or run
`kbuildsycoca6` (Plasma 6) / `kbuildsycoca5` (Plasma 5).
