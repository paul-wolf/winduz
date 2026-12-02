# winduz

A macOS menu bar app and CLI for jumping between frequently-used directories in Ghostty + tmux (or Finder).

Click (or key-pick) a favorite and winduz does the right thing:

1. If a tmux pane is already `cd`'d to that directory anywhere, focus it.
2. Else, if a tmux session is running, open a new tmux **window** in it at that path (no new Ghostty window, no tabs).
3. Else, launch a fresh Ghostty window with a new tmux session rooted at that path.

The whole idea: one Ghostty window, one tmux session, many tmux windows — and a fast way to land wherever you need to be.

Hold `⌥` (or pass `wz open -f`) to open the directory in Finder instead.

## Requirements

- macOS 14+
- [Ghostty](https://ghostty.org/) installed at `/Applications/Ghostty.app`
- `tmux`
- Swift toolchain (comes with Xcode or Command Line Tools)
- `fzf` (optional, used by the shell functions below)

## Install

```sh
git clone git@github.com:paul-wolf/winduz.git
cd winduz
make install
```

This will:
1. Build a release binary.
2. Install `Winduz` and `wz` to `~/.local/bin/` (override with `PREFIX=/usr/local make install`).
3. Register a launchd agent so Winduz launches automatically at login.
4. Start Winduz immediately.

If `~/.local/bin` is not on your PATH, add it to `~/.zshrc`:

```sh
export PATH="$HOME/.local/bin:$PATH"
```

To uninstall:

```sh
make uninstall
```

## Development

```sh
make dev        # runs the debug build in the foreground
swift run Winduz
```

## Features

- **Menu bar dropdown** — click the folder icon to see all favorites; click one to open.
- **Floating window** — a pinnable, always-on-top panel with a filter box and selectable list.
- **Global hotkey** — `⌘⌥W` toggles the floating window from anywhere.
- **Keyboard nav in the window** — type to filter, arrow keys to move, Enter to open, Esc to clear or hide.
- **Built-in help** — the `?` button (or `⌘/`), the menu's Help item, and `wz cheat` all show the same cheat sheet, including the `wz` functions and aliases found in your `~/.zshrc`.
- **Pin toggle** — inside the window, toggle between `.floating` and normal levels.
- **Recently used first** — favorites are sorted by last-used timestamp.
- **Visit tracking** — optional zsh hook records every `cd` into `visits.jsonl` with frecency scoring.
- **Copy path** — `⌘`-click any directory or recently saved file in the menu to copy its path. Hover a row to see what click, `⌥` and `⌘` do.
- **Finder** — `⌥`-click or `⌥`-Enter opens a directory in Finder instead of a shell; "Close Duplicate Finder Windows" in the menu (or `wz dedupe`) closes every Finder window or tab showing a folder that another one already shows, keeping the frontmost; "Close All Finder Windows" (or `wz dedupe --all`) closes them all. The first time, macOS asks to let Winduz (or your terminal, for `wz`) control Finder.
- **Recently Saved** — macOS has no "file saved" event, so the app watches `~` with FSEvents and records files that look saved: anything written outside `~/Library`, dot-directories, git checkouts and build/temp clutter (iCloud Drive and `~/Library/CloudStorage` count; app containers and app-state files like `.plist` and SQLite don't). The last few appear in the menu; click one to reveal it in Finder, `⌥`-click to open its folder in Ghostty+tmux, `⌘`-click to copy its path. Only recorded while the app runs. macOS may ask once to let Winduz access Desktop, Documents and Downloads.
- **Live reload** — edits to favorites via the CLI show up in the app without a restart (via filesystem watcher).
- **Shared storage** — `~/Library/Application Support/Winduz/favorites.json` is the single source of truth for both the app and CLI.

## CLI

```
wz                            # list favorites (default)
wz ls [--all] [--tab]         # list favorites; --all adds most used projects (the menu's list); --tab for name<TAB>path
wz add [path] [--name N]      # add favorite; path defaults to $PWD, name defaults to basename
wz rm [name|path]             # remove favorite (defaults to $PWD)
wz open [name|path|dir] [-f]  # open a favorite or any directory in Ghostty+tmux; -f opens it in Finder
wz touch [name|path]          # mark as recently used (bumps it to the top)
wz visit [path]               # record a visit (for chpwd hook)
wz top [-l N] [--tree]        # top visited directories by frecency; --tree rolls up to git checkouts
wz find <words...>            # search every visited or noted directory by name, path or note
wz note [dir] [text...]       # set a note, or with no text generate a description; --ai, --all, --refresh, --clear, --list
wz info [name|dir]            # visit history for a directory's tree (defaults to $PWD)
wz saved [words] [-f] [-c]    # files recently saved under ~; -f reveals the newest (match) in Finder, -c copies its path
wz dedupe [--all]             # close duplicate Finder windows and tabs; --all closes every one
wz cheat                      # every command, shell function and keyboard shortcut
```

Examples:

```sh
wz add                              # add current directory
wz add ~/prj/foo --name foo
wz open foo
wz open /tmp                        # works with arbitrary dirs, not just favorites
wz open -f foo                      # in Finder
```

## Directory descriptions

```sh
wz note ~/yew.io/hmrc tax records   # your own words; always shown in preference to anything generated
wz note ~/prj/foo                   # no text: generate a description from the directory's contents
wz note --all                       # do that for every visited project and favorite
wz note ~/prj/foo --ai              # also ask Claude for a summary and search keywords
wz note ~/prj/foo --ai --dry-run    # print exactly what would be sent, and stop
wz note --all --ai -l 20            # AI summaries for the 20 most used
```

Generation is local: it reads file names, the README's opening lines and the git config. `--ai` is opt-in and runs the `claude` CLI; it is sent those facts plus top-level file and directory names, never file contents.

## Shell integration (zsh)

Add to your `~/.zshrc`:

```zsh
# Interactive fuzzy picker that cds in the current shell
wzcd() {
  local p
  p=$(wz ls --tab | fzf --delimiter=$'\t' --with-nth=1,2 --height=40% --reverse --prompt='wz> ' | awk -F'\t' '{print $2}')
  [ -n "$p" ] && wz touch "$p" && cd "$p"
}

# Interactive picker (or direct arg) that launches in Ghostty+tmux
wzgo() {
  if [ -n "$1" ]; then
    wz open "$1"
    return
  fi
  local p
  p=$(wz ls --tab | fzf --delimiter=$'\t' --with-nth=1,2 --height=40% --reverse --prompt='wz> ' | awk -F'\t' '{print $2}')
  [ -n "$p" ] && wz open "$p"
}

# cd to the folder of the newest saved file, e.g. `wzs` or `wzs pdf`
wzs() { local d; d=$(wz saved --dir "$@") && cd "$d"; }

# Auto-record every cd for future frecency ranking
autoload -U add-zsh-hook
_wz_visit() { wz visit "$PWD" &!; }
add-zsh-hook chpwd _wz_visit
_wz_visit   # also record the directory each new shell starts in
```

Then `source ~/.zshrc`.

## Keyboard shortcuts (floating window)

| Key           | Action                                    |
|---------------|-------------------------------------------|
| `⌘⌥W`         | Toggle the window (global, hides if focused) |
| typing        | Search names, paths and notes across all history |
| `↑` / `↓`     | Move selection                            |
| `Enter`       | Open selected                             |
| `⌥Enter`      | Open selected in Finder                   |
| `Esc`         | Clear filter if non-empty, else hide window |
| `⌘/`          | Toggle help                               |
| click         | Open that row (`⌥`-click: in Finder)      |

## Storage

- `~/Library/Application Support/Winduz/favorites.json` — favorites list (pretty JSON).
- `~/Library/Application Support/Winduz/visits.jsonl` — append-only visit log (JSON per line).
- `~/Library/Application Support/Winduz/notes.json` — per-directory records: your note plus a generated summary and facts (kind, languages, git remote, file types). Visit data is not copied here; it stays in the visit log.

All are plain text; edit or back up freely.
