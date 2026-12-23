#!/bin/sh
# Compile XmRip pour Mac dans dist/XmRip.app (ignoré par git).
#   --open     la lance ensuite
#   --install  la copie dans /Applications
# Il faut Xcode. Signature locale (ad hoc) : l'app n'est pas prête à être distribuée.
set -e
dir=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$dir/.." && pwd)
app="$root/dist/XmRip.app"

swift build -c release --package-path "$dir"
bin=$(swift build -c release --package-path "$dir" --show-bin-path)

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/XmRip" "$app/Contents/MacOS/XmRip"
cp "$dir/Resources/Info.plist" "$app/Contents/Info.plist"
# Photos du casque, partagées avec l'app Android.
cp "$root"/app/src/main/res/drawable-nodpi/headphones_*.webp "$app/Contents/Resources/"
icons="$dir/.build/AppIcon.iconset"
swift "$dir/make_icon.swift" "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app"
echo "App : $app"

for option in "$@"; do
    case "$option" in
        --install) rm -rf /Applications/XmRip.app && cp -R "$app" /Applications/ && echo "Installée dans /Applications" ;;
        --open) open "$app" ;;
    esac
done
