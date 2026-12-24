# Notes

A conventional TermLib application: a Markdown notes manager built only on
TermLib's public API.

## Run

```sh
# from the TermLib repository root
lua bin/luamake -P apps/notes build
lua bin/luamake -P apps/notes run

# or with an installed TermLib prefix
lua apps/notes/main.lua
NOTES_DIR=$HOME/notes lua apps/notes/main.lua
```

`NOTES_DIR` defaults to `./notes`; `notes/keybindings.lua` and
`notes/plugins/*.lua` are loaded when present. Build a native binary with
the shared `tools/native_apps.lua` helper (the native distribution uses the
same manifest).

## Keys

`^S` save, `^N` new, `^D` delete, `^F` search, `^P` command palette,
`F2` theme, `^Q` quit.
