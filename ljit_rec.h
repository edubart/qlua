/*
** $Id: ljit_rec.h $
** Copy-and-patch JIT: native self-recursion with lazily materialized
** frames ("rec")
** See Copyright Notice in lua.h
**
** A self-recursive function whose body is PURE (integer arithmetic and
** compares on its parameters, locals and integer constants, forward
** jumps, loads of itself from one upvalue, calls to itself with exactly
** numparams arguments and one result, returns of one integer) gets a
** second, specialized body (ljit_r_rec.c compiles it from stencils of
** ljit_s_rec.c).  Inside it Lua registers are unboxed integers in a
** native frame (RecFrame, on the C stack); a self call is a real native
** 'call' that pushes no CallInfo and writes nothing to the Lua stack.
**
** Entry: the tier-1 stencil CALL__rec (a self-call site of the tier-1
** code) when the callee is the running closure, the closure's self
** upvalue still holds it, all arguments are integers, hooks are off and
** the callee's Lua frame would fit in the stack without growing it.  The
** result goes to R[A] as a returning Lua callee would leave it.
**
** Purity is what makes this sound: nothing inside can raise, allocate,
** call out, yield or run hooks, so nothing can observe the missing
** frames and no upvalue can change while the native code runs (only an
** asynchronous lua_sethook can happen, see below).  Integer arithmetic
** wraps as in lvm.c; every value is an integer by construction (the
** analysis types every slot), so no type guard is needed inside.
**
** MATERIALIZATION.  At every native self call, before calling, the
** caller polls L->hookmask (a signal may have set a hook) and the
** native depth budget (LUA_JIT_REC_DEPTH, default REC_MAXDEPTH).  When
** either fires, luaJ_h_recmat rebuilds the Lua state tier-1 code would
** have at that point: for every native activation, oldest first, the
** CallInfo (func, top, callstatus, savedpc after its CALL, jitret = the
** tier-1 code of the next pc) and its typed slots (integers, and the
** closure in the slot of the callee), exactly as luaD_precall and the
** tier-1 CALL would leave them; the newest activation is left BEFORE its
** CALL (savedpc = that pc), whose function value and arguments are in
** place.  Stack growth and CallInfo allocation happen at the same
** points and with the same L->ci, savedpc and L->top as in a real call
** (so 'stack overflow' and memory errors are raised exactly where stock
** Lua raises them; native frames above are pure and simply dropped by
** the longjmp).  Then every native frame returns at once (rfr == REC_MAT)
** and CALL__rec leaves to the driver (J_CONT): tier-1 code (or the
** interpreter, with hooks) continues at the newest frame's CALL.
**
** Knobs: LUA_JIT_REC=0 disables it; LUA_JIT_REC_DEPTH=n (1..REC_MAXDEPTH)
** sets the native depth budget (tests use small values to force
** materializations at every depth); LUA_JIT_STATS adds a 'rec' line.
*/

#ifndef ljit_rec_h
#define ljit_rec_h

#include <stdint.h>

#include "lobject.h"
#include "lstate.h"


#define REC_NS		8	/* max. frame size (maxstacksize) */
#define REC_MAXP	4	/* max. number of parameters */
#define REC_MAXDEPTH	120	/* max. native depth (about 100 bytes each) */
#define REC_MAXCODE	128	/* longest body considered */

/* rfr after every native frame returned because of a materialization */
#define REC_MAT		((RecFrame *)(uintptr_t)1)

/* materialization reasons */
#define REC_RHOOK	0
#define REC_RDEPTH	1
#define REC_NR		2

/* slot types of the analysis (RecProto.ty) */
#define RT_UNDEF	0
#define RT_INT		1
#define RT_SELF		2	/* the running closure (loaded from upvalue) */

/* one native activation; 'prev' is NULL for the first one */
typedef struct RecFrame {
  struct RecFrame *prev;
  int pc;          /* the CALL it is suspended at (or about to execute) */
  int depth;       /* 0 for the first activation */
  lua_Integer s[REC_NS];
} RecFrame;

typedef struct RecProto {
  void *entry;            /* native body (pc 0), or NULL */
  int selfup;             /* upvalue holding the closure itself */
  int np, ns;             /* numparams, maxstacksize */
  uint32_t nentry;        /* entries (counted by CALL__rec) */
  uint32_t nmat[REC_NR];  /* materializations by reason */
  unsigned char *code;    /* arena block */
  size_t codesize;
  unsigned char ty[1];    /* [sizecode][ns]: slot types before each pc */
} RecProto;


#if !defined(ljit_s_rec_c)	/* compiler side (normal ABI) */

struct JitState;
struct JitCtx;

__attribute__((visibility("hidden"))) extern void *luaJ_rec_select (struct JitCtx *J);
__attribute__((visibility("hidden"))) extern void luaJ_rec_free (struct JitState *js, void *rec);
__attribute__((visibility("hidden"))) extern void luaJ_rec_printstats (void);

#endif

#endif
