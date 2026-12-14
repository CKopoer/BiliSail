#!/usr/bin/env bash
# Package the validated AppDir without installing anything on the build host.
set -euo pipefail
unset LD_LIBRARY_PATH
repo="$(cd "$(dirname "$0")/.." && pwd)"
appdir="$(realpath "${1:?AppDir required}")"
version="${2:?version required}"
dpkg --validate-version "$version"
output="$(realpath "${3:?output directory required}")"
work="$(mktemp -d "$(dirname "$appdir")/deb.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
cd "$work"

root=debian/bilisail
app="$root/opt/bilisail"
desktop=dev.bilisail.bilisail
icon="usr/share/icons/hicolor/256x256/apps/$desktop.png"
entry="usr/share/applications/$desktop.desktop"
mkdir -p "$root/DEBIAN" "$root/usr/bin" "$app"
# Keep GTK hooks, WebKit helpers, Flutter assets and private libraries together.
cp -a "$appdir"/{AppRun,apprun-hooks,usr} "$app/"
# Resolve VA-API against the same distribution as the installed GPU drivers.
# Strip private copies before dpkg-shlibdeps determines minimum versions.
find "$app/usr" -regextype posix-extended ! -type d \
  -regex '.*/libva(-drm|-wayland|-x11)?\.so(\.[0-9]+)*' -delete
sed -i '/\tlibva\t/d' "$app/usr/share/doc/bilisail/dependencies/packages.tsv"
ln -s ../../opt/bilisail/AppRun "$root/usr/bin/bilisail"
install -Dm644 "$app/$entry" "$root/$entry"
install -Dm644 "$app/$icon" "$root/$icon"
install -Dm644 "$repo/LICENSE" "$root/usr/share/doc/bilisail/copyright"
chmod -R u=rwX,go=rX "$root"

cp "$repo/linux/packaging/debian/control" debian/control
cat > debian/changelog <<EOF
bilisail ($version) unstable; urgency=medium

  * Package BiliSail $version for Linux x64.

 -- $(sed -n 's/^Maintainer: //p' debian/control)  $(date -R)
EOF
# Include dlopen'ed plugins and helper processes. Resolve bundled libraries
# first so only the remaining host libraries become apt dependencies.
elf=("$app/usr/bin/bilisail")
while IFS= read -r -d '' file; do
  if [[ "$(head -c 4 "$file")" == $'\x7fELF' ]]; then
    elf+=("$file")
  fi
done < <(find "$app/usr" -type f \( -name '*.so*' -o -name 'WebKit*Process' \) -print0)
# dpkg-shlibdeps resolves these paths relative to the package root.
dpkg-shlibdeps -S"$root" -l/opt/bilisail/usr/bin/lib -l/opt/bilisail/usr/lib "${elf[@]}"
dpkg-gencontrol -P"$root"
deb="BiliSail-$version-linux-x64.deb"
dpkg-deb --root-owner-group -Zzstd -z10 --build "$root" "$deb"

[[ "$(dpkg-deb -f "$deb" Package)" == bilisail ]]
[[ "$(dpkg-deb -f "$deb" Version)" == "$version" ]]
[[ "$(dpkg-deb -f "$deb" Architecture)" == amd64 ]]
dpkg-deb --extract "$deb" extracted
[[ -x extracted/usr/bin/bilisail && -x extracted/opt/bilisail/usr/bin/bilisail ]]
[[ -s "extracted/$entry" && -s "extracted/$icon" ]]
sh "$repo/tool/linux-runtime-validation.sh" "$work/extracted/opt/bilisail"
mv "$deb" "$output/"
