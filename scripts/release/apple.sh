#!/usr/bin/env bash
set -euo pipefail
mkdir -p dist
tmp=$(mktemp -d)
chain=$tmp/build.keychain-db
cleanup() {
  security delete-keychain "$chain" 2>/dev/null || true
  rm -rf "$tmp"
}
trap cleanup EXIT
import_identity() {
  local pin
  pin=$(openssl rand -hex 24)
  printf '%s' "$APPLE_P12" | base64 -D > "$tmp/id.p12"
  security create-keychain -p "$pin" "$chain"
  security unlock-keychain -p "$pin" "$chain"
  security import "$tmp/id.p12" -P "$APPLE_PASS" -T /usr/bin/codesign -k "$chain"
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pin" "$chain" >/dev/null
  security list-keychains -d user -s "$chain" login.keychain-db
  identity=$(security find-identity -v -p codesigning "$chain" | awk 'NR==1 {print $2}')
  [[ $identity =~ ^[[:xdigit:]]{40}$ ]]
}
if [[ $1 == macos ]]; then
  mkdir "$tmp/dmg"
  ditto client/build/macos/Build/Products/Release/noct.app "$tmp/dmg/Noct.app"
  if [[ -n $APPLE_P12 ]]; then
    import_identity
    codesign --force --deep --options runtime --timestamp --sign "$identity" "$tmp/dmg/Noct.app"
  fi
  ln -s /Applications "$tmp/dmg/Applications"
  hdiutil create -volname Noct -srcfolder "$tmp/dmg" -format UDZO dist/Noct-macOS.dmg
  exit
fi
mkdir "$tmp/Payload"
app="$tmp/Payload/Runner.app"
ditto client/build/ios/iphoneos/Runner.app "$app"
out=$PWD/dist
(cd "$tmp" && ditto -c -k --keepParent Payload "$out/Noct-unsigned.ipa")
ditto -c -k --keepParent build/NoctUtls.xcframework dist/NoctUtls.xcframework.zip
if [[ -n $APPLE_P12 && -n $IOS_PROFILE ]]; then
  import_identity
  printf '%s' "$IOS_PROFILE" | base64 -D > "$app/embedded.mobileprovision"
  security cms -D -i "$app/embedded.mobileprovision" > "$tmp/profile.plist"
  plutil -extract Entitlements xml1 -o "$tmp/rights.plist" "$tmp/profile.plist"
  find "$app/Frameworks" -depth \( -name '*.framework' -o -name '*.dylib' \) -exec codesign --force --sign "$identity" {} \;
  codesign --force --sign "$identity" --entitlements "$tmp/rights.plist" "$app"
  codesign --verify --deep --strict "$app"
  (cd "$tmp" && ditto -c -k --keepParent Payload "$out/Noct-signed.ipa")
fi
