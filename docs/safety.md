# Safety

[Back to documentation](README.md) · [Main README](../README.md)

A file name is data, never an instruction. Every backend receives a plain
local path, so a name cannot make a tool fetch a URL, run a script, or
expand a wildcard:

- names that start with `-`, `!`, `(`, `)`, `@`, or `|`, and names whose
  first path element carries a colon (`http:`, `label:`, `msl:`, …), are
  read as the local files they are;
- a file whose name is not a known image name (`.png`, `.jpg`, `.webp`, …)
  is copied to a temporary file without an extension, so the format comes
  from the content of the file and never from its name. A mislabelled
  image therefore still converts;
- inputs are identified by their contents before their name is trusted:
  a name that disagrees with the contents gets a warning and the contents
  win, and a file that nothing here can open is reported as not a
  readable image before any backend is tried on it;
- FFmpeg and FFprobe are restricted to local files and pipes;
- control characters are removed from names before they reach the
  terminal, so a name cannot repaint the screen or forge a log line.

Optimizing a symbolic link writes through the link to the file it points
at: the link itself survives, and the mode of the original file is kept.
The installer replaces a symbolic link planted in the install tree instead
of writing through it.

The launcher and the installer resolve their own location with `cd`, so
they clear `CDPATH` before that search: a relative invocation (`bin/egomat`,
`checkout/install.sh`) cannot be sent to another tree that holds the same
directory name, and therefore cannot load that tree's libraries or install
its payload by accident.
