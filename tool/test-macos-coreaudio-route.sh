#!/usr/bin/env bash
set -euo pipefail

frameworks=$1
headers=$2
out="$PWD/build/coreaudio-route"
mkdir -p "$out"
clang -Wall -Werror -dynamiclib tool/native_tests/macos_coreaudio_fixture.c \
  -framework AudioToolbox -install_name @rpath/route-fixture.dylib -o "$out/route-fixture.dylib"
clang -Wall -Werror -I "$headers" tool/native_tests/macos_coreaudio_route.c \
  "$out/route-fixture.dylib" -F "$frameworks" -framework Mpv -framework CoreAudio \
  -Wl,-rpath,"$frameworks" -Wl,-rpath,@executable_path -o "$out/probe"
ffmpeg -v error -y -f lavfi -i 'sine=frequency=440:sample_rate=48000:duration=45' \
  -ac 2 -c:a aac "$out/stereo48.m4a"
current=$(SwitchAudioSource -t output -c -f json | jq -er '.id')
other=$(SwitchAudioSource -t output -a -f json | jq -esr --arg id "$current" \
  'map(select(.id != $id)) | first.id')
DYLD_INSERT_LIBRARIES="$out/route-fixture.dylib" "$out/probe" "$out/stereo48.m4a" "$other"
