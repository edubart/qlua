/*
** $Id: ljit_r_force.h $
** Copy-and-patch JIT: checks of regions that fail on purpose (test builds
** only: included by ljit_r_tr.c after ljit_r_trck.h)
** See Copyright Notice in lua.h
**
** LUA_JIT_FORCE=SEED puts an item in front of checks, chosen by the seed,
** that counts down and at 0 goes where the check goes when it fails:
** - tr_force: to its exit.  Only where the state before the check is the one
**   that the exit expects, which 'ckregion' verifies after this: not for the
**   way of a branch that was not compiled (the condition is part of the
**   state; tr_notnil is the end of a loop), nor to a MMBIN (which takes no
**   numbers);
** - tr_hook: for a poll, which has nothing to fail: it sets a count hook, as
**   a signal handler could just then, that removes itself when it is called.
** With LUA_JIT_STATS=1 a line for each check and each exit says how often it
** was taken; SEED 0 only counts the exits.  SEED-: no hooks (a hook wants
** room in the stack, which programs that count bytes see).
*/

typedef struct Force {
  uint32_t n, period, hits, count;  /* (as tr_force and tr_hook need them) */
  const char *what, *where;
  int kind, ver;
  struct Force *next;
} Force;

static Force *forced = NULL;  /* all of the process: code may be freed */

static void forcestats (void) {
  const Force *f;
  for (f = forced; f != NULL; f = f->next)
    fprintf(stderr, "[jit] force: %s to %c%d %s v%d: %u\n", f->what,
            "TIGSL"[f->kind & 7], f->kind >> 3, f->where, f->ver, f->hits);
}

static void offhook (lua_State *L, lua_Debug *ar) {
  UNUSED(ar); lua_sethook(L, NULL, 0, 0);
}

/* 1 to 1023, small ones as likely as large ones */
static uint32_t forcenum (uint64_t h) {
  return 1 + ((uint32_t)(h >> 8) & ((1u << (h & 0xff) % 11) - 1));
}

/* a stencil 'st' that counts for the exit 'x', before the item 't' */
static int forceitem (TR *R, int st, const Exit *x, const Item *t, uint64_t h) {
  Force *f = (Force *)calloc(1, sizeof(Force));
  int it, c = R->ctxof[x->tpc];
  R->pc = t->srcpc; R->role = t->role;
  if (f == NULL || (it = newitem(R, st)) < 0) return -1;
  if (forced == NULL && luaJ_statson(R->L)) atexit(forcestats);
  f->next = forced; forced = f;
  /* a quarter of the checks fail again and again (a hook costs time in
     proportion to the depth of the stack) */
  f->n = forcenum(h);
  f->period = (h >> 32 & 3) || st == JIT_ST_tr_hook ? 0 : forcenum(h >> 40);
  f->count = forcenum(h >> 20) / 8 + 1;
#if defined(LUAI_ASSERT)  /* (with larger counts the interpreter's assertion
     about L->top fails after such a hook; not understood yet) */
  f->count = 1;
#endif
  f->what = luaJ_stencilname(st == JIT_ST_tr_exit ? st : t->st);
  f->where = c == 0 ? "body" : R->ctx[c].mm ? "index" : "call";
  f->kind = x->kind | x->hoist << 3; f->ver = R->r->nver + 1;
  R->items[it].pc0 = (uint64_t)(uintptr_t)offhook;
  R->items[it].pc1 = (uint64_t)(uintptr_t)f;
  return it;
}

/* the exit that can be forced before item 't', or a poll's */
static Ref *forceable (TR *R, Item *t, int *st) {
  const JitStencil *s;
  Ref *r, *res = NULL;
  int k;
  if (t->st == JIT_ST_t2_jmp || t->st == JIT_ST_tm_SELF) return NULL;  /* (SELF:
                               its exit reads what it has set before it fails) */
  if (t->st == JIT_ST_t2_pollj) t++;  /* (its exit is that jump) */
  s = luaJ_stencil(t->st);
  for (k = 0; k < s->nrel; k++) {
    int h = jit_strel(s)[k].id;
    const Exit *x;
    if (jit_strel(s)[k].target != JIT_T_HOLE || (r = holeref(t, h)) == NULL ||
        r->kind != K_EXIT || t->st == JIT_ST_tr_notnil) continue;
    x = &R->exits[r->v];
    if (x->kind == EX_INTERP) { if (!res) { res = r; *st = JIT_ST_tr_hook; } }
    else if (x->kind >= EX_SLOW || ((h == JIT_HOLE_X0 || h == JIT_HOLE_X1) &&
             (t->t1pc < 0 || x->tpc == t->srcpc))) {
      res = r; *st = JIT_ST_tr_force;
    }
  }
  return res;
}

static int force (TR *R) {
  static int on = -1, hooks;
  static uint64_t seed;
  int it, k, n = R->nitems, *map;
  Item *old = R->items;
  if (on < 0) {
    const char *s = getenv("LUA_JIT_FORCE");
    char *e = NULL;
    on = (s != NULL); seed = on ? strtoull(s, &e, 10) : 0;
    hooks = (on && *e != '-');
  }
  if (!on) return 1;
  if ((map = (int *)tmem(R, (size_t)(n + 1) * sizeof(int))) == NULL) return 0;
  for (it = 0; it < R->nexits; it++) map[R->exits[it].item] = it + 1;
  R->items = NULL; R->nitems = R->maxitems = 0;
  for (it = 0; it < n; it++) {
    Item *t = &old[it];
    int st, x = map[it] - 1;
    /* (by the place, so that a seed does the same again) */
    uint64_t h = vmix(vmix(seed << 32 | (uint32_t)R->p->linedefined) +
                      ((uint64_t)R->h << 40 | (uint64_t)R->r->nver << 20 |
                       (uint64_t)it) * 4);
    Ref *r = forceable(R, t, &st);
    map[it] = R->nitems;
    if (x >= 0 && forceitem(R, JIT_ST_tr_exit, &R->exits[x], t, h) < 0) break;
    /* (half of the checks, and fewer in later versions: they lead to more) */
    if (r != NULL && seed != 0 && (hooks || st != JIT_ST_tr_hook) &&
        (h >> 60) < (R->r->nver > 2 ? 1u : 8u >> R->r->nver)) {
      if ((k = forceitem(R, st, &R->exits[r->v], t, h)) < 0) break;
      R->items[k].x0 = *r;
    }
    if ((k = newitem_(R, t->st)) < 0) break;
    R->items[k] = *t;
  }
  free(old);
  if (it < n) return fail(R, "out of memory");
  map[n] = R->nitems;
  for (it = 0; it < R->nitems; it++) {
    static const int holes[] = {JIT_HOLE_CONT, JIT_HOLE_TARGET, JIT_HOLE_SKIP,
      JIT_HOLE_X0, JIT_HOLE_X1, JIT_HOLE_X2, JIT_HOLE_XT, JIT_HOLE_POST};
    for (k = 0; k < 8; k++) {
      Ref *r = holeref(&R->items[it], holes[k]);
      if (r->kind == K_ITEM) r->v = map[r->v];
    }
  }
#define MAPPED(x)	((x) = (x) < 0 ? (x) : map[x])
  for (k = 0; k < R->nnodes; k++) MAPPED(R->nodes[k].item);
  for (k = 0; k < R->nstubs; k++) MAPPED(R->stubs[k].item);
  for (k = 0; k < R->nexits; k++) MAPPED(R->exits[k].item);
  MAPPED(R->xitem);
  return 1;
}
