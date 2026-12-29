#!/bin/bash

# The default location, changed by --config-path.
# Session files are named SESSION. Their backups are hidden files in the same
# directory, named .SESSION.bak, which --list does not show.
config_dir="${HOME}/.re-open-term"

config_path_given=false
session_name=''
session_name_given=false
list_sessions=false
use_byobu=false
item_action=''
item_selector=''
move_selector=''


usage() {
  local name="${0##*/}"

  cat <<EOF
Usage: $name --session SESSION
       $name --byobu [--session SESSION]
       $name --byobu-close [--session SESSION]
       $name --list
       $name --create SESSION
       $name --destroy SESSION
       $name --check [--session SESSION]
       $name --items [--session SESSION]
       $name --add TITLE,DESTINATION[,COMMAND] [--session SESSION]
       $name --move ITEM TO [--session SESSION]
       $name --delete ITEM [--session SESSION]
       $name --enable ITEM [--session SESSION]
       $name --disable ITEM [--session SESSION]
       $name --completion bash|zsh
       $name --shell-title bash|zsh
       $name --help

With any of these: --config-path DIRECTORY

Open the tabs of a session, or manage its items.
An item is one (title, destination, command) entry of a session.

  -s, --session SESSION
                  The session to use. Without another option, open it in
                  GNOME Terminal tabs
  --config-path DIRECTORY
                  Use the session files in DIRECTORY, which must exist,
                  instead of ~/.re-open-term
  --byobu         Open the session in Byobu instead of GNOME Terminal tabs
  --byobu-close   Kill the Byobu session, including all programs running in it.
                  Without --session, kill the one this command is run from
  --list          List the existing sessions
  --create SESSION
                  Create a session file without items. Its directory must exist
  --destroy SESSION
                  Remove a session file, without asking. It is kept as the
                  backup. A running Byobu session is not killed
  --check         Check the session file for problems, without running it
  --items         List the items of a session, including disabled ones
  --add TITLE,DESTINATION[,COMMAND]
                  Add an item at the end. Only COMMAND may contain commas
  --move ITEM TO  Move an item to be in front of the item TO
  --delete ITEM   Delete an item, enabled or not, without asking
  --enable ITEM   Enable an item (remove the leading #)
  --disable ITEM  Disable an item (insert a leading #)
  --completion SHELL
                  Print the completion code for bash or zsh. To enable it:
                  source <($name --completion bash)
  --shell-title SHELL
                  Print the code for bash or zsh that keeps the titles of the
                  tabs when the prompt appears. To install it, add this line at
                  the end of ~/.bashrc (or use zsh, in ~/.zshrc):
                  source <($name --shell-title bash)
  -h, --help      Show this help

ITEM and TO are the number shown by --items, or an exact title.
Without --session, the session is the Byobu session this command is run from.
Outside Byobu, or if that has no session file, it is 'default'.
Session files: ${config_dir}/SESSION
Before each change, the file is copied to: ${config_dir}/.SESSION.bak
EOF
}


fail() {
  printf 'Error: %s\n' "$1" >&2
  exit 1
}


fail_usage() {
  printf 'Error: %s\n' "$1" >&2
  usage >&2
  exit 1
}


set_item_action() {
  if [[ -n "$item_action" ]]; then
    fail_usage 'only one of --create, --destroy, --check, --items, --add, --move, --delete, --enable, --disable and --byobu-close can be used'
  fi
  item_action="$1"
}


set_session_name() {
  if [[ "$session_name_given" == true ]]; then
    fail_usage "multiple session names were specified: $session_name and $1"
  fi
  session_name="$1"
  session_name_given=true
}


# ---------------------------------------------------------------------------
# Item management
#
# The session file is read as text, never executed, because disabled items
# are comments. Row N of titles, destinations and commands forms item N.
# ---------------------------------------------------------------------------

# One shell word: any mix of "...", '...' and unquoted characters
word_regex="(\"([^\"\\\\]|\\\\.)*\"|'[^']*'|[^][:space:]\"'#();&|<>[])+"
entry_regex="^[[:space:]]*(${word_regex})[[:space:]]*(#.*)?\$"

config_lines=()

# The line index in config_lines where each defined array is closed
declare -A array_ends=()

# Per row: line index in config_lines, whether it is enabled, and its value
title_lines=()        title_states=()        title_values=()
destination_lines=()  destination_states=()  destination_values=()
command_lines=()      command_states=()      command_values=()


# Print the text inside "...": without escapes, with only HOME expanded
double_quoted_to_text() {
  local rest="$1" text=''
  local escape_regex='^\\(["\$`])'
  local plain_regex='^[^\$]+'

  while [[ -n "$rest" ]]; do
    if [[ "$rest" =~ $escape_regex ]]; then
      text+="${BASH_REMATCH[1]}"
      rest="${rest:2}"
    elif [[ "$rest" == '${HOME}'* ]]; then
      text+="$HOME"
      rest="${rest:7}"
    elif [[ "$rest" == '$HOME/'* ]]; then
      text+="$HOME"
      rest="${rest:5}"
    elif [[ "$rest" =~ $plain_regex ]]; then
      text+="${BASH_REMATCH[0]}"
      rest="${rest:${#BASH_REMATCH[0]}}"
    else
      text+="${rest:0:1}"
      rest="${rest:1}"
    fi
  done

  printf '%s' "$text"
}


# Print a shell word as readable text: unquoted, with only HOME expanded
word_to_text() {
  local word="$1" text='' piece
  local double_regex='^"(([^"\\]|\\.)*)"'
  local single_regex="^'([^']*)'"
  local bare_regex="^[^\"']+"

  while [[ -n "$word" ]]; do
    if [[ "$word" =~ $single_regex ]]; then
      text+="${BASH_REMATCH[1]}"
      word="${word:${#BASH_REMATCH[0]}}"
      continue
    elif [[ "$word" =~ $double_regex ]]; then
      word="${word:${#BASH_REMATCH[0]}}"
      text+="$(double_quoted_to_text "${BASH_REMATCH[1]}")"
      continue
    elif [[ "$word" =~ $bare_regex ]]; then
      piece="${BASH_REMATCH[0]}"
    else
      break
    fi
    word="${word:${#BASH_REMATCH[0]}}"

    piece="${piece//'${HOME}'/"$HOME"}"
    piece="${piece//'$HOME/'/"$HOME/"}"
    text+="$piece"
  done

  printf '%s' "$text"
}


load_items() {
  local array='' line body state value index
  local -A seen=()
  local start_regex='^[[:space:]]*(titles|destinations|commands)=\([[:space:]]*(#.*)?$'
  local empty_regex='^[[:space:]]*(titles|destinations|commands)=\([[:space:]]*\)[[:space:]]*(#.*)?$'
  local other_regex='^[[:space:]]*(titles|destinations|commands)(\+?=|\[)'
  local end_regex='^[[:space:]]*\)[[:space:]]*(#.*)?$'
  local comment_regex='^[[:space:]]*#+(.*)$'
  # A commented line is a disabled item only if it looks like a value.
  # Anything else, such as "# Work projects", is an ordinary comment.
  local value_regex="^[[:space:]]*[\"'\$/~.]"

  # Keep the line endings, so that the file can be written back unchanged
  mapfile config_lines <"$config_file" || fail "cannot read $config_file"

  for index in "${!config_lines[@]}"; do
    line="${config_lines[index]%$'\n'}"

    if [[ -z "$array" ]]; then
      if [[ "$line" =~ $start_regex ]]; then
        array="${BASH_REMATCH[1]}"
      elif [[ "$line" =~ $empty_regex ]]; then
        [[ -z "${seen[${BASH_REMATCH[1]}]:-}" ]] ||
          fail "${BASH_REMATCH[1]} is defined more than once in $config_file"
        seen[${BASH_REMATCH[1]}]=1
        array_ends[${BASH_REMATCH[1]}]="$index"
        continue
      elif [[ "$line" =~ $other_regex ]]; then
        fail "line $((index + 1)) of $config_file: ${BASH_REMATCH[1]} must have one entry per line"
      else
        continue
      fi

      [[ -z "${seen[$array]:-}" ]] ||
        fail "$array is defined more than once in $config_file"
      seen[$array]=1
      continue
    fi

    if [[ "$line" =~ $end_regex ]]; then
      array_ends[$array]="$index"
      array=''
      continue
    fi
    [[ "$line" =~ ^[[:space:]]*$ ]] && continue

    body="$line"
    state=on
    if [[ "$line" =~ $comment_regex ]]; then
      body="${BASH_REMATCH[1]}"
      state=off
      [[ "$body" =~ $value_regex && "$body" =~ $entry_regex ]] || continue
    elif [[ ! "$line" =~ $entry_regex ]]; then
      fail "line $((index + 1)) of $config_file: expected one entry per line in $array"
    fi
    value="$(word_to_text "${BASH_REMATCH[1]}")"

    case "$array" in
      titles)
        title_lines+=("$index")
        title_states+=("$state")
        title_values+=("$value")
        ;;
      destinations)
        destination_lines+=("$index")
        destination_states+=("$state")
        destination_values+=("$value")
        ;;
      commands)
        command_lines+=("$index")
        command_states+=("$state")
        command_values+=("$value")
        ;;
    esac
  done

  [[ -z "$array" ]] || fail "$array is not closed in $config_file"

  (( ${#title_lines[@]} == ${#destination_lines[@]} )) ||
    fail "titles (${#title_lines[@]}) and destinations (${#destination_lines[@]}) have different numbers of rows, counting disabled ones"
  # commands is optional, but must be complete if it is defined
  if [[ -n "${seen[commands]:-}" ]] &&
    (( ${#command_lines[@]} != ${#title_lines[@]} )); then
    fail "titles (${#title_lines[@]}), destinations (${#destination_lines[@]}) and commands (${#command_lines[@]}) have different numbers of rows, counting disabled ones"
  fi

  for index in "${!title_lines[@]}"; do
    if [[ "${destination_states[index]}" != "${title_states[index]}" ||
      "${command_states[index]:-${title_states[index]}}" != "${title_states[index]}" ]]; then
      fail "item $((index + 1)) (${title_values[index]}) is enabled in one array but disabled in another; fix $config_file by hand"
    fi
  done
}


list_items() {
  local index width=0

  if (( ${#title_lines[@]} == 0 )); then
    printf 'No items found.\n'
    return
  fi

  for index in "${!title_values[@]}"; do
    (( ${#title_values[index]} > width )) && width=${#title_values[index]}
  done

  for index in "${!title_values[@]}"; do
    printf '%3d  %-5s  %-*s  %s%s\n' \
      "$((index + 1))" "[${title_states[index]}]" \
      "$width" "${title_values[index]}" "${destination_values[index]}" \
      "${command_values[index]:+  | ${command_values[index]}}"
  done
}


# Print why a directory cannot be used, or nothing if it is fine
directory_problem() {
  if [[ ! -e "$1" ]]; then
    printf 'destination does not exist: %s' "$1"
  elif [[ ! -d "$1" ]]; then
    printf 'destination is not a directory: %s' "$1"
  elif [[ ! -x "$1" ]]; then
    printf 'destination cannot be entered: %s' "$1"
  fi
}


# Print why a destination cannot be used, or nothing if it is fine.
# Return 1 if that cannot be determined without running the session file.
# Usage: destination_problem ROW
destination_problem() {
  local directory="${destination_values[$1]}"
  local raw="${config_lines[destination_lines[$1]]}"

  # The shell expands ~ only outside of quotes
  if [[ "$raw" =~ ^[[:space:]#]*~(/|[[:space:]]|$) ]]; then
    directory="${HOME}${directory:1}"
  fi

  if [[ "$directory" == *[\$\`]* ]]; then
    printf 'cannot check the destination: %s' "$directory"
    return 1
  fi
  directory_problem "$directory"
}


# Check the session file. Return 1 if there are errors.
check_session() {
  local index item title problem level errors=0 warnings=0 enabled=0
  local -A first_items=()

  printf 'Session file: %s\n' "$config_file"

  problem="$(bash -n -- "$config_file" 2>&1)" ||
    fail "invalid Bash syntax"$'\n'"$problem"
  # This stops at the first structural error
  load_items

  for index in "${!title_values[@]}"; do
    title="${title_values[index]}"
    item="item $((index + 1)) ($title)"
    level=Warning
    if [[ "${title_states[index]}" == on ]]; then
      level=Error
      enabled=$((enabled + 1))
    fi

    problem="$(destination_problem "$index")" || level=Warning
    if [[ -n "$problem" ]]; then
      if [[ "$level" == Error ]]; then
        errors=$((errors + 1))
      else
        warnings=$((warnings + 1))
      fi
      printf '%s: %s: %s\n' "$level" "$item" "$problem"
    fi

    if [[ "${title_states[index]}" == on ]] &&
      ! bash -n -c "${command_values[index]:-}" 2>/dev/null; then
      errors=$((errors + 1))
      printf 'Error: %s: invalid command: %s\n' "$item" "${command_values[index]}"
    fi

    # The = allows an empty title
    if [[ -n "${first_items["=$title"]:-}" ]]; then
      warnings=$((warnings + 1))
      printf 'Warning: %s: same title as item %s\n' "$item" "${first_items["=$title"]}"
    else
      first_items["=$title"]=$((index + 1))
    fi
  done

  if (( enabled == 0 )); then
    warnings=$((warnings + 1))
    printf 'Warning: no items are enabled\n'
  fi

  printf 'Items: %d (%d enabled), errors: %d, warnings: %d\n' \
    "${#title_values[@]}" "$enabled" "$errors" "$warnings"
  (( errors == 0 ))
}


# Set item_index to the item with this number or title
# Usage: find_item SELECTOR
find_item() {
  local selector="$1" index
  item_index=''

  if [[ "$selector" =~ ^[0-9]{1,9}$ ]]; then
    index=$((10#$selector))
    (( index >= 1 && index <= ${#title_lines[@]} )) ||
      fail "no item number $selector in session '$session_name'"
    item_index=$((index - 1))
    return
  fi

  for index in "${!title_values[@]}"; do
    [[ "${title_values[index]}" == "$selector" ]] || continue
    [[ -z "$item_index" ]] ||
      fail "several items are titled '$selector'; use the item number"
    item_index="$index"
  done

  [[ -n "$item_index" ]] ||
    fail "no item titled '$selector' in session '$session_name'"
}


# Write config_lines to the session file, after copying it to the backup
write_config() {
  local backup_file="${config_dir}/.${session_name}.bak"

  cp -- "$config_file" "$backup_file" ||
    fail "cannot create the backup $backup_file; nothing was changed"
  # Write in place, to keep symbolic links and file permissions
  printf '%s' "${config_lines[@]}" >"$config_file" ||
    fail "cannot write $config_file; the previous version is in $backup_file"
}


# Escape text for use inside "..."
escape_text() {
  local text="$1"

  text="${text//\\/\\\\}"
  text="${text//\"/\\\"}"
  text="${text//\$/\\\$}"
  text="${text//\`/\\\`}"
  printf '%s' "$text"
}


# Print text as one shell word that entry_regex accepts
quote_word() {
  printf '"%s"' "$(escape_text "$1")"
}


# Usage: append_row ARRAY ROW
append_row() {
  local index="${array_ends[$1]}"
  local line="${config_lines[index]}"

  # An array such as titles=() is opened and closed on the same line
  if [[ "$line" =~ ^([[:space:]]*[a-z]+=\()[[:space:]]*(\).*)$ ]]; then
    config_lines[index]="${BASH_REMATCH[1]}"$'\n'"$2"$'\n'"${BASH_REMATCH[2]}"
  else
    config_lines[index]="$2"$'\n'"$line"
  fi
}


# Add the item in item_selector: TITLE,DESTINATION[,COMMAND]
add_item() {
  local title destination command='' directory prefix rest problem
  local destination_word command_word index indent='  ' text

  [[ "$item_selector" != *$'\n'* ]] || fail 'an item must be a single line'
  [[ "$item_selector" == *,* ]] ||
    fail_usage '--add needs TITLE,DESTINATION or TITLE,DESTINATION,COMMAND'
  title="${item_selector%%,*}"
  destination="${item_selector#*,}"
  if [[ "$destination" == *,* ]]; then
    command="${destination#*,}"
    destination="${destination%%,*}"
  fi
  [[ -n "$title" ]] || fail 'the title is empty'
  [[ -n "$destination" ]] || fail 'the destination is empty'

  # The shell does not expand these inside a word such as Title,~/directory.
  # The last one is the full path, to keep the session file portable.
  directory="$destination"
  destination_word="$(quote_word "$destination")"
  for prefix in '~' '$HOME' '${HOME}' "${HOME%/}"; do
    [[ -n "$prefix" ]] || continue
    if [[ "$destination" == "$prefix" || "$destination" == "$prefix/"* ]]; then
      rest="${destination#"$prefix"}"
      directory="${HOME}${rest}"
      destination_word='"${HOME}'"$(escape_text "$rest")"'"'
      break
    fi
  done

  # Refuse what --check reports as an error
  problem="$(directory_problem "$directory")"
  [[ -z "$problem" ]] || fail "$problem"
  bash -n -c "$command" 2>/dev/null || fail "invalid command: $command"
  [[ -n "${array_ends[titles]:-}" && -n "${array_ends[destinations]:-}" ]] ||
    fail "titles and destinations are not defined in $config_file"

  for index in "${!title_values[@]}"; do
    if [[ "${title_values[index]}" == "$title" ]]; then
      printf 'Warning: item %d has the same title: %s\n' \
        "$((index + 1))" "$title" >&2
    fi
    # Follow the indentation of the last enabled item
    if [[ "${title_states[index]}" == on ]]; then
      [[ "${config_lines[title_lines[index]]}" =~ ^[[:space:]]* ]]
      indent="${BASH_REMATCH[0]}"
    fi
  done

  append_row titles "$indent$(quote_word "$title")"
  append_row destinations "$indent$destination_word"
  command_word="$(quote_word "$command")"
  if [[ -n "${array_ends[commands]:-}" ]]; then
    append_row commands "$indent$command_word"
  elif [[ -n "$command" ]]; then
    # Define commands, with an empty one for each of the existing items
    text=$'\ncommands=(\n'
    [[ "${config_lines[-1]}" == *$'\n' ]] || text=$'\n'"$text"
    for index in "${!title_states[@]}"; do
      [[ "${title_states[index]}" == on ]] || text+='#'
      text+="$indent"'""'$'\n'
    done
    config_lines+=("$text$indent$command_word"$'\n)\n')
  fi

  write_config
  printf "Item %d (%s) is added.\n" "$((${#title_lines[@]} + 1))" "$title"
}


# Remove the session file, after copying it to the backup
destroy_session() {
  local backup_file="${config_dir}/.${session_name}.bak" file
  local -a links=()

  # Sessions that are links to this file, directly or not
  for file in "${config_dir}"/*; do
    [[ -L "$file" && "$file" != "$config_file" && "$file" -ef "$config_file" ]] &&
      links+=("$file")
  done

  # Copy instead of move. If the session file is a link, moving it would make
  # the backup a link too, and a later backup would overwrite its target.
  cp -- "$config_file" "$backup_file" ||
    fail "cannot create the backup $backup_file; nothing was changed"
  rm -f -- "$config_file" || fail "cannot remove $config_file"
  printf "Session '%s' is removed. The previous version is in %s\n" \
    "$session_name" "$backup_file"

  for file in "${links[@]}"; do
    [[ -e "$file" ]] ||
      printf "Warning: session '%s' was a link to it and no longer works\n" \
        "${file##*/}" >&2
  done
}


# Move the item at item_index to be in front of the item at row TO
# Usage: move_item TO
move_item() {
  local to="$1" new_index="$1" row from_line to_line
  local title="${title_values[item_index]}" to_title="${title_values[$1]}"

  (( item_index != to )) ||
    fail "item $((item_index + 1)) ($title) cannot be moved in front of itself"
  if (( item_index + 1 == to )); then
    printf "Item %d (%s) is already in front of '%s'.\n" \
      "$((item_index + 1))" "$title" "$to_title"
    return
  fi
  # Moving down, the items in between move up by one
  (( item_index > to )) || new_index=$((to - 1))

  for row in "${title_lines[item_index]} ${title_lines[to]}" \
    "${destination_lines[item_index]} ${destination_lines[to]}" \
    "${command_lines[item_index]:-} ${command_lines[to]:-}"; do
    read -r from_line to_line <<<"$row"
    [[ -n "$from_line" ]] || continue
    config_lines[to_line]="${config_lines[from_line]}${config_lines[to_line]}"
    config_lines[from_line]=''
  done

  write_config
  printf "Item %d (%s) is moved in front of '%s'. It is now item %d.\n" \
    "$((item_index + 1))" "$title" "$to_title" "$((new_index + 1))"
}


# Delete the item at item_index
delete_item() {
  local line_index

  for line_index in "${title_lines[item_index]}" \
    "${destination_lines[item_index]}" ${command_lines[item_index]:-}; do
    config_lines[line_index]=''
  done

  write_config
  printf 'Item %d (%s) is deleted. The previous version is in %s\n' \
    "$((item_index + 1))" "${title_values[item_index]}" \
    "${config_dir}/.${session_name}.bak"
}


# Usage: change_item on|off
change_item() {
  local state="$1" word=enabled line line_index indent
  [[ "$state" == on ]] || word=disabled

  if [[ "${title_states[item_index]}" == "$state" ]]; then
    printf "Item %d (%s) is already %s.\n" \
      "$((item_index + 1))" "${title_values[item_index]}" "$word"
    return
  fi

  for line_index in "${title_lines[item_index]}" \
    "${destination_lines[item_index]}" ${command_lines[item_index]:-}; do
    line="${config_lines[line_index]}"

    if [[ "$state" == off ]]; then
      line="#$line"
    else
      # Remove the # signs, and the single space of the "# value" style
      [[ "$line" =~ ^([[:space:]]*)#+(.*)$ ]]
      indent="${BASH_REMATCH[1]}"
      line="${BASH_REMATCH[2]}"
      [[ "$line" =~ ^\ [^[:space:]] ]] && line="${line:1}"
      line="$indent$line"
    fi
    config_lines[line_index]="$line"
  done

  write_config
  printf "Item %d (%s) is now %s.\n" \
    "$((item_index + 1))" "${title_values[item_index]}" "$word"
}


# ---------------------------------------------------------------------------
# Sessions and shell completion
# ---------------------------------------------------------------------------

print_session_names() {
  local file

  for file in "${config_dir}"/*; do
    [[ -f "$file" ]] && printf '%s\n' "${file##*/}"
  done
}


# Print the name of the Byobu session this is run from, or nothing
current_byobu_session() {
  [[ -n "${TMUX:-}" && -n "${TMUX_PANE:-}" ]] || return
  tmux display-message -p -t "$TMUX_PANE" '#S' 2>/dev/null
}


# Byobu sessions may have any name, also one that is not a valid file name
has_session_file() {
  [[ -n "$1" && "$1" != .* && "$1" != */* && -f "${config_dir}/$1" ]]
}


# Print the sessions which are running in Byobu
print_byobu_session_names() {
  local session

  # tmux instead of byobu-tmux, which also prints a terminal title
  while IFS= read -r session; do
    [[ -f "${config_dir}/${session}" ]] && printf '%s\n' "$session"
  done < <(tmux list-sessions -F '#S' 2>/dev/null)
}


# Print the titles which can be enabled, disabled, deleted or moved, one per
# line. Usage: print_item_candidates enable|disable|delete|move|move-to [SESSION]
# Without SESSION, print those of the current Byobu session. Outside Byobu,
# print those of all sessions, because it may be typed later.
print_item_candidates() {
  local wanted=any session
  local -a sessions=("${@:2}")
  [[ "$1" == enable ]] && wanted=off
  [[ "$1" == disable ]] && wanted=on

  if (( ${#sessions[@]} == 0 )); then
    session="$(current_byobu_session)"
    has_session_file "$session" && sessions=("$session")
  fi
  (( ${#sessions[@]} > 0 )) || mapfile -t sessions < <(print_session_names)

  for session in "${sessions[@]}"; do
    # A subshell, because load_items exits on an invalid session file
    (
      config_file="${config_dir}/${session}"
      [[ -f "$config_file" ]] || exit
      load_items
      for index in "${!title_values[@]}"; do
        # Such titles would be taken as an item number or an option
        [[ "${title_values[index]}" =~ ^([0-9]{1,9}|--.*)?$ ]] && continue
        [[ "$wanted" == any || "${title_states[index]}" == "$wanted" ]] &&
          printf '%s\n' "${title_values[index]}"
      done
    ) 2>/dev/null
  done | sort -u
}


# Internal, called by the code from print_completion: print the candidates,
# one per line, for the word at INDEX (from 0) of the command-line WORDs.
# Usage: print_candidates INDEX [WORD...]
print_candidates() {
  local current="$1" index word pending='' action='' session=''
  shift
  local -a words=("$@")

  # Look for the session files in the directory of --config-path, which may
  # also be typed later. The shell has not expanded these words.
  for index in "${!words[@]}"; do
    if [[ "${words[index]}" == --config-path ]] &&
      (( index + 1 != current && index + 1 < ${#words[@]} )); then
      config_dir="${words[index + 1]}"
      [[ "$config_dir" =~ ^~(/|$) ]] && config_dir="${HOME}${config_dir:1}"
      config_dir="${config_dir/#'$HOME/'/"$HOME/"}"
    fi
  done

  for index in "${!words[@]}"; do
    word="${words[index]}"

    if [[ -n "$pending" ]]; then
      # This word is the value of the previous option
      (( index == current )) && break
      [[ "$pending" == session ]] && session="$word"
      # --move has two values
      if [[ "$pending" == move ]]; then
        pending=move-to
      else
        pending=''
      fi
    elif (( index == current )); then
      continue
    else
      case "$word" in
        --enable | --disable | --delete | --move | --completion | --shell-title | \
          --create | --add | --destroy)
          action="${word#--}"
          pending="$action"
          ;;
        -s | --session)
          pending=session
          ;;
        --config-path)
          pending=config-path
          ;;
        -h | --*)
          action="${word#--}"
          ;;
      esac
    fi
  done

  case "$pending" in
    completion | shell-title)
      printf '%s\n' bash zsh
      return
      ;;
    destroy)
      print_session_names
      return
      ;;
    create | add)
      # A new name or item
      return
      ;;
    config-path)
      # Completed by the shell itself
      return
      ;;
    session)
      # --byobu-close may also be typed after the session
      for word in "${words[@]}"; do
        if [[ "$word" == --byobu-close ]]; then
          print_byobu_session_names
          return
        fi
      done
      print_session_names
      return
      ;;
    enable | disable | delete | move | move-to)
      # The session may also be typed after the item
      for (( index = current + 1; index < ${#words[@]} - 1; index++ )); do
        case "${words[index]}" in
          -s | --session) session="${words[index + 1]}" ;;
        esac
      done
      print_item_candidates "$pending" ${session:+"$session"}
      return
      ;;
  esac

  # The options that are still possible, also before a - is typed
  if [[ -z "$action" && -n "$session" ]]; then
    printf '%s\n' --byobu --byobu-close --check --items --add --move --delete \
      --enable --disable --config-path
  elif [[ -z "$action" ]]; then
    printf '%s\n' --session --byobu --byobu-close --list --create --destroy --check --items \
      --add --move --delete --enable --disable --config-path --completion \
      --shell-title --help
  fi

  if [[ -z "$session" ]]; then
    case "$action" in
      byobu | byobu-close | check | items | add | move | delete | enable | disable)
        printf '%s\n' --session
        ;;
    esac
  fi
}


# Print the code that keeps the terminal title when the prompt appears.
# Usage: print_shell_title bash|zsh
print_shell_title() {
  case "$1" in
    bash)
      cat <<'EOF'
# Keep the terminal title set by set-term-title, unless the shell already
# has such a function
if ! declare -F set-term-title >/dev/null; then
  set-term-title() {
    export TERM_TAB_TITLE="$*"
  }

  # Set the title at the end of the prompt, after the title of the prompt itself
  __re_open_term_title() {
    local status=$? title='\[\e]0;${TERM_TAB_TITLE}\a\]'
    PS1="${PS1%"$title"}"
    [[ -z "${TERM_TAB_TITLE:-}" ]] || PS1+="$title"
    return "$status"
  }

  if [[ "$(declare -p PROMPT_COMMAND 2>/dev/null)" == 'declare -a'* ]]; then
    PROMPT_COMMAND+=(__re_open_term_title)
  else
    PROMPT_COMMAND="${PROMPT_COMMAND:+$PROMPT_COMMAND$'\n'}__re_open_term_title"
  fi
fi

# The item title, in a tab opened by re-open-term.sh. Byobu has its own title.
if [[ -n "${GNOME_TAB_TITLE:-}" && -z "${TMUX:-}" ]]; then
  set-term-title "$GNOME_TAB_TITLE"
fi
EOF
      ;;

    zsh)
      cat <<'EOF'
# Keep the terminal title set by set-term-title, unless the shell already
# has such a function
if (( ! ${+functions[set-term-title]} )); then
  set-term-title() {
    export TERM_TAB_TITLE="$*"
  }

  __re_open_term_title() {
    [[ -z "${TERM_TAB_TITLE:-}" ]] ||
      print -rn -- $'\e]0;'"$TERM_TAB_TITLE"$'\a'
  }

  autoload -Uz add-zsh-hook
  add-zsh-hook precmd __re_open_term_title
fi

# The item title, in a tab opened by re-open-term.sh. Byobu has its own title.
if [[ -n "${GNOME_TAB_TITLE:-}" && -z "${TMUX:-}" ]]; then
  set-term-title "$GNOME_TAB_TITLE"
fi
EOF
      ;;

    *)
      fail_usage "unsupported shell: $1 (use bash or zsh)"
      ;;
  esac
}


# Usage: print_completion bash|zsh
print_completion() {
  local code script name

  case "$1" in
    bash)
      code="$(cat <<'EOF'
_re_open_term() {
  local script=@SCRIPT@
  local current="${COMP_WORDS[COMP_CWORD]}" quote='' word candidate
  local -a words=()

  for word in "${COMP_WORDS[@]:1}"; do
    words+=("${word//[\"\'\\]/}")
  done
  [[ "$current" == [\"\']* ]] && quote="${current:0:1}"
  current="${current//[\"\'\\]/}"

  COMPREPLY=()
  if [[ "${COMP_WORDS[COMP_CWORD - 1]}" == --config-path ]]; then
    compopt -o filenames 2>/dev/null
    mapfile -t COMPREPLY < <(compgen -d -- "$current")
    return
  fi

  while IFS= read -r candidate; do
    [[ "$candidate" == "$current"* ]] || continue
    case "$quote" in
      \') candidate="${candidate//\'/\'\\\'\'}" ;;
      \") candidate="$(sed 's/[\\"$`]/\\&/g' <<<"$candidate")" ;;
      *)
        printf -v candidate '%q' "$candidate"
        # Bash would split the word at these characters
        candidate="${candidate//:/\\:}"
        candidate="${candidate//=/\\=}"
        candidate="${candidate//@/\\@}"
        ;;
    esac
    COMPREPLY+=("$candidate")
  done < <("$script" --complete "$((COMP_CWORD - 1))" "${words[@]}" 2>/dev/null)
}

complete -F _re_open_term @NAME@
EOF
)"
      ;;

    zsh)
      code="$(cat <<'EOF'
_re_open_term() {
  local script=@SCRIPT@
  local -a arguments candidates

  if [[ "${words[CURRENT-1]}" == --config-path ]]; then
    _files -/
    return
  fi

  arguments=("${(@Q)words[2,-1]}")
  candidates=("${(@f)$("$script" --complete "$((CURRENT - 2))" "${arguments[@]}" 2>/dev/null)}")
  candidates=("${(@)candidates:#}")
  (( ${#candidates} )) && compadd -a candidates
}

if (( ${+functions[compdef]} )); then
  compdef _re_open_term @NAME@
else
  print -u2 -r -- @NAME@': run "autoload -Uz compinit && compinit" before loading the completion'
fi
EOF
)"
      ;;

    *)
      fail_usage "unsupported shell: $1 (use bash or zsh)"
      ;;
  esac

  printf -v script '%q' "$(realpath -- "${BASH_SOURCE[0]}")"
  printf -v name '%q' "${0##*/}"
  code="${code//@SCRIPT@/"$script"}"
  printf '%s\n' "${code//@NAME@/"$name"}"
}


# Show the help when called without parameters
if (( $# == 0 )); then
  usage
  exit 0
fi


# Internal, used by the completion code
if [[ "$1" == --complete ]]; then
  shift
  [[ "${1:-}" =~ ^[0-9]+$ ]] || exit 1
  print_candidates "$@"
  exit 0
fi


# Parse command-line arguments
while (( $# > 0 )); do
  argument="$1"
  shift

  case "$argument" in
    -h | --help)
      usage
      exit 0
      ;;

    -s | --session)
      if (( $# == 0 )) || [[ "$1" == -* ]]; then
        fail_usage "$argument needs a session name"
      fi
      set_session_name "$1"
      shift
      ;;

    --create | --destroy)
      set_item_action "${argument#--}"
      if (( $# == 0 )) || [[ "$1" == -* ]]; then
        fail_usage "$argument needs a session name"
      fi
      set_session_name "$1"
      shift
      ;;

    --config-path)
      if [[ -z "${1:-}" || "$1" == -* ]]; then
        fail_usage '--config-path needs a directory'
      fi
      config_dir="$1"
      config_path_given=true
      shift
      ;;

    --list)
      list_sessions=true
      ;;

    --byobu)
      use_byobu=true
      ;;

    --shell-title)
      [[ -n "${1:-}" ]] || fail_usage '--shell-title needs a shell: bash or zsh'
      print_shell_title "$1"
      exit 0
      ;;
    --completion)
      [[ -n "${1:-}" ]] || fail_usage '--completion needs a shell: bash or zsh'
      print_completion "$1"
      exit 0
      ;;

    --check | --items | --byobu-close)
      set_item_action "${argument#--}"
      ;;

    --add)
      set_item_action add
      if [[ -z "${1:-}" || "$1" == --* || "$1" == -s ]]; then
        fail_usage '--add needs TITLE,DESTINATION or TITLE,DESTINATION,COMMAND'
      fi
      item_selector="$1"
      shift
      ;;

    --move)
      set_item_action move
      for selector in "${1:-}" "${2:-}"; do
        if [[ -z "$selector" || "$selector" == --* || "$selector" == -s ]]; then
          fail_usage '--move needs two items: the one to move, and the one to put it in front of'
        fi
      done
      item_selector="$1"
      move_selector="$2"
      shift 2
      ;;

    --delete | --enable | --disable)
      set_item_action "${argument#--}"
      if [[ -z "${1:-}" || "$1" == --* || "$1" == -s ]]; then
        fail_usage "$argument needs an item number or title"
      fi
      item_selector="$1"
      shift
      ;;

    --*)
      fail_usage "unknown option: $argument"
      ;;

    *)
      # Never take a stray word as a session name
      printf -v quoted_name '%q' "$argument"
      fail "unexpected argument: $quoted_name (to name a session, use: --session $quoted_name)"
      ;;
  esac
done


if [[ "$item_action" == create && ! -d "$config_dir" ]]; then
  printf -v quoted_name '%q' "$config_dir"
  fail "the directory for session files does not exist: $config_dir"$'\n'"To create it, run: mkdir -p $quoted_name"
fi


# A missing directory may be a mistyped path, so never create it
if [[ "$config_path_given" == true ]]; then
  [[ -d "$config_dir" ]] ||
    fail "the config path is not an existing directory: $config_dir"
  [[ -r "$config_dir" && -x "$config_dir" ]] ||
    fail "the config path cannot be read: $config_dir"
  [[ "$config_dir" == / ]] || config_dir="${config_dir%/}"
fi


# --config-path alone does not say what to do
if [[ -z "$item_action" && "$list_sessions" == false &&
  "$use_byobu" == false && "$session_name_given" == false ]]; then
  fail_usage 'to open a session, use --session SESSION'
fi


if [[ -n "$item_action" ]] &&
  [[ "$list_sessions" == true || "$use_byobu" == true ]]; then
  fail_usage "--$item_action cannot be combined with --list or --byobu"
fi


# Do not allow --list together with a session name
if [[ "$list_sessions" == true && "$session_name_given" == true ]]; then
  printf 'Error: --list cannot be combined with a session name\n' >&2
  usage >&2
  exit 1
fi


# List all existing sessions
if [[ "$list_sessions" == true ]]; then
  session_names="$(print_session_names)"
  printf '%s\n' "${session_names:-No sessions found.}"

  exit 0
fi


# Kill a Byobu session. Its session file is not needed.
if [[ "$item_action" == byobu-close ]]; then
  command -v tmux &>/dev/null || fail 'tmux was not found'

  # Without a session name, use the session of the pane this is running in.
  # An empty name is an error, because it may come from an unset variable.
  if [[ "$session_name_given" == false ]]; then
    [[ -n "${TMUX:-}" && -n "${TMUX_PANE:-}" ]] ||
      fail_usage '--byobu-close needs a session name when not run inside Byobu'
    session_name="$(current_byobu_session)"
    [[ -n "$session_name" ]] || fail 'cannot find the current Byobu session'
  fi
  [[ -n "$session_name" ]] || fail_usage 'the session name is empty'

  # The = requests an exact match, otherwise tmux also accepts a prefix
  tmux has-session -t "=${session_name}" 2>/dev/null ||
    fail "Byobu session '$session_name' is not running"

  # Print first, because this may be running inside the session
  printf "Killing Byobu session: %s\n" "$session_name"
  tmux kill-session -t "=${session_name}" ||
    fail "cannot kill Byobu session '$session_name'"
  exit 0
fi


# Without a session name, use the current Byobu session or the default one.
# Say which, because some options change the session file.
if [[ "$session_name_given" == false ]]; then
  session_name='default'
  current_session="$(current_byobu_session)"

  if has_session_file "$current_session"; then
    session_name="$current_session"
    printf 'Using the current Byobu session: %s\n' "$session_name" >&2
  elif [[ -n "$current_session" ]]; then
    printf "Using 'default', because the current Byobu session has no session file: %s\n" \
      "$current_session" >&2
  fi
fi

if [[ -z "$session_name" || "$session_name" == .* || "$session_name" == */* ]]; then
  fail_usage "invalid session name: '$session_name'"
fi

config_file="${config_dir}/${session_name}"


# Create a session file without items
if [[ "$item_action" == create ]]; then
  [[ ! -e "$config_file" && ! -L "$config_file" ]] ||
    fail "session '$session_name' already exists: $config_file"

  # noclobber, to never overwrite a file that was created just now
  (
    set -o noclobber
    cat >"$config_file" <<'TEMPLATE'
# Row N of each array belongs to item N. Write one entry per line.
titles=(
)

destinations=(
)

# Optional: the command to run first in each tab. '' runs nothing.
commands=(
)
TEMPLATE
  ) || fail "cannot create $config_file"

  printf 'Created: %s\n' "$config_file"
  exit 0
fi


# List or change the items of a session
if [[ -n "$item_action" ]]; then
  [[ -f "$config_file" ]] ||
    fail "session '$session_name' does not exist: $config_file"

  if [[ "$item_action" == check ]]; then
    check_session
    exit
  elif [[ "$item_action" == destroy ]]; then
    destroy_session
    exit 0
  fi

  load_items

  if [[ "$item_action" == items ]]; then
    list_items
  elif [[ "$item_action" == add ]]; then
    add_item
  elif [[ "$item_action" == move ]]; then
    find_item "$move_selector"
    move_index="$item_index"
    find_item "$item_selector"
    move_item "$move_index"
  else
    find_item "$item_selector"
    if [[ "$item_action" == delete ]]; then
      delete_item
    elif [[ "$item_action" == enable ]]; then
      change_item on
    else
      change_item off
    fi
  fi

  exit 0
fi


printf 'Session file: %s\n' "$config_file"


# Create the session file if it does not exist
if [[ ! -f "$config_file" ]]; then
  read -r -p \
    "Session file '$config_file' does not exist. Create it? [y/N] " \
    answer

  case "$answer" in
    [Yy] | [Yy][Ee][Ss])
      mkdir -p -- "$config_dir" || fail "cannot create $config_dir"
      cat >"$config_file" <<'EOF'
titles=(
  "Home"
  "Here"
  "Development"
)

destinations=(
  "${HOME}"
  "."
  "${HOME}/Development"
)

# Optional.
# If omitted, no startup commands are executed.
commands=(
  ""
  ""
  "git status"
)
EOF
      printf 'Created: %s\n' "$config_file"
      ;;

    *)
      printf 'File creation cancelled.\n'
      exit 0
      ;;
  esac
fi


# Load the session file
# shellcheck source=/dev/null
source "$config_file"


# titles and destinations are mandatory and must have the same size
if (( ${#titles[@]} != ${#destinations[@]} )); then
  fail "titles (${#titles[@]}) and destinations (${#destinations[@]}) contain different numbers of entries"
fi

# commands is optional, but must have the same size if it is defined
if ! declare -p commands &>/dev/null; then
  commands=()
elif (( ${#commands[@]} != ${#titles[@]} )); then
  fail "titles (${#titles[@]}) and commands (${#commands[@]}) contain different numbers of entries"
fi


# ---------------------------------------------------------------------------
# Byobu mode
# ---------------------------------------------------------------------------

if [[ "$use_byobu" == true ]]; then
  if ! command -v byobu-tmux &>/dev/null; then
    printf 'Error: byobu-tmux was not found.\n' >&2
    printf 'Install Byobu first, for example: sudo apt install byobu\n' >&2
    exit 1
  fi

  if (( ${#titles[@]} == 0 )); then
    printf 'Error: no windows are defined in the session file.\n' >&2
    exit 1
  fi

  # Use an exact session-name match.
  byobu_target="=${session_name}"

  # Attach, with the session name as the title of the terminal tab.
  # Byobu sets its own title when it starts, so let tmux set it afterwards.
  # These options apply to this session only.
  attach_byobu() {
    byobu-tmux set-option -t "${byobu_target}:" set-titles-string '#S'
    byobu-tmux set-option -t "${byobu_target}:" set-titles on
    exec byobu-tmux attach-session -t "$byobu_target"
  }

  # If the session already exists, just attach to it.
  #
  # This deliberately avoids destroying an existing session because it may
  # contain running programs or unsaved work.
  if byobu-tmux has-session -t "$byobu_target" 2>/dev/null; then
    printf "Byobu session '%s' already exists. Attaching...\n" \
      "$session_name"

    attach_byobu
  fi

  printf "Creating Byobu session: %s\n" "$session_name"

  # Start the shell of a window with TERM_TAB_TITLE set to the session name.
  # ~/.bashrc may set its own title (bash-powerline-ng.sh does), so call
  # set-term-title after it, if that function exists.
  printf -v quoted_name '%q' "$session_name"
  printf -v window_rc '%s\n' \
    '[[ -f ~/.bashrc ]] && source ~/.bashrc' \
    "export TERM_TAB_TITLE=$quoted_name" \
    "declare -F set-term-title >/dev/null && set-term-title $quoted_name"
  printf -v window_shell 'exec bash --rcfile <(printf %%s %q)' "$window_rc"

  first_window=true

  for index in "${!titles[@]}"; do
    title=${titles[index]}
    destination=${destinations[index]}
    command=${commands[index]:-}

    printf "  Window: %-20s -> %s\n" "$title" "$destination"

    # tmux accepts the command as separate arguments. This avoids having to
    # build another quoted shell-command string for tmux itself.
    if [[ -n "$command" ]]; then
      # eval keeps the end of the command, such as & or a comment, separate
      # from the start of the shell
      printf -v quoted_command '%q' "$command"
      window_command=(
        env "TERM_TAB_TITLE=$session_name"
        bash
        -lc
        "eval $quoted_command; $window_shell"
      )
    else
      window_command=(
        env "TERM_TAB_TITLE=$session_name"
        bash
        -c
        "$window_shell"
      )
    fi

    if [[ "$first_window" == true ]]; then
      # The first window is created together with the Byobu session.
      byobu-tmux new-session \
        -d \
        -s "$session_name" \
        -n "$title" \
        -c "$destination" \
        "${window_command[@]}"

      first_window=false
    else
      # Subsequent windows are added to the session.
      byobu-tmux new-window \
        -d \
        -t "$session_name:" \
        -n "$title" \
        -c "$destination" \
        "${window_command[@]}"
    fi
  done

  printf "Attaching to Byobu session: %s\n" "$session_name"

  attach_byobu
fi


# ---------------------------------------------------------------------------
# GNOME Terminal mode
# ---------------------------------------------------------------------------

for index in "${!titles[@]}"; do
  title=${titles[index]}
  destination=${destinations[index]}
  command=${commands[index]:-}

  if [[ -n "$command" ]]; then
    # eval, for the same reason as in Byobu mode
    printf -v quoted_command '%q' "$command"
    gnome-terminal \
      --tab \
      --title="$title" \
      --working-directory="$destination" \
      -- env GNOME_TAB_TITLE="$title" \
      bash -lc "eval $quoted_command; exec bash"
  else
    gnome-terminal \
      --tab \
      --title="$title" \
      --working-directory="$destination" \
      -- env GNOME_TAB_TITLE="$title" \
      bash
  fi
done