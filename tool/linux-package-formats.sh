#!/usr/bin/env bash
# Each format reads the validated AppDir and works in its own staging directory.
# Run under package-linux.sh's errexit so a failed stage stops that format.
build_linux_formats() {
  local repo="$1" work="$2" output="$3" version="$4"
  local appimage_pid deb_pid flatpak_pid status=0
  (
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
  ) > "$work/flatpak.log" 2>&1 &
  flatpak_pid=$!

  run_stage 'Build and validate DEB' bash "$repo/tool/linux-deb.sh" "$work/AppDir" "$version" "$output" > "$work/deb.log" 2>&1 &
  deb_pid=$!

  (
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
  ) > "$work/appimage.log" 2>&1 &
  appimage_pid=$!

  # Drain every worker even after a failure. Keep Actions log groups intact.
  wait "$appimage_pid" || status=$?
  cat "$work/appimage.log"
  wait "$deb_pid" || status=$?
  cat "$work/deb.log"
  wait "$flatpak_pid" || status=$?
  cat "$work/flatpak.log"
  return "$status"
}
