#!/bin/zsh
# Installs or updates Handsfree Wispr: gets the code, builds it on this Mac, puts it in ~/Applications and opens it.
# Remove it again with: ~/.handsfree-wispr/install.sh --remove
set -e
main() {
ID=io.github.abhimanyu891998.handsfree-wispr; REPO=https://github.com/abhimanyu891998/handsfree-wispr
CODE="$HOME/.handsfree-wispr"; DEST="${HW_DEST:-$HOME/Applications}"; APP="$DEST/Handsfree Wispr.app"
stop() { pkill -x HandsfreeWispr 2>/dev/null && sleep 1 || true; }
if [ "$1" = "--remove" ]; then stop; rm -rf "$APP" "$CODE" "$HOME/Library/Logs/HandsfreeWispr.log"; tccutil reset All $ID >/dev/null 2>&1 || true; defaults delete $ID >/dev/null 2>&1 || true; echo "Handsfree Wispr is removed."; exit 0; fi
[ "$(uname)" = Darwin ] && [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || { echo "This needs macOS 14 or later."; exit 1; }
xcode-select -p >/dev/null 2>&1 || { xcode-select --install 2>/dev/null || true; echo "Apple's free Command Line Tools are needed. Finish the window that just opened, then run this again."; exit 1; }
[ -d "/Applications/Wispr Flow.app" ] || [ -d "$HOME/Applications/Wispr Flow.app" ] || echo "Note: Wispr Flow was not found. You need it: https://wisprflow.ai"
if [ -n "$HERE" ] && [ -f "$HERE/main.swift" ]; then CODE="$HERE"
elif [ -d "$CODE/.git" ]; then git -C "$CODE" pull --ff-only -q
else git clone -q --depth 1 $REPO "$CODE"; fi
echo "Building on your Mac. This can take a minute."; zsh "$CODE/build.sh" </dev/null
OLD=""; [ -d "$APP" ] && OLD=1
[ -n "$HW_DEST" ] || stop
mkdir -p "$DEST"; rm -rf "$APP"; ditto "$CODE/build/Handsfree Wispr.app" "$APP"
# macOS ties permissions to one exact build, so after an update it has to ask again.
if [ -n "$OLD" ] && [ -z "$HW_DEST" ]; then tccutil reset All $ID >/dev/null 2>&1 || true; echo "Updated. macOS will ask for the permissions again."; fi
[ -n "$HW_DEST" ] || open "$APP"
echo "Done: $APP"; echo "Allow what macOS asks for. Then say: Wispr, talk, and stop."
}
HERE=""; [ -f "$0" ] && HERE="${0:A:h}"
main "$@"
