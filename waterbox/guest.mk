# guest.mk - core.wbx: the same SDL, library, engine and core sources as
# native.mk, built with miniBox's musl/libstdc++ guest toolchain (the engine
# is C++) and linked at the guest base. Objects land in build/guest; core.wbx
# is checked by miniBox's check-wbx.sh (no thread-local storage, no %fs, no
# red zone) before it counts as built.
#
# Needs miniBox built WITH the C++ guest toolchain:
#   meson setup <miniBox>/build/meson-cpp <miniBox> -Dguest_cpp=true && ninja -C <miniBox>/build/meson-cpp
#
# Usage: make -f guest.mk -j$(nproc) [MB=<miniBox checkout>]

.DEFAULT_GOAL := all
include sources.mk

B      := $(ROOT)/build/guest
MBUILD := $(MB)/build/meson-cpp
SR     := $(MBUILD)/guest-sysroot
GCCVER := $(shell gcc -dumpfullversion)
# the system's compilers over the guest sysroot, through its specs (musl's
# headers and start files, -mno-red-zone), as the DOSBox-X core's cross file
CC     := gcc -specs $(SR)/lib/musl-gcc.specs
CXX    := g++ -specs $(SR)/lib/musl-gcc.specs

# BizHawk waterbox's frozen guest flags, as miniBox's source/guest/meson.build
# gives them to a guest. A game core is built for x86_64 only (owner,
# 2026-11-07), with the flags x86_64 has always had.
ARCH := $(shell uname -m)
CPUFLAGS := -mcmodel=large -mno-red-zone -fcf-protection=none
WBFLAGS := -fvisibility=hidden $(CPUFLAGS) -mstack-protector-guard=global \
	-fno-stack-protector -fno-pic -fno-pie -DNDEBUG -DCHIMERA_GUEST
MBINCS := -I$(MB)/extern/emulibc -I$(MB)/source/guest/include -I$(MB)/extern/jsmn
CXXINCS := -I$(SR)/include/c++/$(GCCVER) -I$(SR)/include/c++/$(GCCVER)/$(ARCH)-linux-musl

SDL_CFLAGS := $(WBFLAGS) $(SDL_CFLAGS_COMMON) $(SDL_WARN)
LIB_CFLAGS := $(WBFLAGS) $(LIB_CFLAGS_COMMON)
XT_CXXFLAGS := $(WBFLAGS) $(XT_CXXFLAGS_COMMON) $(CXXINCS) -fexceptions
CORE_CFLAGS := $(WBFLAGS) $(CORE_CFLAGS_COMMON) $(MBINCS) -I. -Wall
CORE_CXXFLAGS := $(WBFLAGS) $(CORE_CXXFLAGS_COMMON) $(CXXINCS) $(MBINCS) -I. -fexceptions -Wall -Wno-unused-function -w

$(call flags_stamp,$(B),$(CC) | $(CXX) | $(SDL_CFLAGS) | $(LIB_CFLAGS) | $(XT_CXXFLAGS) | $(CORE_CFLAGS) | $(CORE_CXXFLAGS))

SDL_OBJS := $(patsubst $(SDL)/%.c,$(B)/sdl/%.o,$(SDL_SRCS))
XTC_OBJS := $(patsubst $(XT)/%.c,$(B)/xtc/%.o,$(XT_C_SRCS))
XT_OBJS := $(patsubst $(XT)/%.cpp,$(B)/xt/%.o,$(XT_CXX_ALL))
CORE_OBJS := $(addprefix $(B)/core/,$(addsuffix .o,$(CORE_C_NAMES) $(CORE_CXX_NAMES)))

all: $(B)/core.wbx

PRE := $(PATCH_STAMP) $(INC_DIR)/SDL2/.stamp $(INC_DIR)/xt/git_version.h $(B)/flags

$(SR)/lib/libstdc++.a:
	@echo "miniBox's C++ guest toolchain is missing: $(SR)" >&2
	@echo "build it: meson setup $(MBUILD) $(MB) -Dguest_cpp=true && ninja -C $(MBUILD)" >&2
	@false

$(B)/sdl/%.o: $(SDL)/%.c $(INC_DIR)/SDL2/.stamp $(B)/flags | $(SR)/lib/libstdc++.a
	@mkdir -p $(dir $@)
	$(CC) $(SDL_CFLAGS) -c -o $@ $<

# SDL's audio converters pick SSE2 or the scalar ones by asking the CPU, which
# SDL_CPUINFO_DISABLED answers no to: the scalar ones are built in (the same in both
# builds and on every CPU)
$(B)/sdl/src/audio/SDL_audiotypecvt.o: SDL_CFLAGS += -U__SSE2__

# libADLMIDI and libgme: their own defines and include paths
$(B)/xtc/3rdparty/AudioCodecs/%.o: $(XT)/3rdparty/AudioCodecs/%.c $(B)/flags | $(SR)/lib/libstdc++.a
	@mkdir -p $(dir $@)
	$(CC) $(LIB_CFLAGS) $(AC_DEFS) $(AC_INCS) -c -o $@ $<

$(B)/xt/3rdparty/AudioCodecs/%.o: $(XT)/3rdparty/AudioCodecs/%.cpp $(PRE) | $(SR)/lib/libstdc++.a
	@mkdir -p $(dir $@)
	$(CXX) $(XT_CXXFLAGS) $(AC_DEFS) $(AC_INCS) -c -o $@ $<

$(B)/xtc/%.o: $(XT)/%.c $(B)/flags | $(SR)/lib/libstdc++.a
	@mkdir -p $(dir $@)
	$(CC) $(LIB_CFLAGS) -c -o $@ $<

$(B)/xt/%.o: $(XT)/%.cpp $(PRE) | $(SR)/lib/libstdc++.a
	@mkdir -p $(dir $@)
	$(CXX) $(XT_CXXFLAGS) -c -o $@ $<

# the engine's main, under the name the driver calls
$(B)/xt/src/main.o: $(XT)/src/main.cpp $(PRE) | $(SR)/lib/libstdc++.a
	@mkdir -p $(dir $@)
	$(CXX) $(XT_CXXFLAGS) -Dmain=thextech_main -c -o $@ $<

$(B)/core/%.o: %.c $(CORE_HDRS) $(PRE) | $(SR)/lib/libstdc++.a
	@mkdir -p $(dir $@)
	$(CC) $(CORE_CFLAGS) -c -o $@ $<

$(B)/core/%.o: %.cpp $(CORE_HDRS) $(PRE) | $(SR)/lib/libstdc++.a
	@mkdir -p $(dir $@)
	$(CXX) $(CORE_CXXFLAGS) -c -o $@ $<

# the guest kit's link recipe (the DOSBox-X core's): the large code model's
# --no-relax, the weak pthread pulls libgcc_eh needs, cxxglue for the unwinder
$(B)/core.wbx: $(CORE_OBJS) $(XT_OBJS) $(XTC_OBJS) $(SDL_OBJS)
	$(CXX) -static -no-pie -Wl,--eh-frame-hdr -Wl,-O2 -Wl,--no-relax -Wl,--strip-debug -Wl,-z,stack-size=8388608 \
		-T $(MB)/source/guest/linkscript.T \
		-Wl,-u,pthread_once -Wl,-u,pthread_cond_wait -Wl,-u,pthread_cond_broadcast -Wl,-u,pthread_key_create \
		-o $@.tmp $^ $(MBUILD)/source/guest/cxxglue.c.o $(MBUILD)/source/guest/emulibc.c.o $(WRAP_FLAGS) \
		-L$(SR)/lib -lstdc++ -lm -lgcc -lgcc_eh -lc
	sh $(MB)/source/guest/check-wbx.sh $@.tmp
	mv $@.tmp $@

clean:
	rm -rf $(B)

.PHONY: all clean
