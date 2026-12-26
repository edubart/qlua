/*
** $Id: ljit_v_ops.h $
** The region compiler (ljit_v.h): the operations of the table of values
** See Copyright Notice in lua.h
**
** OP(name, what it is, its operands, its template, the holes of that): the operands are
** 'a' to 'd' of VIns; k is its constant.  What:
** V_VAL    a value
** V_CHK    a check: if it is not so, the region is left by its 'exit', and may learn
** V_PUT    it changes memory, and has no value
** V_RAND   it changes memory, and has a value
** V_EXIT   it is no check, but has an exit too
** V_DO     anything else
** The template of a usual operation; 'vinscode' has the code of the others.  In its name
** (see 'vtemplate'):
** %r       the register of the result
** %a..%d   that of the operand; one that is in memory, or a constant, comes into the first
**          free one of the scratch registers 5, 7 and 6, or into the one that follows
** %B..%D   the same, or 'k' if there is none
** %t       'f' for a float, else 'i'
** %e       'e' if its tag has two variants, see VEITHER
** The holes, and what goes to or comes from fixed registers:
** H_K      A is k                      H_SLOT   RA is slot k, or that of a VO_GET's result
** H_TAG    B is the tag of type 'ty'   H_KTAG   B is the tag of type k
** H_MEMA   RA is the slot where a is   H_MEMB   RB is the slot where b is
** H_WHY    X0 is its exit, which learns why
** H_T1     X0 is its exit, where tier 1 goes on
** H_A5     a comes in register 5       H_B5, H_C5: so does b, or c
** H_IN5    something else is in register 5
** H_OUT    the result is left in the scratch register, 5 or, of a float, 7
** The order counts: arithmetic from ADD to SHR, as in Lua's opcodes; from PUT on: always done
*/

OP(NOP,     V_DO,           U_AB)
OP(K,       V_VAL,          U_AB)
OP(OBJ,     V_VAL,          U_AB)
OP(SLOT,    V_VAL,          U_AB)
OP(SLOTN,   V_VAL,          U_AB,   "tm_vslotn", H_SLOT | H_WHY | H_OUT)
            /* the number in slot k as a float (a check, too: that it is the same) */
OP(SLOTV,   V_VAL,          U_AB,   "t2_lm%t_%r", H_SLOT)
            /* what is in slot k: a 'ty', or it does not matter */
OP(SLOTIS,  V_VAL,          U_AB)   /* 1, or 0 if slot k is nil (a check, too: that it has a
                                       c otherwise) */
OP(SLOTA,   V_VAL,          U_AB)   /* what was in slot k, of any type, now in spare slot
                                       d */
OP(SLOTI,   V_VAL,          U_AB,   "tm_vsloti_5", H_SLOT | H_OUT)   /* the tag of slot k */
OP(PHI,     V_VAL,          U_AB)   /* a or b, by the way that led here. An index of a loop
                                       that counts down: c is its last value, d the
                                       count */
OP(ADD,     V_VAL,          U_AB)
OP(SUB,     V_VAL,          U_AB)
OP(MUL,     V_VAL,          U_AB)
OP(DIV,     V_VAL,          U_AB)
OP(MOD,     V_VAL,          U_AB)
OP(IDIV,    V_VAL,          U_AB)
OP(BAND,    V_VAL,          U_AB)
OP(BOR,     V_VAL,          U_AB)
OP(BXOR,    V_VAL,          U_AB)
OP(SHL,     V_VAL,          U_AB)
OP(SHR,     V_VAL,          U_AB)
OP(NEG,     V_VAL,          U_AB)
OP(I2F,     V_VAL,          U_AB)
OP(LIB,     V_VAL,          U_AB)   /* row k of 'vlib' of a and b */
OP(BYTE,    V_VAL,          U_AB)   /* the byte at a + b + k, which stays the same */
OP(RAND,    V_RAND,         U_AB)   /* the next random number of the state at a: a float, or
                                       0 to b */
OP(NUM,     V_VAL,          U_AB)   /* the number a, a float, which stands for an integer if
                                       b is the tag of one (no code: exits store it, the
                                       rest uses a) */
OP(OPT,     V_VAL,          U_AB)   /* the integer, float or table a if b is 1, or nil if it
                                       is 0 (no code) */
OP(NONE,    V_VAL,          U_AB)   /* nil, on the way where the VO_OPT a is that (no
                                       code) */
OP(SOME,    V_VAL,          U_AB)   /* the table a, on the way where the VO_OPT k has one */
OP(ANY,     V_VAL,          U_AB)   /* what the ways to this block put into spare slot k:
                                       only moved, and stored by exits */
OP(ANYEQ,   V_VAL,          U_AB)   /* is the VO_ANY or VO_SLOTA a the constant b? */
OP(LAST,    V_VAL,          U_AB)   /* a + b after the loop with index a, which has made its
                                       last step */
OP(NEXTRA,  V_VAL,          U_AB,   "tm_vnextra_%r", 0)
            /* the number of extra arguments of the region's function */
OP(UPV,     V_VAL,          U_AB)   /* the address of upvalue k */
OP(PTR,     V_VAL,          U_AB,   "tm_vgeti_%r_k_%a", H_K)
            /* the pointer at a + k, which stays the same */
OP(FUN,     V_VAL,          U_AB)   /* the closure a, where checks say that it still is
                                       there */
OP(FIX,     V_VAL | V_CHK,  U_AB)   /* a, but if the tag b is that of an integer it is
                                       nearer to 0 than 2^53 (a check, too), and 0.0 for
                                       -0.0 */
OP(LEN,     V_VAL | V_CHK,  U_AB,   "tm_vlen_%r_%a", H_WHY)   /* of table a (a check, too) */
OP(LIBX,    V_VAL | V_CHK,  U_AB)   /* as VO_LIB, but it may refuse (a check, too) */
OP(FIND,    V_VAL | V_CHK,  U_AB)   /* the address of what table a has for the string or
                                       object b, or of a nil (without an exit; placed as
                                       a check, since one of its tag follows) */
OP(SAME,    V_VAL | V_CHK,  U_AB,   "tm_vsame_5", H_MEMA | H_MEMB | H_WHY | H_OUT)
            /* are the values a and b, of any type, equal? (a check, too: no '__eq') */
OP(ATIS,    V_VAL | V_CHK,  U_AB)   /* 1, or 0 if a, which is a VO_FIND in table b, leads to
                                       a nil and b does not inherit that key (a check, too:
                                       that it has type k otherwise) */
OP(FAST,    V_VAL | V_CHK,  U_ABC)  /* function k & 255 of 'vlib', of k >> 8 & 255 values,
                                       a, b and c the last ones (a check, too) */
OP(ARG,     V_PUT,          U_ABC)  /* a, b and c are values k and on for the next
                                       VO_FAST */
OP(RUN,     V_VAL | V_CHK,  U_AB,   "tm_vrun%e_5_%a7", H_B5 | H_KTAG | H_WHY | H_OUT)
            /* how many items from b + 1 on have type k, up to where 'ipairs' ends (a check,
               too: that it ends there) */
OP(NEXTK,   V_VAL | V_CHK,  U_AB)   /* the first entry of table a after the key b goes to
                                       the spare slots k and k + 1, values of any type; 0:
                                       none. Not found: its exit */
OP(NEXT,    V_VAL | V_CHK,  U_AB)   /* the first entry of table a after b (0: none, or
                                       before all): an index of its array part or, of type
                                       TY_POS, a node (a check, too: that it has only this
                                       part) */
OP(NODE,    V_VAL | V_CHK,  U_AB,   "tm_vnode_5_%a7", H_SLOT | H_WHY | H_OUT)
            /* the node of table a whose key is in slot k (a check, too) */
OP(ITEMN,   V_VAL | V_CHK,  U_AB)   /* item b + k of the array at a (k >= VFIELD: the field
                                       at a + k - VFIELD), a number, as a float (a check,
                                       too: that it is the same, if 'exact') */
OP(GETA,    V_VAL | V_CHK,  U_AB)   /* item b + k of table a, in its array or not (a check,
                                       too: its type) */
OP(GET,     V_PUT | V_EXIT, U_ABC)  /* slot k becomes item b + c of table a, whatever it is;
                                       or, if c is a string, the field c of it, or of what
                                       its metatables lead to (unless k is VRAW) */
OP(SET,     V_PUT | V_EXIT, U_ABC)  /* item b + k of table a becomes slot VTMP */
OP(TMPI,    V_VAL,          U_AB,   "tm_vsloti_5", H_SLOT | H_OUT)
            /* the tag of what is in slot k */
OP(MTOF,    V_VAL | V_CHK,  U_AB,   "tm_vmtof_5", H_SLOT | H_WHY | H_OUT)
            /* the metatable of what is in slot k, or 0 (a check, too: that it has no
               '__metatable') */
OP(ITEMT,   V_VAL,          U_AB)   /* the tag at a + b + k, or of that field; d: the
                                       VO_ITEMN there */
OP(LOAD,    V_VAL,          U_AC,   "tm_vget%t_%r_%C7_%a", H_K)
            /* of memory at a + 8 * c + k, where c is -b */
OP(STORE,   V_PUT,          U_ACD,  "tm_vput%t_%c_%D7_%a", H_K)
            /* c := memory at a + 8 * d + k, where d is -b */
OP(STAG,    V_PUT,          U_ABC)  /* the tag of c, whose type is 'ty', := the byte at a +
                                       b + k */
OP(BARR,    V_PUT,          U_AB)   /* see 'vbarrier' */
OP(PUTNUM,  V_PUT,          U_ABCD) /* item b + k, or that field, becomes the number (d, c)
                                       as in VO_NUM, or the TY_WAYS c (then b is 0) */
OP(NEW,     V_VAL | V_EXIT, U_AB)   /* a table with the keys of object k; no store. Its
                                       metatable is c while the world is d; it is like
                                       the one that was seen while the tags are 'mem' */
OP(BOUND,   V_CHK,          U_AB,   "tm_vbnd_%B7_%a", H_K | H_WHY)
            /* b + k is an index of the array of table a (from 0) */
OP(TAG,     V_CHK,          U_AB,   "tm_vtag%e_%B7_%a", H_K | H_TAG | H_WHY)
            /* the byte at a + b + k is the tag of type 'ty' */
OP(ATTAG,   V_CHK,          U_AB)   /* a VO_FIND a leads to a value of type k */
OP(ALL,     V_CHK,          U_ABC)  /* items b + k and so on, c more, have type 'ty'; k:
                                       VALLK */
OP(LID,     V_CHK,          U_AB,   "tm_lid_%a", H_K | H_WHY)   /* table a has layout k */
OP(KEY,     V_CHK,          U_AB)   /* table a has the string b at the place k ('Jcs.nc') */
OP(NOPAIRS, V_CHK,          U_AB,   "tm_vnopairs_%a7", H_WHY)   /* table a has no '__pairs' */
OP(ROOM,    V_CHK,          U_AB)   /* a C function may be called, 'k' frames deep, whose
                                       arguments end before 'calltop' */
OP(NZ,      V_CHK,          U_AB,   "t2_idivchk_%a", H_WHY)   /* a is neither 0 nor -1 */
OP(GE,      V_CHK,          U_AB)   /* a is not less than b */
OP(BELOW,   V_CHK,          U_AB,   "tm_vbelow_%a_%b", H_K | H_WHY)
            /* a + k is less than b, both unsigned */
OP(FIT,     V_CHK,          U_AB)   /* the integer a is the same as a float: -2^53 .. 2^53;
                                       the float a, if b is the tag of an integer, as VO_FIX
                                       says (no result is -0.0) */
OP(GROW,    V_CHK,          U_AB)   /* item b + k of table a is there, and nil or as 'ty'
                                       says; or the array was full up to it and grows */
OP(TMP,     V_VAL | V_CHK,  U_AB)   /* what a VO_GET left in its slot, a 'ty'; TY_MIX: as a
                                       float. k & 3: 1: it may be an integer; 2: a VO_TMPIS
                                       says that it is one. k >> 2: not that, but this
                                       result of a VO_FAST, from 1 on */
OP(TMPIS,   V_VAL | V_CHK,  U_AB,   "tm_vslotis_5", H_SLOT | H_KTAG | H_WHY | H_OUT)
            /* 1, or 0 if a VO_GET left a nil (a check, too: that it left a k) */
OP(UPS,     V_CHK,          U_AB)   /* the address a is that of slot k */
OP(NUPS,    V_CHK,          U_AB)   /* the address a is that of no slot of the region's
                                       function */
OP(SELF,    V_CHK,          U_AB,   "tm_vself_%a", H_WHY)
            /* the closure a is the one that runs in the region */
OP(FROOM,   V_CHK,          U_AB)   /* there is room for the frames of functions, see
                                       'vroom' */
OP(LEADS,   V_CHK,          U_AB)   /* the metatable a leads to the closure c by the key
                                       b */
OP(IS,      V_CHK,          U_AB)   /* a is the constant b; k: it is not */
OP(ITEM,    V_CHK,          U_AB,   "tm_vitem_%b_%a7", H_SLOT | H_WHY)
            /* item b of table a is what slot k had at the entry */
OP(CCALLS,  V_CHK,          U_AB,   "tr_ccalls", H_WHY)   /* a C function may be called */
OP(NODUE,   V_CHK,          U_AB)   /* no collection is due */
OP(LITTER,  V_CHK,          U_AB)
            /* what the loop from block k on, which ends here, did not have to make (k < 0:
               the region) counts for the next collection, and none is due */
OP(CLOSED,  V_CHK,          U_AB,   "tr_noclose", H_SLOT | H_WHY)
            /* no variable from slot k on is an upvalue or to be closed (only a VO_T1 makes
               some) */
OP(PUT,     V_DO,           U_AB)   /* a in the slot k, before a VO_T1 or a loop with one */
OP(COPY,    V_DO,           U_AB)   /* the slot k becomes what slot d has, of any type; or
                                       the value of node a or, if d is 1, its key */
OP(EXTRA,   V_DO,           U_AB,   "tm_vextra_5", H_A5 | H_SLOT)
            /* the slot k becomes extra argument a (from 1 on) of the region's function, or
               nil */
OP(T1,      V_DO,           0)      /* the instruction k (VT1PC, in the frame VT1FR) as in
                                       tier 1: all is in the slots. c: L->top before it, or
                                       0. ty: 1: the function is known, 2: it is the
                                       region's own */
OP(VERIFY,  V_DO,           U_ABCD) /* (test builds) what instruction k found at a, b and c
                                       is still so: d */
OP(CMP,     V_DO,           U_AB)   /* a and b by the condition k: where the block goes */
OP(LOOP,    V_DO,           U_AB)   /* count a, index b, step k: the end of a turn */
