# Tab completes options, session names and item titles

Output completion.gif
Source settings.tape

Sleep 500ms
Type "re-open-term.sh --d"
Sleep 500ms
Tab
Wait+Screen /--destroy/
Sleep 1500ms
Type "i"
Sleep 300ms
Tab
Wait+Line /--disable/
Sleep 800ms
Tab
Wait+Screen /Website/
Sleep 1500ms
Type "W"
Sleep 300ms
Tab
Wait+Line /Website/
Sleep 800ms
Type "--s"
Sleep 300ms
Tab
Wait+Line /--session/
Sleep 800ms
Type "d"
Sleep 300ms
Tab
Wait+Line /default/
Sleep 1s
Enter
Wait+Line /^~ \$ *$/
Sleep 2500ms
