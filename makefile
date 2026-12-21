# Developer's makefile for building Lua
# see luaconf.h for further customization

# == CHANGE THE SETTINGS BELOW TO SUIT YOUR ENVIRONMENT =======================

# Warnings valid for both C and C++
CWARNSCPP= \
	-Wfatal-errors \
	-Wextra \
	-Wshadow \
	-Wundef \
	-Wwrite-strings \
	-Wredundant-decls \
	-Wdisabled-optimization \
	-Wdouble-promotion \
	-Wmissing-declarations \
	-Wconversion \
        # the next warnings might be useful sometimes,
	# but usually they generate too much noise
	# -Wstrict-overflow=2 \
	# -Werror \
	# -pedantic   # warns if we use jump tables \
	# -Wformat=2 \
	# -Wcast-qual \


# Warnings for gcc, not valid for clang
CWARNGCC= \
	-Wlogical-op \
	-Wno-aggressive-loop-optimizations \


# The next warnings are neither valid nor needed for C++
CWARNSC= -Wdeclaration-after-statement \
	-Wmissing-prototypes \
	-Wnested-externs \
	-Wstrict-prototypes \
	-Wc++-compat \
	-Wold-style-definition \


CWARNS= $(CWARNSCPP) $(CWARNSC) $(CWARNGCC)

# Some useful compiler options for internal tests:
# -DLUAI_ASSERT turns on all assertions inside Lua.
# -DHARDSTACKTESTS forces a reallocation of the stack at every point where
# the stack can be reallocated.
# -DHARDMEMTESTS forces a full collection at all points where the collector
# can run.
# -DEMERGENCYGCTESTS forces an emergency collection at every single allocation.
# -DEXTERNMEMCHECK removes internal consistency checking of blocks being
# deallocated (useful when an external tool like valgrind does the check).
# -DMAXINDEXRK=k limits range of constants in RK instruction operands.
# -DLUA_COMPAT_5_3

# -pg -malign-double
# -DLUA_USE_CTYPE -DLUA_USE_APICHECK

# The following options help detect "undefined behavior"s that seldom
# create problems; some are only available in newer gcc versions. To
# use some of them, we also have to define an environment variable
# ASAN_OPTIONS="detect_invalid_pointer_pairs=2".
# -fsanitize=undefined  (you may need to add "-lubsan" to libs)
# -fsanitize=pointer-subtract -fsanitize=address -fsanitize=pointer-compare

# Test mode: Add test library, turn on asserts, redefine several
# constants ("to give some bugs a chance"), track memory use, and add
# debug information.
# TESTS= -DLUA_USER_H='"ltests.h"' -Og -g

LOCAL = $(TESTS) $(CWARNS)


# To enable Linux goodies, -DLUA_USE_LINUX
# For C89, "-std=c89 -DLUA_USE_C89"
# Note that Linux/Posix options are not compatible with C89
# (For 32-bit, add option "-m32" to MYCFLAGS and MYLDFLAGS.)
MYCFLAGS= $(LOCAL) -std=c99 -DLUA_USE_LINUX
MYLDFLAGS= -Wl,-E
MYLIBS= -ldl


CC= gcc
# (Optionally we can use -march=native -mno-avx512f.)
CFLAGS= -Wall -O2 $(MYCFLAGS) -fno-stack-protector -fno-common $(JIT_CFLAGS)
AR= ar rc
RANLIB= ranlib
RM= rm -f



# Build layout.  The default compiles the core, the standard libraries
# and the JIT runtime as ONE translation unit (onelua.c with MAKE_LIB and
# ONELUA_NOVM, see there), GCC inlining across modules, except lvm.c, which
# is its own unit: in the amalgam GCC inlined JIT entry and call helpers
# into luaV_execute and the shifted dispatch code cost the interpreter up
# to 12% in front-end bubbles (M10).  'make ONEVM=1' puts lvm.c in the
# amalgam too; 'make SEPARATE=1' compiles every file separately (upstream).
# 'make pgo' is an optional profile-guided build (see 'pgo' below).
SEPARATE=
ONEVM=

# Copy-and-patch JIT (ljit*.c).  'make JIT=0' builds the stock
# interpreter only.  With JIT=1 (default) the JIT is built when the
# toolchain probe passes (GCC on x86_64 Linux with preserve_none and
# musttail); otherwise the build silently falls back to JIT=0.
JIT= 1

# The 'lua' executable allocates with srpmalloc (rpmalloc/, single-threaded
# rpmalloc, vendored with fixes; lrpalloc.c); liblua.a keeps the C
# library's allocator.
# 'make RPMALLOC=0' builds without it.  Builds with TESTS (test library,
# sanitizers) never use it.
RPMALLOC= 1


# == END OF USER SETTINGS. NO NEED TO CHANGE ANYTHING BELOW THIS LINE =========

# ---- JIT build ----------------------------------------------------------
# Stencils (ljit_s_*.c) never inherit user CFLAGS: they are compiled with
# these fixed flags (always -O2, even in test builds) plus the -D/-U/-I
# flags of the core, so they see the same structure layouts.
STENCIL_CFLAGS= -std=gnu99 -O2 -fno-pic -fno-pie -mcmodel=small \
	-ffunction-sections -fno-ipa-icf -fno-lto \
	-fno-asynchronous-unwind-tables -fno-unwind-tables \
	-fcf-protection=none -fno-stack-protector -fno-stack-clash-protection \
	-fomit-frame-pointer -fno-jump-tables -ffp-contract=off \
	-fno-semantic-interposition -fno-exceptions -fno-strict-aliasing \
	-fno-tree-vectorize -fno-math-errno -falign-functions=1 \
	-falign-jumps=1 -falign-labels=1 -falign-loops=1 -mtune=generic \
	-fno-reorder-blocks-and-partition -march=x86-64 \
	-Wall -Wextra -Wno-unused-parameter -Werror=attributes

JIT_PROBE_SRC= __attribute__((preserve_none)) int f_(int); \
	__attribute__((preserve_none)) int g_(int x) \
	{ __attribute__((musttail)) return f_(x); }

ifeq ($(JIT),1)
ifneq ($(findstring x86_64,$(findstring linux,$(shell $(CC) -dumpmachine))x86_64),)
ifneq ($(findstring linux,$(shell $(CC) -dumpmachine)),)
ifneq ($(findstring x86_64,$(shell $(CC) -dumpmachine)),)
JIT_OK:= $(shell echo '$(JIT_PROBE_SRC)' | $(CC) -x c -c \
	-Werror=attributes -o /dev/null - >/dev/null 2>&1 && echo 1)
endif
endif
endif
endif

ifeq ($(JIT_OK),1)
JIT_CFLAGS= -DLUA_USE_JIT
JIT_S_SRC:= $(wildcard ljit_s_*.c)
JIT_S_O= $(JIT_S_SRC:.c=.base.o)
JIT_R_O:= $(patsubst %.c,%.o,$(wildcard ljit_r_*.c))
JIT_O= ljit.o $(JIT_R_O)
JIT_GEN= ljit_stencils.h
else
JIT_CFLAGS=
JIT_O=
JIT_S_O=
JIT_GEN=
endif

BOOT_T= lua_boot



LIBS = -lm

CORE_T=	liblua.a
ifeq ($(SEPARATE),)
ifeq ($(ONEVM),)
CORE_O=	onelib.o lvm.o
ONE_CFLAGS= -DONELUA_NOVM
else
CORE_O=	onelib.o
ONE_CFLAGS=
endif
AUX_O=
LIB_O=
else
CORE_O=	lapi.o lcode.o lctype.o ldebug.o ldo.o ldump.o lfunc.o lgc.o llex.o \
	lmem.o lobject.o lopcodes.o lparser.o lstate.o lstring.o ltable.o \
	ltm.o lundump.o lvm.o lzio.o ltests.o $(JIT_O)
AUX_O=	lauxlib.o
LIB_O=	lbaselib.o ldblib.o liolib.o lmathlib.o loslib.o ltablib.o lstrlib.o \
	lutf8lib.o loadlib.o lcorolib.o linit.o
endif

LUA_T=	lua
ifeq ($(RPMALLOC)/$(TESTS),1/)
RPMALLOC_O= lrpalloc.o
endif
LUA_O=	lua.o $(RPMALLOC_O)


ALL_T= $(CORE_T) $(LUA_T)
ALL_O= $(CORE_O) $(LUA_O) $(AUX_O) $(LIB_O)
ALL_A= $(CORE_T)

all:	$(ALL_T)
	touch all

o:	$(ALL_O)

a:	$(ALL_A)

$(CORE_T): $(CORE_O) $(AUX_O) $(LIB_O)
	$(RM) $@
	$(AR) $@ $^
	$(RANLIB) $@

# the amalgamation: core + libraries + JIT runtime (onelua.c lists the
# ljit_r_*.c files; check it lists all of them)
onelib.o: onelua.c $(JIT_GEN)
	$(CC) $(CFLAGS) $(PGO_CFLAGS) $(ONE_CFLAGS) -DMAKE_LIB -c onelua.c -o $@

lvm.o: lvm.c
	$(CC) $(CFLAGS) $(PGO_CFLAGS) -c lvm.c -o $@

# Optional profile-guided build of the amalgamation and lvm.o (never the
# stencils, whose code must stay exactly as compiled): 'make pgo' builds an
# instrumented 'lua', trains it on bench/*.lua, testes-jit/cases and a few
# testes files (interpreter and JIT), and rebuilds with the profile.  The
# profile lives in .pgo/; 'make clean' removes it.  A later plain 'make'
# keeps the PGO binary until a source changes.
# RECOMMENDED for speed (M14, cycles vs plain 'make', min of 5): geomean
# interpreter -8% (json -19%, mandelbrot -16%, nbody -11%, closures and
# spectralnorm -9%, heapsort/richards/sieve about -1%); JIT -3% (json -17%,
# strings -10%, binarytrees -8%, the numeric benchmarks unchanged); nothing
# slower.  It passes the upstream suite, diff, stockdiff and fuzzers.  It
# takes ~37 s and runs the binary it builds, so it is never the default.
PGO_DIR= $(CURDIR)/.pgo
PGO_TRAIN= binarytrees closures fannkuch fib heapsort json mandelbrot \
	nbody richards sieve spectralnorm strings
PGO_TESTES= strings.lua nextvar.lua sort.lua math.lua closure.lua \
	calls.lua events.lua vararg.lua tpack.lua utf8.lua pm.lua
ifeq ($(PGO),gen)
PGO_CFLAGS= -fprofile-generate -fprofile-update=single -fprofile-dir=$(PGO_DIR)
PGO_LDFLAGS= -fprofile-generate
else ifeq ($(PGO),use)
PGO_CFLAGS= -fprofile-use -fprofile-correction -fprofile-partial-training \
	-fprofile-dir=$(PGO_DIR) -Wno-missing-profile
endif

pgo:
	$(RM) -r $(PGO_DIR) $(CORE_O) $(CORE_T) $(LUA_T)
	$(MAKE) PGO=gen $(LUA_T)
	cd bench && for b in $(PGO_TRAIN); do \
	  LUA_JIT=0 timeout 60 ../$(LUA_T) $$b.lua >/dev/null || exit 1; \
	  LUA_JIT=1 timeout 60 ../$(LUA_T) $$b.lua >/dev/null || exit 1; done
	-cd testes-jit/cases 2>/dev/null && for f in [a-z]*.lua; do \
	  LUA_JIT=0 timeout 10 ../../$(LUA_T) $$f >/dev/null 2>&1; \
	  LUA_JIT_THRESHOLD=0 timeout 10 ../../$(LUA_T) $$f >/dev/null 2>&1; done
	-cd testes 2>/dev/null && for f in $(PGO_TESTES); do \
	  LUA_JIT=0 timeout 60 ../$(LUA_T) -e _port=true $$f >/dev/null 2>&1; \
	  LUA_JIT_THRESHOLD=0 timeout 60 ../$(LUA_T) -e _port=true $$f \
	    >/dev/null 2>&1; done
	$(RM) $(CORE_O) $(CORE_T) $(LUA_T)
	$(MAKE) PGO=use

ifeq ($(JIT_OK)/$(SEPARATE),1/)
JIT_R_MISSING:= $(filter-out $(shell sed -n 's/^\#include "\(ljit_r_[a-z0-9_]*\.c\)"/\1/p' onelua.c),$(wildcard ljit_r_*.c))
ifneq ($(JIT_R_MISSING),)
$(error onelua.c does not include $(JIT_R_MISSING); add it there (or use SEPARATE=1))
endif
endif

$(LUA_T): $(LUA_O) $(CORE_T)
	$(CC) -o $@ $(MYLDFLAGS) $(PGO_LDFLAGS) $(LUA_O) $(CORE_T) $(LIBS) $(MYLIBS) $(DL)

# lua.c gets lrpalloc.h through lua.h, see there; lrpalloc.c includes
# rpmalloc/srpmalloc.c and has its own flags
ifneq ($(RPMALLOC_O),)
lua.o: override CFLAGS+= -DLUA_USER_H='"lrpalloc.h"'
lua.o: lrpalloc.h
endif
lrpalloc.o: lrpalloc.c lrpalloc.h rpmalloc/srpmalloc.c rpmalloc/srpmalloc.h \
  lua.h luaconf.h lauxlib.h llimits.h
	$(CC) -std=gnu99 -O2 -Wall $(filter -m% -D% -U% -I%,$(CFLAGS)) \
	  -c lrpalloc.c -o $@


clean:
	$(RM) $(ALL_T) $(ALL_O) $(BOOT_T) ljit_stencils.h ljit*.o l*.o onelib.o \
	  *.d
	$(RM) -r $(PGO_DIR)

# bootstrap interpreter (JIT off) that runs ljitgen.lua at build time
$(BOOT_T): onelua.c
	$(CC) -std=c99 -O1 -DLUA_USE_LINUX -w -o $@ onelua.c -lm -ldl

# stencil objects: fixed flags + the core's -D/-U/-I
ljit_s_%.base.o: ljit_s_%.c ljit_stencil.h ljit_emit.h ljit.h makefile
	$(CC) $(STENCIL_CFLAGS) $(filter -D% -U% -I%,$(CFLAGS)) -MMD -MP \
	  -c $< -o $@

ljit_stencils.h: $(BOOT_T) ljitgen.lua $(JIT_S_O)
	./$(BOOT_T) ljitgen.lua -o $@ $(addprefix base:,$(JIT_S_O))

ljit.o $(JIT_R_O): ljit_stencils.h ljit.h ljit_emit.h
ljit.o: ljit_x86_64.h
ljit.o ljit_r_t2.o ljit_s_t2.base.o: ljit_t2.h
ljit.o ljit_r_rec.o ljit_s_rec.base.o: ljit_rec.h
$(ALL_O): ljit.h

# header dependencies (complete, compiler-generated; the list at the end
# of this file is upstream's and covers the core only)
override CFLAGS+= -MMD -MP
-include $(wildcard *.d)

depend:
	@$(CC) $(CFLAGS) -MM *.c

echo:
	@echo "CC = $(CC)"
	@echo "CFLAGS = $(CFLAGS)"
	@echo "AR = $(AR)"
	@echo "RANLIB = $(RANLIB)"
	@echo "RM = $(RM)"
	@echo "MYCFLAGS = $(MYCFLAGS)"
	@echo "MYLDFLAGS = $(MYLDFLAGS)"
	@echo "MYLIBS = $(MYLIBS)"
	@echo "DL = $(DL)"

$(ALL_O): makefile ltests.h

# DO NOT EDIT
# automatically made with 'gcc -MM l*.c'

lapi.o: lapi.c lprefix.h lua.h luaconf.h lapi.h llimits.h lstate.h \
 lobject.h ltm.h lzio.h lmem.h ldebug.h ldo.h lfunc.h lgc.h lstring.h \
 ltable.h lundump.h lvm.h
lauxlib.o: lauxlib.c lprefix.h lua.h luaconf.h lauxlib.h llimits.h
lbaselib.o: lbaselib.c lprefix.h lua.h luaconf.h lauxlib.h lualib.h \
 llimits.h
lcode.o: lcode.c lprefix.h lua.h luaconf.h lcode.h llex.h lobject.h \
 llimits.h lzio.h lmem.h lopcodes.h lparser.h ldebug.h lstate.h ltm.h \
 ldo.h lgc.h lstring.h ltable.h lvm.h lopnames.h
lcorolib.o: lcorolib.c lprefix.h lua.h luaconf.h lauxlib.h lualib.h \
 llimits.h
lctype.o: lctype.c lprefix.h lctype.h lua.h luaconf.h llimits.h
ldblib.o: ldblib.c lprefix.h lua.h luaconf.h lauxlib.h lualib.h llimits.h
ldebug.o: ldebug.c lprefix.h lua.h luaconf.h lapi.h llimits.h lstate.h \
 lobject.h ltm.h lzio.h lmem.h lcode.h llex.h lopcodes.h lparser.h \
 ldebug.h ldo.h lfunc.h lstring.h lgc.h ltable.h lvm.h
ldo.o: ldo.c lprefix.h lua.h luaconf.h lapi.h llimits.h lstate.h \
 lobject.h ltm.h lzio.h lmem.h ldebug.h ldo.h lfunc.h lgc.h lopcodes.h \
 lparser.h lstring.h ltable.h lundump.h lvm.h
ldump.o: ldump.c lprefix.h lua.h luaconf.h lapi.h llimits.h lstate.h \
 lobject.h ltm.h lzio.h lmem.h lgc.h ltable.h lundump.h
lfunc.o: lfunc.c lprefix.h lua.h luaconf.h ldebug.h lstate.h lobject.h \
 llimits.h ltm.h lzio.h lmem.h ldo.h lfunc.h lgc.h
lgc.o: lgc.c lprefix.h lua.h luaconf.h ldebug.h lstate.h lobject.h \
 llimits.h ltm.h lzio.h lmem.h ldo.h lfunc.h lgc.h lstring.h ltable.h
linit.o: linit.c lprefix.h lua.h luaconf.h lualib.h lauxlib.h llimits.h
liolib.o: liolib.c lprefix.h lua.h luaconf.h lauxlib.h lualib.h llimits.h
llex.o: llex.c lprefix.h lua.h luaconf.h lctype.h llimits.h ldebug.h \
 lstate.h lobject.h ltm.h lzio.h lmem.h ldo.h lgc.h llex.h lparser.h \
 lstring.h ltable.h
lmathlib.o: lmathlib.c lprefix.h lua.h luaconf.h lauxlib.h lualib.h \
 llimits.h
lmem.o: lmem.c lprefix.h lua.h luaconf.h ldebug.h lstate.h lobject.h \
 llimits.h ltm.h lzio.h lmem.h ldo.h lgc.h
loadlib.o: loadlib.c lprefix.h lua.h luaconf.h lauxlib.h lualib.h \
 llimits.h
lobject.o: lobject.c lprefix.h lua.h luaconf.h lctype.h llimits.h \
 ldebug.h lstate.h lobject.h ltm.h lzio.h lmem.h ldo.h lstring.h lgc.h \
 lvm.h
lopcodes.o: lopcodes.c lprefix.h lopcodes.h llimits.h lua.h luaconf.h \
 lobject.h
loslib.o: loslib.c lprefix.h lua.h luaconf.h lauxlib.h lualib.h llimits.h
lparser.o: lparser.c lprefix.h lua.h luaconf.h lcode.h llex.h lobject.h \
 llimits.h lzio.h lmem.h lopcodes.h lparser.h ldebug.h lstate.h ltm.h \
 ldo.h lfunc.h lstring.h lgc.h ltable.h
lstate.o: lstate.c lprefix.h lua.h luaconf.h lapi.h llimits.h lstate.h \
 lobject.h ltm.h lzio.h lmem.h ldebug.h ldo.h lfunc.h lgc.h llex.h \
 lstring.h ltable.h
lstring.o: lstring.c lprefix.h lua.h luaconf.h ldebug.h lstate.h \
 lobject.h llimits.h ltm.h lzio.h lmem.h ldo.h lstring.h lgc.h
lstrlib.o: lstrlib.c lprefix.h lua.h luaconf.h lauxlib.h lualib.h \
 llimits.h
ltable.o: ltable.c lprefix.h lua.h luaconf.h ldebug.h lstate.h lobject.h \
 llimits.h ltm.h lzio.h lmem.h ldo.h lgc.h lstring.h ltable.h lvm.h
ltablib.o: ltablib.c lprefix.h lua.h luaconf.h lauxlib.h lualib.h \
 llimits.h
ltests.o: ltests.c lprefix.h lua.h luaconf.h lapi.h llimits.h lstate.h \
 lobject.h ltm.h lzio.h lmem.h lauxlib.h lcode.h llex.h lopcodes.h \
 lparser.h lctype.h ldebug.h ldo.h lfunc.h lopnames.h lstring.h lgc.h \
 ltable.h lualib.h
ltm.o: ltm.c lprefix.h lua.h luaconf.h ldebug.h lstate.h lobject.h \
 llimits.h ltm.h lzio.h lmem.h ldo.h lgc.h lstring.h ltable.h lvm.h
lua.o: lua.c lprefix.h lua.h luaconf.h lauxlib.h lualib.h llimits.h
lundump.o: lundump.c lprefix.h lua.h luaconf.h ldebug.h lstate.h \
 lobject.h llimits.h ltm.h lzio.h lmem.h ldo.h lfunc.h lstring.h lgc.h \
 ltable.h lundump.h
lutf8lib.o: lutf8lib.c lprefix.h lua.h luaconf.h lauxlib.h lualib.h \
 llimits.h
lvm.o: lvm.c lprefix.h lua.h luaconf.h lapi.h llimits.h lstate.h \
 lobject.h ltm.h lzio.h lmem.h ldebug.h ldo.h lfunc.h lgc.h lopcodes.h \
 lstring.h ltable.h lvm.h ljumptab.h
lzio.o: lzio.c lprefix.h lua.h luaconf.h lapi.h llimits.h lstate.h \
 lobject.h ltm.h lzio.h lmem.h

# (end of Makefile)
