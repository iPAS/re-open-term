# Shared by all demos. Record them with demo/record.sh, which prepares the
# home directory they need.

Set Shell bash
Set FontFamily "DejaVu Sans Mono"
Set FontSize 22
Set Width 1080
Set Height 500
Set Padding 16
Set Theme "Catppuccin Mocha"
Set TypingSpeed 60ms
Set Framerate 20
Set CursorBlink false

Hide
Type "cd && source .bashrc && clear"
Enter
Wait+Line /^~ \$ *$/
Show
