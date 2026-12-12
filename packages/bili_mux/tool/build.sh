#!/usr/bin/env bash
set -euo pipefail
make_tool=make
if [[ "${OSTYPE:-}" == msys* || "${OSTYPE:-}" == mingw* ]]; then
  export PATH="/ucrt64/bin:/usr/bin:$PATH"
  # FFmpeg Makefiles contain MSYS paths; native Windows make cannot read them.
  make_tool=/usr/bin/make
  [[ -x "$make_tool" ]] || { echo 'Install the MSYS2 make package in this MSYS root' >&2; exit 1; }
fi

target="${1:?usage: build.sh windows-x64|windows-arm64|android-armv7|android-arm64|android-x64|macos-arm64|macos-x64|ios-arm64|ios-simulator-arm64|linux-x64}"
mode="${2:-build}"
case "$mode" in build|identity|archive) ;; *) echo 'Unknown mux build mode' >&2; exit 1 ;; esac
package_dir="$(cd "$(dirname "$0")/.." && pwd)"
repo_dir="$(cd "$package_dir/../.." && pwd)"
cache="$repo_dir/build/download_mux"
version=n9.0.2
archive_sha=6e374ed621e48faa40639307dff48ba6fe574a509977956d2cce9669b7cc27e9
archive="$cache/$version.tar.gz"

cc=cc
cxx=c++
strip_tool=strip
link_flags=()
configure_flags=()
cxx_flags=()
output_name=libbili_mux.so
case "$target" in
  windows-x64)
    export PATH="/ucrt64/bin:/usr/bin:$PATH"
    cc=gcc
    cxx=g++
    configure_flags+=(--target-os=mingw32 --arch=x86_64 --cc=gcc)
    link_flags+=(-static -Wl,--exclude-all-symbols)
    output_name=bili_mux.dll
    ;;
  windows-arm64)
    export PATH="/clangarm64/bin:/usr/bin:$PATH"
    cc=clang
    cxx=clang++
    strip_tool=llvm-strip
    configure_flags+=(--target-os=mingw32 --arch=aarch64 --cc=clang --cxx=clang++
      --ar=llvm-ar --ranlib=llvm-ranlib)
    link_flags+=(-static -Wl,--exclude-all-symbols)
    output_name=bili_mux.dll
    ;;
  android-armv7|android-arm64|android-x64)
    ndk="${ANDROID_NDK_HOME:?Set ANDROID_NDK_HOME to NDK 28.2.13676358}"
    # Convert paths only at the shell boundary on a Windows host.
    if command -v cygpath >/dev/null; then ndk="$(cygpath -u "$ndk")"; fi
    case "$(uname -s)" in
      Linux*) host=linux-x86_64 ;;
      Darwin*) host=darwin-x86_64 ;;
      MSYS*|MINGW*) host=windows-x86_64 ;;
      *) echo 'Unsupported NDK host' >&2; exit 1 ;;
    esac
    toolchain="$ndk/toolchains/llvm/prebuilt/$host/bin"
    export PATH="$toolchain:$PATH"
    cc="$toolchain/clang"
    cxx="$toolchain/clang++"
    strip_tool="$toolchain/llvm-strip"
    # Keep the standalone source bundle rebuildable without the app's tools.
    if [[ "$target" == android-armv7 ]]; then
      ffmpeg_arch=arm
      triple=armv7a-linux-androideabi24
      pointer_bytes=4
    elif [[ "$target" == android-x64 ]]; then
      ffmpeg_arch=x86_64
      triple=x86_64-linux-android24
      pointer_bytes=8
    else
      ffmpeg_arch=aarch64
      triple=aarch64-linux-android24
      pointer_bytes=8
    fi
    [[ "${3:-$triple}" == "$triple" && "${4:-$ffmpeg_arch}" == "$ffmpeg_arch" ]] ||
      { echo "Unexpected Clang or FFmpeg target for $target" >&2; exit 1; }
    android_flags="--target=$triple --sysroot=$ndk/toolchains/llvm/prebuilt/$host/sysroot"
    configure_flags+=(--target-os=android "--arch=$ffmpeg_arch" --enable-cross-compile
      --disable-mediacodec --disable-jni
      "--cc=$cc" "--cxx=$cxx" "--ar=$toolchain/llvm-ar" "--ranlib=$toolchain/llvm-ranlib"
      "--extra-cflags=$android_flags -D_FILE_OFFSET_BITS=64" "--extra-ldflags=$android_flags")
    cxx_flags+=("--target=$triple" "--sysroot=$ndk/toolchains/llvm/prebuilt/$host/sysroot"
      -D_FILE_OFFSET_BITS=64 "-DBILI_MUX_POINTER_BYTES=$pointer_bytes")
    # 16 KiB page alignment is required on recent Android devices.
    link_flags+=(-static-libstdc++ -Wl,-z,max-page-size=16384
      "-Wl,--version-script=$package_dir/native/exports.map" -Wl,-Bsymbolic)
    ;;
  macos-arm64|macos-x64)
    [[ "$(uname -s)" == Darwin ]] || { echo 'macOS requires an Xcode host' >&2; exit 1; }
    cc="$(xcrun -f clang)"
    cxx="$(xcrun -f clang++)"
    strip_tool="$(xcrun -f strip)"
    macos_sdk="$(xcrun --sdk macosx --show-sdk-path)"
    macos_arch=arm64
    ffmpeg_arch=aarch64
    if [[ "$target" == macos-x64 ]]; then macos_arch=x86_64; ffmpeg_arch=x86_64; fi
    configure_flags+=(--target-os=darwin "--arch=$ffmpeg_arch" --enable-cross-compile
      "--cc=$cc" "--sysroot=$macos_sdk"
      "--extra-cflags=-arch $macos_arch -mmacosx-version-min=12.0"
      "--extra-ldflags=-arch $macos_arch -mmacosx-version-min=12.0")
    # Direct Xcode compiler paths need an explicit SDK for headers and libSystem.
    # Keep this array populated for macOS Bash 3.2 with nounset enabled.
    cxx_flags+=(-arch "$macos_arch" -mmacosx-version-min=12.0 -isysroot "$macos_sdk")
    link_flags+=(
      -Wl,-install_name,@rpath/BiliMux.framework/BiliMux
      "-Wl,-exported_symbols_list,$package_dir/native/exports.macos")
    output_name=BiliMux
    ;;
  linux-x64)
    configure_flags+=(--target-os=linux --arch=x86_64)
    link_flags+=("-Wl,--version-script=$package_dir/native/exports.map" -Wl,-Bsymbolic)
    ;;
  ios-arm64|ios-simulator-arm64)
    [[ "$(uname -s)" == Darwin ]] || { echo 'iOS requires an Xcode host' >&2; exit 1; }
    ios_sdk_name=iphoneos
    ios_triple=arm64-apple-ios15
    if [[ "$target" == ios-simulator-arm64 ]]; then
      ios_sdk_name=iphonesimulator
      ios_triple=arm64-apple-ios15-simulator
    fi
    cc="$(xcrun --sdk "$ios_sdk_name" -f clang)"
    cxx="$(xcrun --sdk "$ios_sdk_name" -f clang++)"
    strip_tool="$(xcrun -f strip)"
    ios_sdk="$(xcrun --sdk "$ios_sdk_name" --show-sdk-path)"
    configure_flags+=(--target-os=darwin --arch=aarch64 --enable-cross-compile
      "--cc=$cc" "--sysroot=$ios_sdk"
      "--extra-cflags=-target $ios_triple"
      "--extra-ldflags=-target $ios_triple")
    cxx_flags+=(-target "$ios_triple" -isysroot "$ios_sdk")
    link_flags+=(-Wl,-install_name,@rpath/BiliMux.framework/BiliMux
      "-Wl,-exported_symbols_list,$package_dir/native/exports.macos")
    output_name=BiliMux
    ;;
  *) echo "Unsupported target: $target" >&2; exit 1 ;;
esac

# This mode performs no downloads/builds. Its output is part of the exact key.
if [[ "$mode" == identity ]]; then
  printf 'target=%s\nhost=%s/%s\n' "$target" "$(uname -s)" "$(uname -m)"
  "$cc" --version
  "$cxx" --version
  for name in CFLAGS CXXFLAGS CPPFLAGS LDFLAGS SDKROOT MACOSX_DEPLOYMENT_TARGET; do
    printf '%s=%s\n' "$name" "$(printenv "$name" || true)"
  done
  case "$target" in
    windows-*) pacman -Q ;;
    android-*) printf 'clangTarget=%s\n' "$triple"; cat "$ndk/source.properties" ;;
    macos-*)
      xcrun --sdk macosx --show-sdk-version
      xcrun --sdk macosx --show-sdk-build-version
      ;;
    ios-*)
      xcrun --sdk "$ios_sdk_name" --show-sdk-version
      xcrun --sdk "$ios_sdk_name" --show-sdk-build-version
      ;;
    linux-*) ld --version; ldd --version ;;
  esac
  exit 0
fi

mkdir -p "$cache/source" "$cache/$target" "$package_dir/native/prebuilt/$target"
if [[ ! -f "$archive" ]]; then
  curl --fail --location --retry 3 --connect-timeout 30 --max-time 600 \
    "https://codeload.github.com/FFmpeg/FFmpeg/tar.gz/refs/tags/$version" --output "$archive.tmp"
  mv "$archive.tmp" "$archive"
fi
if command -v sha256sum >/dev/null; then
  actual_sha="$(sha256sum "$archive" | cut -d ' ' -f 1)"
else
  actual_sha="$(shasum -a 256 "$archive" | cut -d ' ' -f 1)"
fi
[[ "$actual_sha" == "$archive_sha" ]] || { echo 'FFmpeg source hash mismatch' >&2; exit 1; }
# A cache hit still needs the verified source archive for the release bundle.
if [[ ! -f "$cache/source/configure" ]]; then
  tar -xf "$archive" -C "$cache/source" --strip-components=1
fi
if [[ "$mode" == archive ]]; then
  # CocoaPods consumes a separate generated framework outside prebuilt/.
  # Recreate its versioned/shallow layout even when no compilation is needed.
  if [[ "$target" == macos-* || "$target" == ios-* ]]; then
    bash "$package_dir/tool/package-apple-framework.sh" "$target"
  fi
  exit 0
fi

run_logged_stage() {
  local name="$1" log="$2" started=$SECONDS result=0
  shift 2
  echo "::group::mux $target: $name"
  if "$@" > "$log" 2>&1; then result=0; else result=$?; fi
  echo "mux $target $name finished in $((SECONDS - started))s (exit $result)"
  echo '::endgroup::'
  return "$result"
}

cd "$cache/$target"
# Library-only build: no ffmpeg command-line front end or filter/resample libs.
run_logged_stage configure configure.log "$cache/source/configure" \
  --disable-everything --disable-autodetect --disable-network \
  --disable-programs --disable-doc --disable-debug --disable-x86asm \
  --disable-avdevice --disable-avfilter --disable-swresample --disable-swscale \
  --enable-static --disable-shared --enable-pic --enable-small \
  --enable-demuxer=mov,matroska --enable-muxer=mp4,matroska --enable-protocol=file \
  --enable-parser=aac,h264,hevc,av1 \
  --enable-bsf=aac_adtstoasc,extract_extradata \
  --extra-cflags='-Os -fvisibility=hidden -ffunction-sections -fdata-sections' \
  "${configure_flags[@]}"
run_logged_stage compile build.log "$make_tool" -j"${BILI_MUX_JOBS:-4}"

gc_flag=-Wl,--gc-sections
shared_flag=-shared
if [[ "$target" == macos-* || "$target" == ios-* ]]; then
  gc_flag=-Wl,-dead_strip; shared_flag=-dynamiclib
fi
run_logged_stage link link.log "$cxx" -std=c++17 -O2 -fvisibility=hidden -ffunction-sections -fdata-sections \
  -fPIC "$shared_flag" "${cxx_flags[@]}" "$package_dir/native/bili_mux.cpp" \
  -I"$cache/source" -I. \
  libavformat/libavformat.a libavcodec/libavcodec.a libavutil/libavutil.a \
  -o "$output_name" "$gc_flag" "${link_flags[@]}" \
  $(sed -n 's/^EXTRALIBS-avformat=//p;s/^EXTRALIBS-avcodec=//p;s/^EXTRALIBS-avutil=//p' ffbuild/config.mak)

framework_info="$package_dir/native/Info.plist"
if [[ "$target" == ios-* ]]; then framework_info="$package_dir/native/Info.ios.plist"; fi
if [[ "$target" == macos-* || "$target" == ios-* ]]; then
  "$strip_tool" -x "$output_name"
  framework="$package_dir/native/prebuilt/$target/BiliMux.framework"
  mkdir -p "$framework"
  cp "$output_name" "$framework/BiliMux"
  cp "$framework_info" "$framework/Info.plist"
  if [[ "$target" == ios-simulator-arm64 ]]; then
    /usr/libexec/PlistBuddy -c 'Set CFBundleSupportedPlatforms:0 iPhoneSimulator' "$framework/Info.plist"
  fi
else
  "$strip_tool" --strip-unneeded "$output_name"
  cp "$output_name" "$package_dir/native/prebuilt/$target/$output_name"
fi
cp configure.log "$package_dir/native/prebuilt/$target/configure.log"
cp "$cache/source/COPYING.LGPLv2.1" "$package_dir/native/prebuilt/$target/COPYING.LGPLv2.1"
echo "$version $archive_sha" > "$package_dir/native/prebuilt/$target/source.txt"
if [[ "$target" == windows-* ]]; then
  cp "$package_dir/native/prebuilt/$target/COPYING.LGPLv2.1" "$package_dir/native/prebuilt/$target/bili_mux.LGPL.txt"
  cp "$package_dir/native/prebuilt/$target/source.txt" "$package_dir/native/prebuilt/$target/bili_mux.source.txt"
  cp "$package_dir/native/prebuilt/$target/configure.log" "$package_dir/native/prebuilt/$target/bili_mux.configuration.txt"
fi
if [[ "$target" == macos-* || "$target" == ios-* ]]; then
  bash "$package_dir/tool/package-apple-framework.sh" "$target"
fi
echo "Built $target: $output_name"
