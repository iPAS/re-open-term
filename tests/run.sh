#!/bin/bash

# Tests for re-open-term.sh. They use a temporary HOME, a stub instead of
# gnome-terminal, and a separate tmux server.

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)" || exit 1
script="$root/re-open-term.sh"
work="$(mktemp -d)" || exit 1

export HOME="$work/home"
export TMUX_TMPDIR="$work/tmux"
export STUB_LOG="$work/terminal.log"
unset TMUX TMUX_PANE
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
for arguments in '' '--byobu' '--kill-byobu' '--check' '--items' \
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
  "<--tab><--title=My: dir><--working-directory=$HOME/a dir><--><env><GNOME_TAB_TITLE=My: dir><bash><-lc><echo \"hi\"; exec bash>"

: >"$STUB_LOG"
run -s work
expect_equal '-s opens the tabs' "$(wc -l <"$STUB_LOG")" 2

run -s new
expect 'creating a session can be declined' 0 'cancelled'
output="$("$script" -s new 2>&1 <<<y)"
status=$?
expect 'create a session' 0 "Created: $sessions/new"
run --items -s new
expect 'the created session is valid' 0 '  3  [on]   Development'

# --- Completion candidates
sample work
run --complete 0 ''
expect 'complete: options' 0 '--kill-byobu'
expect_equal 'complete: no session names without an option' \
  "$(grep -x work <<<"$output")" ''
for option in --byobu --kill-byobu --check --items '--enable Off'; do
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
  run --complete 1 -s '' --kill-byobu
  expect_equal 'complete: running sessions before --kill-byobu' "$output" work
  run --complete 2 --kill-byobu -s ''
  expect_equal 'complete: running sessions after -s' "$output" work

  run --kill-byobu
  expect '--kill-byobu outside Byobu' 1 'needs a session name'
  run --kill-byobu -s ''
  expect '--kill-byobu with an empty name' 1 'the session name is empty'
  run --kill-byobu work
  expect '--kill-byobu needs --session' 1 'unexpected argument: work'
  expect_equal 'the session was not killed' \
    "$(tmux list-sessions -F '#S')" work
  run --kill-byobu -s wor
  expect '--kill-byobu needs the exact name' 1 "'wor' is not running"

  run --byobu -s workshop
  run --kill-byobu --session work
  expect '--kill-byobu' 0 'Killing Byobu session: work'
  expect_equal 'other sessions keep running' \
    "$(tmux list-sessions -F '#S')" workshop

  # Without a name, from inside the session
  tmux send-keys -t '=workshop:0' "'$script' --kill-byobu" Enter
  for (( try = 0; try < 50; try++ )); do
    tmux has-session -t '=workshop' 2>/dev/null || break
    sleep 0.1
  done
  expect_equal '--kill-byobu kills the current session' \
    "$(tmux has-session -t '=workshop' 2>/dev/null && echo running)" ''
else
  printf 'SKIPPED: tmux is not installed\n'
fi


printf '%d passed, %d failed\n' "$passed" "$failed"
(( failed == 0 ))
