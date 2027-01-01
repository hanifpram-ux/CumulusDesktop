#!/usr/bin/env bash
# Packages build/linux/x64/release/bundle as a .tar.gz and a .deb in the
# current directory. Run from the project root after "flutter build linux".
set -euo pipefail

version=$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' pubspec.yaml | tr -d '\r')
packaging=linux/packaging
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir "$work/Cumulus"
cp -r build/linux/x64/release/bundle/. "$work/Cumulus/"
cp LICENSE "$work/Cumulus/LICENSE.txt"
tar -czf Cumulus-linux-x64.tar.gz --owner=0 --group=0 -C "$work" Cumulus

root="$work/deb"
install -d -m 755 "$root" "$root/DEBIAN" "$root/opt" "$root/usr/bin"
cp -r "$work/Cumulus" "$root/opt/cumulus"
ln -s /opt/cumulus/cumulus_desktop "$root/usr/bin/cumulus"
install -Dm644 "$packaging/cumulus.desktop" "$root/usr/share/applications/com.cumulus.cumulus_desktop.desktop"
install -Dm644 "$packaging/cumulus.png" "$root/usr/share/icons/hicolor/256x256/apps/cumulus.png"
cat > "$root/DEBIAN/control" <<CONTROL
Package: cumulus-desktop
Version: $version
Section: net
Priority: optional
Architecture: amd64
Depends: libgtk-3-0 | libgtk-3-0t64, libsecret-1-0, libstdc++6, zenity | kdialog | qarma
Recommends: gnome-keyring | kwalletmanager
Maintainer: hanifpram-ux <278322584+hanifpram-ux@users.noreply.github.com>
Homepage: https://github.com/hanifpram-ux/CumulusDesktop
Description: File manager for cloud storage and servers
 Browse and transfer files on S3-compatible storage, SFTP, FTP and WebDAV.
CONTROL
chmod -R u+rwX,go+rX,go-w "$root"
dpkg-deb --root-owner-group --build "$root" Cumulus-linux-x64.deb
