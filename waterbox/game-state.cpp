/* game-state.cpp - the game's own variables as a memory domain, "Game State"
 * (chimera docs/game-cores.md): a packed block the core fills from the game
 * after every step and copies back into it before the next, with the table
 * that names each field. A poke is a write into the block, applied when the
 * next step begins; a freeze is the same write made before every step.
 *
 * Positions and speeds are the engine's own numbers as they are held: whole
 * 64-bit integers with 32 bits of fraction (the engine's fixed-point
 * num_t), so 65536 * 65536 is one pixel. A value is written back only when
 * it was changed in the block, so the engine's numbers are never converted
 * and put back.
 */
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "globals.h"
#include "player.h"
#include "xtech-driver.h"

namespace {

struct PlayerBlock
{
	int64_t x, y, speed_x, speed_y;
	int32_t character, state, hearts, dead, section, direction, mount, pad;
};

struct State
{
	uint64_t steps;
	int32_t in_menu, on_world_map, players, coins, lives, score, stars, menu_mode;
	int32_t menu_cursor, selected_world, pad[2];
	PlayerBlock player[2];
	char level[128];
};

State g_state;
State g_shadow;   /* what the block held when the game last wrote it */

char g_json[8192];
int g_json_len;

void add(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
void add(const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	if (g_json_len < (int)sizeof g_json - 1)
		g_json_len += vsnprintf(g_json + g_json_len, sizeof g_json - (size_t)g_json_len, fmt, ap);
	va_end(ap);
}

void prop(const char *name, size_t offset, const char *type, bool writable, const char *group, const char *description)
{
	add("%s{\"name\": \"%s\", \"domain\": \"Game State\", \"offset\": %zu, \"type\": \"%s\"%s, \"group\": \"%s\", \"description\": \"%s\"}",
	    g_json_len > 20 ? ", " : "", name, offset, type, writable ? "" : ", \"writable\": false", group, description);
}

void build_table()
{
	g_json_len = 0;
	add("{\"properties\": [");
	prop("Steps", offsetof(State, steps), "u64", false, "Game", "property.steps");
	prop("In Menu", offsetof(State, in_menu), "s32", false, "Game", "property.in_menu");
	prop("On World Map", offsetof(State, on_world_map), "s32", false, "Game", "property.on_world_map");
	prop("Players", offsetof(State, players), "s32", false, "Game", "property.players");
	prop("Coins", offsetof(State, coins), "s32", true, "Game", "property.coins");
	prop("Lives", offsetof(State, lives), "s32", true, "Game", "property.lives");
	prop("Score", offsetof(State, score), "s32", true, "Game", "property.score");
	prop("Stars", offsetof(State, stars), "s32", false, "Game", "property.stars");
	prop("Menu Mode", offsetof(State, menu_mode), "s32", false, "Menu", "property.menu_mode");
	prop("Menu Cursor", offsetof(State, menu_cursor), "s32", false, "Menu", "property.menu_cursor");
	prop("Selected Episode", offsetof(State, selected_world), "s32", false, "Menu", "property.selected_episode");
	add(", {\"name\": \"Level File\", \"domain\": \"Game State\", \"offset\": %zu, \"type\": \"string\", \"length\": 128, "
	    "\"writable\": false, \"group\": \"Game\", \"description\": \"property.level_file\"}",
	    offsetof(State, level));
	for (int p = 0; p < 2; p++)
	{
		const size_t o = offsetof(State, player) + (size_t)p * sizeof(PlayerBlock);
		char name[64], group[16];
		snprintf(group, sizeof group, "Player %d", p + 1);
#define F(label, field, type, w, desc) \
		snprintf(name, sizeof name, "Player %d.%s", p + 1, label); \
		prop(name, o + offsetof(PlayerBlock, field), type, w, group, desc)
		F("X", x, "s64", true, "property.player_x");
		F("Y", y, "s64", true, "property.player_y");
		F("Speed X", speed_x, "s64", true, "property.player_speed_x");
		F("Speed Y", speed_y, "s64", true, "property.player_speed_y");
		F("Character", character, "s32", false, "property.player_character");
		F("State", state, "s32", true, "property.player_state");
		F("Hearts", hearts, "s32", true, "property.player_hearts");
		F("Dead", dead, "s32", false, "property.player_dead");
		F("Section", section, "s32", false, "property.player_section");
		F("Direction", direction, "s32", false, "property.player_direction");
		F("Mount", mount, "s32", false, "property.player_mount");
#undef F
	}
	add("]}");
}

} // namespace

extern "C" {

void gamestate_from_game(void)
{
	if (!g_json_len) build_table();   /* at Init, so that no tool's question changes the machine */
	State &s = g_state;
	s.steps = xtechdrv_frames();
	s.in_menu = GameMenu ? 1 : 0;
	s.on_world_map = LevelSelect ? 1 : 0;
	s.players = numPlayers;
	s.coins = Coins;
	s.lives = Lives;
	s.score = Score;
	s.stars = numStars;
	s.menu_mode = MenuMode;
	s.menu_cursor = MenuCursor;
	s.selected_world = selWorld;
	for (int i = 0; i < 2; i++)
	{
		const Player_t &p = Player[i + 1];
		PlayerBlock &d = s.player[i];
		d.x = p.Location.X.i;
		d.y = p.Location.Y.i;
		d.speed_x = p.Location.SpeedX.i;
		d.speed_y = p.Location.SpeedY.i;
		d.character = (int)p.Character;
		d.state = (int)p.State;
		d.hearts = (int)p.Hearts;
		d.dead = p.Dead ? 1 : 0;
		d.section = (int)p.Section;
		d.direction = (int)p.Direction;
		d.mount = (int)p.Mount;
	}
	memset(s.level, 0, sizeof s.level);
	snprintf(s.level, sizeof s.level, "%s", FileNameFull.c_str());
	g_shadow = g_state;
}

/* what was written into the block since the game wrote it, written back */
void gamestate_to_game(void)
{
	const State &s = g_state;
	const State &o = g_shadow;
	if (s.coins != o.coins) Coins = s.coins;
	if (s.lives != o.lives) Lives = s.lives;
	if (s.score != o.score) Score = s.score;
	for (int i = 0; i < 2; i++)
	{
		Player_t &p = Player[i + 1];
		const PlayerBlock &d = s.player[i];
		const PlayerBlock &e = o.player[i];
		if (d.x != e.x) p.Location.X.i = d.x;
		if (d.y != e.y) p.Location.Y.i = d.y;
		if (d.speed_x != e.speed_x) p.Location.SpeedX.i = d.speed_x;
		if (d.speed_y != e.speed_y) p.Location.SpeedY.i = d.speed_y;
		if (d.state != e.state) p.State = d.state;
		if (d.hearts != e.hearts) p.Hearts = d.hearts;
	}
}

int xtechdrv_domain_count(void) { return 1; }
const char *xtechdrv_domain_name(int i) { return i == 0 ? "Game State" : ""; }
uint8_t *xtechdrv_domain_ptr(int i) { return i == 0 ? (uint8_t *)&g_state : NULL; }
int64_t xtechdrv_domain_size(int i) { return i == 0 ? (int64_t)sizeof g_state : 0; }
int xtechdrv_domain_writable(int i) { return i == 0; }

const char *xtechdrv_game_properties(void)
{
	return g_json;
}

} // extern "C"
