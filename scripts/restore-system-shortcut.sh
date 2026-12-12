#!/bin/bash
# Gives Cmd+Shift+4, Ctrl+Cmd+Shift+4 and Cmd+Shift+5 back to the system.
set -euo pipefail
set_key() { # id, char code, key code, modifiers
    defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add "$1" \
        "<dict><key>enabled</key><true/><key>value</key><dict><key>parameters</key><array><integer>$2</integer><integer>$3</integer><integer>$4</integer></array><key>type</key><string>standard</string></dict></dict>"
}
set_key 30 52 21 1179648
set_key 31 52 21 1441792
set_key 184 53 23 1179648
/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u
echo "The system screenshot shortcuts are back on."
