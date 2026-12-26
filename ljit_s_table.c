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
** In front of them: constant short-string keys probe the node chain
** inline with the hash known at compile time (t_hgetshortstr), gets
** resolve the class idiom (__index = plain table) inline, sets
** handle live and dead keys inline, and integer keys hit the array part
** through T_ARRGET/T_ARRSET.  A miss in any of them falls into the
** unchanged generic path, which redoes the access from scratch.
** Variants '__k' take the value to store (RKC) from K[C] instead of
** R[C]; NEWTABLE/SETLIST '__k' add the EXTRAARG.
*/

#define ljit_s_table_c

#include "ljit_stencil.h"
#include "ljit_s_look.h"
#include "lapi.h"


/*
** Slow paths, TAIL-called (ljit_r_table.c), so that no get/set stencil
** needs a stack frame: 'luaJ_h_tabslow' redoes the whole instruction
** (savedpc[-1]) as lvm.c, with its 'Protect' tail, and continues at
** CONT; 'luaJ_h_tabbarrier' is the GC barrier of a fast set.
*/

/* the last key of a constructor (template TPL) gets nil in its new table 'h': the
   others stay where they are, and the key goes ('cutof', ljit_r_table.c); or go on */
#define T_CUTFIELD(h_)  \
  { Table *h = h_;  \
    const JitTpl *p_ = (const JitTpl *)JIT_U64(TPL);  \
    Node *n = h->node + p_->cut - 1;  \
    if (jit_likely(p_->cut != 0) && !JIT_MUTATED("t1.cut.off") &&  \
        (jit_likely(h->node->u.lid == p_->t.node->u.lid) || JIT_MUTATED("t1.cut.lid")) &&  \
        (jit_likely(keyval(n).gc == obj2gco(tsvalue(JIT_KB))) ||  \
         JIT_MUTATED("t1.cut.last")) &&  \
        (jit_likely(isempty(gval(n)) && h->metatable == NULL) ||  \
         JIT_MUTATED("t1.cut.changed"))) {  \
      setnilkey(n);  \
      gnext(n) = 0; gnext(h->node + p_->prev) = p_->prevnext;  \
      if (h->lsizenode >= 3) ((Node **)(void *)h->node)[-1] = h->node + p_->cutfree;  \
      h->node->u.lid = p_->cutlid;  \
      JIT_NEXT();  \
    } }

/* the class of a method that is called: its changes are to be seen */
#define T_WATCH(t)  \
  if (isself) ((Table *)(uintptr_t)(t))->flags |= WATCHED;
/* leave for the generic path (the fast attempts had no side effects) */
#define T_SLOW()  \
  { JIT_SAVESTATE();  \
    JIT_TAILHELPER(luaJ_h_tabslow)(L, ci, base, JIT_ADDR(CONT)); }
#define T_NILFIELD(h)  \
  { T_CUTFIELD(h)  \
    JIT_SAVESTATE();  \
    JIT_TAILHELPER(luaJ_h_nilfield)(L, ci, base, (JitTpl *)JIT_U64(TPL),  \
                                    JIT_ADDR(CONT)); }

/* 'luaC_barrierback(L, h, v)' (value parts already loaded), then CONT */
#define T_BARRIERNEXT(h,vt,vv)  \
  { if (((vt) & BIT_ISCOLLECTABLE) && isblack(h) && iswhite((vv).gc) &&  \
        !JIT_MUTATED("t1.table.barrier"))  \
      JIT_TAILHELPER(luaJ_h_tabbarrier)(L, ci, base, (h),  \
                                            JIT_ADDR(CONT));  \
    JIT_NEXT(); }


/* the value of 'key', if it is where the slot says, or NULL */
static inline __attribute__((always_inline))
TValue *t_cached (const Table *h, const TString *key, const uint32_t *cache) {
  uint32_t c = *cache;
  if (jit_likely(T_CVALID(h, c) || JIT_MUTATED("t1.ncache.size"))) {
    Node *n = T_CNODE(h, c);
    if (jit_likely(JIT_MUTATED("t1.ncache.key") ||
                   (keyisshrstr(n) && keyval(n).gc == obj2gco(key))))
      return gval(n);
  }
  return NULL;
}


static inline __attribute__((always_inline))
TValue *t_hgetshortstr2 (const Table *h, const TString *key, int hk,
                         uint32_t *cache, uint32_t *cache2, int way2) {
  TValue *v = t_cached(h, key, cache);
  return jit_likely(v != NULL) ? v :
                                 t_uncached(h, key, hk, cache, cache2, way2);
}


#define t_hgetshortstr(h,key,hk,cache)  \
	t_hgetshortstr2(h, key, hk, cache, cache, 0)

/*
** t_hgetshortstr for a key that is usually ABSENT (the instance probe of
** SELF): the cache slot holds the key's main position for the table's
** node size (a pure function of 'hash' and lsizenode), so the chain walk
** that proves absence starts one add away from 'h->node'.  Same result
** as t_hgetshortstr: the whole chain from the main position is walked.
*/
static inline __attribute__((always_inline))
TValue *t_hgetabsent (const Table *h, const TString *key, int hk,
                      uint32_t *cache) {
  Node *node = h->node;
  uint32_t c = *cache;
  Node *n;
  if (jit_likely(T_CVALID(h, c)))
    n = T_CNODE(h, c);
  else {
    size_t off;
    n = MAINPOS(h, T_HASH(hk, key));
    off = (size_t)((char *)n - (char *)node);
    if (off < T_CMAXOFF)
      *cache = T_CENC(off, h->lsizenode);
  }
  for (;;) {  /* (the pointer first: the mp usually holds another key) */
    if (jit_unlikely(keyval(n).gc == obj2gco(key)) && keyisshrstr(n))
      return gval(n);
    else {
      int nx = gnext(n);
      if (jit_likely(nx == 0))
        return NULL;
      n += nx;
    }
  }
}

/* 'jit_kvtags' of a short-string key with a value of type 'vt' */
#define T_KV(vt)	((ctb(LUA_VSHRSTR) << 8) | ctb(vt))

/* the table again, in another register if need be (cold, as above: where
   registers are short, the usual path would make the copies) */
static inline __attribute__((always_inline))
Table *t_cold (Table *h) {
  __asm__("" : "+r"(h));
  return h;
}

/*
** May the value with tag 'tg' of a string key in 'h' be replaced?  Not nil.  If
** methods of a watched table may be found by it (a function, or the table at
** '__index'), that is a change, unless it is known to be 'none'.  The usual
** ones first: neither, nor of a type in 'more'.
*/
#define T_BIT(t)	(1u << ((t) & 31))
#define T_PLAIN(tg,more)  \
	jit_likely(~(T_BIT(LUA_VNIL) | T_BIT(LUA_VEMPTY) | T_BIT(LUA_VLCL) |  \
	             T_BIT(LUA_VLCF) | (more)) >> ((tg) & 31) & 1)
#define T_OVER(h,tg,none,nilpoint)  \
	(T_PLAIN(tg, T_BIT(LUA_VTABLE)) ||  \
	 ((novariant(tg) != LUA_TNIL || JIT_MUTATED(nilpoint)) &&  \
	  (!(t_cold(h)->flags & WATCHED) || (none) ||  \
	   JIT_MUTATED("t1.class.watch") || T_CHANGED(h))))

/* the per-site cache slots of this pc */
#define T_CACHE0	(&JIT_DATA(NCACHE)[0])
#define T_CACHE1	(&JIT_DATA(NCACHE)[1])
#define T_CACHE2	(&JIT_DATA(NCACHE)[2])
#define T_CACHE3	(&JIT_DATA(NCACHE)[3])

/*
** The same for a key that class 'c', which has a metatable, lacks: further
** tables by '__index' (parent classes).
*/
static inline __attribute__((always_inline))
int t_parents (lua_State *L, const Table *c, const TString *key,
               const TString *ename, TValue *res) {
  int n;
  for (n = 0; n < 100; n++) {  /* (more, or a cycle: the generic path) */
    const TValue *v = t_hgetstr(c->metatable, ename);
    if (v != NULL && !isempty(v)) {
      if (!ttistable(v) && !JIT_MUTATED("t1.class.parenttab")) return 0;
      c = hvalue(v);
      v = t_hgetstr(c, key);
      if (v != NULL && !isempty(v)) {
        setobj(L, res, v);
        return 1;
      }
      if (c->metatable != NULL) continue;
    }
    setnilvalue(res);
    return 1;
  }
  return 0;
}

/*
** Get 't[key]' (key a short string with hash 'hash') into 'res', where
** 't' is a table: the instance itself, or, when the key is absent there
** and its metatable's __index is a plain table, that table (the class
** idiom, as the first iteration of luaV_finishget; then its parents).  Returns
** 1 on success; 0 means "do the generic luaV_finishget from scratch"
** (these lookups have no side effects).  'slot' is what 't' has.
*/
static inline __attribute__((always_inline))
int t_getstr (lua_State *L, Table *h, const TString *key, int hk,
              const TValue *slot, TValue *res, int isself) {
  /* (hints: SELF expects the class path, the others the instance) */
  if (isself ? jit_unlikely(slot != NULL && !isempty(slot))
             : jit_likely(slot != NULL && (!isempty(slot) ||
                                           JIT_MUTATED("t1.getstr.nonempty")))) {
    setobj(L, res, slot);
    return 1;
  }
  else {
    Table *mt = h->metatable;
    if (jit_unlikely(mt == NULL || JIT_MUTATED("t1.getstr.nomt"))) {  /* no metamethod? */
      setnilvalue(res);  /* result is nil */
      return 1;
    }
    {
      TString *ename = G(L)->tmname[TM_INDEX];
      Table *c;
      uint32_t c1 = *T_CACHE1;
      Node *n1 = T_CNODE(mt, c1);
      if (jit_likely(T_CVALID(mt, c1)) &&
          jit_likely(jit_kvtags(n1) == T_KV(LUA_VTABLE) ||
                     JIT_MUTATED("t1.class.idxtag")) &&
          jit_likely(keyval(n1).gc == obj2gco(ename)))
        c = hvalue(gval(n1));  /* cached '__index' node holding a table
                                  (the flags only cache absence) */
      else {
        const TValue *tm;
        T_WATCH(mt)
        tm = (mt->flags & (1u << TM_INDEX)) ? NULL :
                           t_hgetshortstr(mt, ename, T_HK_STR, T_CACHE1);
        if (tm == NULL || isempty(tm)) {  /* no __index? */
          setnilvalue(res);
          return 1;
        }
        c = ttistable(tm) ? hvalue(tm) : NULL;
      }
      if (jit_likely(c != NULL)) {  /* __index a table? */
        /* SELF: the method is there, cache its node (2 ways); others:
           usually an absent field (nil in the instance), so cache the
           key's main position there, which makes the absence proof one
           node long in the common case */
        if (isself) {
          slot = t_cached(c, key, T_CACHE2);
          if (jit_unlikely(slot == NULL)) {
            T_WATCH(c)
            slot = t_uncached(c, key, hk, T_CACHE2, T_CACHE3, 1);
          }
        }
        else
          slot = t_hgetabsent(c, key, hk, T_CACHE2);
        if (jit_likely(slot != NULL && !isempty(slot))) {
          setobj(L, res, slot);
          return 1;
        }
        if (c->metatable == NULL || JIT_MUTATED("t1.class.absent")) {  /* end of the chain? */
          setnilvalue(res);
          return 1;
        }
        return t_parents(L, c, key, ename, res);
      }
    }
    return 0;
  }
}

/*
** SELF with a string or a full userdata as receiver ('s:sub(i, j)',
** 'object:f()'): luaV_finishget's first iteration for a non-table, i.e.
** 'luaT_gettmbyobj(L, o, TM_INDEX)' (its metatable 'mt', probed for
** "__index" with luaH_getshortstr), when that __index is a plain table (the
** library's methods): then 'luaV_fastget' on it.  Nothing is cached but node
** positions, each verified on use (size, key pointer and tags): a
** replaced or changed metatable, a replaced __index or a removed method
** fails a check and the caller takes the generic path, which redoes
** everything.  Returns 1 with the method in 'res', or 0.
*/
static inline __attribute__((always_inline))
int t_selfmt (lua_State *L, Table *mt, const TString *key, int hk, TValue *res) {
  TString *ename = G(L)->tmname[TM_INDEX];
  Table *c;
  const TValue *slot;
  uint32_t c1;
  Node *n1;
  if (jit_unlikely(mt == NULL) && !JIT_MUTATED("t1.strself.nomt"))
    return 0;  /* no metatable: an error */
  c1 = *T_CACHE1;
  n1 = T_CNODE(mt, c1);
  if (jit_likely(T_CVALID(mt, c1)) &&
      jit_likely(jit_kvtags(n1) == T_KV(LUA_VTABLE) ||
                 JIT_MUTATED("t1.strself.idxtag")) &&
      jit_likely(keyval(n1).gc == obj2gco(ename) ||
                 JIT_MUTATED("t1.strself.idxkey")))
    c = hvalue(gval(n1));  /* cached '__index' node holding a table */
  else {
    const TValue *tm = t_hgetshortstr(mt, ename, T_HK_STR, T_CACHE1);
    if ((tm == NULL && !JIT_MUTATED("t1.strself.idxnone")) ||
        (!ttistable(tm) && !JIT_MUTATED("t1.strself.idxtab")))
      return 0;  /* absent, or not a table? */
    c = hvalue(tm);
  }
  slot = t_hgetshortstr(c, key, hk, T_CACHE2);
  if (jit_likely(slot != NULL && (!isempty(slot) ||
                                  JIT_MUTATED("t1.strself.nonempty")))) {
    setobj(L, res, slot);
    return 1;
  }
  if (c->metatable == NULL || JIT_MUTATED("t1.strself.absent")) {
    setnilvalue(res);  /* absent in a table without metatable: nil */
    return 1;
  }
  return 0;
}

/* GETTABUP/GETFIELD body: R[A] := t[K[C]].  (The usual case apart, so that the
   rest takes no register of it) */
#define T_GETSTR(t)  \
  if (jit_likely(ttistable(t))) { T_GETSTRH(hvalue(t)) }  \
  T_SLOW()
#define T_GETSTRH(h)  \
    const TValue *v_ = t_cached(h, tsvalue(JIT_KC), T_CACHE0);  \
    if (jit_likely(v_ != NULL && !isempty(v_))) {  \
      setobj(L, s2v(ra), v_);  \
      JIT_NEXT();  \
    }  \
    if (v_ == NULL)  \
      v_ = t_uncached(h, tsvalue(JIT_KC), T_HK_KC, T_CACHE0, T_CACHE3, 1);  \
    if (t_getstr(L, h, tsvalue(JIT_KC), T_HK_KC, v_, s2v(ra), 0))  \
      JIT_NEXT();

/* SELF body: R[A] := the method K[C] of the object 'o' with tag 'tt' */
#define T_GETMETHOD(o,tt)  \
  if (jit_likely((tt) == ctb(LUA_VTABLE))) {  \
    Table *h_ = gco2t(o);  \
    if (jit_likely(t_getstr(L, h_, tsvalue(JIT_KC), T_HK_KC,  \
                            t_hgetabsent(h_, tsvalue(JIT_KC), T_HK_KC,  \
                                         T_CACHE0), s2v(ra), 1)))  \
      JIT_NEXT();  \
  }  \
  else if (t_selfmt(L, jit_likely(novariant(tt) == LUA_TSTRING ||  \
                                  JIT_MUTATED("t1.strself.isstr"))  \
                         ? G(L)->mt[LUA_TSTRING] :  \
                       (tt) == ctb(LUA_VUSERDATA) ? gco2u(o)->metatable : NULL,  \
                    tsvalue(JIT_KC), T_HK_KC, s2v(ra)))  \
    JIT_NEXT();  \
  T_SLOW()


/*
** The same for an object that is no string (a table, a function, ...), with the
** main position of 'hashpointer'.
*/
#define T_ISOBJKEY(k)	(iscollectable(k) &&  \
	(!ttisstring(k) || JIT_MUTATED("t1.objkey.long")))
#define T_OBJPOS(h,key)  \
	gnode(h, jit_hashmod(h, point2uint(gcvalue(key))))
static inline __attribute__((always_inline))
TValue *t_hgetobj (const Table *h, const TValue *key) {
  Node *n = T_OBJPOS(h, key);
  while (keyval(n).gc != gcvalue(key) ||
         (keytt(n) != rawtt(key) && !JIT_MUTATED("t1.objkey.tag"))) {
    int nx = gnext(n);
    if (nx == 0) return NULL;
    n += nx;
  }
  return gval(n);
}

/* the C index 'u' of key 'k'.  The values grow down from 'array': value u
   is array[~u], and '~u' is one 'not' of the register the bounds check has;
   GCC would turn it into '-k' (a copy and a 'neg') if it saw the origin */
#define T_ARRIDX(u,k)  \
  lua_Unsigned u = l_castS2U(k) - 1u; __asm__("" : "+r"(u));
/* its tag and value, and the key again on a cold path */
#define T_ARRTAG(arr,u)	(*(cast(lu_byte*, arr) + sizeof(unsigned) + (u)))
#define T_ARRVAL(arr,u)	((arr)[(lua_Integer)~(u)])
#define T_ARRKEY(u)	t_arrkey(u)

/* may value 'u' of 'h', which has a metatable, be assigned without
   '__newindex'?  (cold: shares no address with the usual path) */
#define T_ARRSETOK(h,arr,u)  ({  \
  Value *a_ = (arr);  \
  __asm__("" : "+r"(a_));  \
  !tagisempty(T_ARRTAG(a_, u)) || (h->metatable->flags & (1u << TM_NEWINDEX)); })

/* the key again (cold, as above) */
static inline __attribute__((always_inline))
lua_Integer t_arrkey (lua_Unsigned u) {
  __asm__("" : "+r"(u));
  return l_castU2S(u + 1u);
}

/*
** Array-part fast paths (luaH_fastgeti/luaH_fastseti on the hit side
** only), indexed by the Lua key 'k' itself: the value of key k is at
** array[-k] and its tag at (lu_byte*)array + sizeof(unsigned) - 1 + k.
** Every load happens before any store, so that GCC does not reload
** 'array' after the byte store of the tag (a char store aliases all).
** On a hit they continue at CONT (an empty slot, or a key outside the
** array of a table with no hash part, in a table without a metatable
** reads nil); otherwise they fall through and the stencil
** runs its generic path from scratch.
*/
#define T_ARRGET(t,key,res)  \
  if (jit_likely(ttistable(t))) {  \
    Table *h_ = hvalue(t);  \
    T_ARRIDX(u_, key)  \
    if (jit_likely(u_ < h_->asize || JIT_MUTATED("t1.arrget.bound"))) {  \
      Value *arr_ = h_->array;  \
      lu_byte tag_ = T_ARRTAG(arr_, u_);  \
      Value v_ = T_ARRVAL(arr_, u_);  \
      TValue *res_ = (res);  \
      if (jit_likely(!tagisempty(tag_) || JIT_MUTATED("t1.arrget.empty"))) {  \
        res_->value_ = v_; settt_(res_, tag_);  \
        JIT_NEXT();  \
      }  \
      if (h_->metatable == NULL || JIT_MUTATED("t1.arrget.nomt")) {  \
        setnilvalue(res_);  \
        JIT_NEXT();  \
      }  \
    }  \
    else if (isdummy(h_)) {  \
      if (h_->metatable == NULL || JIT_MUTATED("t1.arrget.dummynomt")) {  \
        /* outside the array, no hash part (e.g. an empty '{}'): absent,  \
           and no metatable: nil */  \
        setnilvalue(res);  \
        JIT_NEXT();  \
      }  \
    }  \
    else {  /* the hash part: getintfromhash */  \
      const Table *g_ = t_cold(h_);  \
      const TValue *hs_ = t_hgetint(g_, T_ARRKEY(u_));  \
      TValue *res_ = (res);  \
      if (jit_likely(hs_ != NULL) && (jit_likely(!isempty(hs_)) ||  \
                                      JIT_MUTATED("t1.hashint.nonempty"))) {  \
        setobj(L, res_, hs_);  \
        JIT_NEXT();  \
      }  \
      if (g_->metatable == NULL || JIT_MUTATED("t1.hashint.nomt")) {  \
        setnilvalue(res_);  /* absent, no metatable: nil */  \
        JIT_NEXT();  \
      }  \
    }  \
  }

#define T_ARRSET(t,key,val)  \
  if (jit_likely(ttistable(t))) {  \
    Table *h_ = hvalue(t);  \
    T_ARRIDX(u_, key)  \
    if (jit_likely(u_ < h_->asize || JIT_MUTATED("t1.arrset.bound"))) {  \
      Value *arr_ = h_->array;  \
      const TValue *val_ = (val);  \
      lu_byte vt_ = rawtt(val_);  \
      Value vv_ = val_->value_;  \
      /* no metatable first: then the old tag is not read (a strided  \
         write that misses the cache does not wait for it) */  \
      if (jit_likely(!JIT_ISNZ(h_->metatable)) ||  \
          JIT_MUTATED("t1.arrset.newindex") ||  \
          T_ARRSETOK(h_, arr_, u_)) {  \
        T_ARRTAG(arr_, u_) = vt_; T_ARRVAL(arr_, u_) = vv_;  \
        T_BARRIERNEXT(h_, vt_, vv_)  \
      }  \
    }  \
    else if (!isdummy(h_)) {  /* (else an append, mostly) */  \
      /* the hash part: luaH_psetint's 'finishnodeset' when the key has  \
         a value (a store into a present key neither rehashes nor  \
         consults '__newindex'); an empty or absent slot goes to the  \
         generic path (__newindex, a new key, a rehash) */  \
      Table *g_ = t_cold(h_);  \
      TValue *hs_ = t_hgetint(g_, T_ARRKEY(u_));  \
      if (hs_ != NULL && (jit_likely(!isempty(hs_)) ||  \
                          JIT_MUTATED("t1.hashint.setnonempty"))) {  \
        const TValue *val_ = (val);  \
        lu_byte vt_ = rawtt(val_);  \
        Value vv_ = val_->value_;  \
        hs_->value_ = vv_; settt_(hs_, vt_);  \
        T_BARRIERNEXT(g_, vt_, vv_)  \
      }  \
    }  \
  }


/* upvalue 'idx' of the running closure (through base-1, as JIT_UPVAL) */
#define T_UPVAL(idx)	(JIT_CL()->upvals[idx]->v.p)


/*
** {======================================================
** Gets
** =======================================================
*/

JIT_STENCIL_STRAIGHT(GETTABUP) {
  StkId ra = JIT_RA;
  TValue *upval = JIT_UPVAL()->v.p;  /* upvals[B] (hole UVB) */
  T_GETSTR(upval)
}

JIT_STENCIL_STRAIGHT(GETTABLE) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  TValue *rc = JIT_vRC;
  lua_Integer k = rc->value_.i;  /* (if it is one) */
  if (jit_likely(ttisinteger(rc)) ||
      (ttisfloat(rc) && jit_ftoi(fltvalue(rc), &k))) {
    T_ARRGET(rb, k, s2v(ra))
  }
#define T_HASHGET(get)  \
  {  /* absent and no metatable: nil */  \
    Table *h = hvalue(rb);  \
    const TValue *slot = get;  \
    if (jit_likely(slot != NULL && !isempty(slot))) {  \
      setobj2s(L, ra, slot);  \
      JIT_NEXT();  \
    }  \
    if (h->metatable == NULL) {  \
      setnilvalue(s2v(ra));  \
      JIT_NEXT();  \
    }  \
  }
  else if (jit_likely(ttisshrstring(rc)) && jit_likely(ttistable(rb)))
    T_HASHGET(t_hgetstr(h, tsvalue(rc)))
  else if (T_ISOBJKEY(rc) && jit_likely(ttistable(rb)))
    T_HASHGET(t_hgetobj(h, rc))
  T_SLOW()
}


JIT_STENCIL_STRAIGHT(GETI) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  lua_Integer c = (lua_Integer)JIT_S32(C);  /* S32: no 'C-1' reloc */
  T_ARRGET(rb, c, s2v(ra))
  T_SLOW()
}


JIT_STENCIL_STRAIGHT(GETFIELD) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  T_GETSTR(rb)
}


JIT_STENCIL_STRAIGHT(SELF) {
  StkId ra = JIT_RA;
  TValue *rb = JIT_vRB;
  Value v = rb->value_;  /* (loaded once: the tag store aliases it) */
  lu_byte tt = rawtt(rb);
  s2v(ra + 1)->value_ = v; settt_(s2v(ra + 1), tt);  /* R[A+1] := R[B] */
  T_GETMETHOD(v.gc, tt)
}


JIT_STENCIL(LEN) {
  TValue *rb = JIT_vRB;
  if (jit_likely(ttistable(rb))) {
    Table *h = hvalue(rb);
    if (T_NOLEN(h)) {
      T_LENGTH(h, k, { setivalue(JIT_vRA, (lua_Integer)k); JIT_NEXT(); },
                     { setivalue(JIT_vRA,
                         l_castU2S(luaH_getn(L, hvalue(JIT_vRB))));
                       JIT_NEXT(); })
    }
  }
  else if (ttisshrstring(rb)) {
    setivalue(JIT_vRA, tsvalue(rb)->shrlen);
    JIT_NEXT();
  }
  else if (ttislngstring(rb)) {
    setivalue(JIT_vRA, cast_st2S(tsvalue(rb)->u.lnglen));
    JIT_NEXT();
  }
  JIT_SAVESTATE();
  JIT_TAILHELPER(luaJ_h_mmslow)(L, ci, base, JIT_ADDR(CONT));
}

/* }====================================================== */


/*
** {======================================================
** Sets ('rc' is RKC: R[C], or K[C] in the '__k' variants)
** =======================================================
*/

#define T_RKC(isk)	((isk) ? JIT_DADDR(KC) : JIT_vRC)


/*
** Fast path of a set with a short-string key K[B]: the key exists with
** a non-nil value (the first case of luaH_psetshortstr); then only the
** barrier of luaV_finishfastset remains.
*/
#define T_SETSTR_FAST(t,rc,istpl)  \
  if (jit_likely(ttistable(t))) {  \
    Table *h_ = hvalue(t);  \
    TValue *slot_ = t_hgetshortstr2(h_, tsvalue(JIT_KB),  \
                                    T_HK_KB, T_CACHE0,  \
                                    T_CACHE1, 1);  \
    if (jit_likely(slot_ != NULL)) {  \
      const TValue *rc_ = (rc);  \
      lu_byte vt_ = rawtt(rc_);  \
      Value vv_ = rc_->value_;  \
      lu_byte tg_ = rawtt(slot_);  \
      if (T_OVER(h_, tg_,  \
                 /* ('self.__index = self' in each call) */  \
                 (tg_ == vt_ && slot_->value_.gc == vv_.gc) ||  \
                 (tg_ == ctb(LUA_VTABLE) &&  \
                  !TABLENAME(G(L), tsvalue(JIT_KB))),  \
                 "t1.setstr.nonnil")) {  \
        slot_->value_ = vv_; jit_setkvtags(slot_, vt_);  \
        T_BARRIERNEXT(h_, vt_, vv_)  \
      }  \
      else if (ttisnil(slot_) && (h_->metatable == NULL ||  \
               (h_->metatable->flags & (1u << TM_NEWINDEX)))) {  \
        /* key present with no value and no __newindex: a nil value  \
           is luaH_psetshortstr's "nothing to do"; any other the  \
           luaH_finishset path of luaV_finishset, which anchors 't'  \
           at L->top (= ci->top under 'Protect'): a dead slot that  \
           debug.getlocal shows from a later frame over it  \
           (cases/table_deadslot_anchor.lua) */  \
        if (jit_unlikely(novariant(vt_) == LUA_TNIL) &&  \
            !JIT_MUTATED("t1.setstr.nilval"))  \
          JIT_NEXT();  \
        if (!istpl || (isblack(h_) && iswhite(tsvalue(JIT_KB))))  \
          sethvalue2s(L, ci->top.p, h_);  /* (else as a key not there: below) */  \
        slot_->value_ = vv_; settt_(slot_, vt_);  \
        invalidateTMcache(h_);  \
        T_BARRIERNEXT(h_, vt_, vv_)  \
      }  \
    }  \
    else  \
      T_NEWKEY(h_, MAINPOSK(h_, JIT_S32(KB_HASH)),  \
               tsvalue(JIT_KB), ctb(LUA_VSHRSTR), rc)  \
  }

/*
** A NEW short-string key (absent: the probe above walked its whole
** chain): the insertion of luaH_psetshortstr when it completes there
** with the first case of 'insertkey' (ltable.c), the one constructors
** ('{x = a}', 'o.x = a' after 'o = {...}') usually take: the key's main
** position holds no value, the table has a real node array, no
** __newindex, a non-nil value, and needs no barrier (not black; stock's
** condition is weaker, so this only sends more cases to the generic
** path).  The node gets the key and the value as 'insertkey' does (the
** colliding-node cases, a rehash and everything else take the generic
** path), so the table's layout is stock's; no allocation, no GC point.
*/
#if defined(HARDMEMTESTS)
#define T_NEWKEYON	0	/* luaH_newkey collects at every new key */
#else
#define T_NEWKEYON	1
#endif
#define T_NEWKEY(h,mp,key,tt,rc)  \
  { Node *mp_ = mp;  \
    Table *mt_ = (h)->metatable;  \
    const TValue *v_ = (rc);  \
    lu_byte nt_ = rawtt(v_);  \
    Value nv_ = v_->value_;  \
    if (T_NEWKEYON &&  \
        jit_likely(isempty(gval(mp_)) || JIT_MUTATED("t1.newkey.mpfree")) &&  \
        jit_likely(!isdummy(h) || JIT_MUTATED("t1.newkey.dummy")) &&  \
        jit_likely(!isblack(h) || JIT_MUTATED("t1.newkey.black")) &&  \
        jit_likely(!ttisnil(v_) || JIT_MUTATED("t1.newkey.nilval")) &&  \
        (jit_likely(mt_ == NULL) || (mt_->flags & (1u << TM_NEWINDEX)) ||  \
         JIT_MUTATED("t1.newkey.newindex"))) {  \
      mp_->u.key_val.gc = obj2gco(key);  /* setnodekey */  \
      mp_->u.key_tt = tt;  \
      if (!JIT_MUTATED("t1.newkey.lid")) (h)->node->u.lid = 0;  \
      gval(mp_)->value_ = nv_; settt_(gval(mp_), nt_);  \
      invalidateTMcache(h);  \
      JIT_NEXT();  \
    }  \
    if (ttisnil(v_) && (mt_ == NULL || (mt_->flags & (1u << TM_NEWINDEX)) ||  \
                        JIT_MUTATED("t1.newkey.nilindex")))  \
      JIT_NEXT();  /* (no new key) */  \
  }

#define T_SETTABUP(name,isk)  \
JIT_STENCIL(name) {  \
  TValue *upval = T_UPVAL(JIT_U32(A));  \
  TValue *rc = T_RKC(isk);  \
  T_SETSTR_FAST(upval, rc, 0)  \
  T_SLOW()  \
}

T_SETTABUP(SETTABUP, 0)
T_SETTABUP(SETTABUP__k, 1)


/* first case of luaH_psetshortstr: the key has a value */
#define T_HASHSET(get,mp)  \
  { Table *h_ = hvalue(s2v(ra));  \
    TValue *slot_ = get;  \
    if (jit_likely(slot_ != NULL) &&  \
        T_OVER(h_, rawtt(slot_), 0, "t1.settable.nonnil")) {  \
      lu_byte vt_ = rawtt(rc);  \
      Value vv_ = rc->value_;  \
      slot_->value_ = vv_; settt_(slot_, vt_);  \
      T_BARRIERNEXT(h_, vt_, vv_)  \
    }  \
    if (slot_ == NULL)  \
      T_NEWKEY(h_, mp, gcvalue(rb), rawtt(rb), rc)  \
  }
#define T_SETTABLE(name,isk)  \
JIT_STENCIL_STRAIGHT(name) {  \
  StkId ra = JIT_RA;  \
  TValue *rb = JIT_vRB;  /* key (table is in 'ra') */  \
  TValue *rc = T_RKC(isk);  /* value */  \
  lua_Integer k = rb->value_.i;  /* (if it is one) */  \
  if (jit_likely(ttisinteger(rb)) ||  \
      (ttisfloat(rb) && jit_ftoi(fltvalue(rb), &k))) {  \
    T_ARRSET(s2v(ra), k, rc)  \
  }  \
  else if (jit_likely(ttisshrstring(rb)) && jit_likely(ttistable(s2v(ra))))  \
    T_HASHSET(t_hgetstr(h_, tsvalue(rb)), MAINPOS(h_, tsvalue(rb)->hash))  \
  else if (T_ISOBJKEY(rb) && jit_likely(ttistable(s2v(ra))))  \
    T_HASHSET(t_hgetobj(h_, rb), T_OBJPOS(h_, rb))  \
  T_SLOW()  \
}

T_SETTABLE(SETTABLE, 0)
T_SETTABLE(SETTABLE__k, 1)


#define T_SETFIELD(name,isk,istpl)  \
JIT_STENCIL(name) {  \
  StkId ra = JIT_RA;  \
  TValue *rc = T_RKC(isk);  \
  if (istpl && !isk && jit_unlikely(ttisnil(rc)) && !JIT_MUTATED("t1.setstr.niltpl") &&  \
      (jit_likely(ttistable(s2v(ra))) || JIT_MUTATED("t1.setstr.niltab")))  \
    T_NILFIELD(hvalue(s2v(ra)))  \
  T_SETSTR_FAST(s2v(ra), rc, istpl)  \
  T_SLOW()  \
}

T_SETFIELD(SETFIELD, 0, 0)
T_SETFIELD(SETFIELD__k, 1, 0)
T_SETFIELD(SETFIELD__t, 0, 1)
T_SETFIELD(SETFIELD__tk, 1, 1)


#define T_SETI(name,isk)  \
JIT_STENCIL_STRAIGHT(name) {  \
  StkId ra = JIT_RA;  \
  lua_Integer b = (lua_Integer)JIT_S32(B);  /* S32: no 'B-1' reloc */  \
  TValue *rc = T_RKC(isk);  \
  T_ARRSET(s2v(ra), b, rc)  \
  T_SLOW()  \
}

T_SETI(SETI, 0)
T_SETI(SETI__k, 1)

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


#define T_NEWTABLE(nh,na)  \
  { StkId ra = JIT_RA;  \
    int gc_ = 0;  /* checkGC: 'updatetrap' only when a step ran */  \
    JIT_SAVEPC();  \
    L->top.p = ra + 1;  /* correct top in case of emergency GC */  \
    luaJ_h_newtable(L, ra, nh, na);  /* memory allocation */  \
    luaC_condGC(L, L->top.p = ra + 1, gc_ = 1);  \
    luai_threadyield(L);  \
    JIT_RELOADBASE();  \
    if (jit_unlikely(gc_) || JIT_MUTATED("t1.newtable.gconly"))  \
      JIT_POLL(X2);  \
    JIT_NEXT();  \
  }

#define T_NHASH  /* 0 or 2^(B - 1) */  \
	((unsigned)(((uint64_t)1 << (unsigned)JIT_U32(B)) >> 1))

JIT_STENCIL(NEWTABLE)  T_NEWTABLE(T_NHASH, (unsigned)JIT_U32(C))
JIT_STENCIL(NEWTABLE__k)
  T_NEWTABLE(T_NHASH, (unsigned)JIT_U32(C) +
                      (unsigned)JIT_U32(AX) * (MAXARG_vC + 1))

/* copy a template, when that is possible without a collection */
JIT_STENCIL(NEWTABLE__t) {
  JitTpl *tpl = (JitTpl *)JIT_U64(TPL);
  Table *t = luaJ_h_newtpl(L, tpl);
  if (jit_likely(t != NULL)) {
    sethvalue2s(L, JIT_RA, t);
    JIT_NEXT();
  }
  T_NEWTABLE(T_NHASH, (unsigned)JIT_U32(C))
}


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
  if (jit_likely(n != 0))  /* the usual case: hot part */  \
    L->top.p = ci->top.p;  /* correct top in case of emergency GC */  \
  else  \
    n = (unsigned)(L->top.p - ra) - 1;  /* get up to the top */  \
  last += n;  \
  if (isk)  \
    last += (unsigned)JIT_U32(AX) * (MAXARG_vC + 1);  \
  if (jit_unlikely(last > h->asize)) {  /* needs more space? */  \
    JIT_SAVEPC();  \
    luaJ_h_growlist(L, h, last);  /* preallocate it at once */  \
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
