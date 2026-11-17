/* xtech-driver.h - TheXTech (the C++ port of Super Mario Bros. X) as a machine
 * that is stepped.
 *
 * The same driver is compiled for the miniBox guest and for the native
 * reference (run-native); wbx-entry.c puts the guest ABI on top of it.
 *
 * Wire format (waterbox.config "input.buttons", same order): two players'
 * pads, each the game's ten controls - the four directions, Jump, Run,
 * Alt Jump, Alt Run, Drop (Select) and Start. The engine reads them as
 * Controls_t, one bool each (xtech-input.cpp).
 */
#ifndef XTECH_DRIVER_H
#define XTECH_DRIVER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum XtechButton
{
	XT_BTN_UP,
	XT_BTN_DOWN,
	XT_BTN_LEFT,
	XT_BTN_RIGHT,
	XT_BTN_JUMP,
	XT_BTN_ALTJUMP,
	XT_BTN_RUN,
	XT_BTN_ALTRUN,
	XT_BTN_DROP,
	XT_BTN_START,
	XT_BTN_PER_PLAYER
};
#define XT_PLAYERS 2
#define XT_BTN_COUNT (XT_BTN_PER_PLAYER * XT_PLAYERS)

/* the picture: the engine's window, as large as the Screen setting says
 * (800x600 by default); the capacity is the largest the setting allows */
#define XT_VIDEO_MAX_WIDTH 1920
#define XT_VIDEO_MAX_HEIGHT 1080

/* The engine's logic runs 64.1025 steps a second (a step is 15.6 ms: the
 * engine's frame_timer.cpp). Sound is 44100 Hz stereo, 16 bits; a step is
 * 687.96 frames of it, so a step carries 687 or 688 (the remainder is kept
 * in the machine). */
#define XT_STEP_NUM 641025
#define XT_STEP_DEN 10000
#define XT_AUDIO_RATE 44100
#define XT_AUDIO_MAX_SAMPLES 700
/* the most frames the mixer may ask its device for at a time */
#define XT_AUDIO_CHUNK_MAX 4096

/* the project's settings, read by xtech-files.c */
struct xtech_settings
{
	char language[16];   /* the engine's language code ("en"), or "" for English */
	int compat;          /* the engine's speed-run mode: 0 modern, 2 classic, 3 vanilla (1 modern too) */
	long random_seed;    /* what time() answers: the game's random seed */
	char start[256];     /* a level or episode to start in, from the episodes' root, "" for the menu */
	int players;         /* 1 or 2, for a level started with "start" */
	int battle;          /* the level is played as a battle */
	int verbose;         /* the engine's log goes to standard error (for finding out what it does) */
};
void xtech_settings_read(struct xtech_settings *s);

/* 0 on failure, with the reason in err */
int xtechdrv_init(char *err, int errsize);
void xtechdrv_set_button(int index, int down);
/* runs the engine through its next step */
void xtechdrv_frame(int render);
const uint32_t *xtechdrv_video(int *w, int *h);
const int16_t *xtechdrv_audio(int *samples);   /* stereo frames, left then right */
int xtechdrv_input_was_read(void);
uint64_t xtechdrv_frames(void);

/* the seams (seams.c) ask these */
uint64_t xtechdrv_clock_us(void);
long xtechdrv_random_seed(void);
/* called by the engine's patched present: one step of the machine is over */
void xtechdrv_end_of_step(void);
/* called by the engine's patched control update: the step read the controls */
void xtechdrv_controls_read(void);
/* the pad state the engine's input method reads (xtech-input.cpp) */
int xtechdrv_pad_button(int player, int button);

/* game-state: the property block, the raw domains, the table */
int xtechdrv_domain_count(void);
const char *xtechdrv_domain_name(int i);
uint8_t *xtechdrv_domain_ptr(int i);
int64_t xtechdrv_domain_size(int i);
int xtechdrv_domain_writable(int i);
const char *xtechdrv_game_properties(void);

/* xtech-files.c: the project's files, as the game sees its disk */
/* 0 on failure, with the reason in err */
int xtech_files_load(const struct xtech_settings *s, char *err, int errsize);
/* the engine's -c argument: the pack's folder (a zip's) or its ISO archive */
const char *xtech_pack_arg(void);
/* the files the game wrote, those that hold anything (Export Save Data) */
int xtech_saves_count(void);
const char *xtech_saves_name(int index);
int64_t xtech_saves_size(int index);
const uint8_t *xtech_saves_data(int index);

#ifdef __cplusplus
}
#endif

#endif
