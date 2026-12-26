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
# x86_64 only: the CPUs that the build runs on.  x86-64-v3 is Haswell (2013),
# Zen (2017) and newer; 'make MARCH=x86-64' is for all of them.  An -march in
# MYCFLAGS wins.
MARCH= x86-64-v3
CFLAGS= -Wall -O2 $(LTO_CFLAGS) $(MARCH_CFLAGS) $(PGO_CFLAGS) $(MYCFLAGS) -fno-stack-protector -fno-common $(JIT_CFLAGS)
AR= ar rc
RANLIB= ranlib
RM= rm -f

# Copy-and-patch JIT (ljit*.c).  With JIT=1 (default) it is built when
# the toolchain probe below passes (Linux: GCC on x86_64, arm64 or riscv64,
# clang on the first two; Windows: MinGW GCC on x86_64); otherwise, and with
# 'make JIT=0', the build is the plain interpreter.  A single-file build
# (onelua.c) with the JIT is not supported.
JIT= 1

# The 'lua' executable has its own allocator (lrpalloc.c, single-threaded,
# written for Lua after rpmalloc); liblua.a keeps the C
# library's allocator.
# 'make RPMALLOC=0' builds without it.  Builds with TESTS (test library,
# sanitizers) never use it.
RPMALLOC= 1

# Link-time optimization at -O3 when the JIT is built (an -O or -fno-lto
# in MYCFLAGS wins); not for TESTS builds.  The objects also hold normal
# code, so liblua.a links without LTO too.  'make LTO=0' is without both.
LTO= 1



# == END OF USER SETTINGS. NO NEED TO CHANGE ANYTHING BELOW THIS LINE =========

# What the JIT needs to know of each machine; the rest is in ljit_<machine>.h
# and ljitgen_<machine>.lua.
# PROBE: the macro of the compiler and the attribute of the stencils;
# SFLAGS: flags of the stencils (GCC would align short loops, which the copies are not)
JIT_PROBE_x86_64= __x86_64__ __attribute__((preserve_none))
JIT_SFLAGS_x86_64= -mcmodel=small -fcf-protection=none -march=$(MARCH) \
	$(if $(CLANG),,-mtune-ctrl=^align_tight_loops)
JIT_SFLAGS_clang_x86_64= $(JIT_SFLAGS_x86_64)
JIT_SFLAGS_windows_x86_64= $(JIT_SFLAGS_x86_64) -mno-red-zone -fno-ident
JIT_PROBE_aarch64= __aarch64__ __attribute__((preserve_none))
# (cse-follow-jumps forwards the three argument registers only to a part of
# the uses, and the rest gets copies of them, which stay to the end; x18
# belongs to some systems; the other erratum is in ljitgen_arm64.lua)
JIT_SFLAGS_aarch64= -mcmodel=small -mbranch-protection=none -march=armv8-a \
	-fno-cse-follow-jumps -ffixed-x18 -mfix-cortex-a53-835769
JIT_SFLAGS_clang_aarch64= $(filter-out -fno-cse%,$(JIT_SFLAGS_aarch64))

# (without explicit-relocs both halves of an address stay together)
JIT_PROBE_riscv64= __riscv_float_abi_double
JIT_SFLAGS_riscv64= -mcmodel=medany -march=rv64g -mabi=lp64d -mno-relax \
	-mno-explicit-relocs -msmall-data-limit=0 -fno-cse-follow-jumps

# toolchain probe: GCC or clang for a system and a machine we know, 64-bit
# and little-endian, with musttail; not Intel's clang, which was never tried
# and has fast arithmetic by default (ljit.h checks the rest: C, longjmp errors)
JIT_PROBE_SRC= \#if !defined(__GNUC__) || defined(__INTEL_LLVM_COMPILER) || \
	!defined($(word 1,$(JIT_PROBE))) || \
	!(defined(__linux__) || defined(_WIN64)) || \
	__SIZEOF_POINTER__ != 8 || __BYTE_ORDER__ != __ORDER_LITTLE_ENDIAN__\n\#error\n\#endif\n \
	$(word 2,$(JIT_PROBE)) int f_(int); \
	$(word 2,$(JIT_PROBE)) int g_(int x) \
	{ __attribute__((musttail)) return f_(x); }

ifneq ($(findstring __clang__,$(shell $(CC) -dM -E -x c /dev/null 2>/dev/null)),)
CLANG= clang_
CWARNGCC=
endif

MACHINE:= $(shell $(CC) -dumpmachine 2>/dev/null)
ifneq ($(findstring mingw,$(MACHINE)),)
JIT_CC= $(CLANG)windows_
MYCFLAGS= $(LOCAL) -std=gnu99
MYLDFLAGS=
MYLIBS=
LUA_T= lua.exe
else
JIT_CC= $(CLANG)
LUA_T= lua
ifneq ($(findstring apple,$(MACHINE)),)  # (macOS: the interpreter)
MYCFLAGS= $(LOCAL) -std=gnu99 -DLUA_USE_POSIX -DLUA_USE_DLOPEN
MYLDFLAGS=
MYLIBS=
endif
endif

ifneq ($(filter x86_64-%,$(MACHINE)),)
# (results must stay those of a CPU without fused multiply-add)
MARCH_CFLAGS= $(addprefix -march=,$(MARCH)) -ffp-contract=off
endif

ifeq ($(JIT),1)
JIT_ARCH:= $(firstword $(subst -, ,$(MACHINE)))
JIT_PROBE= $(JIT_PROBE_$(JIT_ARCH))
endif
ifneq ($(and $(JIT_PROBE),$(JIT_SFLAGS_$(JIT_CC)$(JIT_ARCH))),)
JIT_OK:= $(shell printf '$(JIT_PROBE_SRC)' | $(CC) -x c -c \
	-Werror=attributes -o /dev/null - >/dev/null 2>&1 && echo 1)
endif

ifeq ($(JIT_OK),1)
# (stock Lua is C99, where GCC forms no fused multiply-add)
JIT_CFLAGS= -DLUA_USE_JIT -ffp-contract=off
# (one place for each string of a single character, see tr_schar; ltests.h has
# its own size)
ifeq ($(findstring ltests,$(TESTS)),)
JIT_CFLAGS+= -DSTRCACHE_N=128 -DSTRCACHE_M=2
endif
ifneq ($(findstring mingw,$(MACHINE)),)
# longjmp must not unwind the stack: compiled code has no tables for that.
# The stencil objects become ELF files.
JIT_CFLAGS+= -D__USE_MINGW_SETJMP_NON_SEH -mno-red-zone
STENCIL_ELF= $(shell $(CC) -print-prog-name=objcopy) -O elf64-x86-64 \
	--rename-section .rdata=.rodata $@ && ./lua_boot ljitgen_pe.lua $@
endif
JIT_O:= ljit.o ljit_v.o $(patsubst %.c,%.o,$(wildcard ljit_r_*.c))
JIT_S_O:= $(patsubst %.c,%.o,$(sort $(wildcard ljit_s_*.c)))
lapi.o lobject.o: override CFLAGS+= -include ljit_inline.h -DINLINE_$(*F)
ifeq ($(JIT_ARCH),riscv64)
# compiled code has no landing pads: no object may say that all has them
ljit.o: override CFLAGS+= -fcf-protection=none
endif
ifeq ($(LTO)/$(TESTS),1/)
LTO_INLINE= --param=inline-unit-growth=400
# (functions start on a line of the cache: 0.5% less time for 22 KB)
LTO_CFLAGS= -O3 -fno-plt -falign-functions=64 -flto=auto -ffat-lto-objects \
	$(LTO_INLINE)
LTO_LDFLAGS= -flto=auto $(LTO_INLINE) -Wno-stringop-overflow
ifneq ($(CLANG),)  # (only ELF objects are of both kinds, and lld links them)
LTO_LDFLAGS= $(if $(and $(findstring linux,$(MACHINE)), \
	$(findstring /,$(shell $(CC) -print-prog-name=ld.lld))), \
	-flto=thin -ffat-lto-objects -fuse-ld=lld)
LTO_CFLAGS= -O3 $(filter -flto% -ffat%,$(LTO_LDFLAGS))
endif
ifeq ($(CLANG),)
# What runs with the program is inlined more than by default, and as
# ljit_inline.h says: 5% fewer instructions in everyday programs for 500 KB.
INLINE_O= lapi.o lauxlib.o lbaselib.o lcorolib.o ldo.o lfunc.o lgc.o lmem.o \
	lobject.o lstring.o lstrlib.o ltable.o ltablib.o ltm.o lvm.o \
	$(addprefix ljit_r_, arith.o call.o intr.o lib.o load.o loop.o mm.o table.o)
$(INLINE_O): override CFLAGS+= --param=max-inline-insns-auto=100 \
	--param=max-inline-insns-single=600 --param=inline-min-speedup=5 \
	--param=large-function-growth=400 --param=large-stack-frame-growth=5000 \
	--param=max-jump-thread-duplication-stmts=60
# (their loops are short)
ljit_r_call.o ljit_r_load.o: override CFLAGS+= -fno-tree-loop-vectorize
lauxlib.o lcorolib.o ldo.o lstring.o lstrlib.o ltable.o lvm.o: \
	override CFLAGS+= -include ljit_inline.h -DINLINE_$(*F)
endif
# ljit.c declares the functions that stencils call as data under their
# assembler names, which LTO rejects as conflicting declarations.
ljit.o: override CFLAGS+= -fno-lto
endif
endif

# Stencils (ljit_s_*.c) never inherit user CFLAGS: they are compiled with
# these fixed flags (always -O2, even in test builds) plus the -D/-U/-I
# flags of the core, so they see the same structure layouts.
# (no-array-bounds: tier 2's constants are up to three words behind a hole
# declared as a TValue)
STENCIL_CFLAGS= -std=gnu99 -O2 -fno-pic -fno-pie \
	$(JIT_SFLAGS_$(JIT_CC)$(JIT_ARCH)) -ffunction-sections -fno-lto \
	-fno-asynchronous-unwind-tables -fno-unwind-tables \
	-fno-stack-protector -fno-stack-clash-protection \
	-fomit-frame-pointer -fno-jump-tables -ffp-contract=off \
	-fno-semantic-interposition -fno-exceptions -fno-strict-aliasing \
	-fno-tree-vectorize -fno-math-errno -falign-functions=1 \
	-falign-loops=1 -mtune=generic $(STENCIL_CFLAGS_$(if $(CLANG),clang,gcc)) \
	-Wall -Wextra -Wno-unused-parameter -Wno-array-bounds -Werror=attributes
STENCIL_CFLAGS_gcc= -fno-ipa-icf -falign-jumps=1 -falign-labels=1 \
	-flive-range-shrinkage -fno-crossjumping \
	-fno-reorder-blocks-and-partition
# (a mutant may read through NULL: clang would drop the guard's test)
STENCIL_CFLAGS_clang= -fno-slp-vectorize -fno-unroll-loops \
	$(if $(findstring LUAJ_MUTATE,$(TESTS)),-fno-delete-null-pointer-checks)


LIBS = -lm

# (a profile would change which NaN 'fmod' gives: see lfmod.c)
ifneq ($(PGO_CFLAGS),)
FMOD_O= lfmod.o
override CFLAGS+= -Dfmod=luai_fmod
lfmod.o: override CFLAGS+= -Ufmod -fno-lto -fno-profile-generate \
	-fno-profile-use -fno-branch-probabilities
endif

CORE_T=	liblua.a
CORE_O=	lapi.o lcode.o lctype.o ldebug.o ldo.o ldump.o lfunc.o lgc.o llex.o \
	lmem.o lobject.o lopcodes.o lparser.o lstate.o lstring.o ltable.o \
	ltm.o lundump.o lvm.o lzio.o ltests.o $(JIT_O) $(FMOD_O)
AUX_O=	lauxlib.o
LIB_O=	lbaselib.o ldblib.o liolib.o lmathlib.o loslib.o ltablib.o lstrlib.o \
	lutf8lib.o loadlib.o lcorolib.o linit.o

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

$(LUA_T): $(LUA_O) $(CORE_T)
	$(CC) -o $@ $(LTO_LDFLAGS) $(PGO_CFLAGS) $(MYLDFLAGS) $(LUA_O) $(CORE_T) $(LIBS) $(MYLIBS) $(DL)

# lua.c gets lrpalloc.h through lua.h (LUA_USER_H), which redirects
# 'luaL_newstate'; lrpalloc.c has its
# own flags
ifneq ($(RPMALLOC_O),)
lua.o: override CFLAGS+= -DLUA_USER_H='"lrpalloc.h"'
lua.o: lrpalloc.h
endif
lrpalloc.o: lrpalloc.c lrpalloc.h \
  lua.h luaconf.h lauxlib.h llimits.h
	$(CC) -std=gnu99 -O2 -Wall $(LTO_CFLAGS) $(PGO_CFLAGS) $(filter -m% -D% -U% -I%,$(CFLAGS)) \
	  -c lrpalloc.c -o $@

# JIT: a bootstrap interpreter (no JIT) runs ljitgen.lua, which
# turns the stencil objects into ljit_stencils.h
# (cross builds: 'make CC=<machine>-linux-gnu-gcc HOSTCC=gcc')
HOSTCC= $(CC)
HOSTFLAGS= $(if $(findstring mingw,$(shell $(HOSTCC) -dumpmachine)),, \
	-DLUA_USE_LINUX -ldl)
lua_boot: onelua.c
	$(HOSTCC) -std=gnu99 -O1 $(HOSTFLAGS) -w -o $@ onelua.c -lm

$(JIT_S_O): %.o: %.c makefile
	$(CC) $(STENCIL_CFLAGS) $(filter -D% -U% -I%,$(CFLAGS)) -MMD -MP \
	  -c $< -o $@
	$(STENCIL_ELF)

ifneq ($(STENCIL_ELF),)
$(JIT_S_O): ljitgen_pe.lua | lua_boot
endif

ljit_stencils.h: lua_boot $(wildcard ljitgen*.lua) $(JIT_S_O)
	./lua_boot ljitgen.lua $@ $(JIT_S_O)

$(JIT_O): ljit_stencils.h

# header dependencies of the JIT files and of the JIT hooks in the core
override CFLAGS+= -MMD -MP
-include $(wildcard *.d)

# 'make pgo' (GCC only) builds lua and liblua.a in pgo/, optimized by a profile
# of the programs that testes-jit/train.sh runs.  Cycles: about -5% in everyday
# programs (strings, tables, objects), with and without the JIT, 0 in numeric ones.
# 'make pgo MARCH=native' is for this machine alone; it was no faster.
# Always from scratch, so that no object or profile is of another build.  Some
# functions end by longjmp: their counts need correction.  Code that did not
# run while training is compiled as usual, not for size.  The stencils are the
# same as in every build.  (With a profile GCC finds loops that never run and
# warns of what they would have set.)
# (with JIT=0 the sign of 'nan + nan' may be another one than stock's)
PGO_USE= -fprofile-use -fprofile-correction -fprofile-partial-training \
	-Werror=missing-profile -Wno-maybe-uninitialized
PGO_MAKE= $(MAKE) $(if $(findstring jobserver,$(MAKEFLAGS)),,-j$(shell nproc)) \
	MARCH=$(MARCH)
.PHONY: pgo
pgo:
	$(if $(CLANG),$(error 'make pgo' needs GCC))
	$(RM) -r pgo
	mkdir -p pgo/train
	cp -r *.c *.h *.lua makefile pgo/train
	cp -r *.c *.h *.lua makefile pgo
	$(PGO_MAKE) -C pgo/train PGO_CFLAGS=-fprofile-generate
	testes-jit/train.sh pgo/train/lua
	cp pgo/train/*.gcda pgo
	$(PGO_MAKE) -C pgo PGO_CFLAGS="$(PGO_USE)"
	@echo "Built pgo/lua and pgo/liblua.a (-march=$(MARCH), profiled)$(if \
	  $(filter native,$(MARCH)),: for this machine only)."

clean:
	$(RM) -r pgo
	$(RM) $(ALL_T) lua.exe $(ALL_O) lrpalloc.o lua_boot ljit_stencils.h compiler.stamp \
	  ljit*.o *.d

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

$(ALL_O): makefile ltests.h compiler.stamp

# another compiler (or version, or target) or machine flag, JIT or RPMALLOC:
# everything again
STAMP= { $(CC) --version; echo $(filter -m%,$(CFLAGS)) $(JIT_OK) $(RPMALLOC_O); } 2>&1
$(JIT_S_O): compiler.stamp
compiler.stamp: FORCE
	@$(STAMP) | cmp -s - $@ || $(STAMP) > $@
FORCE:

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
