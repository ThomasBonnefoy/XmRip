#!/bin/sh
# Compile les boutons du Centre de contrôle dans <app>/Contents/PlugIns. Appelé par ../build.sh.
#   build.sh <app> <identité de signature> <numéro de version>
# SwiftPM ne sait pas faire d'extension : on refait ici ce que fait Xcode, y compris la description des actions
# (Metadata.appintents), sans laquelle macOS n'exécute pas les boutons.
set -e
dir=$(cd "$(dirname "$0")" && pwd)
appex="$1/Contents/PlugIns/XmRipControls.appex"
work="$dir/../.build/controls"
target="$(uname -m)-apple-macos26.0"

rm -rf "$work"
mkdir -p "$work" "$appex/Contents/MacOS" "$appex/Contents/Resources"
printf '%s\n' "$dir/Controls.swift" "$dir/../Sources/XmRip/ControlLink.swift" > "$work/sources.txt"
echo '["AppIntent","SetValueIntent","AppEntity","AppEnum","EntityQuery","DynamicOptionsProvider","AppShortcutsProvider","AppIntentsPackage"]' > "$work/protocols.json"

swiftc -O -wmo -parse-as-library -application-extension -module-name XmRipControls -target "$target" \
    -emit-const-values-path "$work/controls.swiftconstvalues" \
    -Xfrontend -const-gather-protocols-file -Xfrontend "$work/protocols.json" \
    -Xlinker -e -Xlinker _NSExtensionMain \
    "$dir/Controls.swift" "$dir/../Sources/XmRip/ControlLink.swift" -o "$appex/Contents/MacOS/XmRipControls"

echo "$work/controls.swiftconstvalues" > "$work/constvalues.txt"
xcrun appintentsmetadataprocessor --output "$appex/Contents/Resources" --module-name XmRipControls \
    --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" --sdk-root "$(xcrun --show-sdk-path)" \
    --xcode-version "$(xcodebuild -version | awk '/Build version/ { print $3 }')" --platform-family macOS \
    --deployment-target 26.0 --target-triple "$target" \
    --source-file-list "$work/sources.txt" --swift-const-vals-list "$work/constvalues.txt" --force --quiet-warnings

cp "$dir/Info.plist" "$appex/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$3" "$appex/Contents/Info.plist"
codesign --force --sign "$2" --entitlements "$dir/Controls.entitlements" "$appex"
