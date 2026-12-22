/*
** $Id: ljit_t2.h $
** Copy-and-patch JIT, tier 2: regions
** See Copyright Notice in lua.h
**
** Tier 2 is built inside the tier-1 compilation of a Proto.  Candidates
** (ljit_r_t2.c): every loop, with the loops inside it, and every function
** body with fixed parameters.  The tier-1 back-edge of a loop, and the
** prologue of a function, go through an out-of-line probe (t2_probe,
** ljit_s_t2.c) that enters the candidate's REGION: a second copy of its
** code, compiled (ljit_r_tr.c) when the probe has run as often as tier 1
** waits for a function (LUA_JIT_THRESHOLD), which keeps integers, floats
** and table pointers in machine registers.
**
** A region accepts every opcode.  What it has no register version for
** runs its tier-1 stencil, either a copy that leaves the registers alone
** or, after writing them back, the ordinary one (a "bridge"); whatever
** can run Lua code, call out, allocate, raise or yield is a bridge, so
** nothing else ever sees a stale stack slot.  Every way out of a region
** writes the registers back (value and tag) and continues in the tier-1
** code, or in the interpreter, at an instruction boundary.  Signals only
** set the trap, which back-edges poll.
**
** The types a region is compiled for come from the live frame and are
** only a guess: each is checked where the code depends on it.  A check
** that fails that often is recorded (type feedback) and the region compiled
** again, at most T2_MAXRECOMP times; then, or when a candidate would gain
** nothing, luaJ_t2_unprobe takes the probe out for good.
**
** Calls of Lua functions are inlined when the callee is known (the value
** seen when compiling, guarded by its Proto) and needs no bridge.  The
** frames of inlined calls are only made real for a bridge or an exit
** inside them.  A region dies when a Proto it inlined is freed
** (luaJ_t2_depsfree).
**
** Knobs: LUA_JIT_OFF=t2 disables tier 2; LUA_JIT_STATS=1 prints a line
** per region and a summary; LUA_JIT_T2REGS=N: at most N registers per
** class (tests); LUA_JIT_T2DEBUG=1..3: guards that fail, nodes, items.
*/

#ifndef ljit_t2_h
#define ljit_t2_h

#include <stdint.h>
#include <stdio.h>

#include "lobject.h"
#include "lstate.h"

/* region states */
#define T2S_NEW		0	/* not compiled yet: when the probe runs */
#define T2S_ON		1	/* compiled and enabled */
#define T2S_OFF		2	/* rejected or disabled */

#define T2_MAXRECOMP	2

/* where tier-1 code was sent to a probe: the 'hole' references of an
   item (ljit.c) */
typedef struct JitT2Probe {
  unsigned char *code, *cold;  /* hot and image-based cold addresses, or
                                  NULL: no probe (or already removed) */
  uint32_t size;               /* hot bytes kept (tail jump stripped) */
  int st, hole;                /* its stencil */
  void *to;                    /* the address without the probe */
} JitT2Probe;

/* one candidate (C heap; the address is patched into its probe, so it
   never moves) */
typedef struct JitT2Ref {
  void *entry;            /* region code entry, or NULL */
  int state;              /* T2S_* */
  int head, end;          /* first and last pc (loops: the back-edge) */
  int fun;                /* a function body, entered from its prologue */
  uint32_t nhot;          /* times the probe ran without code */
  uint32_t nentry;        /* entries (counted by the region code) */
  uint32_t ndeopt;        /* type checks that failed */
  unsigned char *code;    /* arena block of the region (or NULL) */
  size_t codesize;
  struct JitT2Proto *owner;
  JitT2Probe probe;
  const char *why;        /* rejection reason, or NULL */
  int whypc;              /* pc being lowered when rejected, or -1 */
  struct T2Dep *deps;     /* the Protos this region inlined */
  int nrecomp;            /* recompilations after failed checks */
  struct TRGuard *guards; /* all checks of all its codes */
  struct TROld *old;      /* replaced codes (a frame may still run them) */
} JitT2Ref;

typedef struct JitT2Proto {
  Proto *p;
  int n;
  struct JitState *js;  /* (luaJ_t2_unprobe) */
  int loopid;           /* LUA_JIT_LOOPS: the Proto's census id */
  struct TRFb *fb;      /* type feedback of failed checks */
  int nfb, maxfb;
  uint32_t *rexec;      /* LUA_JIT_STATS: executions in regions, per pc */
  JitT2Ref r[1];  /* [n] */
} JitT2Proto;


#if !defined(ljit_s_t2_c)	/* compiler side (normal ABI) */

struct JitState;
struct JitCtx;

#define T2_FUNC	__attribute__((visibility("hidden"))) extern

/* statistics of a state */
typedef struct JitT2Stats {
  unsigned long ncand, ncompiled, nrejected, nentry, ndeopt;
  unsigned long ninlcomp, ninlent;  /* regions with an inlined body: compiled,
                                       entries */
  char lastreject[64];
} JitT2Stats;

/* ljit_r_tr.c, for ljit_r_t2.c */
T2_FUNC int luaJ_tr_compile (lua_State *L, CallInfo *ci, JitT2Ref *r);
T2_FUNC void luaJ_tr_free (struct JitState *js, JitT2Ref *r);
T2_FUNC void luaJ_tr_freeproto (JitT2Proto *tp);
/* ljit_r_t2.c, for ljit_r_tr.c */
T2_FUNC int luaJ_t2_adddep (lua_State *L, JitT2Ref *r, Proto *p);

/* ljit_r_t2.c, for ljit.c */
T2_FUNC void *luaJ_t2_select (struct JitCtx *J);
T2_FUNC uint64_t luaJ_t2_ref (void *t2, int pc);
T2_FUNC void luaJ_t2_free (struct JitState *js, void *t2);
T2_FUNC void luaJ_t2_printstats (const JitT2Stats *t);
T2_FUNC void luaJ_t2_depsfree (void *deps);
/* ljit.c, for tier 2 */
T2_FUNC FILE *luaJ_loopsf;
T2_FUNC JitT2Stats *luaJ_t2_stats (struct JitState *js);
T2_FUNC void luaJ_t2_unprobe (JitT2Ref *r);
T2_FUNC void **luaJ_t2_depsof (lua_State *L, Proto *p);

#endif

#endif
