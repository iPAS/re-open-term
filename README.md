# re-open-term

Open a named set of terminal tabs with one command.

Each session is a small file that lists tabs:
    a title, a directory, and optionally a command to run first.
`re-open-term.sh` opens them as GNOME Terminal tabs,
    or as windows of a [Byobu](https://www.byobu.org/) session.

![List the items of a session, then open them as Byobu windows](demo/overview.gif)

The demo uses Byobu.
Without `--byobu`, the same items open as tabs of GNOME Terminal.

```console
$ re-open-term.sh --items
  1  [on]   Home             /home/me
  2  [on]   Temporary files  /tmp  | ls -la
  3  [on]   System logs      /var/log  | df -h
  4  [off]  Root             /
$ re-open-term.sh --session default    # open the enabled items as tabs
$ re-open-term.sh --byobu -s default   # or as Byobu windows
```

## Requirements

- Linux with Bash (developed and tested on Bash 5.2)
- GNOME Terminal, or Byobu with tmux for `--byobu` and `--byobu-close`

## Install

```bash
git clone https://github.com/iPAS/re-open-term.git
cd re-open-term

# Make the command available. ~/.local/bin must be in your PATH.
mkdir -p ~/.local/bin
ln -s "$PWD/re-open-term.sh" ~/.local/bin/

# Start with the example session (-n keeps an existing file)
mkdir -p ~/.re-open-term
cp -n examples/default ~/.re-open-term/default
```

### Tab completion

It completes options, session names, item titles and directories.

![Complete an option, an item title and a session name with Tab](demo/completion.gif)

For Bash, add this line to `~/.bashrc`:

```bash
source <(re-open-term.sh --completion bash)
```

For Zsh, add this line to `~/.zshrc`, after `compinit`:

```zsh
source <(re-open-term.sh --completion zsh)
```

### Tab titles

Most shell prompts set their own title,
    which replaces the title of a tab as soon as the prompt appears.
To keep the titles, add this line at the end of `~/.bashrc`:

```bash
source <(re-open-term.sh --shell-title bash)
```

For Zsh, add this line at the end of `~/.zshrc`:

```zsh
source <(re-open-term.sh --shell-title zsh)
```

The tabs and windows are opened with Bash, so install the Bash line
    even if Zsh is your usual shell.
The Zsh line is for a Zsh that you start from there.

Then open a new tab with `re-open-term.sh` to see the result.
See [Tab titles in detail](#tab-titles-in-detail) for what the code does.

## Usage

![Create a session, then add, move, disable and delete items](demo/edit.gif)

| Command | What it does |
|---|---|
| `re-open-term.sh --session SESSION` | Open the session as GNOME Terminal tabs |
| `re-open-term.sh --byobu [-s SESSION]` | Open it in Byobu, or attach if it is already running |
| `re-open-term.sh --byobu-close [-s SESSION]` | Kill the Byobu session and all programs running in it |
| `re-open-term.sh --list` | List the sessions |
| `re-open-term.sh --create SESSION` | Create a session file without items |
| `re-open-term.sh --destroy SESSION` | Remove a session file |
| `re-open-term.sh --check [-s SESSION]` | Check the session file for problems, without running it |
| `re-open-term.sh --items [-s SESSION]` | List the items, including disabled ones |
| `re-open-term.sh --add TITLE,DESTINATION[,COMMAND] [-s SESSION]` | Add an item at the end |
| `re-open-term.sh --move ITEM TO [-s SESSION]` | Move an item to be in front of the item `TO` |
| `re-open-term.sh --delete ITEM [-s SESSION]` | Delete an item, enabled or not |
| `re-open-term.sh --enable ITEM [-s SESSION]` | Enable an item |
| `re-open-term.sh --disable ITEM [-s SESSION]` | Disable an item |
| `re-open-term.sh --completion bash\|zsh` | Print the completion code |
| `re-open-term.sh --shell-title bash\|zsh` | Print the code that keeps the tab titles |
| `re-open-term.sh --help` | Show the help |

Add `--config-path DIRECTORY` to any of these
    to use the session files in another directory.

- `ITEM` and `TO` are the number shown by `--items`, or an exact title.
- `-s` is short for `--session`.
- A session name without `--session` or `-s` before it is an error.
- Where `[-s SESSION]` is omitted,
    the session is the Byobu session that the command is run from.
    Outside Byobu, or if that has no session file, it is `default`.
    `--byobu-close` never uses `default`.
- `--add` splits its value at the first two commas,
    so only `COMMAND` may contain commas.
    Quote the value if it contains spaces:
    `--add 'Project,~/project,git status'`.
    The destination must exist.
    Your home directory at its start, such as `/home/you/project`,
    is stored as `${HOME}`.
- `--move` changes the order in which the tabs open.
    For example, `--move 3 1` puts item 3 first.
    Both numbers are those before the move.
    Comments in the session file stay where they are.
- `--delete` does not ask for confirmation.
    The items after the deleted one get new numbers.
- `--create` needs an existing directory, and never changes an existing file.
- `--destroy` does not ask for confirmation.
    The file is kept as `~/.re-open-term/.SESSION.bak`.
    If the session file is a symbolic link, only the link is removed.
    A running Byobu session is not killed; use `--byobu-close` for that.
- Opening a session that does not exist offers to create its file,
    with a few sample items.

## Session files

A session is the file `~/.re-open-term/SESSION`:

```bash
titles=(
  "Home"
  "Project"
#  "Logs"
)

destinations=(
  "${HOME}"
  "${HOME}/project"
#  "/var/log"
)

# Optional
commands=(
  ""
  "git status"
#  "ls -la"
)
```

- Row N of each array belongs to item N.
- All arrays must have the same number of rows.
    `commands` may be left out entirely;
    use `""` for an item without a command.
- Write one entry per line, in double or single quotes.
    Inside double quotes, write `\"`, `\$`, `` \` `` and `\\`
    for these characters themselves.
    `--add` does this for you.
- A disabled item has a leading `#` on its row in every array.
    `--enable` and `--disable` edit these for you.
- `--add`, `--move`, `--delete`, `--enable`, `--disable` and `--destroy`
    first copy the file
    to `~/.re-open-term/.SESSION.bak`,
    replacing the previous backup.
- After its command ends, a tab stays open with a shell.

> [!WARNING]
> A session file is Bash code, and opening a session runs it.
> Only open session files that you trust.
> The other options read the file as text and do not run it.

### Another location

`--config-path` replaces `~/.re-open-term` for one command:

```bash
re-open-term.sh --config-path ~/work/sessions --list
re-open-term.sh --config-path ~/work/sessions --session project
```

- The directory must exist. It is never created.
- Backups are kept in the same directory as the session file.
- Byobu knows its sessions only by name.
    If two directories have a session with the same name,
    `--byobu` attaches to the one that is already running.

## Tab titles in detail

`--shell-title` only prints code; it never edits your files.
To read the code before you install it, run
    `re-open-term.sh --shell-title bash`.

- It defines the function `set-term-title`,
    which you can also use yourself: `set-term-title My title`.
    Without a title, it gives the title back to your prompt.
- If your shell already has a function with that name, it is used instead.
    For this, the line must come after the code that defines it.
- A terminal that was not opened by `re-open-term.sh` keeps its usual title.

To write your own code instead, use these variables,
    which are set in each new shell:

- `GNOME_TAB_TITLE`: the item title, in GNOME Terminal tabs.
- `TERM_TAB_TITLE`: the session name, in Byobu windows.
    If your `~/.bashrc` defines a function named `set-term-title`,
    it is called with the session name.

## Tests

```bash
tests/run.sh
```

The tests use a temporary home directory and a separate tmux server,
    so they do not touch your sessions.
Tests that need tmux or Zsh are skipped if it is not installed.

## Demos

The GIFs are recorded from the `.tape` files in `demo/`
    with [VHS](https://github.com/charmbracelet/vhs) 2.
To record them again after a change:

```bash
demo/record.sh            # all of them
demo/record.sh overview   # or only one
```

This needs VHS, FFmpeg, Byobu, tmux and Git.
It uses a temporary home directory, `/tmp/demo-NAME`,
    and a separate tmux server, so it does not touch or show your sessions.

## License

[MIT](LICENSE)
