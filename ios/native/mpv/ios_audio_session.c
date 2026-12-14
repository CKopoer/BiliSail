// SPDX-License-Identifier: LGPL-2.1-or-later
#include "ios_audio_session.h"
#include <pthread.h>

// All mpv cores share the same AVAudioSession, including the JOC renderer.
// Serialize the calls themselves: a delayed last release must never deactivate
// a session that another core has just acquired. Never lock in a render callback.
static pthread_mutex_t session_lock = PTHREAD_MUTEX_INITIALIZER;
static unsigned outputs;

bool mp_ios_session_acquire(bool *held, struct ao *ao)
{
    pthread_mutex_lock(&session_lock);
    if (!*held && (outputs || mp_ios_session_activate(ao))) {
        ++outputs;
        *held = true;
    }
    bool acquired = *held;
    pthread_mutex_unlock(&session_lock);
    return acquired;
}

void mp_ios_session_release(bool *held)
{
    pthread_mutex_lock(&session_lock);
    if (*held) {
        *held = false;
        if (--outputs == 0)
            mp_ios_session_deactivate();
    }
    pthread_mutex_unlock(&session_lock);
}
