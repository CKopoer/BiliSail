#!/usr/bin/env bash
# Build FFmpeg 9.1 with the mpv and libplacebo from Predidit's 20261122 Linux asset.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
dest=${1:?output directory required}
mkdir -p "$dest"
dest=$(realpath "$dest")
cache=${XDG_CACHE_HOME:-$HOME/.cache}/bilisail/linux-player
mkdir -p "$cache"
exec 9>"$cache/build.lock"
flock 9
jobs=$(nproc)
((jobs <= 12)) || jobs=12
fetch() {
  local repo=$1 revision=$2 dir="$cache/src/$3"
  if [[ ! -d "$dir/.git" ]]; then git init -q "$dir"; fi
  if ! git -C "$dir" cat-file -e "$revision^{commit}" 2>/dev/null; then
    git -C "$dir" -c http.lowSpeedLimit=1024 -c http.lowSpeedTime=90 fetch --depth=1 "https://github.com/$repo.git" "$revision"
  fi
  git -C "$dir" checkout --quiet --detach "$revision"
}
fetch Predidit/libmpv-linux-build c9ba197b86a38216292f87a70d6b87b7fc7fc369 recipe
fetch FFmpeg/FFmpeg 74e4393595cf2b5857f0da925c4e0dd74ea306e5 ffmpeg
fetch haasn/libplacebo b785229836d6879249ecb21551ba098ed549b5f6 placebo
fetch Dav1dde/glad 73db193f853e2ee079bf3ca8a64aa2eaf6459043 placebo/3rdparty/glad
fetch mpv-player/mpv 09cf7a11f27d9caed31b3e8a6c9ddc45ed788c95 mpv
fetch wayland-mirror/wayland 736d12ac67c20c60dc406dc49bb06be878501f86 scanner
fetch wayland-mirror/wayland-protocols 810f1adaf33521cc55fc510566efba2a1418174f protocols
src="$cache/src"
depkey=$(cat "$here/build.sh" "$here/ffmpeg-options" "$here/ffmpeg-hls-9.1.patch" /etc/os-release | sha256sum | cut -c1-20)
build="$cache/$depkey"
prefix="$build/prefix"
export PATH="$prefix/bin:$PATH"
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig:$prefix/share/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
mkdir -p "$prefix"
if [[ ! -f "$prefix/.ready" ]]; then
  meson setup "$build/scanner" "$src/scanner" --prefix="$prefix" -Dlibraries=false -Ddocumentation=false -Dtests=false -Ddtd_validation=false
  ninja -C "$build/scanner" install
  meson setup "$build/protocols" "$src/protocols" --prefix="$prefix" -Dtests=false
  ninja -C "$build/protocols" install
  meson setup "$build/placebo" "$src/placebo" --prefix="$prefix" --libdir=lib --default-library=static --buildtype=release \
    -Ddemos=false -Dtests=false -Dopengl=enabled -Dvulkan=disabled -Ddovi=enabled -Dlibdovi=disabled
  ninja -C "$build/placebo" -j"$jobs" install
  # Apply patches only to the build copy. Keep the immutable sources reusable.
  mkdir -p "$build/ffmpeg-src" "$build/ffmpeg"
  git -C "$src/ffmpeg" archive HEAD | tar x -C "$build/ffmpeg-src"
  (cd "$build/ffmpeg-src"; patch -s --fuzz=0 -p1 < "$here/ffmpeg-hls-9.1.patch")
  mapfile -t options < "$here/ffmpeg-options"
  (cd "$build/ffmpeg"; "$build/ffmpeg-src/configure" --prefix="$prefix" --disable-debug --disable-doc --disable-programs \
    --enable-static --disable-shared --enable-pic --enable-gnutls --disable-autodetect --enable-vaapi --enable-vdpau --enable-zlib "${options[@]}"
    make -j"$jobs" >/dev/null && make install >/dev/null)
  touch "$prefix/.ready"
fi
key=$(cat "$here/linux-output.patch" "$here/context_bilisail_wayland.c" "$here/wayland_target.h" "$here/joc_dependent.h" | sha256sum | cut -c1-20)
player="$build/player-$key"
if [[ ! -s "$player/libmpv.so.2" ]]; then
  mkdir -p "$player/src"
  git -C "$src/mpv" archive HEAD | tar x -C "$player/src"
  (cd "$player/src"
    for p in "$src/recipe"/patch/mpv/*.patch "$here/linux-output.patch"; do patch -s -p1 < "$p"; done)
  cp "$here/context_bilisail_wayland.c" "$here/wayland_target.h" "$player/src/video/out/opengl/"
  cp "$here/joc_dependent.h" "$player/src/audio/decode/"
  meson setup "$player/out" "$player/src" --buildtype=release -Dlibmpv=true -Dcplayer=false -Dvulkan=disabled \
    -Dvaapi=enabled -Dvaapi-wayland=enabled -Degl-wayland=enabled -Ddmabuf-wayland=enabled -Dpipewire=disabled -Dpulse=enabled -Dalsa=enabled
  ninja -C "$player/out" -j"$jobs"
  cp -L "$player/out/libmpv.so.2" "$player/libmpv.tmp"
  mv "$player/libmpv.tmp" "$player/libmpv.so.2"
fi
install -m 755 "$player/libmpv.so.2" "$dest/libmpv.so.2"
mkdir -p "$dest/licenses"
cp "$src/mpv"/{Copyright,LICENSE.GPL,LICENSE.LGPL} "$dest/licenses/"
cp "$src/ffmpeg"/COPYING.* "$dest/licenses/"
cp "$src/placebo/LICENSE" "$dest/licenses/libplacebo-LICENSE"
cp "$src/protocols/COPYING" "$dest/licenses/wayland-protocols-COPYING"
(cd "$dest"; sha256sum libmpv.so.2 > licenses/build.sha256)
for project in recipe mpv ffmpeg placebo scanner protocols placebo/3rdparty/glad; do
  printf '%s %s\n' "$(git -C "$src/$project" rev-parse HEAD)" "$project"
done > "$dest/licenses/revisions"
for protocol in staging/color-management/color-management-v1 \
    staging/color-representation/color-representation-v1 stable/linux-dmabuf/linux-dmabuf-v1 \
    stable/viewporter/viewporter stable/presentation-time/presentation-time; do
  xml="$src/protocols/$protocol.xml"
  name=${protocol##*/}
  wayland-scanner client-header "$xml" "$dest/$name.h"
  wayland-scanner private-code "$xml" "$dest/$name.c"
done
