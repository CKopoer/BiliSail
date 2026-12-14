#!/bin/sh
# Run inside the installed Flatpak Runtime, or against an extracted DEB.
set -eu
root=${1:-/app}
export LC_ALL=C
export LD_LIBRARY_PATH="$root/usr/bin/lib:$root/usr/lib"
[ -f "$root/usr/bin/bilisail" ] || {
  echo "Missing executable: $root/usr/bin/bilisail" >&2
  exit 1
}
webkit="$root/usr/lib/x86_64-linux-gnu/webkit2gtk-4.1"
for component in WebKitWebProcess WebKitNetworkProcess injected-bundle/libwebkit2gtkinjectedbundle.so; do
  [ -s "$webkit/$component" ] || { echo "Missing WebKitGTK component: $component" >&2; exit 1; }
done
find "$root/usr" -type f \( -name '*.so*' -o -name 'WebKit*Process' -o -path "$root/usr/bin/bilisail" \) \
  -exec sh -c '
    failed=0
    for binary do
      # The glob also matches data such as org.gnome.desktop.sound.gschema.xml.
      # Match the host AppDir checker: only ELF files have loader dependencies.
      magic=$(head -c 4 "$binary") || {
        printf "Cannot read dependency candidate: %s\n" "$binary" >&2
        failed=1
        continue
      }
      if [ "$magic" != "$(printf "\177ELF")" ]; then
        case "$binary" in
          */usr/bin/bilisail|*/WebKit*Process)
            printf "Executable is not ELF: %s\n" "$binary" >&2
            failed=1 ;;
        esac
        continue
      fi
      status=0
      result=$(ldd "$binary" 2>&1) || status=$?
      if [ "$status" -ne 0 ] || printf "%s\n" "$result" | grep -q "not found"; then
        printf "Dependency check failed: %s (ldd exit %s)\n%s\n" \
          "$binary" "$status" "$result" >&2
        failed=1
        continue
      fi
      # Use the system or Flatpak Runtime stack matching the GPU drivers.
      # An older private copy satisfies ldd but can fail vaInitialize.
      if [ "${binary##*/}" = libmpv.so.2 ]; then
        prefix="(/usr)?/lib/"
        if [ -n "${FLATPAK_ID:-}" ]; then prefix="/usr/lib/"; fi
        for lib in libva libva-drm libva-wayland libva-x11; do
          if ! printf "%s\n" "$result" | grep -Eq "^[[:space:]]*$lib[.]so[.]2 => $prefix"; then
            printf "Expected system %s.so.2 for %s\n%s\n" "$lib" "$binary" "$result" >&2
            failed=1
            break
          fi
        done
      fi
    done
    exit "$failed"
  ' sh {} +
echo "Runtime dependency checks passed for $root."
