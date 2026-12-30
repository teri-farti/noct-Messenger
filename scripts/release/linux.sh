#!/usr/bin/env bash
set -euo pipefail
version=${GITHUB_REF_NAME:-v1.2.0}
export VERSION=${version#v}
arch=$(dpkg --print-architecture)
export ARCH=$(uname -m)
appdir=$PWD/build/AppDir
pkg=$PWD/build/debian
mkdir -p "$pkg"/{DEBIAN,opt/noct,usr/bin,usr/share/applications,usr/share/icons/hicolor/512x512/apps} "$appdir" dist
cp -a client/build/linux/*/release/bundle/. "$pkg/opt/noct/"
test -s "$pkg/opt/noct/lib/libnoct_utls.so"
ln -s /opt/noct/noct "$pkg/usr/bin/noct"
cp deploy/installers/noct.desktop "$pkg/usr/share/applications/"
cp client/assets/icons/app-512.png "$pkg/usr/share/icons/hicolor/512x512/apps/noct.png"
cat > "$pkg/DEBIAN/control" <<EOF
Package: noct-messenger
Version: $VERSION
Architecture: $arch
Maintainer: Noct <noreply@github.com>
Depends: libopus0, libgtk-3-0, libsecret-1-0, libstdc++6, libsqlite3-0, libasound2t64, libpulse0, libayatana-appindicator3-1
Description: Noct messenger
EOF
dpkg-deb --root-owner-group --build "$pkg" "dist/Noct-$arch.deb"
cp -a "$pkg/opt/noct" "$appdir/usr"
cp -L "$(dpkg-query -L libopus0 | grep '/libopus.so.0$')" "$appdir/usr/lib/libopus.so.0"
cp deploy/installers/noct.desktop "$appdir/"
cp client/assets/icons/app-512.png "$appdir/noct.png"
printf '%s\n' '#!/bin/sh' 'exec "$APPDIR/usr/noct" "$@"' > "$appdir/AppRun"
chmod +x "$appdir/AppRun"
curl -fsSL --retry 3 "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-$ARCH.AppImage" -o build/appimagetool
chmod +x build/appimagetool
build/appimagetool --appimage-extract-and-run "$appdir" "dist/Noct-$arch.AppImage"
