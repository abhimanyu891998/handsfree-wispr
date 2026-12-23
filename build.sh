#!/bin/zsh
# Tests the word rules, then builds "Handsfree Wispr.app" in ./build. Needs only Apple's Command Line Tools.
set -e
cd "${0:A:h}"; B=$PWD/build; mkdir -p "$B"
SRC=(Phrases.swift Hold.swift Boxes.swift Focus.swift Paste.swift main.swift); RULES=(Phrases.swift Hold.swift Boxes.swift)
T=/Library/Developer/CommandLineTools/usr/include/swift; F=()
# Some Macs have a leftover file from older Command Line Tools that breaks every Swift build. Hide it for this build only.
if [ -f $T/module.modulemap ] && [ -f $T/bridging.modulemap ]; then
  : > "$B/empty.modulemap"
  echo '{"version":0,"case-sensitive":"false","roots":[{"name":"'$T'/module.modulemap","type":"file","external-contents":"'$B/empty.modulemap'"}]}' > "$B/overlay.yaml"
  F=(-vfsoverlay "$B/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$B/overlay.yaml")
fi
# Use the first SDK this compiler can read; they do not always match after an update.
SDK=""; echo 'import AppKit; import Speech' > "$B/try.swift"
for s in "$(xcrun --show-sdk-path)" /Library/Developer/CommandLineTools/SDKs/MacOSX[0-9]*.sdk(NOn); do
  if SDKROOT=$s swiftc $F -module-cache-path "$B/mc" -typecheck "$B/try.swift" 2>"$B/sdk.txt"; then SDK=$s; break; fi
done
[ -n "$SDK" ] || { echo "Swift does not work on this Mac. Try updating the Command Line Tools: softwareupdate --list"; tail -5 "$B/sdk.txt"; exit 1; }
export SDKROOT=$SDK
swiftc $F -module-cache-path "$B/mc" $RULES tests/main.swift -o "$B/tests"; "$B/tests"
APP="$B/Handsfree Wispr.app"; rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc $F -module-cache-path "$B/mc" -O -target $(uname -m)-apple-macos14.0 $SRC -o "$APP/Contents/MacOS/HandsfreeWispr" -lsqlite3
cp Info.plist "$APP/Contents/"; cp icon/AppIcon.icns "$APP/Contents/Resources/"
codesign --force -s - "$APP"; codesign --verify --strict "$APP"; echo "Built $APP"
