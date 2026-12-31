# Create a session and change its items

Output edit.gif
Source settings.tape

Sleep 300ms
Type@30ms "re-open-term.sh --create work"
Enter
Wait+Line /^~ \$ *$/
Sleep 600ms

Type@30ms "re-open-term.sh -s work --add 'Notes,~/notes,cat todo.txt'"
Enter
Wait+Line /^~ \$ *$/
Sleep 300ms
Type@30ms "re-open-term.sh -s work --add Music,~/music"
Enter
Wait+Line /^~ \$ *$/
Sleep 300ms
Type@30ms "re-open-term.sh -s work --add 'Website,~/website,git status'"
Enter
Wait+Line /^~ \$ *$/
Sleep 600ms

Type@30ms "clear"
Enter
Type@30ms "re-open-term.sh -s work --items"
Enter
Wait+Screen /3 .*Website/
Sleep 2s

# Website first
Type@30ms "re-open-term.sh -s work --move Website 1"
Enter
Wait+Line /^~ \$ *$/
Sleep 600ms
Type@30ms "re-open-term.sh -s work --disable Notes"
Enter
Wait+Line /^~ \$ *$/
Sleep 600ms
Type@30ms "re-open-term.sh -s work --delete Music"
Enter
Wait+Line /^~ \$ *$/
Sleep 600ms
Type@30ms "re-open-term.sh -s work --items"
Enter
Wait+Screen /off/
Sleep 3s
