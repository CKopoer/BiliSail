// Test-only HAL boundary for the macOS playback CI executable.
#include <AudioToolbox/AudioToolbox.h>
#include <stdatomic.h>
#include <stdbool.h>

static atomic_bool reject_callback;
static atomic_uint rejections;
static atomic_uint accepted_device;

void reject_audio_init(bool enabled) { atomic_store(&reject_callback, enabled); }
unsigned rejected_audio_inits(void) { return atomic_load(&rejections); }
AudioDeviceID opened_device(void) { return atomic_load(&accepted_device); }

static OSStatus set_property(AudioUnit unit, AudioUnitPropertyID property,
                             AudioUnitScope scope, AudioUnitElement element,
                             const void *value, UInt32 size)
{
    if (property == kAudioUnitProperty_SetRenderCallback &&
        atomic_load(&reject_callback)) {
        atomic_fetch_add(&rejections, 1);
        return kAudio_ParamError;
    }
    OSStatus status = AudioUnitSetProperty(unit, property, scope, element, value, size);
    if (status == noErr && property == kAudioOutputUnitProperty_CurrentDevice &&
        size == sizeof(AudioDeviceID))
        atomic_store(&accepted_device, *(const AudioDeviceID *)value);
    return status;
}

__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *replacement, *system; } interpose[] = {
    {(const void *)set_property, (const void *)AudioUnitSetProperty}
};
