#!/bin/bash

# Tests for re-open-term.sh. They use a temporary HOME, a stub instead of
# gnome-terminal, and a separate tmux server.

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
script="$root/re-open-term.sh"
work="$(mktemp -d)" || exit 1

export HOME="$work/home"
export TMUX_TMPDIR="$work/tmux"
export STUB_LOG="$work/terminal.log"
unset TMUX TMUX_PANE TERM_TAB_TITLE GNOME_TAB_TITLE
sessions="$HOME/.re-open-term"
mkdir -p "$sessions" "$TMUX_TMPDIR" "$work/bin" "$HOME/a dir"
PATH="$work/bin:$PATH"

cleanup() {
  command -v tmux >/dev/null && tmux kill-server 2>/dev/null
  rm -rf -- "$work"
}
trap cleanup EXIT

cat >"$work/bin/gnome-terminal" <<'STUB'
#!/bin/bash
printf '<%s>' "$@" >>"$STUB_LOG"
printf '\n' >>"$STUB_LOG"
# Run the tab if requested, with a command for the shell that stays open
if [[ -n "${STUB_RUN:-}" ]]; then
  while [[ "$1" != -- ]]; do shift; done
  "${@:2}" <<<'echo shell started' 2>&1
fi
STUB
# Plain tmux without attaching, because the tests have no terminal
cat >"$work/bin/byobu-tmux" <<'STUB'
#!/bin/bash
[[ "$1" == attach-session ]] && exit 0
exec tmux -f /dev/null "$@"
STUB
chmod +x "$work/bin/"*

passed=0
failed=0

report() {
  if [[ "$1" == true ]]; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    printf 'FAILED: %s\n--- output (status %s)\n%s\n---\n' \
      "$2" "$status" "$output"
  fi
}

# Set output and status
run() {
  output="$("$script" "$@" 2>&1 </dev/null)"
  status=$?
}

# Usage: expect NAME STATUS TEXT; checks the last run
expect() {
  local ok=false
  [[ "$status" == "$2" && "$output" == *"$3"* ]] && ok=true
  report "$ok" "$1"
}

# Usage: expect_equal NAME ACTUAL EXPECTED
expect_equal() {
  local ok=false
  output="actual:   $2"$'\n'"expected: $3"
  status=-
  [[ "$2" == "$3" ]] && ok=true
  report "$ok" "$1"
}

write_session() {
  cat >"$sessions/$1"
}

sample() {
  write_session "$1" <<'SESSION'
# A comment
titles=(
  'Home'
  # Work projects
  "My: dir"
#  'Off'
)
destinations=(
  "${HOME}"
  "${HOME}/a dir"
#  '/nonexistent'
)
commands=(
  ''
  'echo "hi"'
#  'false'
)
SESSION
}


# --- Help and argument errors
run
expect 'no parameter shows the help' 0 'Usage: re-open-term.sh'
run --help
expect '--help' 0 'Usage: re-open-term.sh'
run --nope
expect 'unknown option' 1 'unknown option: --nope'
run -s a --session b
expect 'two --session options' 1 'multiple session names'
run --session
expect '--session without a name' 1 '--session needs a session name'
run -s --byobu
expect '-s followed by an option' 1 '-s needs a session name'
run -s ''
expect '-s with an empty name' 1 "invalid session name: ''"
run --items --check
expect 'two actions' 1 'only one of'
run --items --byobu
expect 'action with --byobu' 1 'cannot be combined'
run --enable
expect '--enable without an item' 1 'needs an item'
run --enable -s work
expect '--enable followed by -s' 1 'needs an item'
run --items -s ../x
expect 'session name with a slash' 1 'invalid session name'
run --items -s .hidden
expect 'hidden session name' 1 'invalid session name'
run --list
expect 'no sessions' 0 'No sessions found.'
run --items
expect 'missing default session' 1 "session 'default' does not exist"

# --- Items
sample work
run --list
expect_equal '--list' "$output" work
run --items -s work
expect '--items: enabled' 0 '  2  [on]   My: dir'
expect '--items: disabled' 0 '  3  [off]  Off'
expect '--items: command' 0 '| echo "hi"'

run --items -s work
expect '--items -s SESSION' 0 '  2  [on]   My: dir'
run --session work --items
expect '--session SESSION --items' 0 '  2  [on]   My: dir'

original="$(<"$sessions/work")"
run --disable 'My: dir' -s work
expect '--disable by title' 0 'Item 2 (My: dir) is now disabled.'
expect_equal 'three rows are commented' \
  "$(grep -c '^#  ' "$sessions/work")" 6
expect_equal 'backup is the previous version' \
  "$(<"$sessions/.work.bak")" "$original"
run --disable 2 -s work
expect '--disable twice' 0 'already disabled'
run --enable 2 -s work
expect '--enable by number' 0 'Item 2 (My: dir) is now enabled.'
expect_equal 'enable restores the file' "$(<"$sessions/work")" "$original"
run --enable 9 -s work
expect 'item number out of range' 1 'no item number 9'
run --enable Nothing -s work
expect 'unknown title' 1 "no item titled 'Nothing'"
run --list
expect_equal '--list hides backups' "$output" work

# --- Create
run --create empty
expect '--create' 0 "Created: $sessions/empty"
expect_equal '--create defines the three empty arrays' "$(
  # shellcheck source=/dev/null
  source "$sessions/empty"
  declare -p titles destinations commands
)" $'declare -a titles=()\ndeclare -a destinations=()\ndeclare -a commands=()'
run --check -s empty
expect '--check on a created file' 0 'Items: 0 (0 enabled), errors: 0'
run --create work
expect '--create on an existing session' 1 "session 'work' already exists"
expect_equal 'the existing session is unchanged' \
  "$(<"$sessions/work")" "$original"
ln -s "$work/nowhere" "$sessions/dangling"
run --create dangling
expect '--create on a broken link' 1 'already exists'
expect_equal 'nothing is created through the link' \
  "$([[ -e "$work/nowhere" ]] && echo yes)" ''
rm -- "$sessions/empty" "$sessions/dangling"

run --create
expect '--create without a name' 1 '--create needs a session name'
run --create --list
expect '--create followed by an option' 1 '--create needs a session name'
run --create ''
expect '--create with an empty name' 1 'invalid session name'
run --create a/b
expect '--create with a slash' 1 'invalid session name'
run --create a -s b
expect '--create with another session' 1 'multiple session names'
run --create a --byobu
expect '--create with --byobu' 1 'cannot be combined'
run --create a --items
expect '--create with --items' 1 'only one of'

output="$(HOME="$work/bin" "$script" --create a 2>&1)"
status=$?
expect '--create without the default directory' 1 \
  "does not exist: $work/bin/.re-open-term"
expect '--create suggests mkdir' 1 \
  "To create it, run: mkdir -p $work/bin/.re-open-term"
expect_equal '--create does not create the directory' \
  "$([[ -e "$work/bin/.re-open-term" ]] && echo yes)" ''
run --config-path "$work/no dir" --create a
expect 'the suggested directory is quoted' 1 "mkdir -p $work/no\\ dir"

# --- Add
# Usage: values SESSION; print the arrays of the session file as Bash sees them
values() (
  # shellcheck source=/dev/null
  source "$sessions/$1"
  printf '<%s>' "${titles[@]}" -- "${destinations[@]}" -- "${commands[@]}"
)

run --create added
run --add 'First,~/a dir,echo a, b' -s added
expect '--add to an empty session' 0 'Item 1 (First) is added.'
expect_equal '--add stores ~ as HOME' \
  "$(grep -c '^  "${HOME}/a dir"$' "$sessions/added")" 1
run --add 'Second,/tmp' -s added
expect '--add without a command' 0 'Item 2 (Second) is added.'
expect_equal 'the added values' "$(values added)" \
  "<First><Second><--><$HOME/a dir></tmp><--><echo a, b><>"
expect_equal '--add keeps a backup' \
  "$(grep -c Second "$sessions/.added.bak")" 0

mkdir -p "$HOME/it's \$5"
# shellcheck disable=SC1003 # a backslash at the end is intended
tricky=("it's" 'say "hi" $x \' "it's \"\$x\"" '`id`' 'a\\b \${HOME} \"'
  '# not a comment' '~')
for title in "${tricky[@]}"; do
  run --create tricky
  run --add "$title,~/it's \$5,: '\$x' \"a\"" -s tricky
  expect "--add: $title" 0 "Item 1 ($title) is added."
  expect_equal "--add stores exactly: $title" "$(values tricky)" \
    "<$title><--><$HOME/it's \$5><--><: '\$x' \"a\">"
  expect_equal "--add uses only double quotes: $title" \
    "$(grep -c '^  ".*"$' "$sessions/tricky")" 3
  run --items -s tricky
  expect "--items shows the command exactly: $title" 0 ": '\$x' \"a\""
  before="$(<"$sessions/tricky")"
  run --disable "$title" -s tricky
  run --items -s tricky
  expect "the added item can be disabled: $title" 0 "[off]  $title"
  run --enable 1 -s tricky
  expect_equal "and enabled: $title" "$(<"$sessions/tricky")" "$before"
  rm -- "$sessions/tricky"
done
for directory in '$HOME' '${HOME}/a dir' '~' .; do
  run --add "Home,$directory" -s added
  expect "--add with $directory" 0 'is added'
done
expect '--add warns about a used title' 0 'Warning: item 3 has the same title'

before="$(<"$sessions/added")"
for value in 'X,/nonexistent' "X,$script" 'X,/tmp,if' "X,/tmp,: '" 'X,' ',/tmp' 'X' \
  $'X\nY,/tmp' 'X,$OTHER/x'; do
  run --add "$value" -s added
  expect "--add refuses: $value" 1 'Error: '
done
expect_equal 'a refused item changes nothing' "$(<"$sessions/added")" "$before"
run --add
expect '--add without a value' 1 '--add needs TITLE'
run --add -s added
expect '--add followed by -s' 1 '--add needs TITLE'
run --add 'X,/tmp' -s nowhere
expect '--add to a missing session' 1 "session 'nowhere' does not exist"

# The full path of the home directory
mkdir -p "${HOME}2"
run --create paths
for directory in "$HOME" "$HOME/" "$HOME/a dir" "${HOME}2" "$HOME/it's \$5"; do
  run --add "Path,$directory" -s paths
done
expect_equal '--add stores the home directory as HOME' \
  "$(sed -n '/^destinations/,/^)/p' "$sessions/paths")" \
  "$(printf '%s\n' 'destinations=(' '  "${HOME}"' '  "${HOME}/"' \
    '  "${HOME}/a dir"' "  \"${HOME}2\"" "  \"\${HOME}/it's \\\$5\"" ')')"
run --check -s paths
expect 'the full paths are valid' 0 'errors: 0'
rm -- "$sessions/paths"

# titles=() on one line, and no commands
printf 'titles=()\ndestinations=( ) # none\n' >"$sessions/added"
run --add 'A,/tmp' -s added
expect_equal '--add to one-line arrays' "$(<"$sessions/added")" \
  $'titles=(\n  "A"\n)\ndestinations=(\n  "/tmp"\n) # none'
run --add 'B,/' -s added
run --disable A -s added
run --add 'C,/,ls' -s added
expect '--add defines commands' 0 'Item 3 (C) is added.'
expect_equal 'commands match the items' "$(values added)" \
  '<B><C><--></></><--><><ls>'
run --items -s added
expect 'the disabled item stays disabled' 0 '  1  [off]  A'
printf 'titles=(\n\t"A"\n)\ndestinations=(\n\t"/"\n)' >"$sessions/added"
run --add 'B,/,ls' -s added
expect_equal '--add without a final newline, with tabs' \
  "$(<"$sessions/added")" \
  $'titles=(\n\t"A"\n\t"B"\n)\ndestinations=(\n\t"/"\n\t"/"\n)\n\ncommands=(\n\t""\n\t"ls"\n)'
: >"$sessions/added"
run --add 'A,/' -s added
expect '--add without arrays' 1 'titles and destinations are not defined'
rm -- "$sessions/added"

# --- Delete
sample gone
before="$(<"$sessions/gone")"
run --delete 'My: dir' -s gone
expect '--delete by title' 0 \
  "Item 2 (My: dir) is deleted. The previous version is in $sessions/.gone.bak"
expect_equal 'only the rows of the item are removed' "$(<"$sessions/gone")" \
  "$(grep -v -e 'My: dir' -e 'a dir' -e 'echo' <<<"$before")"
expect_equal '--delete keeps a backup' "$(<"$sessions/.gone.bak")" "$before"
run --delete 2 -s gone
expect '--delete a disabled item, renumbered' 0 'Item 2 (Off) is deleted.'
run --delete 1 -s gone
expect '--delete the last item' 0 'Item 1 (Home) is deleted.'
run --check -s gone
expect 'the file without items is valid' 0 'Items: 0 (0 enabled), errors: 0'
run --add 'New,/' -s gone
expect '--add after deleting all items' 0 'Item 1 (New) is added.'

run --add 'New,/tmp' -s gone
before="$(<"$sessions/gone")"
run --delete New -s gone
expect '--delete an ambiguous title' 1 "several items are titled 'New'"
run --delete 3 -s gone
expect '--delete an unknown number' 1 'no item number 3'
run --delete 0 -s gone
expect '--delete item 0' 1 'no item number 0'
run --delete Nothing -s gone
expect '--delete an unknown title' 1 "no item titled 'Nothing'"
run --delete -s gone
expect '--delete without an item' 1 '--delete needs an item'
run --delete 1 --disable 1 -s gone
expect '--delete with --disable' 1 'only one of'
expect_equal 'a refused --delete changes nothing' "$(<"$sessions/gone")" "$before"
run --delete 1 -s nowhere
expect '--delete from a missing session' 1 "session 'nowhere' does not exist"

printf 'titles=(\n  "A"\n#  "B"\n)\ndestinations=(\n  "/"\n#  "/tmp"\n)\n' \
  >"$sessions/gone"
run --delete A -s gone
expect_equal '--delete without commands' "$(<"$sessions/gone")" \
  $'titles=(\n#  "B"\n)\ndestinations=(\n#  "/tmp"\n)'
rm -- "$sessions/gone"

# --- Move
sample moved
before="$(<"$sessions/moved")"
run --move 3 1 -s moved
expect '--move a disabled item up' 0 \
  "Item 3 (Off) is moved in front of 'Home'. It is now item 1."
# The comment inside titles stays between Home and My: dir
expect_equal 'only the rows of the item are moved' "$(<"$sessions/moved")" \
  "# A comment
titles=(
#  'Off'
  'Home'
  # Work projects
  \"My: dir\"
)
destinations=(
#  '/nonexistent'
  \"\${HOME}\"
  \"\${HOME}/a dir\"
)
commands=(
#  'false'
  ''
  'echo \"hi\"'
)"
expect_equal '--move keeps a backup' "$(<"$sessions/.moved.bak")" "$before"
run --check -s moved
expect 'the file is valid after --move' 0 'Items: 3 (2 enabled), errors: 0'
run --move Off 'My: dir' -s moved
expect '--move down, by title' 0 \
  "Item 1 (Off) is moved in front of 'My: dir'. It is now item 2."
run --items -s moved
expect_equal '--move changes the order of the items' \
  "$(awk '{ print $1, $2, $3 }' <<<"$output")" \
  $'1 [on] Home\n2 [off] Off\n3 [on] My:'

before="$(<"$sessions/moved")"
rm -- "$sessions/.moved.bak"
run --move 1 2 -s moved
expect '--move to the same place' 0 "Item 1 (Home) is already in front of 'Off'."
run --move 2 Off -s moved
expect '--move in front of itself' 1 'cannot be moved in front of itself'
run --move 4 1 -s moved
expect '--move an unknown number' 1 'no item number 4'
run --move 1 4 -s moved
expect '--move to an unknown number' 1 'no item number 4'
run --move Home Nothing -s moved
expect '--move to an unknown title' 1 "no item titled 'Nothing'"
run --move
expect '--move without items' 1 '--move needs two items'
run --move 1
expect '--move with one item' 1 '--move needs two items'
run --move 1 -s moved
expect '--move with one item and a session' 1 '--move needs two items'
run --move 1 --session moved
expect '--move with one item and --session' 1 '--move needs two items'
run --move 3 1 --delete 1 -s moved
expect '--move with --delete' 1 'only one of'
expect_equal 'an unneeded or refused --move changes nothing' \
  "$(<"$sessions/moved")$([[ -e "$sessions/.moved.bak" ]] && echo backup)" \
  "$before"
run --move 1 2 -s nowhere
expect '--move in a missing session' 1 "session 'nowhere' does not exist"
run --add 'Home,/' -s moved
run --move 3 Home -s moved
expect '--move to an ambiguous title' 1 "several items are titled 'Home'"

printf 'titles=(\n  "A"\n  "B"\n)\ndestinations=(\n  "/"\n  "/tmp"\n)' \
  >"$sessions/moved"
run --move B A -s moved
expect_equal '--move without commands' "$(<"$sessions/moved")" \
  $'titles=(\n  "B"\n  "A"\n)\ndestinations=(\n  "/tmp"\n  "/"\n)'
rm -- "$sessions/moved"

# --- Destroy
sample doomed
before="$(<"$sessions/doomed")"
run --destroy doomed
expect '--destroy' 0 \
  "Session 'doomed' is removed. The previous version is in $sessions/.doomed.bak"
expect_equal 'the session file is gone' \
  "$([[ -e "$sessions/doomed" ]] && echo yes)" ''
expect_equal '--destroy keeps a backup' "$(<"$sessions/.doomed.bak")" "$before"
expect_equal 'other sessions are kept' "$("$script" --list)" work
run --destroy doomed
expect '--destroy a missing session' 1 "session 'doomed' does not exist"
run --create doomed
expect 'a destroyed session can be created again' 0 'Created:'

# default -> alias -> doomed, and direct -> doomed
ln -s doomed "$sessions/alias"
ln -s alias "$sessions/default"
ln -s doomed "$sessions/direct"
before="$(<"$sessions/doomed")"
run --destroy alias
expect 'destroying a link breaks the links to it' 0 \
  "Warning: session 'default' was a link to it"
expect_equal 'links to the other file still work' \
  "$(grep -c direct <<<"$output")" 0
expect_equal 'the file behind the link is kept' \
  "$(<"$sessions/doomed")" "$before"
expect_equal 'the backup of a link is a file' \
  "$([[ -L "$sessions/.alias.bak" ]] && echo link)" ''
run --destroy doomed
expect '--destroy warns about links' 0 \
  "Warning: session 'direct' was a link to it"
rm -- "$sessions/default" "$sessions/direct"

run --destroy
expect '--destroy without a session' 1 '--destroy needs a session name'
run --destroy -s work
expect '--destroy followed by -s' 1 '--destroy needs a session name'
run --destroy ''
expect '--destroy with an empty name' 1 'invalid session name'
run --destroy ../.re-open-term/work
expect '--destroy with a path' 1 'invalid session name'
run --destroy .work.bak
expect '--destroy a backup' 1 'invalid session name'
run --destroy work -s other
expect '--destroy with another session' 1 'multiple session names'
run --destroy work --byobu
expect '--destroy with --byobu' 1 'cannot be combined'
run --destroy work --create work
expect '--destroy with --create' 1 'only one of'
expect_equal 'a refused --destroy removes nothing' "$("$script" --list)" work

# --- Check
run --check -s work
expect '--check: disabled problem is a warning' 0 'errors: 0, warnings: 1'
run --enable Off -s work
run --check -s work
expect '--check: enabled problem is an error' 1 \
  'Error: item 3 (Off): destination does not exist: /nonexistent'

printf 'titles=(\n' >"$sessions/syntax"
run --check -s syntax
expect '--check: syntax error' 1 'invalid Bash syntax'

printf 'touch "%s"\ntitles=(\n)\ndestinations=(\n)\n' "$work/ran" \
  >"$sessions/code"
run --check -s code
expect '--check: no items' 0 'no items are enabled'
run --items -s code
expect_equal 'the file is not executed' \
  "$([[ -e "$work/ran" ]] && echo yes || echo no)" no

write_session command <<'SESSION'
titles=(
  'A'
)
destinations=(
  '/'
)
commands=(
  'if'
)
SESSION
run --check -s command
expect '--check: invalid command' 1 'invalid command: if'

mkdir -p "$sessions"
cp "$root/examples/default" "$sessions/default"
run --items
expect 'the example session has items' 0 '  4  [off]  Root'
run --check
expect 'the example session is valid' 0 'errors: 0, warnings: 0'

# --- Equal numbers of items
write_session uneven <<'SESSION'
titles=(
  'A'
  'B'
)
destinations=(
  '/'
  '/'
)
commands=(
  ''
)
SESSION
for arguments in '--check' '--items' '--enable 1' '--disable 1' ''; do
  # shellcheck disable=SC2086 # split into option and item
  run $arguments -s uneven
  expect "uneven commands: ${arguments:-open}" 1 'different numbers of'
done

# --- GNOME Terminal
sample work
before="$(<"$sessions/work")"
for arguments in '' '--byobu' '--byobu-close' '--check' '--items' \
  '--enable 3' '--disable 1' '--list' '-s work'; do
  # shellcheck disable=SC2086 # split into option and item
  run $arguments work
  expect "a session name needs --session: ${arguments:-open}" 1 \
    'unexpected argument: work (to name a session, use: --session work)'
done
run work --items
expect 'a session name before the option' 1 'unexpected argument: work'
run 'a b'
expect 'the suggested option is quoted' 1 '--session a\ b'
expect_equal 'nothing was changed' "$(<"$sessions/work")" "$before"
expect_equal 'nothing was opened' "$(cat "$STUB_LOG" 2>/dev/null)" ''
run --session work
expect 'open' 0 "Session file: $sessions/work"
expect_equal 'one tab per enabled item' "$(wc -l <"$STUB_LOG")" 2
expect_equal 'tab without a command' "$(sed -n 1p "$STUB_LOG")" \
  "<--tab><--title=Home><--working-directory=$HOME><--><env><GNOME_TAB_TITLE=Home><bash>"
expect_equal 'tab with a command' "$(sed -n 2p "$STUB_LOG")" \
  "<--tab><--title=My: dir><--working-directory=$HOME/a dir><--><env><GNOME_TAB_TITLE=My: dir><bash><-lc><eval echo\\ \\\"hi\\\"; exec bash>"

: >"$STUB_LOG"
run -s work
expect_equal '-s opens the tabs' "$(wc -l <"$STUB_LOG")" 2

# A shell follows the command, whatever the command ends with
# shellcheck disable=SC1003 # a backslash at the end is intended
command_endings=('echo ran &' 'echo ran;' 'echo ran # note' 'echo ran \')
for command in "${command_endings[@]}"; do
  printf '%s=(\n  %s\n)\n' titles "'A'" destinations "'/'" \
    commands "'$command'" >"$sessions/ending"
  run --check -s ending
  expect "--check: $command" 0 'errors: 0, warnings: 0'
  STUB_RUN=1 run -s ending
  expect "the command runs: $command" 0 'ran'
  expect "a shell follows: $command" 0 'shell started'
done
rm "$sessions/ending"

run -s new
expect 'creating a session can be declined' 0 'cancelled'
output="$("$script" -s new 2>&1 <<<y)"
status=$?
expect 'create a session' 0 "Created: $sessions/new"
run --items -s new
expect 'the created session is valid' 0 '  3  [on]   Development'

# --- Another location for the session files
other="$work/other dir"
mkdir -p "$other"
sample work
sed 's/Home/Elsewhere/' "$sessions/work" >"$other/elsewhere"
cp "$other/elsewhere" "$other/work"
original="$(<"$sessions/work")"

run --config-path "$other" --list
expect_equal '--config-path --list' "$output" $'elsewhere\nwork'
run --items -s work --config-path "$other/"
expect '--config-path after the other options' 0 '  1  [on]   Elsewhere'
run --config-path "$other/" --check -s elsewhere
expect '--config-path --check' 0 "Session file: $other/elsewhere"
output="$(cd "$work" && "$script" --config-path 'other dir' --items -s work)"
status=$?
expect 'relative --config-path' 0 'Elsewhere'

run --config-path "$other" --create made
expect '--config-path --create' 0 "Created: $other/made"
rm -- "$other/made"
run --config-path "$other" --create made
run --config-path "$other" --add 'A,/' -s made
expect '--config-path --add' 0 'Item 1 (A) is added.'
run --config-path "$other" --add 'B,/' -s made
run --config-path "$other" --move B A -s made
expect '--config-path --move' 0 "Item 2 (B) is moved in front of 'A'."
run --config-path "$other" --delete A -s made
expect '--config-path --delete' 0 "previous version is in $other/.made.bak"
sample made
run --config-path "$other" --destroy made
expect '--config-path --destroy' 0 "previous version is in $other/.made.bak"
expect_equal 'the same name in the default directory is kept' \
  "$([[ -f "$sessions/made" && ! -e "$other/made" ]] && echo yes)" yes
rm -- "$sessions/made"
run --config-path "$other" --disable 1 -s work
expect '--config-path --disable' 0 'Item 1 (Elsewhere) is now disabled.'
expect_equal 'the backup is next to the session file' \
  "$([[ -f "$other/.work.bak" ]] && echo yes)" yes
expect_equal 'the default session file is unchanged' \
  "$(<"$sessions/work")" "$original"
run --config-path "$other" --enable 1 -s work
expect '--config-path --enable' 0 'Item 1 (Elsewhere) is now enabled.'

: >"$STUB_LOG"
run --config-path "$other" -s work
expect_equal '--config-path opens the tabs' \
  "$(grep -c -e '--title=Elsewhere' "$STUB_LOG")" 1
output="$("$script" --config-path "$other" -s new 2>&1 <<<y)"
status=$?
expect '--config-path creates a session file' 0 "Created: $other/new"

: >"$STUB_LOG"
for arguments in '-s work' '--byobu' '--byobu-close' '--list' '--check' \
  '--items' '--enable 1' '--disable 1'; do
  # shellcheck disable=SC2086 # split into option and item
  output="$("$script" --config-path "$work/missing" $arguments 2>&1 <<<y)"
  status=$?
  expect "missing directory: $arguments" 1 \
    "not an existing directory: $work/missing"
done
expect_equal 'the missing directory is not created' \
  "$([[ -e "$work/missing" ]] && echo yes)$(<"$STUB_LOG")" ''
output="$(HOME="$work/bin" "$script" \
  --config-path "$work/bin/.re-open-term" -s work 2>&1 <<<y)"
status=$?
expect 'the default directory, given but missing' 1 \
  'not an existing directory'
run --config-path "$other/work" --list
expect 'a file as --config-path' 1 'not an existing directory'
run --config-path
expect '--config-path without a directory' 1 'needs a directory'
run --config-path ''
expect '--config-path with an empty name' 1 'needs a directory'
run --config-path --list
expect '--config-path followed by an option' 1 'needs a directory'
run --config-path "$other"
expect '--config-path alone' 1 'to open a session, use --session'
rm -- "$other/new"


# --- Completion candidates
sample work
run --complete 0 ''
expect 'complete: options' 0 '--byobu-close'
expect_equal 'complete: no session names without an option' \
  "$(grep -x work <<<"$output")" ''
for option in --byobu --byobu-close --check --items '--enable Off' '--add A,/' \
  '--delete Off' '--move Off Home'; do
  # shellcheck disable=SC2086 # split into option and item
  set -- $option
  run --complete "$#" "$@" ''
  expect_equal "complete: --session after $option" "$output" --session
done
run --complete 0 ''
expect 'complete: --session' 0 '--session'
for option in -s --session; do
  run --complete 1 "$option" ''
  expect_equal "complete: sessions after $option" "$output" \
    $'code\ncommand\ndefault\nnew\nsyntax\nuneven\nwork'
done
run --complete 2 -s work ''
expect 'complete: options after the session' 0 '--byobu'
run --complete 3 -s work --enable ''
expect_equal 'complete: items after the session' "$output" Off
run --complete 1 --enable '' -s work
expect_equal 'complete: items before the session' "$output" Off
run --complete 1 --enable '' --session work
expect_equal 'complete: items to enable' "$output" Off
run --complete 1 --disable '' -s work
expect_equal 'complete: items to disable' "$output" $'Home\nMy: dir'
run --complete 1 --completion ''
expect_equal 'complete: shells' "$output" $'bash\nzsh'
run --complete 0 ''
expect 'complete: --config-path' 0 '--config-path'
run --complete 3 --config-path "$other" -s ''
expect_equal 'complete: sessions in --config-path' "$output" $'elsewhere\nwork'
run --complete 1 --disable '' -s work --config-path "$other"
expect_equal 'complete: items in a later --config-path' "$output" \
  $'Elsewhere\nMy: dir'
mkdir -p "$HOME/more"
cp "$other/elsewhere" "$HOME/more/tilde"
# shellcheck disable=SC2088 # as typed, not expanded
for directory in '~/more' '$HOME/more/'; do
  run --complete 3 --config-path "$directory" -s ''
  expect_equal "complete: sessions in $directory" "$output" tilde
done
run --complete 2 --config-path "$other" ''
expect 'complete: options after --config-path' 0 '--session'
run --complete 0 ''
expect 'complete: --create' 0 '--create'
expect 'complete: --add' 0 '--add'
expect 'complete: --delete' 0 '--delete'
expect 'complete: --move' 0 '--move'
run --complete 2 -s work ''
expect 'complete: --move after the session' 0 '--move'
run --complete 1 --move '' -s work
expect_equal 'complete: items to move' "$output" $'Home\nMy: dir\nOff'
run --complete 2 --move Off '' -s work
expect_equal 'complete: items to move in front of' "$output" \
  $'Home\nMy: dir\nOff'
run --complete 4 -s work --move Off ''
expect_equal 'complete: the second item, after the session' "$output" \
  $'Home\nMy: dir\nOff'
run --complete 4 --move Off Home -s ''
expect 'complete: sessions after --move' 0 $'\nwork'
run --complete 1 --delete '' -s work
expect_equal 'complete: items to delete' "$output" $'Home\nMy: dir\nOff'
run --complete 3 --delete Off -s ''
expect 'complete: sessions after --delete' 0 $'\nwork'
run --complete 1 --add ''
expect_equal 'complete: nothing for a new item' "$output" ''
run --complete 0 ''
expect 'complete: --destroy' 0 '--destroy'
run --complete 1 --destroy ''
expect 'complete: sessions to destroy' 0 $'\nwork'
run --complete 1 --create ''
expect_equal 'complete: nothing for a new name' "$output" ''
run --complete 1 --shell-title ''
expect_equal 'complete: shells after --shell-title' "$output" $'bash\nzsh'

# --- Terminal titles
run --shell-title
expect '--shell-title without a shell' 1 'needs a shell: bash or zsh'
run --shell-title fish
expect '--shell-title: unsupported shell' 1 'unsupported shell: fish'

# Run COMMANDS in an interactive Bash that loads RC and then the title code,
# and print the terminal titles that it sets, one per line.
# Usage: bash_titles RC COMMANDS [NAME=VALUE...]
bash_titles() {
  printf '%s\nsource <("%s" --shell-title bash)\n' "$1" "$script" >"$work/rc"
  env "${@:3}" setsid -w bash --rcfile "$work/rc" -i 2>&1 <<<"$2" |
    grep -aoP '\x1b\]0;\K[^\a]*'
}
prompt="PS1='\\[\\e]0;prompt\\a\\]> '"
expect_equal 'bash: the item title comes after that of the prompt' \
  "$(bash_titles "$prompt" '' 'GNOME_TAB_TITLE=My: $(id) \W' | head -n 2)" \
  $'prompt\nMy: $(id) \\W'
expect_equal 'bash: another terminal keeps its title' \
  "$(bash_titles "$prompt" '' | sort -u)" prompt
expect_equal 'bash: Byobu keeps its title' \
  "$(bash_titles "$prompt" '' GNOME_TAB_TITLE=Tab TMUX=x TERM_TAB_TITLE=work |
    sort -u)" $'prompt\nwork'
expect_equal 'bash: set-term-title, and without a title' \
  "$(bash_titles "PS1='> '" $'set-term-title A b\nset-term-title')" 'A b'
for hook in 'PROMPT_COMMAND="rebuild;"' 'PROMPT_COMMAND=(rebuild)'; do
  expect_equal "bash: a prompt that is rebuilt: $hook" \
    "$(bash_titles "rebuild() { $prompt; }; $hook" '' GNOME_TAB_TITLE=Tab |
      head -n 2)" $'prompt\nTab'
done
expect_equal 'bash: the exit status is kept' \
  "$(bash_titles '' $'(exit 3)\nset-term-title "status $?"' |
    head -n 1)" 'status 3'
expect_equal 'bash: an existing set-term-title is used' \
  "$(bash_titles 'set-term-title() { printf "\e]0;own %s\a" "$*"; }; PS1=' '' \
    GNOME_TAB_TITLE=Tab)" 'own Tab'

if command -v zsh >/dev/null; then
  # The same for Zsh
  zsh_titles() {
    mkdir -p "$work/zsh"
    printf '%s\nsource <("%s" --shell-title zsh)\n' "$1" "$script" \
      >"$work/zsh/.zshrc"
    env ZDOTDIR="$work/zsh" "${@:3}" setsid -w zsh -d -i 2>&1 <<<"$2" |
      grep -aoP '\x1b\]0;\K[^\a]*'
  }
  hook='precmd() { print -n "\e]0;prompt\a" }'
  expect_equal 'zsh: the item title comes after that of the prompt' \
    "$(zsh_titles "$hook" '' 'GNOME_TAB_TITLE=My: $(id) %~ \W' | head -n 2)" \
    $'prompt\nMy: $(id) %~ \\W'
  expect_equal 'zsh: another terminal keeps its title' \
    "$(zsh_titles "$hook" '' | sort -u)" prompt
  expect_equal 'zsh: an existing set-term-title is used' \
    "$(zsh_titles 'set-term-title() { print -n "\e]0;own $*\a" }' '' \
      GNOME_TAB_TITLE=Tab)" 'own Tab'
fi

run --completion fish
expect 'unsupported shell' 1 'unsupported shell: fish'

output="$(
  # shellcheck disable=SC1090
  source <("$script" --completion bash)
  COMP_WORDS=(re-open-term.sh --disable My -s work)
  # shellcheck disable=SC2034
  COMP_CWORD=2
  _re_open_term
  printf '%s\n' "${COMPREPLY[@]}"
)"
expect_equal 'bash completion escapes titles' "$output" 'My\:\ dir'

output="$(
  # shellcheck disable=SC1090
  source <("$script" --completion bash)
  # shellcheck disable=SC2088 # as typed, not expanded
  COMP_WORDS=(re-open-term.sh --config-path '~/mo')
  # shellcheck disable=SC2034
  COMP_CWORD=2
  _re_open_term
  printf '%s\n' "${COMPREPLY[@]}"
)"
# shellcheck disable=SC2088
expect_equal 'bash completes directories' "$output" '~/more'

if command -v zsh >/dev/null; then
  output="$(zsh -f -c '
    compdef() { }
    compadd() { print -rl -- "${(@P)2}" }
    source <("$1" --completion zsh)
    words=(re-open-term.sh --disable "" -s work)
    CURRENT=3
    _re_open_term
  ' zsh "$script" 2>&1)"
  expect_equal 'zsh completion' "$output" $'Home\nMy: dir'
else
  printf 'SKIPPED: zsh is not installed\n'
fi

# --- Byobu
if command -v tmux >/dev/null; then
  sample work
  sample workshop
  run --byobu -s work
  expect 'open in Byobu' 0 'Creating Byobu session: work'
  expect_equal 'one window per enabled item' \
    "$(tmux list-windows -t '=work' -F '#W')" $'Home\nMy: dir'
  expect_equal 'the terminal title is the session name' \
    "$(tmux show-options -v -t '=work:' set-titles-string)" '#S'
  run --byobu -s work
  expect 'attach to a running session' 0 'already exists. Attaching'
  run --complete 1 -s '' --byobu-close
  expect_equal 'complete: running sessions before --byobu-close' "$output" work
  run --complete 2 --byobu-close -s ''
  expect_equal 'complete: running sessions after -s' "$output" work

  # A shell follows the command, whatever the command ends with
  for index in "${!command_endings[@]}"; do
    command="${command_endings[index]}"
    printf '%s=(\n  %s\n)\n' titles "'A'" destinations "'/'" \
      commands "'$command'" >"$sessions/ending$index"
    run --byobu -s "ending$index"
    tmux send-keys -t "=ending$index:" 'echo shell $((40 + 2))' Enter 2>/dev/null
    for (( try = 0; try < 50; try++ )); do
      output="$(tmux capture-pane -p -t "=ending$index:" 2>&1)"
      [[ "$output" == *'shell 42'* ]] && break
      sleep 0.1
    done
    status=0
    expect "Byobu: the command runs: $command" 0 'ran'
    expect "Byobu: a shell follows: $command" 0 'shell 42'
    tmux kill-session -t "=ending$index" 2>/dev/null
    rm "$sessions/ending$index"
  done

  # Without --session, inside Byobu. Pretend to run in the first pane.
  # Usage: inside BYOBU_SESSION [ARGUMENT...]
  inside() {
    local pane socket
    pane="$(tmux display-message -p -t "=$1:" '#{pane_id}')"
    socket="$(tmux display-message -p -t "=$1:" '#{socket_path},#{pid},0')"
    shift
    output="$(TMUX="$socket" TMUX_PANE="$pane" "$script" "$@" 2>&1 </dev/null)"
    status=$?
  }
  sed 's/Home/Default/' "$sessions/work" >"$sessions/default"
  before="$(<"$sessions/default")"

  inside work --items
  expect 'inside: --items uses the current session' 0 '[on]   Home'
  expect 'inside: a note names the session' 0 \
    'Using the current Byobu session: work'
  inside work --check
  expect 'inside: --check' 0 "Session file: $sessions/work"
  inside work --disable Home
  expect 'inside: --disable' 0 'Item 1 (Home) is now disabled.'
  inside work --enable 1
  expect 'inside: --enable' 0 'Item 1 (Home) is now enabled.'
  inside work --add 'Here,/'
  expect 'inside: --add' 0 'Item 4 (Here) is added.'
  inside work --move Here Off
  expect 'inside: --move' 0 "Item 4 (Here) is moved in front of 'Off'."
  inside work --move Off Here
  inside work --delete Here
  expect 'inside: --delete' 0 'Item 4 (Here) is deleted.'
  expect_equal 'inside: default is unchanged' "$(<"$sessions/default")" "$before"
  inside work --complete 1 --disable ''
  expect_equal 'inside: complete the items of the current session' \
    "$output" $'Home\nMy: dir'
  inside work --complete 1 --disable '' -s default
  expect_equal 'inside: complete the items of --session' \
    "$output" $'Default\nMy: dir'
  run --complete 1 --disable ''
  expect 'outside: complete the items of default' 0 'Default'
  expect 'outside: complete the items of other sessions' 0 'Home'
  inside work --byobu
  expect 'inside: --byobu' 0 "Byobu session 'work' already exists"
  inside work --items -s default
  expect 'inside: --session takes precedence' 0 '[on]   Default'
  expect_equal 'inside: no note with --session' "$(grep -c Using <<<"$output")" 0
  inside work --config-path "$other" --items
  expect 'inside: --config-path' 0 '[on]   Elsewhere'
  output="$(TMUX=/nonexistent,1,0 TMUX_PANE=%0 "$script" --items 2>&1)"
  status=$?
  expect 'a stale Byobu environment: default' 0 '[on]   Default'
  run --items
  expect 'outside: default' 0 '[on]   Default'
  expect_equal 'outside: no note' "$(grep -c Using <<<"$output")" 0

  for name in plain a/b; do
    tmux new-session -d -s "$name"
    inside "$name" --items
    expect "inside a session without a file: $name" 0 '[on]   Default'
    expect "inside a session without a file, a note: $name" 0 \
      "Using 'default', because the current Byobu session has no session file: $name"
    tmux kill-session -t "=$name"
  done

  run --config-path "$other" --byobu -s work
  expect 'same name in another directory: attach' 0 'already exists. Attaching'
  run --config-path "$other" --byobu -s elsewhere
  expect_equal '--config-path --byobu' \
    "$(tmux list-windows -t '=elsewhere' -F '#W')" $'Elsewhere\nMy: dir'
  run --config-path "$other" --destroy elsewhere
  expect_equal '--destroy does not kill the Byobu session' \
    "$(tmux has-session -t '=elsewhere' && echo running)" running
  cp "$other/.elsewhere.bak" "$other/elsewhere"
  run --byobu-close -s elsewhere

  run --byobu-close
  expect '--byobu-close outside Byobu' 1 'needs a session name'
  run --byobu-close -s ''
  expect '--byobu-close with an empty name' 1 'the session name is empty'
  run --byobu-close work
  expect '--byobu-close needs --session' 1 'unexpected argument: work'
  expect_equal 'the session was not killed' \
    "$(tmux list-sessions -F '#S')" work
  run --kill-byobu -s work
  expect 'the old name --kill-byobu is unknown' 1 'unknown option: --kill-byobu'
  expect_equal 'the old name kills nothing' \
    "$(tmux list-sessions -F '#S')" work
  run --byobu-close -s wor
  expect '--byobu-close needs the exact name' 1 "'wor' is not running"

  run --byobu -s workshop
  run --byobu-close --session work
  expect '--byobu-close' 0 'Killing Byobu session: work'
  expect_equal 'other sessions keep running' \
    "$(tmux list-sessions -F '#S')" workshop

  # Without a name, from inside the session
  tmux send-keys -t '=workshop:0' "'$script' --byobu-close" Enter
  for (( try = 0; try < 50; try++ )); do
    tmux has-session -t '=workshop' 2>/dev/null || break
    sleep 0.1
  done
  expect_equal '--byobu-close kills the current session' \
    "$(tmux has-session -t '=workshop' 2>/dev/null && echo running)" ''
else
  printf 'SKIPPED: tmux is not installed\n'
fi


printf '%d passed, %d failed\n' "$passed" "$failed"
(( failed == 0 ))
