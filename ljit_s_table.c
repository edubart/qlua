/*
** $Id: ljit_s_table.c $
** Copy-and-patch JIT: TABLE family stencils
** See Copyright Notice in lua.h
**
** Owns: GETTABUP, GETTABLE, GETI, GETFIELD, SETTABUP, SETTABLE,
** SETI, SETFIELD, SELF, LEN, NEWTABLE (EXTRAARG: CONT = pc+2), SETLIST
** (EXTRAARG when k: CONT = pc+2; vB=0 reads L->top).
** Helpers and the selector live in ljit_r_table.c.  See the family
** author guide at the top of ljit_stencil.h.
**
** Every stencil mirrors its case in luaV_execute (lvm.c): the fast paths
** are the core's luaV_fastget/fastgeti/fastset/fastseti (copied as
** T_FAST* with branch hints; they inline the array part), the slow
** paths are 'Protect'-ed calls to luaV_finishget/luaV_finishset
** (metamethods: may reallocate the stack, yield or set hooks), followed
** by a base reload and a trap poll.
** In front of them (M3): constant short-string keys probe the node chain
** inline with the hash known at compile time (t_hgetshortstr), gets
** resolve the one-level class idiom (__index = plain table) inline, sets
** handle live and dead keys inline, and integer keys hit the array part
** through T_ARRGET/T_ARRSET.  A miss in any of them falls into the
** unchanged generic path, which redoes the access from scratch.
** Variants '__k' take the value to store (RKC) from K[C] instead of
** R[C]; NEWTABLE/SETLIST '__k' add the EXTRAARG.
*/

#define ljit_s_table_c

#include "ljit_stencil.h"
#include "lapi.h"


/* 'Protect' tail of a slow path: base and trap after a Full call */
#define T_AFTERCALL(xh)	{ JIT_RELOADBASE(); JIT_POLL(xh); }

/* as in lvm.c */
#if !defined(luai_threadyield)
#define luai_threadyield(L)	{lua_unlock(L); lua_lock(L);}
#endif

/* 'checkGC(L, c)' of lvm.c */
#define T_CHECKGC(c)  \
	{ luaC_condGC(L, (JIT_SAVEPC(), L->top.p = (c)), (void)0);  \
	  luai_threadyield(L); }

/* slow paths of GETI/SETI: luaV_finishget/finishset with an integer
   key (a TValue on the native stack cannot cross a musttail) */
LUAJ_HELPER void luaJ_h_finishgeti (lua_State *L, const TValue *t,
                                    lua_Integer k, StkId ra, lu_byte tag)
                                    LUAJ_COLD;
LUAJ_HELPER void luaJ_h_finishseti (lua_State *L, const TValue *t,
                                    lua_Integer k, TValue *val, int hres)
                                    LUAJ_COLD;

/*
** luaV_fastget/fastgeti/fastset/fastseti of lvm.h, verbatim except for
** the branch hint (GCC otherwise lays the slow path out first)
*/
#define T_FASTGET(t,k,res,f,tag) \
  (tag = (jit_unlikely(!ttistable(t)) ? LUA_VNOTABLE : f(hvalue(t), k, res)))
#define T_FASTGETI(t,k,res,tag) \
  if (jit_unlikely(!ttistable(t))) tag = LUA_VNOTABLE; \
  else { luaH_fastgeti(hvalue(t), k, res, tag); }
#define T_FASTSET(t,k,val,hres,f) \
  (hres = (jit_unlikely(!ttistable(t)) ? HNOTATABLE : f(hvalue(t), k, val)))
#define T_FASTSETI(t,k,val,hres) \
  if (jit_unlikely(!ttistable(t))) hres = HNOTATABLE; \
  else { luaH_fastseti(hvalue(t), k, val, hres); }

/*
** luaH_Hgetshortstr inlined, with the key's hash known when compiling
** (hole KC_HASH/KB_HASH): walk the collision chain from the main
** position.  Returns the value slot, or NULL when the key is absent.
** 'cache' is a per-site slot (hole NCACHE) holding the node index where
** the key was last found: that node is tried first (masked, so always in
** range; a live short-string key occupies at most one node, so a match
** there is the key's node), and a hit elsewhere updates it.  This skips
** the chain walk when the key is off its main position.
*/
static inline __attribute__((always_inline))
TValue *t_hgetshortstr (const Table *h, const TString *key, unsigned hash,
                        uint32_t *cache) {
  Node *node = h->node;
  unsigned mask = sizenode(h) - 1;
  Node *n = node + (*cache & mask);
  if (jit_likely(keyisshrstr(n) && keyval(n).gc == obj2gco(key)))
    return gval(n);
  n = node + (hash & mask);
  for (;;) {
    if (keyisshrstr(n) && keyval(n).gc == obj2gco(key)) {
      *cache = (uint32_t)(n - node);
      return gval(n);
    }
    else {
      int nx = gnext(n);
      if (nx == 0)
        return NULL;
      n += nx;
    }
  }
}

/* the per-site cache slots of this pc */
#define T_CACHE0	(&JIT_DATA(NCACHE)[0])
#define T_CACHE1	(&JIT_DATA(NCACHE)[1])
#define T_CACHE2	(&JIT_DATA(NCACHE)[2])

/*
** Get 't[key]' (key a short string with hash 'hash') into 'res', where
** 't' is a table: the instance itself, or, when the key is absent there
** and its metatable's __index is a plain table, that table (the class
** idiom; one level, as the first iteration of luaV_finishget).  Returns
** 1 on success; 0 means "do the generic luaV_finishget from scratch"
** (these lookups have no side effects).
*/
static inline __attribute__((always_inline))
int t_getstr (lua_State *L, Table *h, const TString *key, unsigned hash,
              TValue *res) {
  const TValue *slot = t_hgetshortstr(h, key, hash, T_CACHE0);
  if (jit_likely(slot != NULL && !isempty(slot))) {
    setobj(L, res, slot);
    return 1;
  }
  else {
    Table *mt = h->metatable;
    if (mt == NULL) {  /* no metamethod? */
      setnilvalue(res);  /* result is nil */
      return 1;
    }
    if (!(mt->flags & (1u << TM_INDEX))) {  /* may have __index? */
      TString *ename = G(L)->tmname[TM_INDEX];
      const TValue *tm = t_hgetshortstr(mt, ename, ename->hash, T_CACHE1);
      if (tm != NULL && ttistable(tm)) {  /* __index is a table? */
        Table *c = hvalue(tm);
        slot = t_hgetshortstr(c, key, hash, T_CACHE2);
        if (slot != NULL && !isempty(slot)) {
          setobj(L, res, slot);
          return 1;
        }
        if (c->metatable == NULL) {  /* end of the chain? */
          setnilvalue(res);
          return 1;
        }
      }
    }
    return 0;
  }
}

/* GETTABUP/GETFIELD/SELF body: R[A] := t[K[C]] */
#define T_GETSTR(t)  \
  if (jit_likely(ttistable(t)) &&  \
      jit_likely(t_getstr(L, hvalue(t), tsvalue(JIT_KC),  \
                          (unsigned)JIT_S32(KC_HASH), s2v(ra))))  \
    JIT_NEXT();  \
  JIT_SAVESTATE();  \
  luaV_finishget(L, t, JIT_DADDR(KC), ra,  \
                 ttistable(t) ? LUA_VNIL : LUA_VNOTABLE);  \
  T_AFTERCALL(X1);  \
  JIT_NEXT();

/*
** Array-part fast paths (luaH_fastgeti/luaH_fastseti on the hit side
** only), indexed by the Lua key 'k' itself: the value of key k is at
** array[-k] and its tag at (lu_byte*)array + sizeof(unsigned) - 1 + k.
** Every load happens before any store, so that GCC does not reload
** 'array' after the byte store of the tag (a char store aliases all).
** On a hit they continue at CONT; otherwise they fall through and the
** stencil runs its generic path from scratch.
*/
#define T_ARRGET(t,key,res)  \
  if (jit_likely(ttistable(t))) {  \
    Table *h_ = hvalue(t);  \
    lua_Integer k_ = (key);  \
    if (jit_likely(l_castS2U(k_) - 1u < h_->asize)) {  \
      Value *arr_ = h_->array;  \
      lu_byte tag_ = *(cast(lu_byte*, arr_) + sizeof(unsigned) - 1 + k_);  \
      Value v_ = arr_[-k_];  \
      if (jit_likely(!tagisempty(tag_))) {  \
        TValue *res_ = (res);  \
        res_->value_ = v_; settt_(res_, tag_);  \
        JIT_NEXT();  \
      }  \
    }  \
  }

#define T_ARRSET(t,key,val)  \
  if (jit_likely(ttistable(t))) {  \
    Table *h_ = hvalue(t);  \
    lua_Integer k_ = (key);  \
    if (jit_likely(l_castS2U(k_) - 1u < h_->asize)) {  \
      Value *arr_ = h_->array;  \
      lu_byte *tagp_ = cast(lu_byte*, arr_) + sizeof(unsigned) - 1 + k_;  \
      const TValue *val_ = (val);  \
      lu_byte vt_ = rawtt(val_);  \
      Value vv_ = val_->value_;  \
      if (jit_likely(!tagisempty(*tagp_)) ||  \
          checknoTM(h_->metatable, TM_NEWINDEX)) {  \
        arr_[-k_] = vv_; *tagp_ = vt_;  \
        if ((vt_ & BIT_ISCOLLECTABLE) && isblack(h_) && iswhite(vv_.gc))  \
          luaC_barrierback_(L, obj2gco(h_));  \
        JIT_NEXT();  \
      }  \
    }  \
  }

/* absent key in a table without a metatable: the result is nil (the
   first step of luaV_finishget) */
#define T_NILIFNOMT(t,tag)  \
  if (tag != LUA_VNOTABLE && hvalue(t)->metatable == NULL) {  \
    setnilvalue(s2v(ra));  \
    JIT_NEXT();  \
  }

/* upvalue 'idx' of the running closure */
#define T_UPVAL(idx)	(clLvalue(s2v(ci->func.p))->upvals[idx]->v.p)


/*
** {======================================================
** Gets
** =======================================================
*/

JIT_STENCIL(GETTABUP) {
  StkId ra = JIT_RA;
  TValue *upval = T_UPVAL(JIT_U32(B));
  T_GETSTR(upval)
}


JIT_STENCIL(GETTABLE) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  TValue *rc = JIT_vRC;
  lu_byte tag;
  if (jit_likely(ttisinteger(rc)))
    T_ARRGET(rb, ivalue(rc), s2v(ra))
  if (ttisinteger(rc)) {  /* fast track for integers? */
    T_FASTGETI(rb, ivalue(rc), s2v(ra), tag);
  }
  else
    T_FASTGET(rb, rc, s2v(ra), luaH_get, tag);
  if (jit_unlikely(tagisempty(tag))) {
    T_NILIFNOMT(rb, tag)
    JIT_SAVESTATE();
    luaV_finishget(L, rb, rc, ra, tag);
    T_AFTERCALL(X1);
  }
  JIT_NEXT();
}


JIT_STENCIL(GETI) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  lua_Integer c = (lua_Integer)JIT_S32(C);  /* S32: no 'C-1' reloc */
  lu_byte tag;
  T_ARRGET(rb, c, s2v(ra))
  T_FASTGETI(rb, c, s2v(ra), tag);
  if (jit_unlikely(tagisempty(tag))) {
    T_NILIFNOMT(rb, tag)
    JIT_SAVESTATE();
    luaJ_h_finishgeti(L, rb, c, ra, tag);
    T_AFTERCALL(X1);
  }
  JIT_NEXT();
}


JIT_STENCIL(GETFIELD) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  T_GETSTR(rb)
}


JIT_STENCIL(SELF) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  setobj2s(L, ra + 1, rb);
  T_GETSTR(rb)
}


/*
** OP_LEN.  Strings inline; a table without __len (no metatable, or the
** absence cached in its flags) inline when luaH_getn would answer from
** the vicinity of its length hint: t[hint] present and t[hint+1] (or
** t[hint+2], which moves the hint by one, as luaH_getn does) the first
** empty array slot.  Everything else goes to luaV_objlen.
*/
JIT_STENCIL(LEN) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  if (jit_likely(ttistable(rb))) {
    Table *h = hvalue(rb);
    Table *mt = h->metatable;
    unsigned asize = h->asize;
    if (jit_likely(mt == NULL || (mt->flags & (1u << TM_LEN)))) {
      /* tag of array key k (1 <= k <= asize) is tags[k] */
      const lu_byte *tags = cast(lu_byte*, h->array) + sizeof(unsigned) - 1;
      unsigned limit = asize > 0 ? *lenhint(h) : 0;
      if (jit_likely(limit - 1u < asize - 1u) &&  /* 1 <= limit < asize */
          jit_likely(!tagisempty(tags[limit]))) {
        if (tagisempty(tags[limit + 1])) {
          setivalue(s2v(ra), (lua_Integer)limit);
          JIT_NEXT();
        }
        if (limit + 1u < asize && tagisempty(tags[limit + 2])) {
          *lenhint(h) = limit + 1u;
          setivalue(s2v(ra), (lua_Integer)(limit + 1u));
          JIT_NEXT();
        }
      }
    }
  }
  else if (ttisshrstring(rb)) {
    setivalue(s2v(ra), tsvalue(rb)->shrlen);
    JIT_NEXT();
  }
  else if (ttislngstring(rb)) {
    setivalue(s2v(ra), cast_st2S(tsvalue(rb)->u.lnglen));
    JIT_NEXT();
  }
  JIT_SAVESTATE();
  luaV_objlen(L, ra, rb);
  T_AFTERCALL(X1);
  JIT_NEXT();
}

/* }====================================================== */


/*
** {======================================================
** Sets ('rc' is RKC: R[C], or K[C] in the '__k' variants)
** =======================================================
*/

#define T_RKC(isk)	((isk) ? JIT_DADDR(KC) : JIT_vRC)

/* finish a set: barrier on success, 'Protect'-ed luaV_finishset if not */
#define T_FINISHSET(t,key,rc,hres)  \
  if (jit_likely(hres == HOK))  \
    luaV_finishfastset(L, t, rc);  \
  else {  \
    JIT_SAVESTATE();  \
    luaV_finishset(L, t, key, rc, hres);  \
    T_AFTERCALL(X1);  \
  }


/*
** Fast path of a set with a short-string key K[B]: the key exists with
** a non-nil value (the first case of luaH_psetshortstr); then only the
** barrier of luaV_finishfastset remains.
*/
#define T_SETSTR_FAST(t,rc)  \
  if (jit_likely(ttistable(t))) {  \
    Table *h_ = hvalue(t);  \
    TValue *slot_ = t_hgetshortstr(h_, tsvalue(JIT_KB),  \
                                   (unsigned)JIT_S32(KB_HASH), T_CACHE0);  \
    if (jit_likely(slot_ != NULL)) {  \
      if (jit_likely(!ttisnil(slot_))) {  \
        setobj(L, slot_, rc);  \
        luaC_barrierback(L, obj2gco(h_), rc);  \
        JIT_NEXT();  \
      }  \
      else if (h_->metatable == NULL ||  \
               (h_->metatable->flags & (1u << TM_NEWINDEX))) {  \
        /* key present with no value and no __newindex: the  \
           luaH_finishset path of luaV_finishset */  \
        setobj(L, slot_, rc);  \
        invalidateTMcache(h_);  \
        luaC_barrierback(L, obj2gco(h_), rc);  \
        JIT_NEXT();  \
      }  \
    }  \
  }

#define T_SETTABUP(name,isk)  \
JIT_STENCIL(name) {  \
  int hres;  \
  TValue *upval = T_UPVAL(JIT_U32(A));  \
  TValue *rc = T_RKC(isk);  \
  TString *key = tsvalue(JIT_KB);  /* key must be a short string */  \
  T_SETSTR_FAST(upval, rc)  \
  T_FASTSET(upval, key, rc, hres, luaH_psetshortstr);  \
  T_FINISHSET(upval, JIT_DADDR(KB), rc, hres)  \
  JIT_NEXT();  \
}

T_SETTABUP(SETTABUP, 0)
T_SETTABUP(SETTABUP__k, 1)


#define T_SETTABLE(name,isk)  \
JIT_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  int hres;  \
  TValue *rb = JIT_vRB;  /* key (table is in 'ra') */  \
  TValue *rc = T_RKC(isk);  /* value */  \
  if (jit_likely(ttisinteger(rb)))  \
    T_ARRSET(s2v(ra), ivalue(rb), rc)  \
  if (ttisinteger(rb)) {  /* fast track for integers? */  \
    T_FASTSETI(s2v(ra), ivalue(rb), rc, hres);  \
  }  \
  else {  \
    T_FASTSET(s2v(ra), rb, rc, hres, luaH_pset);  \
  }  \
  T_FINISHSET(s2v(ra), rb, rc, hres)  \
  JIT_NEXT();  \
}

T_SETTABLE(SETTABLE, 0)
T_SETTABLE(SETTABLE__k, 1)


#define T_SETI(name,isk)  \
JIT_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  int hres;  \
  lua_Integer b = (lua_Integer)JIT_S32(B);  /* S32: no 'B-1' reloc */  \
  TValue *rc = T_RKC(isk);  \
  T_ARRSET(s2v(ra), b, rc)  \
  T_FASTSETI(s2v(ra), b, rc, hres);  \
  if (jit_likely(hres == HOK))  \
    luaV_finishfastset(L, s2v(ra), rc);  \
  else {  \
    JIT_SAVESTATE();  \
    luaJ_h_finishseti(L, s2v(ra), b, rc, hres);  \
    T_AFTERCALL(X1);  \
  }  \
  JIT_NEXT();  \
}

T_SETI(SETI, 0)
T_SETI(SETI__k, 1)


#define T_SETFIELD(name,isk)  \
JIT_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  int hres;  \
  TValue *rc = T_RKC(isk);  \
  TString *key = tsvalue(JIT_KB);  /* key must be a short string */  \
  T_SETSTR_FAST(s2v(ra), rc)  \
  T_FASTSET(s2v(ra), key, rc, hres, luaH_psetshortstr);  \
  T_FINISHSET(s2v(ra), JIT_DADDR(KB), rc, hres)  \
  JIT_NEXT();  \
}

T_SETFIELD(SETFIELD, 0)
T_SETFIELD(SETFIELD__k, 1)

/* }====================================================== */


/*
** {======================================================
** Constructors
** =======================================================
*/

/*
** OP_NEWTABLE (always followed by its EXTRAARG: CONT = pc+2, PC1
** includes it, and an exit after it is X2).  vB is log2(hash size)+1,
** vC the array size; '__k' adds EXTRAARG * (MAXARG_vC + 1).  savedpc is
** set before the allocation too (the interpreter leaves it stale there:
** memory errors do not report positions, so this changes nothing).
*/
#define T_NEWTABLE(name,isk)  \
JIT_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  unsigned b = (unsigned)JIT_U32(B);  /* log2(hash size) + 1 */  \
  unsigned c = (unsigned)JIT_U32(C);  /* array size */  \
  Table *t;  \
  if (b > 0)  \
    b = 1u << (b - 1);  /* hash size is 2^(b - 1) */  \
  if (isk)  \
    c += (unsigned)JIT_U32(AX) * (MAXARG_vC + 1);  \
  JIT_SAVEPC();  \
  L->top.p = ra + 1;  /* correct top in case of emergency GC */  \
  t = luaH_new(L);  /* memory allocation */  \
  sethvalue2s(L, ra, t);  \
  if (b != 0 || c != 0)  \
    luaH_resize(L, t, c, b);  /* idem */  \
  T_CHECKGC(ra + 1);  \
  T_AFTERCALL(X2);  \
  JIT_NEXT();  \
}

T_NEWTABLE(NEWTABLE, 0)
T_NEWTABLE(NEWTABLE__k, 1)


/*
** OP_SETLIST: vB = 0 means "up to L->top" (set by the preceding open
** CALL/VARARG, I3); otherwise top = ci->top for emergency GCs.  '__k'
** has an EXTRAARG (CONT = pc+2).  No Lua code can run here (resizing
** the array only allocates), so neither base nor trap change.
*/
#define T_SETLIST(name,isk)  \
JIT_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  unsigned n = (unsigned)JIT_U32(B);  \
  unsigned last = (unsigned)JIT_U32(C);  \
  Table *h = hvalue(s2v(ra));  \
  if (n == 0)  \
    n = (unsigned)(L->top.p - ra) - 1;  /* get up to the top */  \
  else  \
    L->top.p = ci->top.p;  /* correct top in case of emergency GC */  \
  last += n;  \
  if (isk)  \
    last += (unsigned)JIT_U32(AX) * (MAXARG_vC + 1);  \
  if (jit_unlikely(last > h->asize)) {  /* needs more space? */  \
    JIT_SAVEPC();  \
    luaH_resizearray(L, h, last);  /* preallocate it at once */  \
  }  \
  for (; n > 0; n--) {  \
    TValue *val = s2v(ra + n);  \
    obj2arr(h, last - 1, val);  \
    last--;  \
    luaC_barrierback(L, obj2gco(h), val);  \
  }  \
  JIT_NEXT();  \
}

T_SETLIST(SETLIST, 0)
T_SETLIST(SETLIST__k, 1)

/* }====================================================== */
