#!/bin/bash
# Builds the vendored MediaRemoteAdapter framework (github.com/ungive/mediaremote-adapter, BSD-3-Clause).
# /usr/bin/perl loads it to read Now Playing, which macOS 15.4+ only allows for entitled processes.
#
#   build-mediaremote-adapter.sh OUTPUT_DIR [SIGN_IDENTITY]
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
src="$here/Vendor/mediaremote-adapter"
out="${1:?output dir}"
identity="${2:--}"
fw="$out/MediaRemoteAdapter.framework"
bin="$fw/Versions/A/MediaRemoteAdapter"
newest_src=$(find "$src/src" "$src/include" -type f -newer "$bin" 2>/dev/null | head -1 || true)
if [[ -f "$bin" && -z "$newest_src" ]]; then
  exit 0
fi
rm -rf "$fw"
mkdir -p "$fw/Versions/A/Resources"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
xcrun clang -isysroot "$sdk" -arch arm64 -arch x86_64 -mmacosx-version-min=12.0 -dynamiclib -fobjc-arc \
  -fvisibility=default -O2 -w -I"$src/include" -I"$src/src" \
  "$src"/src/adapter/*.m "$src"/src/private/MediaRemote.m "$src"/src/utility/*.m \
  -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
  -install_name @rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter -o "$bin"
cat > "$fw/Versions/A/Resources/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>MediaRemoteAdapter</string>
<key>CFBundleIdentifier</key><string>com.vandenbe.MediaRemoteAdapter</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>0.1.0</string>
</dict></plist>
PLIST
(cd "$fw/Versions" && ln -sfn A Current)
(cd "$fw" && ln -sfn Versions/Current/MediaRemoteAdapter MediaRemoteAdapter && ln -sfn Versions/Current/Resources Resources)
codesign --force --sign "$identity" "$fw" >/dev/null
