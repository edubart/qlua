/*
** $Id: ljit_t2.h $
** Copy-and-patch JIT, tier 2: regions
** See Copyright Notice in lua.h
**
** Tier 2 is built inside the tier-1 compilation of a Proto.  Candidates
** (ljit_r_t2.c): every loop, with the loops inside it, and every function
** body but a main chunk's.  The tier-1 back-edge of a loop, and the
** prologue of a function, go through an out-of-line probe (t2_probe,
** ljit_s_t2.c) that enters the candidate's REGION: a second copy of its
** code, compiled (ljit_r_tr.c) when the probe has run often enough
** (LUA_JIT_THRESHOLD), which keeps integers, floats and table pointers in
** machine registers.
**
** A region accepts every opcode.  What it has no register version for
** runs its tier-1 stencil, either a copy that leaves the registers alone
** or, after writing them back, the ordinary one (a "bridge"); whatever
** can run Lua code that is not inlined, raise, yield or start a collection
** is a bridge, so nothing else ever sees a stale stack slot.  Every way out of a region
** writes the registers back (value and tag) and continues in the tier-1
** code, or in the interpreter, at an instruction boundary.  Signals only
** set the trap, which back-edges poll.
**
** The types a region is compiled for come from the live frame and are
** only a guess: each is checked where the code depends on it.  When a
** check keeps failing, the region gets another VERSION: compiled for what
** this check and those that led to its code saw (its facts).  Only the
** place that failed gets less typed (newver), so a chain of versions ends by
** itself; T2_MAXCODE limits its memory and the time to compile it.  There
** are two cases:
** - a load gave another type: the new version is where the region is
**   entered from now on; until then this run goes on in tier 1;
** - a slot had another type: the new version is one more choice.  It has a
**   second entry, from the Lua slots, where the check failed, and the check
**   goes there by itself from now on (TRGuard.to).
** Versions share no code, no registers and no belief about a value: what one
** expects of a slot it checks at its entries.  A check only leads to
** versions younger than its own, so no two can send control back and forth.
** A candidate that cannot become a region loses its probe for good
** (luaJ_t2_unprobe).
**
** Calls of Lua functions are inlined when the callee is known (the value
** seen when compiling, guarded by its Proto) and needs no bridge.  The
** frames of inlined calls are only made real for a bridge or an exit
** inside them.  A region dies when a Proto it inlined is freed
** (luaJ_t2_depsfree): its entry is NULL from then on, which each way into
** its code looks at (emitentry in ljit_r_tr.c lists them).
*/

#ifndef ljit_t2_h
#define ljit_t2_h

#include <stdint.h>

#include "lobject.h"
#include "lstate.h"

/* region states */
#define T2S_NEW		0	/* not compiled yet */
#define T2S_ON		1	/* compiled and enabled */
#define T2S_OFF		2	/* rejected or disabled */

/* a region whose versions have so many bytes of code gets no more */
#define T2_MAXCODE	(768 * 1024)
/* compiling a region costs time in proportion to its whole function: when
   the instructions looked at add up to this (0.1 s), a function with
   thousands of loops gets no more regions */
#define T2_MAXWORK	(1u << 25)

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
  int fun;                /* a function body, entered from its prologue
                             (with '...': after OP_VARARGPREP) */
  uint32_t nhot;          /* the probe counts it down to 0, then compiles */
  uint32_t nentry;        /* entries (counted by the region code) */
  uint32_t ndeopt;        /* type checks that failed */
  uint32_t nlack;         /* exits for a lack of room, up to T2_LACKS ... */
  uint32_t lackat;        /* ... from this entry on */
  struct JitT2Proto *owner;
  JitT2Probe probe;
  struct T2Dep *deps;     /* the Protos this region inlined */
  struct TRVer *ver;      /* its versions, the last one first; none is freed
                             before the Proto: a frame may return into it */
  int nver;
  size_t size;            /* bytes of their code */
  uint64_t why;           /* the check that failed last (ljit_r_val.h) */
  uint64_t created;       /* (a hash of) constructors whose tables did not pay
                             as virtual ones ('vlosers') */
} JitT2Ref;

typedef struct JitT2Proto {
  Proto *p;
  int n;
  struct JitState *js;  /* (luaJ_t2_unprobe) */
  uint32_t work;        /* see T2_MAXWORK */
  JitT2Ref r[1];  /* [n] */
} JitT2Proto;


struct JitState;
struct JitCtx;

/* what a region lacks: stack slots from the base of its frame on, CallInfos.
   Tier 1 makes what the calls that run need, as stock Lua does; when so many
   entries (of 5/4 as many) end so, there is one that never runs, and the exit
   makes it all */
#define NEEDROOM(slots,cis)	(8 * (slots) + (cis))
#define T2_LACKS	1000

#define T2_FUNC	JIT_HIDDEN extern

#if !defined(ljit_s_t2_c)	/* compiler side (normal ABI) */

/* statistics of a state */
typedef struct JitT2Stats {
  unsigned long ncand, ncompiled, nrejected, nentry, ndeopt;
  unsigned long ninlcomp, ninlent;  /* regions with an inlined body: compiled,
                                       entries */
  int off;  /* LUA_JIT_TIER=1: no region is compiled */
  void *mem;  /* kept from one compilation to the next (ljit_r_tr.c), or NULL */
} JitT2Stats;

/* how a virtual table (ljit_r_virt.h) gets real */
#define VMAXKEYS	8
#define VNOTPL	(~0u)	/* (not in it) */
typedef struct VTpl {
  struct VTpl *next;    /* (all of a version) */
  int id;               /* what it was made for */
  unsigned na, nh;      /* sizes of its parts, as NEWTABLE has them */
  int top;              /* end of the slots in use */
  int mt;               /* slot of its metatable, or 0 */
  int n;                /* its fields: */
  struct { TString *key; lua_Integer i; int slot; unsigned at; } f[VMAXKEYS];
  const struct JitTpl *tpl;  /* that of its constructor, or NULL; with the
                                fields at offsets 'at' of its nodes: */
  int whole;            /* all are there */
} VTpl;

/* ljit_r_tr.c, for ljit_r_t2.c */
struct TRGuard;
T2_FUNC void *luaJ_tr_compile (lua_State *L, CallInfo *ci, JitT2Ref *r,
                               const struct TRGuard *g, int ty);
T2_FUNC void luaJ_tr_free (struct JitState *js, JitT2Ref *r);
/* ljit_r_t2.c, for ljit_r_tr.c */
T2_FUNC int luaJ_t2_adddep (lua_State *L, JitT2Ref *r, Proto *p);
LUAJ_FUNC void luaJ_keepfn (lua_State *L, LClosure *cl);
LUAJ_FUNC LClosure *luaJ_keptfn (lua_State *L, const Proto *p);

/* ljit_r_t2.c, for ljit.c */
T2_FUNC void *luaJ_t2_select (struct JitCtx *J);
T2_FUNC JitT2Ref *luaJ_t2_ref (void *t2, int pc);
T2_FUNC void luaJ_t2_free (struct JitState *js, void *t2);
T2_FUNC void luaJ_t2_printstats (const JitT2Stats *t);
T2_FUNC void luaJ_t2_depsfree (void *deps);
/* ljit.c, for tier 2 */
T2_FUNC JitT2Stats *luaJ_t2_stats (struct JitState *js);
T2_FUNC void luaJ_t2_relink (JitT2Ref *r, const void *to);
T2_FUNC void luaJ_t2_unprobe (JitT2Ref *r);
T2_FUNC void **luaJ_t2_depsof (lua_State *L, Proto *p);
T2_FUNC int luaJ_t2_ran (lua_State *L, const Proto *p);

/* -DLUAJ_STATS (bench/run.sh): what compiling costs, printed at exit.
   costof: the value of 'e', its time counted for tier 't'; costadd: one
   more piece of code, of 'n' bytes */
#if defined(LUAJ_STATS)
T2_FUNC int luaJ_costclock (int t);
T2_FUNC void luaJ_costadd (int t, size_t n);
T2_FUNC void luaJ_costprint (void);
#define costof(t,e)	__extension__ ({ int o_ = luaJ_costclock(t);  \
	__typeof__(e) r_ = (e); luaJ_costclock(o_); r_; })
#define costadd(t,n)	luaJ_costadd(t, n)
#else
#define costof(t,e)	(e)
#define costadd(t,n)	((void)0)
#endif
#endif

#endif
