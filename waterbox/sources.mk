# sources.mk - what native.mk and guest.mk both build: the same files with the
# same defines, so the native reference and the sandboxed core are the same
# program. Included, not run.

ROOT   := ..
XT     := $(ROOT)/extern/TheXTech
SDL    := $(ROOT)/extern/SDL
3P     := $(XT)/3rdparty
FI     := $(3P)/FreeImageLite
MB     ?= $(or $(MINIBOX_DIR),$(HOME)/chimera/extern/chimera-common-minibox)
INC_DIR := $(ROOT)/build/include

# ---- SDL 2 (the submodule extern/SDL, tag release-2.32.10), built the way
# its own Makefile.minimal builds it: the platform-neutral configuration
# (include/SDL_config_minimal.h - dummy video and audio drivers, no threads,
# no timers, no joysticks, no dynamic loading) and the portable C of every
# subsystem the engine touches, as the Retro Engine core builds it:
#   SDL_CPUINFO_DISABLED  SDL asks the CPU nothing, so every blitter and
#                         audio converter is the C one on every host
#   DYNAPI_NEEDS_DLOPEN   (without HAVE_DLOPEN) turns off SDL's dynamic API,
#                         which would otherwise let an environment variable
#                         load another SDL into the process
#   HAVE_MALLOC, HAVE_STDIO_H
#                         SDL allocates and opens files with the C library,
#                         like the engine (so its opens go through xtech-fs.c)
SDL_DIRS := src src/atomic src/audio src/audio/dummy src/cpuinfo src/events src/file \
	src/haptic src/haptic/dummy src/hidapi src/joystick src/joystick/dummy src/loadso/dummy \
	src/power src/filesystem/dummy src/locale src/locale/dummy src/misc src/misc/dummy \
	src/render src/render/software src/sensor src/sensor/dummy src/stdlib src/libm \
	src/thread src/thread/generic src/timer src/timer/dummy src/video src/video/yuv2rgb \
	src/video/dummy
SDL_WARN := -w -Wno-error=incompatible-pointer-types
SDL_SRCS := $(sort $(foreach d,$(SDL_DIRS),$(wildcard $(SDL)/$(d)/*.c)))
SDL_DEFS := -DSDL_CPUINFO_DISABLED=1 -DDYNAPI_NEEDS_DLOPEN=1 -DHAVE_MALLOC=1 -DHAVE_STDLIB_H=1 -DHAVE_STDIO_H=1 -DHAVE_STRING_H=1

# the transcendental functions, which detmath.c answers in both builds (the
# engine's, SDL's and the libraries' - the link wraps every object): not
# builtins, so the compiler neither folds them nor fuses a sin and a cos
MATH_FUNCS := sin cos tan acos asin atan atan2 exp log pow exp2 log2 log10 sinf cosf tanf acosf asinf atanf atan2f \
	expf logf powf exp2f log2f log10f
NO_BUILTIN_MATH := $(foreach f,$(MATH_FUNCS) sincos sincosf,-fno-builtin-$(f))

# ---- FreeImageLite (extern/TheXTech/3rdparty/FreeImageLite): the engine
# reads every picture of the asset pack through it (PNG, GIF, BMP and the
# rest of the formats SMBX packs use), with its own zlib and libpng.
FI_NAMES := FreeImage/BitmapAccess FreeImage/ColorLookup FreeImage/FreeImage FreeImage/FreeImageIO \
	FreeImage/GetType FreeImage/MemoryIO FreeImage/PixelAccess FreeImage/Plugin FreeImage/PluginBMP \
	FreeImage/PluginGIF FreeImage/PluginICO FreeImage/PluginPNG FreeImage/PluginQOI FreeImage/Conversion \
	FreeImage/Conversion16_555 FreeImage/Conversion16_565 FreeImage/Conversion24 FreeImage/Conversion32 \
	FreeImage/Conversion4 FreeImage/Conversion8 FreeImage/ConversionFloat FreeImage/ConversionRGB16 \
	FreeImage/ConversionRGBA16 FreeImage/ConversionRGBAF FreeImage/ConversionRGBF FreeImage/ConversionType \
	FreeImage/ConversionUINT16 FreeImage/Halftoning FreeImage/tmoColorConvert FreeImage/tmoDrago03 \
	FreeImage/tmoFattal02 FreeImage/tmoReinhard05 FreeImage/ToneMapping FreeImage/LFPQuantizer \
	FreeImage/NNQuantizer FreeImage/WuQuantizer FreeImage/CacheFile FreeImage/MultiPage FreeImage/ZLibInterface \
	Metadata/FIRational Metadata/FreeImageTag Metadata/IPTC Metadata/TagConversion Metadata/TagLib \
	FreeImageToolkit/Background FreeImageToolkit/BSplineRotate FreeImageToolkit/Channels \
	FreeImageToolkit/ClassicRotate FreeImageToolkit/Colors FreeImageToolkit/CopyPaste FreeImageToolkit/Display \
	FreeImageToolkit/Flip FreeImageToolkit/MultigridPoissonSolver FreeImageToolkit/Rescale FreeImageToolkit/Resize
FI_CXX := $(addprefix $(FI)/Source/,$(addsuffix .cpp,$(FI_NAMES)))
FI_ZLIB := $(addprefix $(FI)/Source/3rdParty/ZLib/,adler32.c compress.c crc32.c deflate.c gzclose.c gzlib.c gzread.c \
	gzwrite.c infback.c inffast.c inflate.c inftrees.c trees.c uncompr.c zutil.c)
FI_PNG := $(wildcard $(FI)/Source/3rdParty/LibPNG/png*.c)
FI_PNG := $(filter-out %/pngtest.c,$(FI_PNG))
FI_DEFS := -DFREEIMAGE_LITE -DFREEIMAGE_BUILD -DFREEIMAGE_USE_INTERNAL_LIBPNG -DVER_MAJOR=3 -DVER_MINOR=18.0 \
	-DPNG_INTEL_SSE_OPT=0 -D_LARGEFILE64_SOURCE=1
FI_INCS := -I$(FI)/Source -I$(FI)/Source/3rdParty/ZLib -I$(FI)/Source/3rdParty/LibPNG

# ---- lz4 and mbediso: the engine reads asset packs and episodes that are
# ISO images (LZ4-packed or not) with it, no threads
LZ4_SRCS := $(addprefix $(3P)/lz4/lib/,lz4.c lz4hc.c lz4frame.c lz4file.c xxhash.c)
MBED_SRCS := $(addprefix $(3P)/mbediso/src/,internal/directory.c internal/fs.c internal/io.c internal/read.c \
	internal/string_diff.c internal/util.c internal/lz4_header.c internal/mutex/mutex_none.c public/file.c \
	public/dir.c public/fs.c)

# ---- the libraries the engine's own libs are: the world and level file
# formats, the ini parser, the directory reader, the logger, the helpers
PGEFL_NAMES := file_formats.cpp smbx64/file_rw_lvl.cpp pgex/file_rw_lvlx.cpp pgex/file_rw_meta.cpp \
	smbx64/file_rw_npc_txt.cpp smbx64/file_rw_sav.cpp smbx64/file_rw_wld.cpp pgex/file_rw_wldx.cpp \
	smbx64/file_rw_smbx64_cnf.cpp file_rwopen.cpp pgex/file_strlist.cpp lvl_filedata.cpp npc_filedata.cpp \
	pgex/pge_x.cpp save_filedata.cpp smbx64/smbx64.cpp smbx64/smbx64_cnf_filedata.cpp wld_filedata.cpp \
	pge_file_lib_globs.cpp pgex/file_rw_savx.cpp mdx/common/mdx_exception.cpp mdx/common/value/mdx_value_string.cpp \
	mdx/common/value/mdx_value_numeric.cpp mdx/common/value/mdx_value_boollist.cpp \
	mdx/common/value/mdx_value_qstringlist.cpp mdx/common/mdx_object.cpp mdx/common/mdx_section.cpp \
	mdx/common/mdx_file.cpp mdx/mdx_meta_file.cpp mdx/mdx_meta_file_rw.cpp mdx/mdx_level_file.cpp \
	mdx/mdx_level_file_rw.cpp mdx/mdx_world_file.cpp mdx/mdx_world_file_rw.cpp mdx/mdx_gamesave_file.cpp \
	mdx/mdx_gamesave_file_rw.cpp smbx38a/file_rw_lvl_38a.cpp smbx38a/file_rw_wld_38a.cpp pge_file_lib_globs_rwops.cpp
PGEFL_SRCS := $(addprefix $(3P)/PGE_File_Formats/src/,$(PGEFL_NAMES))
LIBS_SRCS := $(3P)/IniProcessor/src/ini_processing.cpp $(3P)/IniProcessor/src/ini_processing_variant.cpp \
	$(3P)/DirManager/src/dirman.cpp $(3P)/DirManager/src/dirman_posix.cpp \
	$(XT)/lib/Allocator/PoolAllocator.cpp $(XT)/lib/fmt/fmt_format.cpp $(XT)/lib/fmt/fmt_ostream.cpp \
	$(XT)/lib/fmt/fmt_posix.cpp $(XT)/lib/md5/md5.cpp $(XT)/lib/md5/md5tools.cpp \
	$(XT)/lib/Logger/private/logger.cpp $(XT)/lib/Logger/private/logger_desktop.cpp \
	$(XT)/lib/Utils/files.cpp $(XT)/lib/Utils/strings.cpp $(XT)/lib/Utils/elapsed_timer.cpp \
	$(XT)/lib/Utils/dir_list_ci.cpp $(XT)/lib/AppPath/private/app_path.cpp $(XT)/lib/AppPath/private/app_path_unix.cpp \
	$(XT)/lib/util.cpp $(XT)/lib/fmt_impl.cpp $(XT)/lib/Graphics/image_size.cpp $(XT)/lib/Graphics/size.cpp \
	$(XT)/lib/Graphics/graphics_funcs.cpp $(XT)/lib/Graphics/xt_qoi.cpp $(XT)/lib/Archives/archives_rwops.cpp \
	$(XT)/lib/Archives/archives_mount.cpp $(XT)/lib/Archives/archives_dir.cpp \
	$(XT)/lib/fixed_point.cpp

# ---- SDL Mixer X (3rdparty/SDL-Mixer-X): the engine's sound library, with the
# codecs that are in its own source and need no other library: WAV, AIFF and
# VOC, Ogg Vorbis (stb_vorbis), MP3 (dr_mp3), FLAC (dr_flac) and QOA. No SIMD
# (every machine mixes the same). The core never opens a sound device: it
# calls the mixer's callback itself, a step's worth of sound at a time.
MX := $(3P)/SDL-Mixer-X
MX_C := $(addprefix $(MX)/src/,effect_position.c effects_internal.c effect_stereoreverse.c mixer.c music.c \
	mixer_x_deprecated.c utils.c codecs/mp3utils.c codecs/music_wav.c codecs/load_aiff.c codecs/load_voc.c \
	codecs/music_ogg_stb.c codecs/music_drmp3.c codecs/music_drflac.c codecs/music_qoa.c \
	codecs/music_midi_adl.c codecs/music_gme.c)
MX_DEFS := -DMUSIC_WAV -DMUSIC_OGG -DOGG_USE_STB -DMUSIC_MP3_DRMP3 -DMUSIC_FLAC_DRFLAC -DMUSIC_QOA -DHAVE_INTTYPES_H \
	-DHAVE_SETENV -DHAVE_SINF -D_REENTRANT -D_USE_MATH_DEFINES -DDR_MP3_NO_SIMD=1 -DDR_FLAC_NO_SIMD=1 \
	-DMUSIC_USE_MIDI -DMUSIC_MID_ADLMIDI -DADLMIDI_HAS_CHANNEL_ALLOC_MODE -DADLMIDI_HAS_GET_SONGS_COUNT \
	-DADLMIDI_HAS_SELECT_SONG_NUM -DADLMIDI_HAS_SET_MODE_EMIDI -DMUSIC_GME -DGME_HAS_SET_AUTOLOAD_PLAYBACK_LIMIT \
	-DGME_HAS_DISABLE_ECHO
MX_INCS := -I$(MX)/include -I$(MX)/src -I$(MX)/src/codecs -I$(INC_DIR)/SDL2 -I$(3P)/AudioCodecs/libADLMIDI/include -I$(3P)/AudioCodecs/libgme/include


# ---- MIDI and game music, from the engine's AudioCodecs kit (3rdparty/AudioCodecs):
# libADLMIDI (GPL-3.0-or-later: a MIDI sequencer and OPL3 FM synthesis with
# the DOSBox and Nuked emulators and the embedded instrument banks) plays
# .mid files; libgme (LGPL-2.1-or-later: SPC, GBS, NSF and the other game
# music formats, with the Nuked YM2612) plays .spc and .gbs. SDL Mixer X's own
# glue (music_midi_adl.c, music_gme.c) joins them to the mixer.
AC := $(3P)/AudioCodecs
ADL := $(AC)/libADLMIDI
GME := $(AC)/libgme
ADL_CXX_NAMES := adlmidi adlmidi_load adlmidi_midiplay adlmidi_opl3 adlmidi_private adlmidi_sequencer inst_db \
	chips/dosbox_opl2 chips/dosbox_opl3 chips/dosbox/dbopl chips/nuked_opl3 chips/nuked_opl3_fast \
	chips/nuked_opl2 chips/nuked_cqm
ADL_C_NAMES := wopl/wopl_file chips/nuked/nukedopl3 chips/nuked/nukedopl2 chips/nuked_fast/nukedopl3_fast \
	chips/nuked_cqm/cqm models/model_ail models/model_apogee models/model_dmx models/model_generic \
	models/model_hmi_sos models/model_msadlib models/model_oconnell models/model_win9x
GME_CXX_NAMES := Ay_Apu Ay_Cpu Ay_Emu Blip_Buffer Classic_Emu Data_Reader Dual_Resampler Effects_Buffer Fir_Resampler \
	Gb_Apu Gb_Cpu Gb_Oscs Gbs_Emu gme Gme_File Gym_Emu Hes_Apu Hes_Apu_Adpcm Hes_Cpu Hes_Emu Kss_Cpu Kss_Emu \
	Kss_Scc_Apu M3u_Playlist Multi_Buffer Music_Emu Nes_Apu Nes_Cpu Nes_Fme7_Apu Nes_Namco_Apu Nes_Oscs \
	Nes_Vrc6_Apu Nsfe_Emu Nsf_Emu Nes_Fds_Apu Nes_Vrc7_Apu Sap_Apu Sap_Cpu Sap_Emu Sms_Apu Snes_Spc Spc_Cpu \
	Spc_Dsp Spc_Emu Spc_Filter Vgm_Emu Vgm_Emu_Impl Ym2413_Emu Ym2612_Nuked
AC_CXX := $(addprefix $(ADL)/src/,$(addsuffix .cpp,$(ADL_CXX_NAMES))) $(addprefix $(GME)/src/,$(addsuffix .cpp,$(GME_CXX_NAMES)))
AC_C := $(addprefix $(ADL)/src/,$(addsuffix .c,$(ADL_C_NAMES))) $(GME)/src/ext/emu2413.c
AC_DEFS := -DENABLE_END_SILENCE_SKIPPING -DBWMIDI_DISABLE_XMI_SUPPORT -DADLMIDI_DISABLE_OPAL_EMULATOR \
	-DADLMIDI_DISABLE_JAVA_EMULATOR -DADLMIDI_DISABLE_ESFMU_EMULATOR -DADLMIDI_DISABLE_MAME_OPL2_EMULATOR \
	-DADLMIDI_DISABLE_YMFM_EMULATOR -DSPC_ISOLATED_ECHO_BUFFER -DSPC_MORE_ACCURACY -D_REENTRANT -D_USE_MATH_DEFINES \
	-DHAVE_ZLIB_H -DBLARGG_LITTLE_ENDIAN=1 -DVGM_YM2612_NUKED
AC_INCS := -I$(ADL)/include -I$(ADL)/src -I$(GME)/include -I$(GME)/src -I$(FI)/Source/3rdParty/ZLib

# the C files of the tree that are not SDL's: the libraries above, miniz (the
# core reads its zips with it) and the PGE file library's UTF converter
XT_C_SRCS := $(FI_ZLIB) $(FI_PNG) $(LZ4_SRCS) $(MBED_SRCS) $(3P)/PGE_File_Formats/src/ConvertUTF_PGEFF.c \
	$(XT)/lib/miniz/src/miniz.c $(XT)/lib/miniz/src/miniz_tdef.c $(XT)/lib/miniz/src/miniz_tinfl.c \
	$(XT)/lib/miniz/src/miniz_zip.c $(MX_C) $(AC_C)

# ---- the engine: upstream's CMakeLists.txt THEXTECH_SRC, in the build the
# core wants: the SDL 2 port with SDL's renderer (no OpenGL), the Luna
# autocode scripts the episodes use, no editor, no network play, no Lua, no
# TrueType fonts, no audio effects (sound is mixed by the core, below)
XT_NAMES := $(shell cat xt-sources.txt)
XT_SRCS := $(addprefix $(XT)/,$(XT_NAMES))
# every C++ file of the tree
XT_CXX_ALL := $(XT_SRCS) $(PGEFL_SRCS) $(LIBS_SRCS) $(FI_CXX) $(AC_CXX)

# As upstream's CMake configures it for the SDL 2 port, with:
#   CORE_EVERYTHING_SDL   the SDL 2 window, renderer, events and controls
#   THEXTECH_FIXED_POINT  the game's logic in fixed point (upstream's default)
#   THEXTECH_DISABLE_SDL_LOCALE  no language read from the host's environment:
#                         the language is the project's setting
#   NO_FILE_LOGGING       no log file; the log goes nowhere (the user folder
#                         is in the machine's memory in any case)
#   DISABLE_XTECH_BUILD_DATE  the build's date is not in the program
#   CHIMERA_CORE          the patches' own switch (patches/)
XT_DEFS := -DCORE_EVERYTHING_SDL -DSDLRPOXY_SDL2 -DTHEXTECH_FIXED_POINT -DTHEXTECH_ENABLE_LUNA_AUTOCODE \
	-DTHEXTECH_DISABLE_SDL_LOCALE -DNO_FILE_LOGGING -DDISABLE_XTECH_BUILD_DATE -DTHEXTECH_WORDSIZE=64 \
	-DINI_PROCESSING_USE_MDX_PARSER -DPGE_USE_ARCHIVES -DPGE_FILES_PRESENT -DPGEFL_ENABLE_RWOPS \
	-DPGE_NO_THREADING -DTHEXTECH_ENABLE_EDITOR  \
	-DTHEXTECH_VERSION_1=1 -DTHEXTECH_VERSION_2=8 -DTHEXTECH_VERSION_3=0 -DTHEXTECH_VERSION_4=0 \
	-DTHEXTECH_VERSION_REL=-dev '-DMOONDUST_LOGGER_FILENAME_PREFIX="TheXTech"' \
	'-DTHEXTECH_DIRECTORY_PREFIX="TheXTech"' \
	-DCHIMERA_CORE -DMBEDISO_BIG_ENDIAN=0
XT_INCS := -I. -I$(3P)/PGE_File_Formats -I$(3P)/PGE_File_Formats/src -I. -I$(INC_DIR) -I$(INC_DIR)/xt -I$(XT) -I$(XT)/src -I$(XT)/lib -I$(3P) -I$(XT)/lib/Allocator -I$(XT)/lib/fmt \
	-I$(XT)/lib/md5 -I$(XT)/lib/sdl_proxy -I$(3P)/DirManager/include -I$(3P)/IniProcessor/include \
	-I$(3P)/FileMapper/include -I$(3P)/mbediso/include -I$(3P)/lz4/lib -I$(FI)/Source -I$(SDL)/include -I$(MX)/include -I$(MX)/src
LZ4_INC := $(3P)/lz4/lib
XT_CXXFLAGS_COMMON := -std=gnu++14 -include string.h -include stdint.h -include xtech-compat.h -O2 -ffp-contract=off -w $(NO_BUILTIN_MATH) $(XT_DEFS) $(FI_DEFS) $(FI_INCS) $(XT_INCS)
LIB_CFLAGS_COMMON := -std=gnu11 -O2 -w $(MX_DEFS) $(MX_INCS) -ffp-contract=off $(NO_BUILTIN_MATH) $(FI_DEFS) $(FI_INCS) -I$(LZ4_INC) \
	-I$(3P)/mbediso/src -I$(3P)/mbediso/include -I$(3P)/PGE_File_Formats -I$(XT)/lib/miniz/include -DMBEDISO_BIG_ENDIAN=0

# ---- the core
CORE_C_NAMES := xtech-files seams detmath wbx-entry coro
CORE_CXX_NAMES := xtech-driver xtech-input game-state
CORE_HDRS := xtech-driver.h xtech-input.h coro.h
CORE_CFLAGS_COMMON := -std=gnu11 -O2 -I$(INC_DIR) -I$(SDL)/include -I$(XT)/lib/miniz/include -DCHIMERA_CORE
CORE_CXXFLAGS_COMMON := $(XT_CXXFLAGS_COMMON)

# ---- the calls the core answers itself
WRAPS := fopen fopen64 SDL_RWFromFile open open64 opendir readdir readdir64 closedir mkdir rmdir unlink remove rename access stat lstat \
	stat64 lstat64 getcwd getpwuid getenv time localtime SDL_GetPerformanceCounter \
	SDL_GetPerformanceFrequency SDL_GetTicks SDL_GetTicks64 SDL_Delay SDL_Init SDL_InitSubSystem \
	SDL_OpenAudioDevice SDL_OpenAudio SDL_PauseAudioDevice SDL_PauseAudio SDL_CloseAudioDevice SDL_CloseAudio \
	SDL_LockAudio SDL_UnlockAudio SDL_LockAudioDevice SDL_UnlockAudioDevice SDL_CreateThread \
	SDL_CreateRenderer SDL_RenderPresent $(MATH_FUNCS)
WRAP_FLAGS := $(foreach w,$(WRAPS),-Wl,--wrap=$(w))

# the patch series goes onto the submodule before anything of the engine builds
PATCH_STAMP := $(ROOT)/build/patches.stamp
$(PATCH_STAMP): $(wildcard $(ROOT)/patches/*.patch) apply-patches.sh
	sh apply-patches.sh
	@mkdir -p $(dir $@)
	@touch $@

# The engine includes <SDL2/SDL.h>: a directory (INC_DIR) that has SDL's
# headers under SDL2/
SDL_HDRS := $(wildcard $(SDL)/include/*.h)
$(INC_DIR)/SDL2/.stamp: $(SDL_HDRS) $(3P)/SDL-Mixer-X/include/SDL_mixer.h
	@mkdir -p $(INC_DIR)/SDL2
	cp $(SDL_HDRS) $(INC_DIR)/SDL2/
	cp $(3P)/SDL-Mixer-X/include/SDL_mixer.h $(INC_DIR)/SDL2/
	sed 's|\.\./SDL_mixer.h|SDL_mixer.h|' $(3P)/SDL-Mixer-X/include/SDL_mixer_ext/SDL_mixer_ext.h > $(INC_DIR)/SDL2/SDL_mixer_ext.h
	@touch $@

SDL_CFLAGS_COMMON := -O2 -fno-strict-aliasing $(SDL_DEFS) -I$(SDL)/include

# the version the engine prints, fixed (upstream's CMake asks git)
$(INC_DIR)/xt/git_version.h: sources.mk
	@mkdir -p $(dir $@)
	printf '#define GIT_VERSION "d963c731"\n#define GIT_BRANCH "chimera"\n#define GIT_DATE "2026-11-17"\n' > $@

# Every object depends on the flags it was built with: a change to them
# rebuilds it.
define flags_stamp
$(shell mkdir -p $(1); printf '%s\n' '$(2)' | cmp -s - $(1)/flags || printf '%s\n' '$(2)' > $(1)/flags)
endef
