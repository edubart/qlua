/*
** Lua core, libraries, and interpreter in a single file.
** Compiling just this file generates a complete Lua stand-alone
** program:
**
** $ gcc -O2 -std=c99 -o lua onelua.c -lm
**
** or (for C89)
**
** $ gcc -O2 -std=c89 -DLUA_USE_C89 -o lua onelua.c -lm
**
** or (for Linux)
**
** gcc -O2 -o lua -DLUA_USE_LINUX -Wl,-E onelua.c -lm -ldl
**
*/

/* default is to build the full interpreter */
#ifndef MAKE_LIB
#ifndef MAKE_LUAC
#ifndef MAKE_LUA
#define MAKE_LUA
#endif
#endif
#endif


/*
** Choose suitable platform-specific features. Default is no
** platform-specific features. Some of these options may need extra
** libraries such as -ldl -lreadline -lncurses
*/
#if 0
#define LUA_USE_LINUX
#define LUA_USE_MACOSX
#define LUA_USE_POSIX
#endif


/*
** Other specific features
*/
#if 0
#define LUA_32BITS
#define LUA_USE_C89
#endif


/* no need to change anything below this line ----------------------------- */

#include "lprefix.h"

#include <assert.h>
#include <ctype.h>
#include <errno.h>
#include <float.h>
#include <limits.h>
#include <locale.h>
#include <math.h>
#include <setjmp.h>
#include <signal.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* setup for luaconf.h */
#define LUA_CORE
#define LUA_LIB

#include "luaconf.h"

/* do not export internal symbols.  ONELUA_NOVM (the hybrid build, see
   the makefile) leaves lvm.c out, to be compiled as its own translation
   unit: internal symbols then keep their default (hidden extern)
   linkage, so that lvm.o can reach them and they can reach lvm.o. */
#if !defined(ONELUA_NOVM)
#undef LUAI_FUNC
#undef LUAI_DDEC
#undef LUAI_DDEF
#define LUAI_FUNC	static
#define LUAI_DDEC(def)	/* empty */
#define LUAI_DDEF	static
#endif

/* core -- used by all */
#include "lzio.c"
#include "lctype.c"
#include "lopcodes.c"
#include "lmem.c"
#include "lundump.c"
#include "ldump.c"
#include "lstate.c"
#include "lgc.c"
#include "llex.c"
#include "lcode.c"
#include "lparser.c"
#include "ldebug.c"
#include "lfunc.c"
#include "lobject.c"
#include "ltm.c"
#include "lstring.c"
#include "ltable.c"
#include "ldo.c"
#if !defined(ONELUA_NOVM)
#include "lvm.c"
#endif
#include "lapi.c"

/* auxiliary library -- used by all */
#include "lauxlib.c"

/* standard library  -- not used by luac */
#ifndef MAKE_LUAC
#include "lbaselib.c"
#include "lcorolib.c"
#include "ldblib.c"
#include "liolib.c"
#include "lmathlib.c"
#include "loadlib.c"
#include "loslib.c"
#include "lstrlib.c"
#include "ltablib.c"
#include "lutf8lib.c"
#include "linit.c"
#endif

/* copy-and-patch JIT runtime -- 'make' defines LUA_USE_JIT when the
   toolchain supports it.  The stencil objects (ljit_s_*.c) are not part
   of the amalgamation: ljitgen.lua turns them into ljit_stencils.h.
   ljit.c comes last so that every helper the stencils call (some of them
   static here) is declared before its address is taken (LUAJ_ONEFILE). */
#if defined(LUA_USE_JIT) && !defined(MAKE_LUAC)
#define LUAJ_ONEFILE
#define JIT_STENCIL_TABLES	/* ljit_stencils.h is included once */
#include "ljit_r_arith.c"
#include "ljit_r_call.c"
#include "ljit_r_cmp.c"
#include "ljit_r_load.c"
#define forlimit	luaJ_r_forlimit		/* name clash with lvm.c */
#include "ljit_r_loop.c"
#undef forlimit
#include "ljit_r_table.c"
#define arith	luaJ_r_t2arith		/* name clash with lstrlib.c */
#define resolve	luaJ_r_t2resolve	/* name clash with ljit.c */
#include "ljit_r_t2.c"
#undef arith
#undef resolve
#include "ljit_r_rec.c"
#include "ljit.c"
#endif

/* test library -- used only for internal development */
#if defined(LUA_DEBUG)
#define resetCI	ltests_resetCI		/* name clash with ldo.c */
#include "ltests.c"
#undef resetCI
#endif

/* lua */
#ifdef MAKE_LUA
#include "lpool.c"
#include "lua.c"
#endif

/* luac */
#ifdef MAKE_LUAC
#include "luac.c"
#endif
