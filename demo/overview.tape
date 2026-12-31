# List the items of a session, open them in Byobu, and look at the windows

Output overview.gif
Source settings.tape

Sleep 500ms
Type "re-open-term.sh --items"
Sleep 300ms
Enter
Wait+Screen /Logs/
Sleep 2500ms

Type "re-open-term.sh --byobu"
Sleep 300ms
Enter
Wait+Screen /0:Home/
Sleep 2s

# The next window. F4 does the same, but VHS cannot press it.
Ctrl+A
Type "n"
Wait+Screen /## No commits yet on main/
Sleep 2500ms

Ctrl+A
Type "n"
Wait+Screen /Water the plants/
Sleep 3s
