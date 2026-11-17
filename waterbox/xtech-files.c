/* xtech-files.c - every file the engine opens, answered by the core.
 *
 * The engine reads and writes its disk with the C library (fopen, opendir,
 * mkdir...); the link wraps those calls (sources.mk), in both builds, and
 * this file answers them from a disk that exists only in the machine:
 *
 *   /xt/pack/...   the asset pack: the project's pack slot, one zip (a
 *                  folder of the pack, with its gameinfo.ini and its
 *                  graphics/, sound/ and music/ folders, zipped). The zip
 *                  is copied once at Init into sealed memory, read-only
 *                  after Init and so in no savestate, and each file is
 *                  inflated when the engine opens it.
 *   /xt/user/...   the engine's user folder: its settings, saves, episodes.
 *                  Starts as the project's episodes (the episodes slot,
 *                  any number of zips, put into worlds/ - or into the
 *                  folders the zip has, when it has worlds/ or battle/)
 *                  and the saves the project starts with (the savedata
 *                  slot); everything the engine writes is a file in guest
 *                  memory, empty when the machine starts and carried by
 *                  savestates like the rest of it.
 *   anything else  not there. The computer's disk is never read or
 *                  written: the only real files are the ones the host
 *                  mounted by name for the core (the settings and the
 *                  slots), opened at Init.
 *
 * A file the engine opens is a stream over a cookie (fopencookie), so its
 * state - the position, the buffer - is in the guest's heap, which a
 * savestate carries; a host file handle would not survive a load.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pwd.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#include <emulibc.h>
#include <miniz.h>
#include <waterbox_settings.h>
#include <waterbox_slots.h>

#include <SDL2/SDL_rwops.h>

#include "xtech-driver.h"

/* A text a person reads is a key of languages/en.json, each of its
 * arguments after a TEXT_ARG (chimera docs/translations.md). TEXT_ARG is a
 * string of its own so the byte after it is never read as more of its hex. */
#define TEXT_ARG "\x1f"

FILE *__real_fopen(const char *path, const char *mode);
int __real_open(const char *path, int flags, ...);

#define PACK_ROOT "/xt/pack"
#define USER_ROOT "/xt/user"
#define SAVE_FOLDER USER_ROOT "/settings/gamesaves/"
#define SAVE_MAX 1024
#define ISO_PATH "/xt/iso/pack.iso"
static int *g_save_list;   /* Export Save Data's list, in invisible memory: indices into g_ufiles */
static int g_save_count;
static int g_pack_iso;   /* the pack is an ISO image the engine mounts itself */

/* ------------------------------------------------------------ settings */

void xtech_settings_read(struct xtech_settings *s)
{
	memset(s, 0, sizeof *s);
	wbx_setting_str("language", s->language, (int)sizeof s->language);
	if (!strcmp(s->language, "default")) s->language[0] = '\0';
	char str[16] = "modern";
	wbx_setting_str("compat", str, (int)sizeof str);
	s->compat = !strcmp(str, "classic") ? 2 : !strcmp(str, "vanilla") ? 3 : 1;
	s->random_seed = wbx_setting_long("randomSeed", 0);
	wbx_setting_str("startLevel", s->start, (int)sizeof s->start);
	s->players = (int)wbx_setting_long("players", 1);
	s->battle = wbx_setting_bool("battle", 0);
	s->verbose = wbx_setting_bool("verboseLog", 0);
}

/* ------------------------------------------------------------ the tree */

/* a file of the pack or the episodes: its place in the virtual disk, and
 * where its bytes are (a zip, and the entry in it) */
struct zfile
{
	const char *path;    /* absolute, '/' between parts, no trailing '/' */
	int zip;             /* which zip */
	mz_uint entry;       /* its index in that zip */
	size_t size;
	const uint8_t *raw;  /* a file given whole (an ISO pack), read in place from sealed memory; else NULL */
};

/* a file or folder the engine made: in the heap */
struct ufile
{
	char *path;
	uint8_t *data;
	size_t size, cap;
	int dir;
	int dead;
};

#define MAX_ZIPS 64
static mz_zip_archive g_zips[MAX_ZIPS];   /* the zip readers (their tables are in the arena) */
static int g_zip_count;
static struct zfile *g_zfiles;       /* sorted by path; sealed */
static size_t g_zfile_count;

static struct ufile *g_ufiles;       /* the machine's own files (heap) */
static size_t g_ufile_count, g_ufile_cap;

/* the arena: sealed memory the zip readers and the file table are made in */
static uint8_t *g_arena;
static size_t g_arena_size, g_arena_used;

static void *arena_alloc(void *opaque, size_t items, size_t size)
{
	(void)opaque;
	size_t n = (items * size + 15) & ~(size_t)15;
	if (g_arena_used + n > g_arena_size) return NULL;
	void *p = g_arena + g_arena_used;
	g_arena_used += n;
	return p;
}
static void arena_free(void *opaque, void *address) { (void)opaque; (void)address; }
static void *arena_realloc(void *opaque, void *address, size_t items, size_t size)
{
	void *p = arena_alloc(opaque, items, size);
	if (p && address)
	{
		/* the old block's size is not kept: miniz grows only its own tables,
		 * which it copies from the old, so the old bytes are all that the new
		 * block can need */
		memcpy(p, address, items * size);
	}
	return p;
}

/* a path as the core compares it: '/' first, '/' between parts, no "." or
 * ".." part, no empty part, no trailing '/'; a relative path is from "/" */
static void norm_path(const char *in, char *out, size_t n)
{
	size_t o = 0;
	size_t part_start[64];
	int depth = 0;
	const char *p = in;
	if (n < 2) { if (n) out[0] = '\0'; return; }
	out[0] = '\0';
	while (*p)
	{
		while (*p == '/' || *p == '\\') p++;
		if (!*p) break;
		const char *q = p;
		while (*q && *q != '/' && *q != '\\') q++;
		size_t len = (size_t)(q - p);
		if (len == 1 && p[0] == '.')
		{
		}
		else if (len == 2 && p[0] == '.' && p[1] == '.')
		{
			if (depth > 0) o = part_start[--depth];
		}
		else if (depth < 63 && o + 1 + len < n)
		{
			part_start[depth++] = o;
			out[o++] = '/';
			memcpy(out + o, p, len);
			o += len;
		}
		p = q;
	}
	if (!o) { out[0] = '/'; o = 1; }
	out[o] = '\0';
}

static int cmp_zfile(const void *a, const void *b)
{
	return strcmp(((const struct zfile *)a)->path, ((const struct zfile *)b)->path);
}

static const struct zfile *find_zfile(const char *norm)
{
	size_t lo = 0, hi = g_zfile_count;
	while (lo < hi)
	{
		size_t mid = (lo + hi) / 2;
		int c = strcmp(norm, g_zfiles[mid].path);
		if (!c) return &g_zfiles[mid];
		if (c < 0) hi = mid; else lo = mid + 1;
	}
	return NULL;
}

static struct ufile *find_ufile(const char *norm)
{
	for (size_t i = 0; i < g_ufile_count; i++)
		if (!g_ufiles[i].dead && !strcmp(g_ufiles[i].path, norm)) return &g_ufiles[i];
	return NULL;
}

static struct ufile *add_ufile(const char *norm, int dir)
{
	struct ufile *u = find_ufile(norm);
	if (u) return u;
	for (size_t i = 0; i < g_ufile_count; i++)
		if (g_ufiles[i].dead) { u = &g_ufiles[i]; break; }
	if (!u)
	{
		if (g_ufile_count == g_ufile_cap)
		{
			g_ufile_cap = g_ufile_cap ? g_ufile_cap * 2 : 64;
			g_ufiles = (struct ufile *)realloc(g_ufiles, g_ufile_cap * sizeof *g_ufiles);
			if (!g_ufiles) { g_ufile_cap = 0; g_ufile_count = 0; return NULL; }
		}
		u = &g_ufiles[g_ufile_count++];
	}
	memset(u, 0, sizeof *u);
	u->path = strdup(norm);
	u->dir = dir;
	return u;
}

/* does the folder exist: the roots do; any file's folders; any folder made */
static int path_is_dir(const char *norm)
{
	if (!strcmp(norm, "/") || !strcmp(norm, "/xt") || !strcmp(norm, PACK_ROOT) || !strcmp(norm, USER_ROOT) || !strcmp(norm, "/xt/iso"))
		return 1;
	size_t len = strlen(norm);
	for (size_t i = 0; i < g_ufile_count; i++)
	{
		const struct ufile *u = &g_ufiles[i];
		if (u->dead) continue;
		if (u->dir && !strcmp(u->path, norm)) return 1;
		if (!strncmp(u->path, norm, len) && u->path[len] == '/') return 1;
	}
	/* a binary search for the first path past norm + "/" */
	size_t lo = 0, hi = g_zfile_count;
	char key[1100];
	if (len + 2 >= sizeof key) return 0;
	memcpy(key, norm, len);
	key[len] = '/';
	key[len + 1] = '\0';
	while (lo < hi)
	{
		size_t mid = (lo + hi) / 2;
		if (strcmp(g_zfiles[mid].path, key) < 0) lo = mid + 1; else hi = mid;
	}
	return lo < g_zfile_count && !strncmp(g_zfiles[lo].path, key, len + 1);
}

/* ------------------------------------------------------------- streams */

struct cookie
{
	const struct zfile *z;   /* a file of a zip: its inflated bytes are rbuf */
	uint8_t *rbuf;
	size_t rsize;
	char *upath;             /* a file the engine made, by path (it may be reallocated meanwhile) */
	size_t pos;
	int write, append;
};

static const uint8_t *cookie_bytes(struct cookie *c, size_t *size)
{
	if (c->z && c->z->raw) { *size = c->z->size; return c->z->raw; }
	if (c->z) { *size = c->rsize; return c->rbuf; }
	struct ufile *u = find_ufile(c->upath);
	if (!u) { *size = 0; return NULL; }
	*size = u->size;
	return u->data;
}

static ssize_t cookie_read(void *cookie, char *buf, size_t size)
{
	struct cookie *c = (struct cookie *)cookie;
	size_t have;
	const uint8_t *data = cookie_bytes(c, &have);
	if (c->pos >= have) return 0;
	size_t n = have - c->pos;
	if (n > size) n = size;
	memcpy(buf, data + c->pos, n);
	c->pos += n;
	return (ssize_t)n;
}

static ssize_t cookie_write(void *cookie, const char *buf, size_t size)
{
	struct cookie *c = (struct cookie *)cookie;
	if (!c->write || c->z) { errno = EBADF; return -1; }
	struct ufile *u = find_ufile(c->upath);
	if (!u) { errno = ENOENT; return -1; }
	if (c->append) c->pos = u->size;
	if (c->pos + size > u->cap)
	{
		size_t cap = u->cap ? u->cap : 256;
		while (cap < c->pos + size) cap *= 2;
		uint8_t *d = (uint8_t *)realloc(u->data, cap);
		if (!d) { errno = ENOSPC; return -1; }
		u->data = d;
		u->cap = cap;
	}
	if (c->pos > u->size) memset(u->data + u->size, 0, c->pos - u->size);
	memcpy(u->data + c->pos, buf, size);
	c->pos += size;
	if (c->pos > u->size) u->size = c->pos;
	return (ssize_t)size;
}

static int cookie_seek(void *cookie, off64_t *offset, int whence)
{
	struct cookie *c = (struct cookie *)cookie;
	size_t have;
	cookie_bytes(c, &have);
	long long base = whence == SEEK_SET ? 0 : whence == SEEK_CUR ? (long long)c->pos : (long long)have;
	long long to = base + *offset;
	if (to < 0) { errno = EINVAL; return -1; }
	c->pos = (size_t)to;
	*offset = to;
	return 0;
}

static int cookie_close(void *cookie)
{
	struct cookie *c = (struct cookie *)cookie;
	free(c->rbuf);
	free(c->upath);
	free(c);
	return 0;
}

static const cookie_io_functions_t k_io = { cookie_read, cookie_write, cookie_seek, cookie_close };

/* a file the host mounted by name for the core: the settings and the slots,
 * and the zips and saves the slots name (all opened at Init, never after) */
static int g_real_ok;
static int g_log;   /* the verboseLog setting: say what the engine opens that is not there */
static int real_name(const char *path)
{
	if (!strcmp(path, "settings") || !strcmp(path, "slots")) return 1;
	return g_real_ok && !strchr(path, '/');
}

static FILE *open_stream(const char *path, const char *mode, int use64)
{
	if (!path || !mode) { errno = EINVAL; return NULL; }
	(void)use64;
	if (!strchr(path, '/') && real_name(path)) return __real_fopen(path, mode);
	char norm[1100];
	norm_path(path, norm, sizeof norm);
	if (g_log > 1) fprintf(stderr, "xtech-files: open %s (%s)\n", norm, mode);
	int plus = strchr(mode, '+') != NULL;
	int writing = mode[0] == 'w' || mode[0] == 'a' || plus;
	if (path_is_dir(norm) && strcmp(norm, "/") != 0 && !find_zfile(norm) && !find_ufile(norm))
	{
		errno = EISDIR;
		return NULL;
	}
	struct cookie *c = (struct cookie *)calloc(1, sizeof *c);
	if (!c) { errno = ENOMEM; return NULL; }
	const struct zfile *z = find_zfile(norm);
	struct ufile *u = find_ufile(norm);
	if (u && u->dir) { free(c); errno = EISDIR; return NULL; }
	if (writing)
	{
		/* only in the user folder; a file of the pack or the episodes is read-only */
		if (strncmp(norm, USER_ROOT "/", sizeof USER_ROOT) != 0 && strcmp(norm, USER_ROOT) != 0)
		{
			free(c);
			errno = EACCES;
			return NULL;
		}
		if (!u)
		{
			if (mode[0] == 'r') { free(c); errno = ENOENT; return NULL; }
			u = add_ufile(norm, 0);
			if (!u) { free(c); errno = ENOSPC; return NULL; }
		}
		if (mode[0] == 'w') u->size = 0;
		c->upath = strdup(norm);
		c->write = 1;
		c->append = mode[0] == 'a';
		if (mode[0] == 'r' || plus) c->pos = 0;
		cookie_io_functions_t io = k_io;
		FILE *f = fopencookie(c, mode, io);
		if (!f) { cookie_close(c); errno = ENOMEM; }
		return f;
	}
	if (u)
	{
		c->upath = strdup(norm);
	}
	else if (z && z->raw)
	{
		c->z = z;   /* read in place: an ISO pack is not copied */
	}
	else if (z)
	{
		c->z = z;
		c->rsize = z->size;
		c->rbuf = (uint8_t *)malloc(z->size ? z->size : 1);
		if (!c->rbuf || !mz_zip_reader_extract_to_mem(&g_zips[z->zip], z->entry, c->rbuf, z->size, 0))
		{
			cookie_close(c);
			errno = EIO;
			return NULL;
		}
	}
	else
	{
		free(c);
		if (g_log) fprintf(stderr, "xtech-files: %s is not there\n", norm);
		errno = ENOENT;
		return NULL;
	}
	FILE *f = fopencookie(c, mode, k_io);
	if (!f) { cookie_close(c); errno = ENOMEM; }
	return f;
}

FILE *__wrap_fopen(const char *path, const char *mode) { return open_stream(path, mode, 0); }

/* SDL opens the engine's files too (the engine reads pictures and files
 * through SDL_RWops): the same disk */
SDL_RWops *__wrap_SDL_RWFromFile(const char *file, const char *mode)
{
	FILE *f = open_stream(file, mode, 0);
	return f ? SDL_RWFromFP(f, SDL_TRUE) : NULL;
}
FILE *__wrap_fopen64(const char *path, const char *mode) { return open_stream(path, mode, 0); }

int __wrap_open(const char *path, int flags, ...)
{
	if (!strchr(path, '/') && real_name(path))
	{
		va_list ap;
		va_start(ap, flags);
		int mode = (flags & O_CREAT) ? va_arg(ap, int) : 0;
		va_end(ap);
		return __real_open(path, flags, mode);
	}
	errno = ENOENT;
	return -1;
}
int __wrap_open64(const char *path, int flags, ...)
{
	if (!strchr(path, '/') && real_name(path))
	{
		va_list ap;
		va_start(ap, flags);
		int mode = (flags & O_CREAT) ? va_arg(ap, int) : 0;
		va_end(ap);
		return __real_open(path, flags, mode);
	}
	errno = ENOENT;
	return -1;
}

/* the engine's -c argument: the pack's folder, or the ISO form's archive */
const char *xtech_pack_arg(void) { return g_pack_iso ? "@" ISO_PATH ":/" : PACK_ROOT; }

/* ----------------------------------------------------------- folders */

struct dir_entry
{
	char name[256];
	int dir;
};
struct vdir
{
	struct dir_entry *entries;
	size_t count, cap, pos;
	struct dirent ent;
};

static void vdir_add(struct vdir *d, const char *name, size_t len, int dir)
{
	if (len == 0 || len >= sizeof d->entries[0].name) return;
	for (size_t i = 0; i < d->count; i++)
		if (strlen(d->entries[i].name) == len && !strncmp(d->entries[i].name, name, len))
		{
			if (dir) d->entries[i].dir = 1;
			return;
		}
	if (d->count == d->cap)
	{
		d->cap = d->cap ? d->cap * 2 : 32;
		d->entries = (struct dir_entry *)realloc(d->entries, d->cap * sizeof *d->entries);
	}
	memcpy(d->entries[d->count].name, name, len);
	d->entries[d->count].name[len] = '\0';
	d->entries[d->count].dir = dir;
	d->count++;
}

static int cmp_entry(const void *a, const void *b)
{
	return strcmp(((const struct dir_entry *)a)->name, ((const struct dir_entry *)b)->name);
}

/* every file and folder of one folder: the zips' (a binary search for the
 * range) and the machine's own, by name */
DIR *__wrap_opendir(const char *path)
{
	char norm[1100];
	norm_path(path, norm, sizeof norm);
	if (!path_is_dir(norm))
	{
		errno = ENOENT;
		return NULL;
	}
	struct vdir *d = (struct vdir *)calloc(1, sizeof *d);
	if (!d) { errno = ENOMEM; return NULL; }
	size_t len = strlen(norm);
	size_t plen = len == 1 ? 1 : len + 1;   /* "/" holds "/x"; "/a" holds "/a/x" */
	/* the roots hold their folders even while empty */
	if (!strcmp(norm, "/")) vdir_add(d, "xt", 2, 1);
	if (!strcmp(norm, "/xt"))
	{
		vdir_add(d, "pack", 4, 1);
		vdir_add(d, "iso", 3, 1);
		vdir_add(d, "user", 4, 1);
	}
	char key[1100];
	if (len + 2 < sizeof key)
	{
		memcpy(key, norm, len);
		if (len == 1) { key[0] = '/'; key[1] = '\0'; }
		else { key[len] = '/'; key[len + 1] = '\0'; }
		size_t lo = 0, hi = g_zfile_count;
		while (lo < hi)
		{
			size_t mid = (lo + hi) / 2;
			if (strcmp(g_zfiles[mid].path, key) < 0) lo = mid + 1; else hi = mid;
		}
		for (size_t i = lo; i < g_zfile_count && !strncmp(g_zfiles[i].path, key, plen); i++)
		{
			const char *rest = g_zfiles[i].path + plen;
			const char *slash = strchr(rest, '/');
			vdir_add(d, rest, slash ? (size_t)(slash - rest) : strlen(rest), slash != NULL);
		}
	}
	for (size_t i = 0; i < g_ufile_count; i++)
	{
		const struct ufile *u = &g_ufiles[i];
		if (u->dead || strncmp(u->path, key, plen) != 0) continue;
		const char *rest = u->path + plen;
		const char *slash = strchr(rest, '/');
		vdir_add(d, rest, slash ? (size_t)(slash - rest) : strlen(rest), slash != NULL || u->dir);
	}
	qsort(d->entries, d->count, sizeof *d->entries, cmp_entry);
	return (DIR *)d;
}

struct dirent *__wrap_readdir(DIR *dir)
{
	struct vdir *d = (struct vdir *)dir;
	if (!d || d->pos >= d->count) return NULL;
	const struct dir_entry *e = &d->entries[d->pos++];
	memset(&d->ent, 0, sizeof d->ent);
	snprintf(d->ent.d_name, sizeof d->ent.d_name, "%s", e->name);
	d->ent.d_type = e->dir ? DT_DIR : DT_REG;
	d->ent.d_ino = d->pos;
	return &d->ent;
}
struct dirent *__wrap_readdir64(DIR *dir) { return __wrap_readdir(dir); }

int __wrap_closedir(DIR *dir)
{
	struct vdir *d = (struct vdir *)dir;
	if (!d) return -1;
	free(d->entries);
	free(d);
	return 0;
}

int __wrap_mkdir(const char *path, mode_t mode)
{
	(void)mode;
	char norm[1100];
	norm_path(path, norm, sizeof norm);
	if (path_is_dir(norm) || find_zfile(norm) || find_ufile(norm)) { errno = EEXIST; return -1; }
	if (strncmp(norm, USER_ROOT "/", sizeof USER_ROOT) != 0) { errno = EACCES; return -1; }
	return add_ufile(norm, 1) ? 0 : (errno = ENOSPC, -1);
}

int __wrap_rmdir(const char *path)
{
	char norm[1100];
	norm_path(path, norm, sizeof norm);
	struct ufile *u = find_ufile(norm);
	if (!u || !u->dir) { errno = ENOENT; return -1; }
	size_t len = strlen(norm);
	for (size_t i = 0; i < g_ufile_count; i++)
		if (!g_ufiles[i].dead && g_ufiles[i].path != u->path && !strncmp(g_ufiles[i].path, norm, len) && g_ufiles[i].path[len] == '/')
		{
			errno = ENOTEMPTY;
			return -1;
		}
	free(u->path);
	free(u->data);
	memset(u, 0, sizeof *u);
	u->dead = 1;
	return 0;
}

int __wrap_unlink(const char *path)
{
	char norm[1100];
	norm_path(path, norm, sizeof norm);
	struct ufile *u = find_ufile(norm);
	if (!u || u->dir)
	{
		errno = find_zfile(norm) ? EACCES : ENOENT;
		return -1;
	}
	free(u->path);
	free(u->data);
	memset(u, 0, sizeof *u);
	u->dead = 1;
	return 0;
}

int __wrap_remove(const char *path)
{
	return __wrap_unlink(path) == 0 ? 0 : __wrap_rmdir(path);
}

int __wrap_rename(const char *from, const char *to)
{
	char a[1100], b[1100];
	norm_path(from, a, sizeof a);
	norm_path(to, b, sizeof b);
	struct ufile *u = find_ufile(a);
	if (!u || u->dir) { errno = find_zfile(a) ? EACCES : ENOENT; return -1; }
	if (strncmp(b, USER_ROOT "/", sizeof USER_ROOT) != 0) { errno = EACCES; return -1; }
	struct ufile *old = find_ufile(b);
	if (old && old != u)
	{
		free(old->path);
		free(old->data);
		memset(old, 0, sizeof *old);
		old->dead = 1;
		u = find_ufile(a);
	}
	free(u->path);
	u->path = strdup(b);
	return 0;
}

int __wrap_access(const char *path, int mode)
{
	(void)mode;
	char norm[1100];
	norm_path(path, norm, sizeof norm);
	if (path_is_dir(norm) || find_zfile(norm) || find_ufile(norm)) return 0;
	errno = ENOENT;
	return -1;
}

static int fill_stat(const char *path, struct stat *st)
{
	char norm[1100];
	norm_path(path, norm, sizeof norm);
	memset(st, 0, sizeof *st);
	const struct zfile *z = find_zfile(norm);
	struct ufile *u = find_ufile(norm);
	if (u && !u->dir) { st->st_mode = S_IFREG | 0644; st->st_size = (off_t)u->size; }
	else if (z) { st->st_mode = S_IFREG | 0444; st->st_size = (off_t)z->size; }
	else if (path_is_dir(norm)) st->st_mode = S_IFDIR | 0755;
	else { errno = ENOENT; return -1; }
	st->st_nlink = 1;
	return 0;
}
int __wrap_stat(const char *path, struct stat *st) { return fill_stat(path, st); }
int __wrap_lstat(const char *path, struct stat *st) { return fill_stat(path, st); }
int __wrap_stat64(const char *path, struct stat64 *st) { return fill_stat(path, (struct stat *)st); }
int __wrap_lstat64(const char *path, struct stat64 *st) { return fill_stat(path, (struct stat *)st); }

char *__wrap_getcwd(char *buf, size_t size)
{
	if (size < 2) { errno = ERANGE; return NULL; }
	if (!buf) buf = (char *)malloc(2);
	buf[0] = '/';
	buf[1] = '\0';
	return buf;
}

/* the computer's own answers the engine asks for its folders: none */
struct passwd *__wrap_getpwuid(uid_t uid) { (void)uid; return NULL; }
char *__wrap_getenv(const char *name) { (void)name; return NULL; }

/* ----------------------------------------------------------------- zips */

static int read_whole(const char *name, uint8_t **data, size_t *size)
{
	FILE *f = __real_fopen(name, "rb");
	if (!f) return -1;
	fseek(f, 0, SEEK_END);
	long n = ftell(f);
	fseek(f, 0, SEEK_SET);
	if (n < 0) { fclose(f); return -2; }
	uint8_t *d = (uint8_t *)alloc_sealed((size_t)n ? (size_t)n : 1);
	if (!d) { fclose(f); return -3; }
	size_t got = fread(d, 1, (size_t)n, f);
	fclose(f);
	if (got != (size_t)n) return -2;
	*data = d;
	*size = (size_t)n;
	return 0;
}

struct zlist
{
	struct zfile *v;
	size_t count, cap;
};

static void zlist_add(struct zlist *l, const char *path, int zip, mz_uint entry, size_t size)
{
	if (l->count == l->cap)
	{
		l->cap = l->cap ? l->cap * 2 : 1024;
		l->v = (struct zfile *)realloc(l->v, l->cap * sizeof *l->v);
	}
	l->v[l->count].path = strdup(path);
	l->v[l->count].zip = zip;
	l->v[l->count].entry = entry;
	l->v[l->count].size = size;
	l->v[l->count].raw = NULL;
	l->count++;
}

/* A zip's name for an entry, as the core compares it: no leading or
 * trailing '/', parts joined by '/'. Folders (an entry ending in '/') and
 * entries with a part ".." are left out. Returns 0 for such an entry. */
static int zip_entry_path(const char *name, char *out, size_t n)
{
	size_t len = strlen(name);
	if (!len || name[len - 1] == '/' || len >= n) return 0;
	char tmp[1100];
	if (len >= sizeof tmp) return 0;
	memcpy(tmp, name, len + 1);
	for (char *p = tmp; *p; p++) if (*p == '\\') *p = '/';
	norm_path(tmp, out, n);
	if (strstr(tmp, "..")) return 0;
	return out[1] != '\0';
}

/* the pack's root inside its zip: where "graphics/ui/" is, the shortest
 * way in; "" at the zip's root. -1 when the zip has no pack in it. */
static int pack_root_in_zip(mz_zip_archive *z, char *root, size_t n)
{
	int found = 0;
	size_t best = 0;
	char name[1100], norm[1100];
	for (mz_uint i = 0; i < mz_zip_reader_get_num_files(z); i++)
	{
		if (mz_zip_reader_get_filename(z, i, name, sizeof name) == 0) continue;
		for (char *p = name; *p; p++) if (*p == '\\') *p = '/';
		norm_path(name, norm, sizeof norm);
		const char *g = strstr(norm, "/graphics/ui/");
		if (!g) continue;
		size_t len = (size_t)(g - norm);
		if (!found || len < best)
		{
			if (len >= n) continue;
			memcpy(root, norm, len);
			root[len] = '\0';
			best = len;
			found = 1;
		}
	}
	return found ? 0 : -1;
}

/* does the zip have a top-level folder of this name (any case) */
static int zip_has_top(mz_zip_archive *z, const char *top)
{
	char name[1100];
	size_t tl = strlen(top);
	for (mz_uint i = 0; i < mz_zip_reader_get_num_files(z); i++)
	{
		if (mz_zip_reader_get_filename(z, i, name, sizeof name) == 0) continue;
		if (!strncasecmp(name, top, tl) && (name[tl] == '/' || name[tl] == '\\')) return 1;
	}
	return 0;
}

static int open_zip_data(const char *file, const uint8_t *data, size_t size, char *err, int errsize, mz_zip_archive **out);

static int open_zip(const char *file, char *err, int errsize, mz_zip_archive **out)
{
	uint8_t *data;
	size_t size;
	int r = read_whole(file, &data, &size);
	if (r != 0)
	{
		snprintf(err, (size_t)errsize, "error.zip_could_not_be_read" TEXT_ARG "%s", file);
		return 0;
	}
	return open_zip_data(file, data, size, err, errsize, out);
}

static int open_zip_data(const char *file, const uint8_t *data, size_t size, char *err, int errsize, mz_zip_archive **out)
{
	if (g_zip_count >= MAX_ZIPS)
	{
		snprintf(err, (size_t)errsize, "error.too_many_zips" TEXT_ARG "%d", MAX_ZIPS);
		return 0;
	}
	mz_zip_archive *z = &g_zips[g_zip_count];
	memset(z, 0, sizeof *z);
	z->m_pAlloc = arena_alloc;
	z->m_pFree = arena_free;
	z->m_pRealloc = arena_realloc;
	if (!mz_zip_reader_init_mem(z, data, size, 0))
	{
		snprintf(err, (size_t)errsize, "error.is_not_a_zip" TEXT_ARG "%s", file);
		return 0;
	}
	g_zip_count++;
	*out = z;
	return 1;
}

/* The project's save data (the savedata slot): zips of what Export Save Data
 * gave - the engine's game saves, each under the path it was exported with
 * (settings/gamesaves/...) - put in the engine's user folder at Init, as
 * files in guest memory, so the game finds them as its own. */
static int seed_saves(char *err, int errsize)
{
	char name[256];
	for (int k = 0; wbx_slot_name("savedata", k, name, (int)sizeof name); k++)
	{
		uint8_t *data;
		size_t size;
		if (read_whole(name, &data, &size) != 0)
		{
			snprintf(err, (size_t)errsize, "error.zip_could_not_be_read" TEXT_ARG "%s", name);
			return 0;
		}
		mz_zip_archive z;
		memset(&z, 0, sizeof z);
		if (!mz_zip_reader_init_mem(&z, data, size, 0))
		{
			snprintf(err, (size_t)errsize, "error.is_not_a_zip" TEXT_ARG "%s", name);
			return 0;
		}
		char entry[1100], path[1100], virt[1200];
		for (mz_uint i = 0; i < mz_zip_reader_get_num_files(&z); i++)
		{
			if (mz_zip_reader_is_file_a_directory(&z, i)) continue;
			if (mz_zip_reader_get_filename(&z, i, entry, sizeof entry) == 0) continue;
			if (!zip_entry_path(entry, path, sizeof path)) continue;
			snprintf(virt, sizeof virt, USER_ROOT "%s", path);
			if (strncmp(virt, SAVE_FOLDER, sizeof SAVE_FOLDER - 1) != 0)
			{
				mz_zip_reader_end(&z);
				snprintf(err, (size_t)errsize, "error.save_data_is_not_one_this" TEXT_ARG "%s" TEXT_ARG "%s", entry, name);
				return 0;
			}
			mz_zip_archive_file_stat st;
			if (!mz_zip_reader_file_stat(&z, i, &st)) continue;
			struct ufile *u = add_ufile(virt, 0);
			if (!u) { mz_zip_reader_end(&z); snprintf(err, (size_t)errsize, "error.out_of_memory"); return 0; }
			u->data = (uint8_t *)malloc(st.m_uncomp_size ? (size_t)st.m_uncomp_size : 1);
			u->cap = (size_t)st.m_uncomp_size;
			u->size = (size_t)st.m_uncomp_size;
			if (!u->data || !mz_zip_reader_extract_to_mem(&z, i, u->data, u->size, 0))
			{
				mz_zip_reader_end(&z);
				snprintf(err, (size_t)errsize, "error.zip_could_not_be_read" TEXT_ARG "%s", name);
				return 0;
			}
		}
		mz_zip_reader_end(&z);
	}
	return 1;
}

int xtech_files_load(const struct xtech_settings *s, char *err, int errsize)
{
	char name[256];
	g_real_ok = 1;
	g_save_list = (int *)alloc_invisible(SAVE_MAX * sizeof(int));
	g_log = s->verbose;
	{ char v[8] = ""; wbx_setting_str("verboseLog", v, (int)sizeof v); if (!strcmp(v, "2")) g_log = 2; }

	/* the arena: room for the zips' tables and the file table */
	g_arena_size = (size_t)256 << 20;
	g_arena = (uint8_t *)alloc_sealed(g_arena_size);
	if (!g_arena)
	{
		snprintf(err, (size_t)errsize, "error.out_of_memory");
		return 0;
	}

	struct zlist list = { 0 };
	char root[1100], path[1100];

	/* the asset pack */
	if (!wbx_slot_first("pack", name, (int)sizeof name))
	{
		snprintf(err, (size_t)errsize, "error.no_asset_pack");
		return 0;
	}
	/* a zip of the pack's folder, or the engine's own ISO form of a pack (an
	 * ISO 9660 image, which the engine mounts itself, with its _meta.ini) */
	uint8_t *packdata;
	size_t packsize;
	if (read_whole(name, &packdata, &packsize) != 0)
	{
		snprintf(err, (size_t)errsize, "error.zip_could_not_be_read" TEXT_ARG "%s", name);
		return 0;
	}
	if (packsize > 0x8006 && !memcmp(packdata + 0x8001, "CD001", 5))
	{
		g_pack_iso = 1;
		zlist_add(&list, ISO_PATH, -1, 0, packsize);
		list.v[list.count - 1].raw = packdata;
	}
	else
	{
		mz_zip_archive *pz;
		int pack_zip = g_zip_count;
		if (!open_zip_data(name, packdata, packsize, err, errsize, &pz)) return 0;
		if (pack_root_in_zip(pz, root, sizeof root) != 0)
		{
			snprintf(err, (size_t)errsize, "error.pack_has_no_graphics" TEXT_ARG "%s", name);
			return 0;
		}
		size_t rl = strlen(root);
		char entry[1100];
		for (mz_uint i = 0; i < mz_zip_reader_get_num_files(pz); i++)
		{
			if (mz_zip_reader_is_file_a_directory(pz, i)) continue;
			if (mz_zip_reader_get_filename(pz, i, entry, sizeof entry) == 0) continue;
			if (!zip_entry_path(entry, path, sizeof path)) continue;
			if (strncmp(path, root, rl) != 0 || (rl && path[rl] != '/')) continue;
			char virt[1200];
			snprintf(virt, sizeof virt, PACK_ROOT "%s", path + rl);
			mz_zip_archive_file_stat st;
			if (!mz_zip_reader_file_stat(pz, i, &st)) continue;
			zlist_add(&list, virt, pack_zip, i, (size_t)st.m_uncomp_size);
		}
	}
	char entry[1100];

	/* the episodes: any number of zips */
	for (int k = 0; wbx_slot_name("episodes", k, name, (int)sizeof name); k++)
	{
		mz_zip_archive *ez;
		int zi = g_zip_count;
		if (!open_zip(name, err, errsize, &ez)) return 0;
		int top = zip_has_top(ez, "worlds") || zip_has_top(ez, "battle");
		for (mz_uint i = 0; i < mz_zip_reader_get_num_files(ez); i++)
		{
			if (mz_zip_reader_is_file_a_directory(ez, i)) continue;
			if (mz_zip_reader_get_filename(ez, i, entry, sizeof entry) == 0) continue;
			if (!zip_entry_path(entry, path, sizeof path)) continue;
			char virt[1200];
			snprintf(virt, sizeof virt, USER_ROOT "%s%s", top ? "" : "/worlds", path);
			mz_zip_archive_file_stat st;
			if (!mz_zip_reader_file_stat(ez, i, &st)) continue;
			zlist_add(&list, virt, zi, i, (size_t)st.m_uncomp_size);
		}
	}

	if (!seed_saves(err, errsize)) return 0;

	/* the file table: sorted, the first of a path kept, in the arena */
	qsort(list.v, list.count, sizeof *list.v, cmp_zfile);
	size_t kept = 0, chars = 0;
	for (size_t i = 0; i < list.count; i++)
		if (i == 0 || strcmp(list.v[i].path, list.v[i - 1].path) != 0) { kept++; chars += strlen(list.v[i].path) + 1; }
	g_zfiles = (struct zfile *)arena_alloc(NULL, kept ? kept : 1, sizeof *g_zfiles);
	char *strings = (char *)arena_alloc(NULL, chars ? chars : 1, 1);
	if (!g_zfiles || !strings)
	{
		snprintf(err, (size_t)errsize, "error.out_of_memory");
		return 0;
	}
	size_t k = 0;
	for (size_t i = 0; i < list.count; i++)
	{
		if (i && !strcmp(list.v[i].path, list.v[i - 1].path)) continue;
		size_t l = strlen(list.v[i].path) + 1;
		memcpy(strings, list.v[i].path, l);
		g_zfiles[k] = list.v[i];
		g_zfiles[k].path = strings;
		strings += l;
		k++;
	}
	g_zfile_count = kept;
	for (size_t i = 0; i < list.count; i++) free((void *)list.v[i].path);
	free(list.v);
	g_real_ok = 0;
	return 1;
}

/* Export Save Data: the files the engine wrote for the game's progress - its
 * game saves folder, under the user folder - as the zip entries the person
 * sees (the path from the user folder, '/' between parts). The list is made
 * when asked, between steps, in invisible memory: a tool's question leaves
 * the machine as it was. The names point into the files' own paths. */

int xtech_saves_count(void)
{
	if (!g_save_list) return 0;
	g_save_count = 0;
	for (size_t i = 0; i < g_ufile_count && g_save_count < SAVE_MAX; i++)
	{
		const struct ufile *u = &g_ufiles[i];
		if (!u->dead && !u->dir && u->size > 0 && !strncmp(u->path, SAVE_FOLDER, sizeof SAVE_FOLDER - 1))
			g_save_list[g_save_count++] = (int)i;
	}
	return g_save_count;
}
const char *xtech_saves_name(int index)
{
	if (index < 0 || index >= g_save_count) return "";
	return g_ufiles[g_save_list[index]].path + sizeof USER_ROOT;
}
int64_t xtech_saves_size(int index)
{
	return index < 0 || index >= g_save_count ? 0 : (int64_t)g_ufiles[g_save_list[index]].size;
}
const uint8_t *xtech_saves_data(int index)
{
	return index < 0 || index >= g_save_count ? NULL : g_ufiles[g_save_list[index]].data;
}
