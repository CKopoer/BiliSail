// SPDX-License-Identifier: LGPL-2.1-or-later
#pragma once

#include <stdbool.h>

struct ao;

// Each output owns one flag, including muted or paused outputs.
bool mp_ios_session_acquire(bool *held, struct ao *ao);
void mp_ios_session_release(bool *held);

// Implemented by the AudioUnit backend. Called under the session lock.
bool mp_ios_session_activate(struct ao *ao);
void mp_ios_session_deactivate(void);
