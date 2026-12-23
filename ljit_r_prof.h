/*
** $Id: ljit_r_prof.h $
** Builds with -DLUAJ_PROF (bench/causes.sh) only: what each piece of region
** code is, why a call was not inlined, and how often each node ran.
** Included by ljit_r_tr.c.
*/

LUAI_FUNC const char *luaJ_opname (int op);
static const void *fieldkey (const Proto *p, Instruction i);
static const char *prof_note[1200 + 600 + 902];  /* by virtual pc */
static struct ProfCnt { struct ProfCnt *next; int seq, n; uint32_t c[1]; }
  *prof_all = NULL, *prof_cur = NULL;
static int prof_seq = 0;
static const char *prof_lastwhy;  /* the last compilation failed */
static char prof_dir[400];

static const char *prof_str (const char *fmt, ...) {
  char b[256];
  va_list ap;
  va_start(ap, fmt); vsnprintf(b, sizeof(b), fmt, ap); va_end(ap);
  return strdup(b);
}

#define NOTE(R,pc,...)	(prof_note[pc] = prof_str(__VA_ARGS__))

static const char *prof_cfn (lua_State *L, lua_CFunction f) {  /* its name */
  Table *reg = hvalue(&G(L)->l_registry);
  TString *ls = luaS_new(L, "_LOADED");  /* (at compile time: no GC here) */
  const TValue *t = luaH_Hgetshortstr(reg, ls);
  int i, j;
  if (!ttistable(t)) return "?";
  for (i = 0; i < (1 << hvalue(t)->lsizenode); i++) {
    const Node *m = gnode(hvalue(t), i);
    const Table *lib;
    if (!ttistable(gval(m)) || !keyisshrstr(m)) continue;
    lib = hvalue(gval(m));
    for (j = 0; j < (1 << lib->lsizenode); j++) {
      const Node *n = gnode(lib, j);
      if (ttislcf(gval(n)) && fvalue(gval(n)) == f && keyisshrstr(n))
        return prof_str("%s.%s", getstr(keystrval(m)), getstr(keystrval(n)));
    }
  }
  return "C";
}

static const char *prof_callee (lua_State *L, const TValue *v) {
  if (v == NULL) return "unknown";
  if (ttisLclosure(v)) return prof_str("L:%d", clLvalue(v)->p->linedefined);
  if (ttislcf(v)) return prof_cfn(L, fvalue(v));
  if (ttisCclosure(v)) return "Cclosure";
  return luaT_objtypename(L, v);
}

static void prof_exit (void) {
  char name[512];
  FILE *f;
  struct ProfCnt *p;
  int i;
  snprintf(name, sizeof(name), "%s/counts.txt", prof_dir);
  if ((f = fopen(name, "w")) == NULL) return;
  for (p = prof_all; p != NULL; p = p->next)
    for (i = 0; i < p->n; i++)
      if (p->c[i]) fprintf(f, "%d\t%d\t%u\n", p->seq, i, p->c[i]);
  fclose(f);
}

/* (EMIT) count the runs of what follows (0: an exit) */
static void prof_count (TR *R) {
  int it;
  if (prof_cur == NULL || prof_cur->n <= R->nitems + 1) return;
  if ((it = newitem(R, JIT_ST_t2_count)) >= 0)
    R->items[it].pc1 = (uint64_t)(uintptr_t)&prof_cur->c[it];
}

static void prof_start (TR *R) {  /* of 'emit' */
  static int first = 1;
  prof_cur = NULL;
  if (getenv("LUA_JIT_COUNT") == NULL) return;
  if (first) {
    snprintf(prof_dir, sizeof(prof_dir), "%s", getenv("LUA_JIT_DUMP"));
    atexit(prof_exit); first = 0;
  }
  prof_cur = (struct ProfCnt *)calloc(1, sizeof(*prof_cur) + 60000 * 4);
  prof_cur->n = 60000; prof_cur->seq = -1;
  (void)R;
}

static FILE *prof_open (void) {
  char name[512];
  const char *d = getenv("LUA_JIT_DUMP");
  if (d == NULL) return NULL;
  snprintf(name, sizeof(name), "%s/items.txt", d);
  return fopen(name, "a");
}

static int prof_line (TR *R, int pc) {
  Ctx *c = CT(R, pc);
  int k = pc - c->start;
  return luaG_getfuncline(c->p, k < c->p->sizecode ? k : c->p->sizecode - 1);
}

/* the region: a line R (or X: rejected), and a line I per item */
static void prof_region (TR *R, const unsigned char *code) {
  FILE *f = prof_open();
  int it;
  if (f == NULL) return;
  if (code == NULL) {
    fprintf(f, "X\t%d\t%d\t%d\t%d\t%s\n", R->p->linedefined, R->h, R->e, R->r->fun, R->why ? R->why : "?");
    fclose(f); return;
  }
  fprintf(f, "R\t%d\t%lx\t%lu\t%d\t%d\t%d\t%d\t%d\n", ++prof_seq, (unsigned long)(uintptr_t)code,
          (unsigned long)R->v->size, R->p->linedefined, R->h, R->e, R->r->fun, R->r->nver + 1);
  if (prof_cur) { prof_cur->seq = prof_seq; prof_cur->next = prof_all; prof_all = prof_cur; }
  for (it = 0; it < R->nitems; it++) {
    const Item *i = &R->items[it];
    int pc = i->srcpc;
    const char *n = prof_note[pc];
    int k = pc - CT(R, pc)->start;
    const Proto *p = CT(R, pc)->p;
    OpCode o = (k < p->sizecode) ? GET_OPCODE(p->code[k]) : OP_JMP;
    if (o == OP_GETTABUP || o == OP_GETFIELD || o == OP_SELF || o == OP_SETFIELD) {
      const TString *u = (o == OP_GETTABUP) ? p->upvalues[GETARG_B(p->code[k])].name : NULL;
      n = prof_str("%s.%s", u ? getstr(u) : "", (const char *)getstr(gco2ts(fieldkey(p, p->code[k]))));
    }
    fprintf(f, "I\t%x\t%u\t%x\t%u\t%d\t%d\t%d\t%d\t%s\t%s\t%s\n", i->off, i->size,
            i->coff, (unsigned)luaJ_stencil(i->st)->csize, i->role, pc, prof_line(R, pc),
            CT(R, pc)->depth, luaJ_opname(GET_OPCODE(CT(R, pc)->p->code[
              pc - CT(R, pc)->start < CT(R, pc)->n ? pc - CT(R, pc)->start : 0])),
            luaJ_stencilname(i->st), n ? n : "");
  }
  /* the exits: item, kind, hoist, pc of the check, slot */
  for (it = 0; it < R->nexits; it++)
    fprintf(f, "E\t%d\t%d\t%d\t%d\t%d\t%s\n", R->exits[it].item, R->exits[it].kind,
            R->exits[it].hoist, prof_line(R, R->exits[it].kind >= EX_GUARD || R->exits[it].kind == EX_SLOW ? R->exits[it].gpc : R->exits[it].tpc),
            R->exits[it].slot,
            luaJ_opname(GET_OPCODE(R->code[R->exits[it].kind >= EX_GUARD ? R->exits[it].gpc : R->exits[it].tpc])));
  fclose(f);
}

/* why the call at 'pc' is a call */
static void prof_call (TR *R, int pc, const char *why) {
  int ty;
  const TValue *v = specval(R, pc, GETARG_A(R->code[pc]), 0, &ty);
  prof_note[pc] = prof_str("%s %s", prof_callee(R->L, v), why);
}
