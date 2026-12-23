#!/bin/sh
# Compile XmRip pour Mac dans dist/XmRip.app (ignoré par git).
#   --open     la lance ensuite
#   --install  la déplace dans /Applications
# Il faut Xcode. Signature avec le certificat « Apple Development » du trousseau s'il y en a un : macOS retient alors
# l'accès Bluetooth d'une version à l'autre. Sinon signature ad hoc. L'app n'est pas prête à être distribuée.
set -e
dir=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$dir/.." && pwd)
app="$root/dist/XmRip.app"

swift build -c release --package-path "$dir"
bin=$(swift build -c release --package-path "$dir" --show-bin-path)

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# SwiftPM inscrit la version minimale à la place de celle du SDK : macOS donnerait alors à l'app son ancienne apparence.
vtool -set-build-version macos 14.0 "$(xcrun --sdk macosx --show-sdk-version)" -replace -output "$app/Contents/MacOS/XmRip" "$bin/XmRip"
cp "$dir/Resources/Info.plist" "$app/Contents/Info.plist"
# Numéro neuf à chaque fois : macOS ne relit la liste des boutons du Centre de contrôle que si la version change.
version=$(date +%Y%m%d.%H%M%S)
plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"
# Photos du casque, partagées avec l'app Android.
cp "$root"/app/src/main/res/drawable-nodpi/headphones_*.webp "$app/Contents/Resources/"
icons="$dir/.build/AppIcon.iconset"
swift "$dir/make_icon.swift" "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
identity=$(security find-identity -v -p codesigning | awk '/Apple Development/ { print $2; exit }')
"$dir/Controls/build.sh" "$app" "${identity:--}" "$version"
codesign --force --sign "${identity:--}" "$app"
echo "App : $app"

for option in "$@"; do
    case "$option" in
        --install)
            # Déplacée, pas copiée : avec deux apps de même identité, macOS perd les boutons du Centre de contrôle.
            rm -rf /Applications/XmRip.app
            mv "$app" /Applications/
            # macOS garde l'ancien module en marche ; il le relance à jour dès qu'il en a besoin.
            pkill -x XmRipControls || true
            app=/Applications/XmRip.app
            # Sans cela, ils ne reviennent qu'au lancement suivant de l'app.
            /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R -trusted "$app"
            echo "Installée dans /Applications" ;;
        --open) open "$app" ;;
    esac
done
