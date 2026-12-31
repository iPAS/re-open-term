#!/bin/bash

# Record the demos: run each tape with VHS and write its GIF next to it.
# Usage: demo/record.sh [NAME...]
#
# Each demo runs in a temporary home directory with sample sessions, a separate
# tmux server and a made-up user, so that nothing personal is recorded and your
# own sessions are not touched. To save time, different demos can be recorded at
# the same time by separate runs.

demo_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)" || exit 1
script="$demo_dir/../re-open-term.sh"

demo_home=''
demo_user="demo$$"
created=false

fail() {
  printf 'Error: %s\n' "$1" >&2
  exit 1
}

remove_home() {
  [[ "$created" == true ]] || return
  # The full path of the socket, so that this can never be another server
  env -u TMUX tmux -S "$demo_home/.tmux/tmux-$UID/default" kill-server 2>/dev/null
  # Byobu keeps its state outside the home directory, by user name
  rm -rf -- "$demo_home" "/dev/shm/byobu-$demo_user-"*
  created=false
}
trap remove_home EXIT
trap 'exit 130' INT TERM

# Usage: create_home NAME
create_home() {
  # A readable name, because the demos show it
  demo_home="/tmp/demo-$1"
  mkdir -m 700 -- "$demo_home" ||
    fail "$demo_home is needed for the demos. Remove it if it is left from an earlier run."
  created=true
  mkdir -p "$demo_home"/{.bin,.tmux,.byobu,.re-open-term,website,notes,music} || exit 1
  ln -s "$script" "$demo_home/.bin/re-open-term.sh"
  # Bash prints a hint about sudo without this file
  touch "$demo_home/.hushlogin"

  cat >"$demo_home/.bashrc" <<'BASHRC'
PATH="$HOME/.bin:$PATH"
PS1='\[\e[1;34m\]\w\[\e[0m\] \$ '
source <(re-open-term.sh --completion bash)
bind 'set show-all-if-ambiguous on'
bind 'set enable-bracketed-paste off'
bind 'set bell-style none'
BASHRC

  # Only the names of the session and its windows in the status bar
  cat >"$demo_home/.byobu/.tmux.conf" <<'TMUX_CONF'
set -g status-left '#[bold] #S #[default] '
set -g status-right ''
TMUX_CONF

  # Ctrl+A is the prefix key. Without this, Byobu asks at its first use.
  cat >"$demo_home/.byobu/keybindings.tmux" <<'KEYS'
unbind-key -n C-a
set -g prefix ^A
set -g prefix2 F12
bind a send-prefix
KEYS

  cat >"$demo_home/.re-open-term/default" <<'SESSION'
titles=(
  "Home"
  "Website"
  "Notes"
#  "Logs"
)
destinations=(
  "${HOME}"
  "${HOME}/website"
  "${HOME}/notes"
#  "/var/log"
)
commands=(
  ""
  "git status --short --branch"
  "cat todo.txt"
#  ""
)
SESSION

  printf '%s\n' '- Write the release notes' '- Water the plants' \
    >"$demo_home/notes/todo.txt"
  printf '<h1>Hello</h1>\n' >"$demo_home/website/index.html"
  HOME="$demo_home" git -C "$demo_home/website" init --quiet --initial-branch=main
}

# Usage: record NAME
record() {
  local gif
  printf 'Recording %s\n' "$1"
  create_home "$1"
  gif="$demo_home/.$1.gif"
  # A clean environment: nothing from the Byobu session or shell of the caller
  (
    cd -- "$demo_dir" &&
      env -i HOME="$demo_home" USER="$demo_user" PATH="$PATH" SHELL=/bin/bash \
        LANG=C.UTF-8 TERM=xterm-256color TMUX_TMPDIR="$demo_home/.tmux" \
        BYOBU_NO_TITLE=1 \
        vhs --quiet --output "$gif" "$1.tape"
  ) || fail "could not record $1"
  [[ -s "$gif" ]] || fail "VHS wrote no GIF for $1"
  mv -- "$gif" "$demo_dir/$1.gif" || exit 1
  remove_home
}


for program in vhs ffmpeg byobu-tmux tmux git; do
  command -v "$program" >/dev/null || fail "$program was not found"
done

names=("$@")
if (( ${#names[@]} == 0 )); then
  for tape in "$demo_dir"/*.tape; do
    name="$(basename -- "$tape" .tape)"
    # settings.tape is only included by the others
    [[ "$name" == settings ]] || names+=("$name")
  done
fi

for name in "${names[@]}"; do
  [[ "$name" != */* && "$name" != settings && -f "$demo_dir/$name.tape" ]] ||
    fail "no such demo: $name"
done

for name in "${names[@]}"; do
  record "$name"
done
