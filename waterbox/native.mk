# native.mk - the native reference: the same SDL, library, engine and core
# sources as guest.mk, built for the host, plus the two harnesses (run-native
# drives the exports directly; run-wbx drives core.wbx through the miniBox
# host exactly as the frontend does). Objects land in build/native.
#
# Usage: make -f native.mk -j$(nproc) [MB=<miniBox checkout>]

.DEFAULT_GOAL := all
include sources.mk

B := $(ROOT)/build/native
MBINCS := -Inative-shim -I$(MB)/source/guest/include -I$(MB)/extern/jsmn

SDL_CFLAGS := $(SDL_CFLAGS_COMMON) $(SDL_WARN)
LIB_CFLAGS := $(LIB_CFLAGS_COMMON)
XT_CXXFLAGS := $(XT_CXXFLAGS_COMMON)
CORE_CFLAGS := $(CORE_CFLAGS_COMMON) $(MBINCS) -I. -Wall
CORE_CXXFLAGS := $(CORE_CXXFLAGS_COMMON) $(MBINCS) -I. -Wall -Wno-unused-function -w

$(call flags_stamp,$(B),$(SDL_CFLAGS) | $(LIB_CFLAGS) | $(XT_CXXFLAGS) | $(CORE_CFLAGS) | $(CORE_CXXFLAGS))

SDL_OBJS := $(patsubst $(SDL)/%.c,$(B)/sdl/%.o,$(SDL_SRCS))
XTC_OBJS := $(patsubst $(XT)/%.c,$(B)/xtc/%.o,$(XT_C_SRCS))
XT_OBJS := $(patsubst $(XT)/%.cpp,$(B)/xt/%.o,$(XT_CXX_ALL))
CORE_OBJS := $(addprefix $(B)/core/,$(addsuffix .o,$(CORE_C_NAMES) $(CORE_CXX_NAMES)))

all: $(B)/run-native $(B)/run-wbx

PRE := $(PATCH_STAMP) $(INC_DIR)/SDL2/.stamp $(INC_DIR)/xt/git_version.h $(B)/flags

$(B)/sdl/%.o: $(SDL)/%.c $(INC_DIR)/SDL2/.stamp $(B)/flags
	@mkdir -p $(dir $@)
	gcc $(SDL_CFLAGS) -c -o $@ $<

# SDL's audio converters pick SSE2 or the scalar ones by asking the CPU, which
# SDL_CPUINFO_DISABLED answers no to: the scalar ones are built in (the same in both
# builds and on every CPU)
$(B)/sdl/src/audio/SDL_audiotypecvt.o: SDL_CFLAGS += -U__SSE2__

# libADLMIDI and libgme: their own defines and include paths
$(B)/xtc/3rdparty/AudioCodecs/%.o: $(XT)/3rdparty/AudioCodecs/%.c $(B)/flags
	@mkdir -p $(dir $@)
	gcc $(LIB_CFLAGS) $(AC_DEFS) $(AC_INCS) -c -o $@ $<

$(B)/xt/3rdparty/AudioCodecs/%.o: $(XT)/3rdparty/AudioCodecs/%.cpp $(PRE)
	@mkdir -p $(dir $@)
	g++ $(XT_CXXFLAGS) $(AC_DEFS) $(AC_INCS) -c -o $@ $<

$(B)/xtc/%.o: $(XT)/%.c $(B)/flags
	@mkdir -p $(dir $@)
	gcc $(LIB_CFLAGS) -c -o $@ $<

$(B)/xt/%.o: $(XT)/%.cpp $(PRE)
	@mkdir -p $(dir $@)
	g++ $(XT_CXXFLAGS) -c -o $@ $<

# the engine's main, under the name the driver calls
$(B)/xt/src/main.o: $(XT)/src/main.cpp $(PRE)
	@mkdir -p $(dir $@)
	g++ $(XT_CXXFLAGS) -Dmain=thextech_main -c -o $@ $<

$(B)/core/%.o: %.c $(CORE_HDRS) $(PRE)
	@mkdir -p $(dir $@)
	gcc $(CORE_CFLAGS) -c -o $@ $<

$(B)/core/%.o: %.cpp $(CORE_HDRS) $(PRE)
	@mkdir -p $(dir $@)
	g++ $(CORE_CXXFLAGS) -c -o $@ $<

$(B)/core/run-native.o: run-native.c gate-harness.h xtech-driver.h $(B)/flags
	@mkdir -p $(dir $@)
	gcc -O2 -Wall -DGATE_NATIVE -I. -c -o $@ $<

$(B)/run-native: $(CORE_OBJS) $(XT_OBJS) $(XTC_OBJS) $(SDL_OBJS) $(B)/core/run-native.o
	g++ -o $@ $^ $(WRAP_FLAGS) -lm

# run-wbx links the miniBox host library
MBHOST := $(MB)/build/meson-linux/source/host
$(B)/run-wbx: run-wbx.c gate-harness.h xtech-driver.h $(B)/flags
	gcc -O2 -Wall -I. -I$(MB)/source/host -o $@ run-wbx.c $(MBHOST)/libminiboxhost.so -Wl,-rpath,$(MBHOST)

clean:
	rm -rf $(B)

.PHONY: all clean
