// Exercise the framework embedded in the macOS Release app on two HAL outputs.
#include <CoreAudio/CoreAudio.h>
#include <mpv/client.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

void reject_audio_init(bool enabled);
unsigned rejected_audio_inits(void);
AudioDeviceID opened_device(void);

static const AudioObjectPropertyAddress default_output = {
    kAudioHardwarePropertyDefaultOutputDevice,
    kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
};

static AudioDeviceID current_output(void)
{
    AudioDeviceID id = kAudioObjectUnknown;
    UInt32 size = sizeof(id);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &default_output,
                                   0, NULL, &size, &id) != noErr)
        return kAudioObjectUnknown;
    return id;
}

static bool select_output(AudioDeviceID id)
{
    if (AudioObjectSetPropertyData(kAudioObjectSystemObject, &default_output,
                                   0, NULL, sizeof(id), &id) != noErr)
        return false;
    for (int i = 0; i < 100; i++) {
        if (current_output() == id)
            return true;
        usleep(50000);
    }
    return false;
}

static double position(mpv_handle *p)
{
    double seconds;
    return mpv_get_property(p, "time-pos", MPV_FORMAT_DOUBLE, &seconds) >= 0 ? seconds : -1;
}

static bool wait_for_audio(mpv_handle *p, AudioDeviceID device, double start)
{
    for (int i = 0; i < 160; i++) {
        char *ao = mpv_get_property_string(p, "current-ao");
        bool active = ao && strcmp(ao, "coreaudio") == 0;
        mpv_free(ao);
        if (active && opened_device() == device && position(p) >= start + 0.5) {
            printf("CoreAudio playing on device %u at %.3f seconds\n", device, position(p));
            return true;
        }
        usleep(50000);
    }
    fprintf(stderr, "Expected device %u, opened %u, position %.3f (start %.3f)\n",
            device, opened_device(), position(p), start);
    return false;
}

static bool wait_for_rejection(mpv_handle *p)
{
    time_t deadline = time(NULL) + 10;
    while (time(NULL) < deadline) {
        mpv_event *event = mpv_wait_event(p, 0.1);
        if (event->event_id == MPV_EVENT_END_FILE) {
            mpv_event_end_file *end = event->data;
            printf("CoreAudio init rejected %u time(s), end-file error %d\n",
                   rejected_audio_inits(), end->error);
            return rejected_audio_inits() > 0 && end->error == MPV_ERROR_AO_INIT_FAILED;
        }
    }
    return false;
}

int main(int argc, char **argv)
{
    if (argc != 3) return 2;
    AudioDeviceID first = current_output(), second = (AudioDeviceID)strtoul(argv[2], NULL, 10);
    if (!first || !second || first == second) return 2;
    mpv_handle *p = mpv_create();
    if (!p) return 2;
    const char *load[] = {"loadfile", argv[1], NULL};
    bool ok = false;
    if (mpv_set_option_string(p, "ao", "coreaudio") < 0 ||
        mpv_set_option_string(p, "audio-format", "float") < 0 ||
        mpv_initialize(p) < 0) goto done;
    // media_kit also observes this property on its dedicated device-list AO.
    if (mpv_observe_property(p, 1, "audio-device-list", MPV_FORMAT_NODE) < 0) goto done;

    reject_audio_init(true);
    if (mpv_command(p, load) < 0 || !wait_for_rejection(p)) goto done;
    reject_audio_init(false);
    if (!select_output(second) || mpv_command(p, load) < 0 ||
        !wait_for_audio(p, second, 0)) goto done;

    double before = position(p);
    if (!select_output(first) || !wait_for_audio(p, first, before)) goto done;
    if (mpv_set_property_string(p, "pause", "yes") < 0) goto done;
    before = position(p);
    if (!select_output(second)) goto done;
    usleep(300000);
    int paused = 0;
    if (mpv_get_property(p, "pause", MPV_FORMAT_FLAG, &paused) < 0 || !paused ||
        mpv_set_property_string(p, "pause", "no") < 0 ||
        !wait_for_audio(p, second, before)) goto done;
    ok = true;
done:
    mpv_terminate_destroy(p);
    if (!select_output(first)) ok = false;
    return ok ? 0 : 1;
}
