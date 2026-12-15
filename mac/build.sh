#!/bin/zsh
# Builds "VLC Winamp Skin.app" from main.swift and the skin images in ../src.
#   ./build.sh           build into ./build
#   ./build.sh install   build, then copy the app to /Applications
set -e
cd "$(dirname "$0")"
SKIN=../src/winamp2_classic/WinampBase
OUT=build
APP="$OUT/VLC Winamp Skin.app"

rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/skin"
# MilkDrop needs libprojectM: brew install projectm
PM="$(brew --prefix projectm)"
clang++ -std=c++14 -O2 -c pm_bridge.cpp -I"$PM/include" -o "$OUT/pm_bridge.o"
swiftc -O -swift-version 5 main.swift visualizer.swift "$OUT/pm_bridge.o" -import-objc-header pm_bridge.h \
  -L"$PM/lib" -lprojectM -lc++ -framework OpenGL -framework CoreAudio -o "$APP/Contents/MacOS/vlcwinamp"
cp "$SKIN"/*.png "$SKIN/theme.xml" "$SKIN/FreeSansBold.ttf" "$APP/Contents/Resources/skin/"
cp ../LICENSE "$APP/Contents/Resources/skin/"
cp Info.plist "$APP/Contents/"

# the app icon is the skin's own logo, scaled up without smoothing
"$APP/Contents/MacOS/vlcwinamp" --skin "$APP/Contents/Resources/skin" --icon "$OUT/icon1024.png"
mkdir "$OUT/AppIcon.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s "$OUT/icon1024.png" --out "$OUT/AppIcon.iconset/icon_${s}x${s}.png" > /dev/null
  d=$((s * 2))
  sips -z $d $d "$OUT/icon1024.png" --out "$OUT/AppIcon.iconset/icon_${s}x${s}@2x.png" > /dev/null
done
iconutil -c icns "$OUT/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$APP"
echo "built $APP"

if [ "$1" = "install" ]; then
  rm -rf "/Applications/VLC Winamp Skin.app"
  cp -R "$APP" /Applications/
  echo "installed in /Applications"
fi
