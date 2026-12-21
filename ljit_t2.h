/*
** $Id: ljit_t2.h $
** Copy-and-patch JIT, tier 2: register-cached numeric loops
** See Copyright Notice in lua.h
**
** Tier 2 is built inside the tier-1 compilation of a Proto.  For each
** innermost loop that passes a static pre-check (ljit_r_t2.c) the
** tier-1 back-edge (JMP back or FORLOOP) is compiled to a variant
** (t2_JMP / t2_FORLOOP, ljit_s_t2.c) that, after the normal back-edge
** work and trap poll, jumps to the loop's REGION: a specialized copy of
** the loop body made of tier-2 stencils that keep unboxed integers and
** floats in machine registers.  The region is compiled lazily on the
** first back-edge (luaJ_h_t2enter), from the tags it observes in the
** live frame; its entry re-checks those tags (guards) every time.
**
** The Lua stack stays the canonical state: inside a region the slots of
** cached locals may be stale, but nothing can observe them there (no
** calls, no allocation, no errors; signals only set the trap, which the
** region's back-edge polls).  Every way out of a region (loop exit,
** break, failed guard, trap with hooks) writes the cached registers back
** to their slots (value + tag) and continues in the generic tier-1 code
** of the same pc (or in the interpreter).
**
** Call-outs: an instruction tier 2 does not specialize (calls, field
** accesses, ...) runs its own tier-1 stencil inside the region: all
** cached registers are written back first (so the slots are current for
** anything it may raise, call, collect or yield, and for its exits to
** the interpreter), its continuation reloads every cached register from
** its slot through a type guard (a callee may have changed locals with
** debug.setlocal), and the slots it writes become memory-typed.  An
** operand in memory used as a number is guard-loaded with the type the
** slot held at compile time.
**
** Knobs: LUA_JIT_T2=0 disables tier 2; LUA_JIT_STATS adds a tier-2 line.
*/

#ifndef ljit_t2_h
#define ljit_t2_h

#include <stdint.h>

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

/* where a tier-1 item's holes 'hole' were sent to a probe (ljit.c) */
typedef struct JitT2Probe {
  unsigned char *code, *cold;  /* hot and image-based cold addresses, or
                                  NULL: no probe (or already removed) */
  uint32_t size;               /* hot bytes kept (tail jump stripped) */
  int st, hole;                /* its stencil; the hole kind */
  void *to;                    /* the address without the probe */
} JitT2Probe;

/* one candidate loop (C heap; the address is patched into the tier-1
   back-edge stencil, so it never moves) */
typedef struct JitT2Ref {
  void *entry;            /* region code entry, or NULL */
  int state;              /* T2S_* */
  int head, end;          /* first pc of the body, back-edge pc */
  int isfor;              /* closed by FORLOOP (else by a JMP back) */
  uint32_t nentry;        /* entries (counted by the region code) */
  uint32_t ndeopt[T2D_N]; /* deopts by reason */
  unsigned char *code;    /* arena block of the region (or NULL) */
  size_t codesize;
  struct JitT2Proto *owner;
  int retry, ntries;      /* compile again (speculation failed); times */
  /* retries after a rejection (the frame's types may differ later):
     the back-edge counts 'cooldown' down to 0, then compiles again */
  uint32_t cooldown;
  int nretry;
  /* recompilation after a disabling run of deopts: the replaced code
     stays allocated (a frame may still run it) until the Proto is
     freed; 'dead': an inlined Proto was freed, never compile again */
  struct JitT2Old *old;
  int dead;
  /* entry from the loop's FORPREP (t2_FORPREP), valid while 'entry' is
     not NULL: its guards fail to the tier-1 head, uncounted (the body
     has not run yet, so the types may still be those before the loop) */
  void *entry2;
  /* probes: [0] the tier-1 back-edge (whatever stencil tier 1 chose for
     the JMP or FORLOOP): its TARGET holes go to the out-of-line probe
     t2_probe (ljit_s_t2.c), which enters or compiles the region; [1] the
     loop's FORPREP: its CONT holes go to t2_fprobe, which enters the
     compiled region.  Once the loop is given up, luaJ_t2_unprobe patches
     those holes back to the loop head, so the loop costs what it costs
     without tier 2 */
  JitT2Probe probe[2];
} JitT2Ref;

typedef struct JitT2Old {
  unsigned char *code;
  size_t codesize;
  struct JitT2Old *next;
} JitT2Old;

typedef struct JitT2Proto {
  Proto *p;
  int n;
  int *t1st;      /* [2 * sizecode]: tier-1 stencil and POST companion of
                     each pc (call-outs run them inside regions) */
  struct JitState *js;  /* (luaJ_t2_unprobe) */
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
__attribute__((visibility("hidden"))) extern void luaJ_t2_protofree (Proto *f);
/* by ljit.c, for ljit_r_t2.c */
__attribute__((visibility("hidden"))) extern void luaJ_t2_unprobe (JitT2Ref *r);

#endif

#endif
