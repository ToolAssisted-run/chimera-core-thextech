/* xtech-driver.cpp - TheXTech, the C++ port of Super Mario Bros. X, as a
 * machine that is stepped.
 *
 * The engine's main (src/main.cpp, built as thextech_main) reads its
 * command line, starts SDL, and runs GameMain, which is one blocking
 * function: the menu, the levels, the world map and the credits are loops of
 * its own. The core runs it on a coroutine and takes control back each time
 * the engine presents a picture (seams.c: SDL_RenderPresent) or waits
 * (SDL_Delay):
 *
 *   - A step is one frame the engine presents: one pass of the engine's own
 *     loop, which the engine runs without waiting (the unlimited frame rate
 *     setting) so that every pass is a step. The machine's clock is the
 *     number of steps, at the engine's own 64.1025 a second, which seams.c
 *     answers SDL's counters from.
 *   - The controls are the engine's own input method (xtech-input.cpp):
 *     each player's buttons are set before the step, where a keyboard's
 *     state or a gamepad's would have been read.
 *   - The picture is what the engine's SDL renderer draws into its window
 *     (as large as the engine's screen, 800x600 by default), with SDL's
 *     software renderer, read back after the step.
 *   - The sound is the engine's own mixer (SDL Mixer X), whose callback the
 *     core calls once a step for that step's 687 or 688 frames of 44100 Hz
 *     sound, in place of the sound device's thread.
 *
 * The engine is upstream's, built from source with the patches in patches/.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <SDL2/SDL.h>
#include <emulibc.h>

#include "coro.h"
#include "xtech-driver.h"

/* A text a person reads is a key of languages/en.json, each of its
 * arguments after a TEXT_ARG (chimera docs/translations.md). TEXT_ARG is a
 * string of its own so the byte after it is never read as more of its hex. */
#define TEXT_ARG "\x1f"

/* the engine's main, renamed by the build (-Dmain=thextech_main for main.cpp) */
int thextech_main(int argc, char **argv);

/* seams.c keeps the renderer the engine made */
extern "C" SDL_Renderer *xtech_sdl_renderer(void);

namespace {

#define COROUTINE_STACK (16u << 20)

struct Driver
{
	struct xtech_settings settings;
	int init_done;

	uint8_t held[XT_BTN_COUNT];
	int read;               /* the step read the controls */

	coro *co;
	int finished;           /* the engine's main returned */
	int exit_code;
	int in_co;              /* running on the coroutine */

	uint64_t frames;
	uint32_t audio_acc;
	int audio_frames;
	int16_t audio[XT_AUDIO_MAX_SAMPLES * 2];
	SDL_AudioCallback audio_cb;
	void *audio_user;
	int audio_float;
	int audio_chunk;          /* frames the mixer is called for at a time: its buffer size */
	float audio_mix[XT_AUDIO_CHUNK_MAX * 2];
	int16_t audio_ring[(XT_AUDIO_CHUNK_MAX + XT_AUDIO_MAX_SAMPLES) * 2];
	int audio_ring_frames;

	int video_w, video_h;

	char *argv[32];
	char argbuf[1024];
};

Driver g;

/* The picture handed out is in no savestate: a Turbo seek runs steps without
 * reading it back, and a state stored on the way must be the same bytes as one
 * stored after the same steps read. Every step read copies the whole window
 * again and nothing reads it back, so it is only output. Its size stays in the
 * state and is worked out on every step. */
ECL_INVISIBLE uint32_t g_video[XT_VIDEO_MAX_WIDTH * XT_VIDEO_MAX_HEIGHT];

void co_main(void)
{
	int argc = 0;
	while (g.argv[argc]) argc++;
	g.exit_code = thextech_main(argc, g.argv);
	g.finished = 1;
}

/* the engine's command line, from the project's settings: the pack and the
 * user folder are the machine's own disk (xtech-files.c); the software
 * renderer; no waiting between frames; no frame skipping (it depends on how
 * long a frame took); no sound; and the engine's own testing options */
void build_argv(void)
{
	int n = 0;
	size_t used = 0;
	auto add = [&](const char *s) {
		size_t l = strlen(s) + 1;
		if (n < 30 && used + l <= sizeof g.argbuf)
		{
			memcpy(g.argbuf + used, s, l);
			g.argv[n++] = g.argbuf + used;
			used += l;
		}
	};
	add("thextech");
	add("-c");
	add(xtech_pack_arg());
	add("-u");
	add("/xt/user");
	add("-r");
	add("sw");
	add("-x");
	add("--no-frameskip");
	add("-p");
	if (g.settings.verbose) add("--verbose");
	if (g.settings.language[0])
	{
		add("--lang");
		add(g.settings.language);
	}
	if (g.settings.compat == 2)
	{
		add("--compat-level");
		add("classic");
	}
	else if (g.settings.compat == 3)
	{
		add("--compat-level");
		add("vanilla");
	}
	if (g.settings.start[0])
	{
		char num[8];
		add("-n");
		snprintf(num, sizeof num, "%d", g.settings.players == 2 ? 2 : 1);
		add(num);
		if (g.settings.battle) add("-b");
		static char level[300];
		const char *s = g.settings.start;
		if (s[0] == '/') snprintf(level, sizeof level, "%s", s);
		else if (!strncmp(s, "worlds/", 7) || !strncmp(s, "battle/", 7)) snprintf(level, sizeof level, "/xt/user/%s", s);
		else snprintf(level, sizeof level, "/xt/user/worlds/%s", s);
		add(level);
	}
	g.argv[n] = NULL;
}

/* the picture, as the engine's SDL renderer drew it into its window. What
 * the step drew goes into the window whether the picture is read or not, so
 * that SDL's renderer, its queue of drawing commands and the memory they use
 * are the same in Turbo as in play. The picture is read from the window's
 * surface directly: SDL_RenderReadPixels takes and gives back memory, which a
 * step not read would not, and the states would differ. */
void read_screen(int render)
{
	SDL_Renderer *r = xtech_sdl_renderer();
	int w = 0, h = 0;
	if (!r) return;
	SDL_RenderFlush(r);
	if (SDL_GetRendererOutputSize(r, &w, &h) != 0) return;
	if (w <= 0 || h <= 0 || w > XT_VIDEO_MAX_WIDTH || h > XT_VIDEO_MAX_HEIGHT) return;
	g.video_w = w;
	g.video_h = h;
	if (!render) return;
	SDL_Window *win = SDL_RenderGetWindow(r);
	SDL_Surface *s = win ? SDL_GetWindowSurface(win) : NULL;
	if (!s || !s->pixels || s->format->BytesPerPixel != 4) return;
	if (s->w < w) w = s->w;
	if (s->h < h) h = s->h;
	const SDL_PixelFormat *f = s->format;
	for (int y = 0; y < h; y++)
	{
		const uint8_t *row = (const uint8_t *)s->pixels + (size_t)y * s->pitch;
		uint32_t *out = g_video + (size_t)y * g.video_w;
		for (int x = 0; x < w; x++)
		{
			uint32_t px;
			memcpy(&px, row + (size_t)x * 4, 4);
			out[x] = 0xFF000000u | ((px & f->Rmask) >> f->Rshift) << 16 | ((px & f->Gmask) >> f->Gshift) << 8 | (px & f->Bmask) >> f->Bshift;
		}
	}
}

} // namespace

/* ------------------------------------------------------------ seams.c */

extern "C" uint64_t xtechdrv_clock_us(void)
{
	/* microseconds: a step is 10000 / 641025 of a second */
	return g.frames * 10000000000ull / (uint64_t)(XT_STEP_NUM);
}
/* the engine's microsecond counter (lib/sdl_proxy), in place of the one that
 * reads the host's clock */
uint64_t SDL_GetMicroTicks() { return xtechdrv_clock_us(); }

/* the mixer's callback (seams.c) */
extern "C" void xtechdrv_audio_open(SDL_AudioCallback cb, void *user, int freq, int channels, int is_float, int samples)
{
	(void)freq;
	(void)channels;
	g.audio_chunk = samples > 0 && samples <= XT_AUDIO_CHUNK_MAX ? samples : 512;
	g.audio_float = is_float;
	g.audio_cb = cb;
	g.audio_user = user;
}

extern "C" long xtechdrv_random_seed(void) { return g.settings.random_seed; }

/* a step is over: hand control back to the host */
extern "C" void xtechdrv_end_of_step(void)
{
	if (g.in_co) coro_yield(g.co);
}

extern "C" void xtechdrv_wait(void) { xtechdrv_end_of_step(); }

extern "C" void xtechdrv_controls_read(void) { g.read = 1; }

extern "C" int xtechdrv_pad_button(int player, int button)
{
	if (player < 0 || player >= XT_PLAYERS || button < 0 || button >= XT_BTN_PER_PLAYER) return 0;
	return g.held[player * XT_BTN_PER_PLAYER + button];
}

/* ------------------------------------------------------------ the exports */

extern "C" {

void gamestate_from_game(void);
void gamestate_to_game(void);

int xtechdrv_init(char *err, int errsize)
{
	for (int i = 0; i < XT_VIDEO_MAX_WIDTH * XT_VIDEO_MAX_HEIGHT; i++) g_video[i] = 0xFF000000u;
	xtech_settings_read(&g.settings);
	g.video_w = 800;
	g.video_h = 600;
	if (!xtech_files_load(&g.settings, err, errsize)) return 0;
	build_argv();

	g.co = coro_create(co_main, COROUTINE_STACK);
	if (!g.co)
	{
		snprintf(err, (size_t)errsize, "error.out_of_memory");
		return 0;
	}
	/* run the engine's start-up, to the first picture it presents */
	g.in_co = 1;
	coro_resume(g.co);
	g.in_co = 0;
	if (g.finished)
	{
		snprintf(err, (size_t)errsize, "error.engine_did_not_start_the" TEXT_ARG "%d", g.exit_code);
		return 0;
	}
	read_screen(1);
	g.init_done = 1;
	gamestate_from_game();
	return 1;
}

void xtechdrv_set_button(int index, int down)
{
	if (index >= 0 && index < XT_BTN_COUNT) g.held[index] = down ? 1 : 0;
}

void xtechdrv_frame(int render)
{
	g.audio_frames = 0;
	g.read = 0;
	if (!g.finished)
	{
		gamestate_to_game();
		g.in_co = 1;
		coro_resume(g.co);
		g.in_co = 0;
	}
	g.frames++;
	/* the step's share of 44100 Hz sound: 687 or 688 frames, the rest kept */
	g.audio_acc += (uint32_t)XT_AUDIO_RATE * XT_STEP_DEN;
	int n = (int)(g.audio_acc / XT_STEP_NUM);
	g.audio_acc %= XT_STEP_NUM;
	memset(g.audio, 0, sizeof g.audio);
	/* The mixer is called for whole buffers (what it asked its device for,
	 * 512 frames by default), as a sound device would call it; a step takes
	 * its share from what has been mixed and not yet taken. */
	if (g.audio_cb && n > 0 && n <= XT_AUDIO_MAX_SAMPLES)
	{
		while (g.audio_ring_frames < n)
		{
			int16_t *at = g.audio_ring + g.audio_ring_frames * 2;
			if (!g.audio_float)
				g.audio_cb(g.audio_user, (Uint8 *)at, g.audio_chunk * 4);
			else
			{
				/* the engine mixes in floats: made 16-bit here */
				g.audio_cb(g.audio_user, (Uint8 *)g.audio_mix, g.audio_chunk * 8);
				for (int i = 0; i < g.audio_chunk * 2; i++)
				{
					float v = g.audio_mix[i] * 32767.0f;
					if (v > 32767.0f) v = 32767.0f;
					if (v < -32768.0f) v = -32768.0f;
					at[i] = (int16_t)v;
				}
			}
			g.audio_ring_frames += g.audio_chunk;
		}
		memcpy(g.audio, g.audio_ring, (size_t)n * 4);
		g.audio_ring_frames -= n;
		memmove(g.audio_ring, g.audio_ring + n * 2, (size_t)g.audio_ring_frames * 4);
	}
	g.audio_frames = n;
	read_screen(render);
	gamestate_from_game();
}

const uint32_t *xtechdrv_video(int *w, int *h)
{
	*w = g.video_w;
	*h = g.video_h;
	return g_video;
}

const int16_t *xtechdrv_audio(int *samples)
{
	*samples = g.audio_frames;
	return g.audio;
}

/* whether the step just run read the controls: the engine reads them once a
 * frame it runs the game (not in a frame it loads in); a finished engine
 * reads nothing */
int xtechdrv_input_was_read(void) { return g.finished ? 0 : g.read; }

uint64_t xtechdrv_frames(void) { return g.frames; }

} // extern "C"
