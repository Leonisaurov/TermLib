# DB Explorer

Explore SQLite databases through the `sqlite3` CLI, built only on the public
TermLib API. Queries run asynchronously, the grid is virtualized, and
read-only mode is enforced by SQLite itself.

## Requirements

- TermLib (the framework).
- The `sqlite3` command-line tool on `PATH` (it is the database driver; there
  is no native Lua module).

## Install and run

From the TermLib repository:

```sh
# a prefix with the TermLib bundle
lua bin/luamake install /opt/termlib termlib

# from a checkout
lua apps/dbexplorer/main.lua path/to/database.sqlite

# copied anywhere: point LUA_PATH at the installed TermLib
LUA_PATH='/opt/termlib/lib/?.lua' lua dbexplorer/main.lua path/to/database.sqlite
```

`main.lua` adds its own directory to `package.path`, so the `dbexplorer/`
package next to it is found; TermLib comes from `LUA_PATH`. luamake can also
build a launcher: `cd apps/dbexplorer && lua ../../bin/luamake build`.

## Controls

| Key | Action |
| --- | --- |
| `Ctrl-O` | Open a database |
| `Ctrl-R` | Toggle read-only / write mode |
| `Ctrl-F` | Focus the filter (a raw SQL `WHERE` expression) |
| `Ctrl-Enter` | Run the SQL editor |
| `Ctrl-X` | Cancel the running query |
| `Ctrl-E` | Export the current result |
| `Ctrl-H` | Query history |
| `F2` | Schema of the selected object |
| `F5` | Reload the current view |
| `Ctrl-Q` | Quit |
| Arrows / PgUp / PgDn / Home / End | Move in the grid and the tree |
| `Enter` | Open the selected table/view or expand the tree |

In the grid, moving past the loaded page loads the next one on demand; the
grid itself only asks for the cells it draws.

## Security model

- **Read-only is enforced by SQLite.** Every invocation (pages, queries,
  exports, metadata) runs `sqlite3 -readonly` while the app is in read-only
  mode, which is the default. The app's own keyword checks are convenience,
  not the guarantee: a statement like `SELECT 1; DROP TABLE items;` is stopped
  by SQLite, not by the parser.
- Write mode is an explicit action (`Ctrl-R`, labelled `RW`). Statements that
  are not known read-only require confirmation; a script is split into
  statements (quote and comment aware) and `SELECT 1; UPDATE ...` is confirmed
  as a write script. `WITH` is never assumed read-only.
- Identifiers from the database are quoted (`"name"` with doubled quotes);
  table and column names never reach the shell unquoted.
- Values cross the process boundary through SQLite's own `-quote` output,
  parsed in Lua: text keeps newlines and Unicode, BLOBs keep their bytes,
  NULL stays distinct, and numbers keep their literal text (64-bit integers
  are not rounded through a float).
- Paths, object names and error messages are sanitized before they reach a
  widget, so a hostile file name or table name cannot emit terminal control
  sequences.

## Fidelity and exports

| Format | Behaviour |
| --- | --- |
| csv / tsv | streamed by `sqlite3` (respects read-only) |
| json | exact number literals, `X'hex'` for BLOBs, `null` for NULL |
| markdown | human-readable rendering (BLOB preview, like the grid) |
| sql | `INSERT` statements with exact literals, `X'..'` BLOBs, NULL |

JSON text fields must be valid UTF-8 (JSON's own constraint); TEXT values
with arbitrary bytes are exported exactly by `sql` and `csv`.

## Scalability (measured)

`benchmarks/dbexplorer_bench.lua` builds real databases and measures the data
layer: `lua benchmarks/dbexplorer_bench.lua`. On this machine (sqlite3 3.50.6,
synchronous executor, ms per operation):

| rows | file | count | first page | page only | OFFSET 50% | last page | sort (indexed) | sort (plain) | export csv |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1k | 136 KB | 5.2 | 13.2 | 8.0 | 8.1 | 8.5 | 7.3 | 7.7 | 7.1 |
| 100k | 12 MB | 6.8 | 14.8 | 7.7 | 12.8 | 16.1 | 7.6 | 24.9 | 838 |
| 1M | 123 MB | 13.4 | 21.1 | 7.9 | 41.5 | 66.7 | 8.0 | 203.8 | 3838 |

Conclusions:

- Page cost is dominated by `OFFSET`: 7.9 ms at the head, 41.5 ms at 50 %,
  66.7 ms at the tail of a million rows. The app now reuses `count(*)`
  (13.4 ms at 1M) until the table or filter changes instead of repeating it
  for every page.
- Keyset pagination would turn a deep page into an index seek (~8 ms), but it
  cannot jump to an arbitrary row number, which is what the grid's selection
  and scrollbar need. It is only a candidate for sequential next/previous
  navigation; OFFSET stays the general path. With 1M rows the worst measured
  page is under 70 ms, well inside interactive range.
- Sorting an unindexed column costs 204 ms at 1M rows (a full sort); indexed
  columns stay at 8 ms.
- Export streams to disk (3.8 s and 93 MB for 1M rows) without holding the
  result in Lua.
- RSS stays flat while browsing (a page at a time; measured delta ≈ 8 KB), so
  memory does not follow the database size.

## Known limits

- The filter is a raw SQL `WHERE` fragment: it is user SQL by design, not a
  sandboxed expression language.
- No import, no table editing form; writes go through the SQL editor.
- `markdown` export is a rendering, not a lossless format.
- The `sqlite3` CLI is required; a missing binary is reported in the app.
