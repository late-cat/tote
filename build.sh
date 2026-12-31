#!/bin/zsh
# Builds dist/Tote.app. With --install, moves it to /Applications.
set -e
cd "${0:A:h}"
if [[ ! -d vendor/tinyasr/src ]]; then # only the engine and the needed models, about 110 MB
  mkdir -p vendor
  git clone --filter=blob:none --no-checkout https://github.com/dkaraush/tinyasr vendor/tinyasr
  git -C vendor/tinyasr sparse-checkout set --no-cone /src/ /include/ /Cargo.toml /LICENSE \
    /models/{en-ru-uk,hi-mr-ur,bn}.tzf.gz /models/silero_vad.onnx.gz /models/tinylid.bin.gz /models/tinypar.tpar.gz
  git -C vendor/tinyasr checkout c2e03f26442ab2e4b9e14c3919a85eede2f86d84
fi
(cd vendor/tinyasr && cargo build --release --features c-api)
mkdir -p models
for f in vendor/tinyasr/models/*.gz; do
  out="models/${${f:t}%.gz}"
  [[ -f $out ]] || gunzip -c "$f" > "$out"
done
app=dist/Tote.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 -import-objc-header Sources/Bridge.h Sources/*.swift \
  vendor/tinyasr/target/release/libtinyasr.a -Xlinker -weak_framework -Xlinker FoundationModels -o "$app/Contents/MacOS/Tote"
cp -R models "$app/Contents/Resources/models"
cp Sources/Tote.icns "$app/Contents/Resources/"
cp vendor/tinyasr/LICENSE "$app/Contents/Resources/tinyasr-LICENSE.txt"
cp THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Tote</string>
<key>CFBundleIconFile</key><string>Tote</string>
<key>CFBundleExecutable</key><string>Tote</string>
<key>CFBundleIdentifier</key><string>local.tote.dictation</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Tote turns your speech into text on this Mac. Audio never leaves it.</string>
  <!-- Return large freed blocks to macOS at once. Otherwise the memory of a long dictation stays with the app. -->
  <key>LSEnvironment</key><dict><key>MallocLargeCache</key><string>0</string></dict>
</dict></plist>
P
codesign --force --sign - "$app"
echo "Built $app"
if [[ $1 == --install ]]; then
  rm -rf /Applications/Tote.app
  mv "$app" /Applications/
  echo "Installed /Applications/Tote.app"
fi
