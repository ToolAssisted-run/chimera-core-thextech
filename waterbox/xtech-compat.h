/* xtech-compat.h - included first in every C++ file of the engine's tree
 * (sources.mk): what upstream's CMake build gives it that this one does not. */
#ifndef UNUSED
#define UNUSED(x) (void)x
#endif

#ifdef __cplusplus
struct SDL_RWops;
/* the sound library the engine would use is not in the machine (sound is
 * silent for now): the one call its start-up makes that the stub library
 * (lib/sdl_proxy/null/mixer_null.cpp) does not have, answered in
 * xtech-mixer.cpp */
extern "C++" void Mix_SetRWFromFile(SDL_RWops *(*open_file)(const char *, const char *));
#endif
