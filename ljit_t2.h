/*
** $Id: ljit_t2.h $
** Copy-and-patch JIT, tier 2: register-cached numeric loops
** See Copyright Notice in lua.h
**
** Tier 2 is built inside the tier-1 compilation of a Proto.  For each
** innermost loop whose body only has opcodes tier 2 specializes (static
** pre-check, ljit_r_t2.c) the tier-1 back-edge (JMP back or FORLOOP)
** keeps its stencil, but its jumps to the loop head go to an
** out-of-line probe (t2_probe, ljit_s_t2.c) that enters the loop's
** REGION: a specialized copy of the loop body made of tier-2 stencils
** that keep unboxed integers and floats in machine registers.  The
** region is compiled lazily on the first back-edge (luaJ_h_t2enter),
** from the tags it observes in the live frame; its entry re-checks
** those tags (guards) every time: of every slot whose type the code
** depends on, including slots no Lua code writes but debug.setlocal can
** (the for-loop step, whose type OP_FORLOOP tests on every iteration).
**
** The Lua stack stays the canonical state: inside a region the slots of
** cached locals may be stale, but nothing can observe them there (no
** calls, no allocation, no errors; signals only set the trap, which the
** region's back-edge polls; an upvalue the region reads that points into
** the running frame, which lua_upvaluejoin can make, fails a guard: the
** loop closure's at the entry, an inlined callee's at its CALL).  Every way out of a region (loop exit,
** break, failed guard, trap with hooks) writes the cached registers back
** to their slots (value + tag) and continues in the generic tier-1 code
** of the same pc (or in the interpreter).
** A loop is compiled at most once: when the dataflow cannot type it (a
** live slot with two types where paths meet, an operand that is not a
** number) or when its guards keep failing, luaJ_t2_unprobe sends its
** back-edge to the loop head for good.  Values beyond the registers live
** typed in their own slots (t2spill, ljit_r_t2.c): such a slot is exact
** at every pc, so exits write nothing for it.  Table deopts that only
** grow a table (append of key asize+1) do not count (t2grow).
** math.floor/sqrt/abs calls with one argument and one result are
** register operations (t2bi): the callee is resolved through its load
** on the straight line before the call and guarded by identity (at the
** entry when it comes from an upvalue or a slot the loop never writes);
** the entry also checks that the real call would neither allocate a
** CallInfo nor grow the stack (t2_room), both invariant in a region; the
** C function's push into the dead slot above the call is stored as the
** real call leaves it.  A hook installed asynchronously during a region
** (signal) is seen at the next back-edge poll, as for any region: as if
** the signal had come there (no call hook fires for the builtin calls in
** between).
** Calls of closures of a pure Proto (fixed parameters, no stores, no
** parameter writes, no jumps, at most T2_INLSIZE instructions) are
** inlined (t2inl, ljit_r_t2.c): the callee's body is spliced into the
** region's instruction stream at the stock slots of its frame, under a
** Proto guard; any exit inside it restarts at the CALL, where tier 1
** makes the real call; a region dies when a Proto it inlined is freed
** (luaJ_t2_depsfree).
**
** Knobs: LUA_JIT_OFF=t2 disables tier 2; LUA_JIT_STATS adds a tier-2
** line (and one line per rejected loop with the reason).
*/

#ifndef ljit_t2_h
#define ljit_t2_h

#include <stdint.h>
#include <stdio.h>

#include "lobject.h"
#include "lstate.h"

/* region states */
#define T2S_NEW		0	/* not compiled yet: compile on next back-edge */
#define T2S_ON		1	/* compiled and enabled */
#define T2S_OFF		2	/* rejected or disabled */

/* deopt reasons (JitT2Ref.ndeopt index) */
#define T2D_MISS	0	/* entry guard failed */
#define T2D_ARITH	1	/* integer division/modulo by 0 or -1 */
#define T2D_TABLE	2	/* table fast path failed */
#define T2D_TYPE	3	/* loaded value of an unexpected type */
#define T2D_N		4

/* where a tier-1 back-edge's TARGET holes were sent to a probe (ljit.c) */
typedef struct JitT2Probe {
  unsigned char *code, *cold;  /* hot and image-based cold addresses, or
                                  NULL: no probe (or already removed) */
  uint32_t size;               /* hot bytes kept (tail jump stripped) */
  int st;                      /* its stencil */
  void *to;                    /* the address without the probe */
} JitT2Probe;

/* one candidate loop (C heap; the address is patched into the tier-1
   back-edge stencil, so it never moves) */
typedef struct JitT2Ref {
  void *entry;            /* region code entry, or NULL */
  int state;              /* T2S_* */
  int head, end;          /* first pc of the body, back-edge pc */
  uint32_t nentry;        /* entries (counted by the region code) */
  uint32_t ndeopt[T2D_N]; /* deopts by reason */
  uint32_t ngrow;         /* T2D_TABLE deopts that grew a table (t2grow) */
  unsigned char *code;    /* arena block of the region (or NULL) */
  size_t codesize;
  struct JitT2Proto *owner;
  /* probe: the TARGET holes of the tier-1 back-edge (whatever stencil
     tier 1 chose for the JMP or FORLOOP) go to the out-of-line probe
     t2_probe (ljit_s_t2.c), which enters or compiles the region.  Once
     the loop is given up, luaJ_t2_unprobe patches those holes back to
     the loop head, so the loop costs what it costs without tier 2 */
  JitT2Probe probe;
  /* LUA_JIT_LOOPS census (statistics only) */
  const char *why;        /* rejection reason, or NULL */
  int whypc;              /* pc being lowered when rejected, or -1 */
  uint32_t dpc[4], dn[4]; /* deopts by (exit pc << 4 | reason) */
  int nint, nflt;         /* (slot, type) pairs wanting a register */
  struct T2Dep *deps;     /* t2inl: the Protos this region inlined */
} JitT2Ref;

typedef struct JitT2Proto {
  Proto *p;
  int n;
  struct JitState *js;  /* (luaJ_t2_unprobe) */
  int loopid;           /* LUA_JIT_LOOPS: the Proto's census id */
  JitT2Ref r[1];  /* [n] */
} JitT2Proto;


#if !defined(ljit_s_t2_c)	/* compiler side (normal ABI) */

struct JitState;
struct JitCtx;

/* hooks called by ljit.c */
__attribute__((visibility("hidden"))) extern void *luaJ_t2_select (struct JitCtx *J);
__attribute__((visibility("hidden"))) extern uint64_t luaJ_t2_ref (void *t2, int pc);
__attribute__((visibility("hidden"))) extern void luaJ_t2_free (struct JitState *js, void *t2);
__attribute__((visibility("hidden"))) extern void luaJ_t2_printstats (void);
/* by ljit.c, for ljit_r_t2.c */
__attribute__((visibility("hidden"))) extern FILE *luaJ_loopsf;
__attribute__((visibility("hidden"))) extern void luaJ_t2_unprobe (JitT2Ref *r);
__attribute__((visibility("hidden"))) extern void **luaJ_t2_depsof (lua_State *L,
                                                                   Proto *p);
__attribute__((visibility("hidden"))) extern void luaJ_t2_depsfree (void *deps);

#endif

#endif
