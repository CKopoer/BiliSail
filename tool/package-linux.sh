#!/usr/bin/env bash
# Package an existing Ubuntu 24.04 x64 Flutter release bundle. No Flutter build
# runs here; build-release.ps1 supplies version, source archive and checksums.
set -euo pipefail

run_stage() {
  local label="$1" started=$SECONDS result=0
  shift
  printf '::group::%s\n' "$label"
  "$@" || result=$?
  printf '%s finished in %ss (exit %s)\n' "$label" "$((SECONDS - started))" "$result"
  echo '::endgroup::'
  return "$result"
}

version="${1:?usage: package-linux.sh x.y.z+N output-directory}"
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\+(0|[1-9][0-9]*)$ ]] || { echo 'Invalid version' >&2; exit 1; }
[[ "$(uname -sm)" == 'Linux x86_64' ]] || { echo 'Linux x64 required' >&2; exit 1; }
if ! grep -Eq '^ID="?ubuntu"?$' /etc/os-release || ! grep -Eq '^VERSION_ID="?24\.04"?$' /etc/os-release; then
  echo 'Packaging requires the Ubuntu 24.04 baseline used by CI' >&2; exit 1
fi
repo="$(cd "$(dirname "$0")/.." && pwd)"
output="$(realpath "${2:?output-directory required}")"
work="$(dirname "$output")/linux-package-work"
[[ ! -e "$work" ]] || { echo "Staging already exists: $work" >&2; exit 1; }
mkdir -p "$work/tools" "$work/AppDir/usr/bin" "$work/AppDir/usr/share/doc/bilisail"
bundle="$repo/build/linux/x64/release/bundle"
for required in bilisail lib/libflutter_linux_gtk.so lib/libapp.so lib/libbili_mux.so lib/libwebview_all_linux_plugin.so data/icudtl.dat; do
  [[ -s "$bundle/$required" ]] || { echo "Missing bundle file: $required" >&2; exit 1; }
done
cp -a "$bundle/." "$work/AppDir/usr/bin/"
python3 "$repo/tool/linux-webview.py" "$work/AppDir"
cp "$repo/THIRD_PARTY_NOTICES.md" "$work/AppDir/usr/share/doc/bilisail/"
cp "$repo/linux/packaging/AppRun" "$work/AppDir/AppRun"
cp "$repo/linux/packaging/flatpak-launcher" "$work/AppDir/"
chmod +x "$work/AppDir/AppRun" "$work/AppDir/flatpak-launcher"

source "$repo/tool/linux-downloads.sh"
prepare_linux_packaging_tools "$work/tools"
gtk_notices="$work/AppDir/usr/share/doc/bilisail/linuxdeploy-gtk"
mkdir -p "$gtk_notices"
cp "$work/tools/gtk-LICENSE.txt" "$work/tools/linuxdeploy-plugin-gtk.sh" "$gtk_notices/"

export APPIMAGE_EXTRACT_AND_RUN=1 NO_STRIP=1 DEPLOY_GTK_VERSION=3
export LD_LIBRARY_PATH="$bundle/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
# Verify the built library before linuxdeploy rewrites ELF paths in the AppDir.
(cd "$bundle/lib"; sha256sum --check ../data/licenses/mpv/linux/build.sha256)
mpv="$bundle/lib/libmpv.so.2"
[[ -f "$mpv" && -f "$bundle/data/licenses/mpv/native_bundles.json" ]] || {
  echo 'Missing native libmpv or bundle catalog' >&2; exit 1;
}
# Print the complete missing dependency set before linuxdeploy stops at the first.
mpv_dependencies="$(ldd "$mpv")"
printf '%s\n' "$mpv_dependencies"
if grep -q 'not found' <<< "$mpv_dependencies"; then
  echo 'Pinned libmpv has unresolved runtime dependencies' >&2
  exit 1
fi
webkit_arguments=()
for process in "$work/AppDir/usr/lib/x86_64-linux-gnu/webkit2gtk-4.1"/WebKit*Process; do
  webkit_arguments+=(--executable "$process")
done
run_stage 'Populate AppDir and GTK dependencies' "$work/tools/linuxdeploy-x86_64.AppImage" --appdir "$work/AppDir" \
  "${webkit_arguments[@]}" \
  --executable "$work/AppDir/usr/bin/bilisail" --library "$mpv" \
  --desktop-file "$repo/linux/packaging/dev.bilisail.bilisail.desktop" \
  --icon-file "$repo/linux/packaging/dev.bilisail.bilisail.png" --plugin gtk

# linuxdeploy wraps our AppRun to source the GTK hook. AppRun already loads
# those hooks and must see the original GDK_BACKEND before the first hook runs.
cmp "$repo/linux/packaging/AppRun" "$work/AppDir/AppRun.wrapped"
mv -T "$work/AppDir/AppRun.wrapped" "$work/AppDir/AppRun"

# WebKitGTK release builds use a compiled absolute helper prefix. A build-time
# replacement preserves ELF offsets; AppRun supplies the stable working folder.
python3 - "$repo/tool/linux-webview.py" "$work/AppDir" <<'PY'
import importlib.util, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("linux_webview", sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
libraries = list((Path(sys.argv[2]) / "usr/lib").glob("libwebkit2gtk-4.1.so*"))
resolved = {path.resolve() for path in libraries}
if len(resolved) != 1:
    raise RuntimeError("Expected one bundled WebKitGTK shared library")
module.relocate_webkit_library(resolved.pop(), Path(sys.argv[2]) / "usr/share/doc/bilisail")
PY

# Retain distro license texts and exact source/binary versions for every bundled
# distro library (the Flutter/mux licenses are supplied separately).
run_stage 'Validate AppDir dependencies and notices' python3 "$repo/tool/linux-package-validation.py" "$work/AppDir" "$version"
run_stage 'Build and validate DEB' bash "$repo/tool/linux-deb.sh" "$work/AppDir" "$version" "$output"
export LDAI_OUTPUT="$output/BiliSail-$version-linux-x64.AppImage"
export LDAI_VERSION="$version"
# Reuse the type-2 runtime in our hash-verified linuxdeploy image. Otherwise
# appimagetool may download a moving runtime release while creating the image.
runtime_offset="$("$work/tools/linuxdeploy-x86_64.AppImage" --appimage-offset)"
[[ "$runtime_offset" =~ ^[1-9][0-9]*$ ]] || { echo 'Invalid AppImage runtime offset' >&2; exit 1; }
export LDAI_RUNTIME_FILE="$work/tools/appimage-runtime"
dd if="$work/tools/linuxdeploy-x86_64.AppImage" of="$LDAI_RUNTIME_FILE" bs=1 count="$runtime_offset" status=none
source "$repo/tool/linux-appimage.sh"
run_stage 'Build AppImage' build_appimage_from_appdir "$work/tools/linuxdeploy-x86_64.AppImage" \
  "$work/AppDir" "$work/tools/appimage-output"
[[ -s "$LDAI_OUTPUT" ]] || { echo 'AppImage was not produced' >&2; exit 1; }

cp "$repo/linux/packaging/dev.bilisail.bilisail.json" "$work/manifest.json"
run_stage 'Build Flatpak repository' flatpak-builder --user --force-clean --disable-rofiles-fuse --repo="$work/repository" \
  "$work/flatpak-build" "$work/manifest.json"
run_stage 'Export Flatpak bundle' flatpak build-bundle --runtime-repo=https://dl.flathub.org/repo/flathub.flatpakrepo \
  "$work/repository" "$output/BiliSail-$version-linux-x64.flatpak" dev.bilisail.bilisail
run_stage 'Install exported Flatpak' flatpak install --user --assumeyes --noninteractive --no-related \
  "$output/BiliSail-$version-linux-x64.flatpak"
# Check the actual exported package under the Runtime, where SDK-only libraries
# cannot accidentally hide a missing dependency. This does not launch the UI.
echo 'Checking dependencies inside the installed Flatpak Runtime'
run_stage 'Validate installed Flatpak Runtime' flatpak run --user --command=sh dev.bilisail.bilisail -s < "$repo/tool/linux-runtime-validation.sh"
python3 - "$repo/linux/packaging/dev.bilisail.bilisail.json" "$(dirname "$output")/linux-packaging.json" <<'PY'
import json, sys
from pathlib import Path
manifest = json.loads(Path(sys.argv[1]).read_text())
Path(sys.argv[2]).write_text(json.dumps({
    "runtime": manifest["runtime"], "runtimeVersion": manifest["runtime-version"],
    "applicationId": manifest["app-id"], "hostBaseline": "Ubuntu 24.04 x64",
    "displayBackend": "Wayland (preferred), X11 fallback",
    "dependencyValidation": "AppDir, extracted DEB and installed Flatpak Runtime ldd",
    "linuxdeployVersion": "1-alpha-20251107-1",
}, indent=2) + "\n")
PY
