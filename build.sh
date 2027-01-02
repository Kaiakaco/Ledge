#!/bin/bash
# Builds Ledge.app from source, for Apple silicon and Intel:  ./build.sh
# Runs the gesture tests:                                      ./build.sh test
# Needs Apple's command line tools (xcode-select --install), not Xcode.
set -euo pipefail
cd "$(dirname "$0")"

if [ "${1:-}" = test ]; then
  mkdir -p build
  clang -std=gnu11 -O1 -Wall -Wextra Tests/gestures.c Sources/engine.c Sources/windowgesture.c Sources/settings.c -lm -o build/gestures
  exec build/gestures
fi

if ! xcrun --find clang >/dev/null 2>&1; then
  echo "Apple's command line tools are missing. Install them with:  xcode-select --install"
  exit 1
fi

APP=Ledge.app
FLAGS=(-std=gnu11 -Os -Wall -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 -fvisibility=hidden)
rm -rf build
mkdir -p "build/$APP/Contents/MacOS" "build/$APP/Contents/Frameworks" "build/$APP/Contents/Resources"

SOURCES=()
for f in Sources/*.m Sources/*.c; do
  [ "$f" = Sources/nowplaying.m ] || SOURCES+=("$f")
done
clang "${FLAGS[@]}" -fobjc-arc "${SOURCES[@]}" -Wl,-dead_strip \
  -framework Cocoa -framework ApplicationServices -framework Carbon -framework CoreAudio \
  -framework IOKit -framework QuartzCore -framework ServiceManagement \
  -o "build/$APP/Contents/MacOS/Ledge"
clang "${FLAGS[@]}" -fobjc-arc -dynamiclib Sources/nowplaying.m -framework Foundation \
  -install_name @rpath/libledgenp.dylib -o "build/$APP/Contents/Frameworks/libledgenp.dylib"
strip -x "build/$APP/Contents/MacOS/Ledge" "build/$APP/Contents/Frameworks/libledgenp.dylib"

cp Resources/Info.plist "build/$APP/Contents/"
cp Resources/AppIcon.icns Resources/News.txt LICENSE "build/$APP/Contents/Resources/"
# Whoever gets the app gets its source, as the licence asks.
zip -qrX "build/$APP/Contents/Resources/Source.zip" README.md LICENSE build.sh install.sh Resources Sources Tests
codesign --force --sign - "build/$APP/Contents/Frameworks/libledgenp.dylib"
codesign --force --sign - "build/$APP"

rm -rf "$APP"
mv "build/$APP" "$APP"
rm -rf build
echo "Built $APP ($(du -sh "$APP" | cut -f1 | tr -d ' ')). Install it with:  ./install.sh"
