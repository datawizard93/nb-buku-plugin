# nb-buku-plugin

An [nb](https://github.com/xwmx/nb) plugin that bridges **nb bookmarks** and
**buku** (`jarun/buku`), the terminal bookmark manager.

It gives you one subcommand inside `nb`:

```text
nb buku import   # buku -> nb
nb buku export   # nb -> buku
nb buku sync     # additive union in both directions
nb buku add      # save a URL to both buku and nb
nb buku search   # search buku without leaving nb
```

All commands default to an nb notebook named **`Bookmarks`**. Import and export
never touch the network. Sync is intentionally **add-only** for now: existing
entries are never modified or deleted. A future `--update` mode will add
propagation of changed fields.

## Features

- **`nb buku import`** — imports all buku bookmarks into an nb notebook.
  Idempotent: URLs already in the target notebook are skipped. Creates the
  target notebook (and folder) when needed. Uses nb's own bookmark machinery so
  files, index and git history are produced normally.
- **`nb buku export`** — exports nb bookmarks into buku. Skips URLs already in
  buku, duplicates in nb, and encrypted bookmarks (`.bookmark.md.enc`).
- **`nb buku sync`** — runs `import`, then `export`. Reruns are no-ops.
- **`nb buku add`** — adds a URL to buku (fetching metadata unless `--offline`
  is used) and mirrors the resulting record into nb. If the URL already exists
  on one side, only the missing side is filled in.
- **`nb buku search`** — runs a buku search and prints the results.
- **`--dry-run`** — available on all write operations, prints the plan and
  writes nothing.
- **No network** during `import`, `export`, and `sync`. `add` fetches metadata
  like buku normally does unless `--offline` is passed.
- **Locked buku database detection** with a clear message.
- **Works with spaces, quotes, unicode, ampersands and multiline descriptions.**

## Requirements

- [nb](https://github.com/xwmx/nb) — tested with 7.25.6
- [buku](https://github.com/jarun/buku) — tested with 5.1
- `bash` (4+; nb runs plugins with `set -euf`-style options), `python3`
- `git` (used by nb for notebook history)

## Installation

Install straight from the plugin file (once this repo is on GitHub, replace
`<user>` with your GitHub username; nb converts GitHub blob URLs to raw URLs
automatically):

```bash
nb plugins install https://github.com/<user>/nb-buku-plugin/blob/main/buku.nb-plugin
```

Or from a local checkout:

```bash
nb plugins install /path/to/nb-buku-plugin/buku.nb-plugin
```

nb copies the file into `${NB_DIR}/.plugins/buku.nb-plugin` and loads it on
every invocation. Confirm with:

```bash
nb help buku
```

Uninstall with `nb plugins uninstall buku` (or remove
`${NB_DIR}/.plugins/buku.nb-plugin`).

## Usage

### Import buku bookmarks into nb

```bash
nb buku import                                  # into Bookmarks:
nb buku import --to 'Notes:reading/'            # into a notebook/folder
nb buku import --dry-run --verbose              # preview only
```

The target notebook/folder is created if missing (except during `--dry-run`).
The output ends with a summary such as:

```text
Import (buku -> nb): 150 added to Bookmarks:, 2 already in nb, 0 failed
```

### Export nb bookmarks into buku

```bash
nb buku export                                  # from Bookmarks: recursively
nb buku export --from 'Notes:reading/'          # from one notebook/folder
nb buku export --all                            # all unarchived global notebooks
nb buku export --dry-run --verbose              # preview only
```

Output looks like:

```text
Added: Example Title : https://example.com/a
Export (nb -> buku): 1 added, 150 already in buku, 0 failed (152 scanned)
```

Encrypted nb bookmarks (`*.bookmark.md.enc`) are skipped and counted.
Local notebooks are not included by `--all`; use `--from` with a selector for
those. (nb's `--all` here enumerates global notebooks under `NB_DIR`.)

### Sync

```bash
nb buku sync                                    # import then export, Bookmarks:
nb buku sync --to 'Bookmarks:' --from 'Notes:'
nb buku sync --all                              # import to Bookmarks:, export all
nb buku sync --dry-run --verbose
```

`sync` is the additive union of both sides. It never overwrites or deletes
entries. To delete or change a record, edit it in the owning tool (and future
`--update` support will be able to propagate edits). Deleting an entry on one
side while it still exists on the other means the next sync will bring it back.

### Add a URL to both tools

```bash
nb buku add https://example.com/article
nb buku add https://example.com/article --offline --title 'Example' \
  --tags 'reading,example' --comment 'Saved for later'
nb buku add https://example.com/article --to 'Bookmarks:inbox/'
nb buku add https://example.com/article --dry-run
```

- Without `--offline`, buku fetches the page title/description as usual; the
  final buku record is what gets mirrored into nb.
- If the URL already exists in buku, `--title`/`--tags`/`--comment` are ignored
  (edit buku with `buku -u`), and the existing record is mirrored into nb if
  missing.
- If the URL already exists in nb, the nb side is left untouched.

### Search buku

```bash
nb buku search alpha
nb buku search -t reading                       # pass buku options through
```

Search output and exit status come directly from buku.

## Options

| Option | Applies to | Meaning |
| --- | --- | --- |
| `--to <selector>` | `import`, `sync`, `add` | Target nb notebook/folder (default `Bookmarks:`). |
| `--from <selector>` | `export`, `sync` | Source nb notebook/folder (default `Bookmarks:`). |
| `--all` | `export`, `sync` | Use all unarchived global notebooks as source. Mutually exclusive with `--from`. |
| `--dry-run` | `import`, `export`, `sync`, `add` | Print the plan; write nothing. |
| `--verbose` | `import`, `export`, `sync`, `add` | Print per-item details. |
| `--tags`, `-t` | `add` | Comma-separated tags for buku (also used for nb). |
| `--title` | `add` | Title for buku (also used for nb). |
| `--comment`, `-c` | `add` | Description/comment for buku (also used for nb). |
| `--offline` | `add` | Do not fetch page metadata from the network. |

A `<selector>` is `<notebook>`, `<notebook>:`, or
`<notebook>:<folder>/` (nested folders are allowed). `..`, `.`, absolute
paths, and hidden path components are rejected.

## Data mapping

Bookmark identity is the **exact URL string** (no normalization is applied).

| buku | nb |
| --- | --- |
| `uri` | `<url>` line in a `.bookmark.md` file |
| `title` | `# Title` heading |
| `tags` (`alpha,beta`) | `## Tags` section (`#alpha #beta`) |
| `description` | `## Comment` section |

Details:

- nb automatically appends ` (host)` to imported titles. On export, that suffix
  is stripped only when it matches the URL's host. An untitled record becomes
  `# (host)` in nb and is exported back as an empty title.
- buku tags are split on commas, whitespace is replaced with `-`, leading `#`
  is removed, and duplicates are dropped (e.g. `with space` becomes
  `with-space` in nb, and exports back as the hyphenated tag).
- On export, buku's description is taken from `## Comment`; if there is no
  Comment, `## Description` is used as a fallback. If both exist, Comment wins.
- Sections inside fenced code blocks are not mistaken for headings.
- Each nb bookmark becomes one file via nb's internal `_bookmark` call, so nb
  naming, index updates, and git commits behave normally.
- buku index numbers are not preserved in nb (nb names files by timestamp);
  URL is the join key.

## Locked buku database

buku's locking is whole-database encryption (`buku -l` encrypts and removes
`bookmarks.db`; every command then fails with `Unlock database first`). The
plugin does not prompt for or store your password. If the database is locked,
all commands (`import`, `export`, `sync`, `search`) exit with status 2 and print:

```text
buku: the buku database is locked.
Unlock it first with `buku -k` (or `buku --unlock`), then re-lock with `buku -l` when finished.
```

Unlock manually (`buku -k`), run the plugin command, then re-lock (`buku -l`).

## Configuration

Environment variables:

- `NB_BUKU_DEFAULT_NOTEBOOK` — default notebook for import/export/add/sync
  (default: `Bookmarks`).
- `NB_BUKU_BUKU_BIN` — buku executable name or path (default: `buku`).

Both can be set in your shell profile or `.nbrc`.

## Exit status

- `0` success
- `1` error (including one or more failed records, which are reported)
- `2` buku database is locked
- `127` required tool (`buku`/`python3`) not found

## Testing

The test suite uses isolated temporary directories and a placeholder buku
database; it never reads or modifies your real `NB_DIR` or buku database:

```bash
bash tests/test-buku-plugin.sh
```

It covers help/registration, import/export/sync behavior and idempotency, unicode
and quoting, tag normalization, Comment vs Description mapping, duplicate and
encrypted-file handling, folder/notebook creation, `--all`, `add` (both
directions and dry-run), search, selector validation, missing buku, and the
locked-database path. The suite asserts that `NB_DIR` and `XDG_DATA_HOME` point
inside its temporary test root before running anything.

## Compatibility and limitations

- Add-only sync (v1): no updates, deletions, or conflict resolution yet.
  `--update` is planned.
- URL matching is exact; `http`/`https`, `www.`, trailing slash, and fragment
  differences are treated as different bookmarks.
- Encrypted nb bookmarks are skipped on export.
- `--all` for export only covers global notebooks under `NB_DIR`, not local
  notebooks (use `--from` for those).
- The plugin calls a few nb internals (`_bookmark`, `_notebooks`) to write
  bookmarks with normal index/git behavior. Tested with nb 7.25.6; nb updates
  could require small adjustments.
- buku is invoked with `--nostdin --np --tacit`; an interactive password prompt
  is never used.

## Project layout

```text
buku.nb-plugin              single-file nb plugin (Bash + embedded Python)
tests/test-buku-plugin.sh   isolated end-to-end test suite
README.md
```

## Roadmap

- `--update` mode to propagate title, tags, and description changes with an
  explicit conflict policy (e.g. `--prefer buku|nb`).
- Optional bulk commit batching for large imports.
- URL normalization options (scheme, `www`, trailing slash, fragment).
