/* seams.c - what the engine reaches through SDL and the C library, answered
 * by the core.
 *
 * Linked with -Wl,--wrap=<name> for each __wrap_ below, in both builds
 * (sources.mk). SDL is the real SDL 2, built from source in its minimal
 * configuration (the dummy video driver, no threads, no timers, no CPU
 * feature dispatch); the engine uses it as it is, but for:
 *
 *   - time: the engine paces itself with SDL's tick counter, the machine's
 *     clock, which only a step moves (xtech-driver.cpp). time() is asked for
 *     the random seed: it answers the project's randomSeed setting, and
 *     localtime() reads it as UTC, in both builds, whatever the host's time
 *     zone. Waiting (SDL_Delay) is a step of the machine.
 *   - threads: none. The engine's own threads are left out at compile time
 *     (PGE_NO_THREADING); what SDL itself would start runs where it was asked.
 *   - SDL_Init: everything a build without threads cannot give is left out;
 *     what is left is the video driver (dummy) and events.
 *   - the sound device: never opened. The core mixes the sound itself
 *     (xtech-driver.cpp).
 *   - the renderer: SDL's software one, whatever the engine asks for; and
 *     presenting: the driver reads the engine's own screen, so SDL drawing it
 *     into a window nobody sees is skipped.
 */
#include <stdint.h>
#include <string.h>
#include <time.h>

#include <SDL2/SDL.h>

#include "xtech-driver.h"

/* ----------------------------------------------------------------- time */

Uint64 __wrap_SDL_GetPerformanceCounter(void) { return xtechdrv_clock_us(); }
Uint64 __wrap_SDL_GetPerformanceFrequency(void) { return 1000000; }
Uint32 __wrap_SDL_GetTicks(void) { return (Uint32)(xtechdrv_clock_us() / 1000); }
Uint64 __wrap_SDL_GetTicks64(void) { return xtechdrv_clock_us() / 1000; }

/* a wait is time that passes: one step of the machine, the step the driver
 * ends where the wait was asked (xtech-driver.cpp) */
void xtechdrv_wait(void);
void __wrap_SDL_Delay(Uint32 ms)
{
	(void)ms;
	xtechdrv_wait();
}

time_t __wrap_time(time_t *t)
{
	const time_t v = (time_t)xtechdrv_random_seed();
	if (t) *t = v;
	return v;
}

struct tm *__wrap_localtime(const time_t *t) { return gmtime(t); }

/* ------------------------------------------------------------------- init */

int __real_SDL_Init(Uint32 flags);
int __real_SDL_InitSubSystem(Uint32 flags);
static const Uint32 k_unavailable = SDL_INIT_TIMER | SDL_INIT_AUDIO | SDL_INIT_JOYSTICK |
	SDL_INIT_HAPTIC | SDL_INIT_GAMECONTROLLER | SDL_INIT_SENSOR;

int __wrap_SDL_Init(Uint32 flags)
{
	/* the dummy video driver, over whatever the environment says, so a host's
	 * SDL_VIDEODRIVER never reaches the native reference either */
	SDL_SetHintWithPriority(SDL_HINT_VIDEODRIVER, "dummy", SDL_HINT_OVERRIDE);
	return __real_SDL_Init(flags & ~k_unavailable);
}

int __wrap_SDL_InitSubSystem(Uint32 flags)
{
	if (flags & k_unavailable) return SDL_SetError("not in this machine");
	return __real_SDL_InitSubSystem(flags);
}

/* ------------------------------------------------------------------ audio */

/* the sound device is never opened: the engine's sound is the core's own
 * (xtech-driver.cpp) */
SDL_AudioDeviceID __wrap_SDL_OpenAudioDevice(const char *device, int iscapture, const SDL_AudioSpec *desired,
                                             SDL_AudioSpec *obtained, int allowed_changes)
{
	(void)device; (void)iscapture; (void)desired; (void)obtained; (void)allowed_changes;
	SDL_SetError("the core's sound device is the core's own");
	return 0;
}

int __wrap_SDL_OpenAudio(SDL_AudioSpec *desired, SDL_AudioSpec *obtained)
{
	(void)desired; (void)obtained;
	return -1;
}

void __wrap_SDL_PauseAudioDevice(SDL_AudioDeviceID dev, int pause_on) { (void)dev; (void)pause_on; }
void __wrap_SDL_PauseAudio(int pause_on) { (void)pause_on; }
void __wrap_SDL_CloseAudioDevice(SDL_AudioDeviceID dev) { (void)dev; }
void __wrap_SDL_CloseAudio(void) {}
void __wrap_SDL_LockAudio(void) {}
void __wrap_SDL_UnlockAudio(void) {}
void __wrap_SDL_LockAudioDevice(SDL_AudioDeviceID dev) { (void)dev; }
void __wrap_SDL_UnlockAudioDevice(SDL_AudioDeviceID dev) { (void)dev; }

/* --------------------------------------------------------------- threads */

SDL_Thread *__wrap_SDL_CreateThread(SDL_ThreadFunction fn, const char *name, void *data)
{
	(void)name;
	if (fn) fn(data);
	return NULL;
}

/* ------------------------------------------------------------ the screen */

/* the engine asks for an accelerated renderer, and the dummy video driver's
 * only one is SDL's software renderer: it is given that */
SDL_Renderer *__real_SDL_CreateRenderer(SDL_Window *window, int index, Uint32 flags);
static SDL_Renderer *g_renderer;
SDL_Renderer *__wrap_SDL_CreateRenderer(SDL_Window *window, int index, Uint32 flags)
{
	(void)flags;
	g_renderer = __real_SDL_CreateRenderer(window, index, SDL_RENDERER_SOFTWARE | SDL_RENDERER_TARGETTEXTURE);
	return g_renderer;
}
/* the renderer the engine made, which the driver reads the picture from */
SDL_Renderer *xtech_sdl_renderer(void) { return g_renderer; }

/* the engine presents a picture at the end of every frame it draws: the
 * step is over here (xtech-driver.cpp), with the picture in the window */
void xtechdrv_end_of_step(void);
void __wrap_SDL_RenderPresent(SDL_Renderer *renderer)
{
	(void)renderer;
	xtechdrv_end_of_step();
}
