set -eu
apk=build/app/outputs/flutter-apk/app-debug.apk
adb install -r "$apk"
pkg=dev.bilisail.bilisail.test
adb shell "run-as $pkg mkdir -p code_cache"
adb shell "run-as $pkg sh -c 'cat > code_cache/audio-route.m4a'" < test/fixtures/media/audio.m4a
adb shell run-as "$pkg" ls -l code_cache/audio-route.m4a
adb logcat -c
adb shell am start -W -n "$pkg/dev.bilisail.bilisail.MainActivity"
for i in $(seq 1 95); do
    adb logcat -d -s flutter:I AndroidRuntime:E > build/audio-route.log
    if grep -q ANDROID_AUDIO_ROUTE_PASSED build/audio-route.log; then cat build/audio-route.log; exit 0; fi
    if grep -Eq 'ANDROID_AUDIO_ROUTE_FAILED|FATAL EXCEPTION' build/audio-route.log; then break; fi
    sleep 2
done
cat build/audio-route.log
exit 1
