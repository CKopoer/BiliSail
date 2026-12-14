#include "ios_audio_session.h"

#include <assert.h>
#include <pthread.h>
#include <stdatomic.h>

// Stand in for the two AVAudioSession calls, using the real ownership code.
struct ao {
    bool fail;
    bool held;
};

static atomic_bool active;
static int starts, stops;

bool mp_ios_session_activate(struct ao *ao)
{
    if (ao->fail)
        return false;
    assert(!atomic_exchange(&active, true));
    ++starts;
    return true;
}

void mp_ios_session_deactivate(void)
{
    assert(atomic_exchange(&active, false));
    ++stops;
}

static void acquire(struct ao *ao)
{
    assert(mp_ios_session_acquire(&ao->held, ao));
    assert(ao->held && atomic_load(&active));
}

static void *churn(void *unused)
{
    (void)unused;
    struct ao output = {0};
    for (int i = 0; i < 5000; ++i) {
        acquire(&output);
        mp_ios_session_release(&output.held);
    }
    return NULL;
}

static void concurrent_outputs(void)
{
    pthread_t threads[6];
    for (int i = 0; i < 6; ++i)
        assert(pthread_create(&threads[i], NULL, churn, NULL) == 0);
    for (int i = 0; i < 6; ++i)
        assert(pthread_join(threads[i], NULL) == 0);
}

int main(void)
{
    struct ao a = {.fail = true}, b = {0}, c = {0}, standby = {0};
    assert(!mp_ios_session_acquire(&a.held, &a));
    mp_ios_session_release(&a.held);
    assert(!a.held && !starts && !stops);

    // A and B are paused, C is playing. Evicting A must leave C running.
    a.fail = false;
    acquire(&a);
    acquire(&a);
    acquire(&b);
    acquire(&c);
    mp_ios_session_release(&a.held);
    mp_ios_session_release(&a.held);
    acquire(&standby);
    mp_ios_session_release(&standby.held);  // Failed after acquiring the session.
    mp_ios_session_release(&b.held);
    concurrent_outputs();
    assert(starts == 1 && stops == 0 && atomic_load(&active));
    mp_ios_session_release(&c.held);
    assert(stops == 1 && !atomic_load(&active));

    // With no permanent owner, race last release against the next first owner.
    concurrent_outputs();
    assert(starts > 1 && starts == stops && !atomic_load(&active));
    return 0;
}
