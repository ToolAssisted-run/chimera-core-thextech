/* xtech-mixer.cpp - the sound library calls the engine makes that its stub
 * library (lib/sdl_proxy/null/mixer_null.cpp) does not answer. */
#include "xtech-compat.h"

void Mix_SetRWFromFile(SDL_RWops *(*open_file)(const char *, const char *))
{
	(void)open_file;
}
