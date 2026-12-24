# Bugs found in Lua

Reproduced with unmodified sources, on x86-64 Linux with GCC. **Order:** 1 and 2 are memory errors in the collector (reached through `upvaluejoin`; 1 also in another way through the C API), 3 contradicts the manual, 4 to 6 need the debug library, 7 concerns only the test library, 8 is about speed, not results. The fixes shown for 1 to 6 were tested together on master: the programs run without a crash and `testes/all.lua` passes (portable mode, -O2).

Lua "master" is commit febad3d2 (2026-12-16) of https://github.com/lua/lua.

## 1. Generational mode: an object is freed while an old table still refers to it

**Versions:** 5.4.0, 5.4.9, 5.5.0, 5.5.1 and master, each tested. Lua 5.3 has no generational mode.

**Program:**

```lua
collectgarbage("generational")
local t = {}
local function f () return t end
collectgarbage()     -- 't' and 'f' are now old
local x = {10}
debug.upvaluejoin(f, 1, function () return x end, 1)
t[1] = x; x = nil
collectgarbage("step"); collectgarbage("step")
print(t[1][1])       -- should print 10
```

**Result:** most runs crash with a segmentation fault; others print a value of a random type (`nil`, `true`, `1.14e-313`, `userdata: 0x...`). It happens with -O0 and with -O2. AddressSanitizer reports a heap-use-after-free in `luaV_execute`, at the read of `t[1][1]`.

**Cause** (lines of master):

1. `lua_upvaluejoin` (lapi.c) makes the old closure `f` refer to a new upvalue and calls `luaC_objbarrier`.
2. `luaC_barrier_` (lgc.c) marks the upvalue with `reallymarkobject` and sets its age to OLD0.
3. For an upvalue, `reallymarkobject` also marks its value at once. The table `x` is now gray, but its age is still NEW.
4. `t[1] = x` calls `luaC_barrierback`. That does something only if the value is white. `x` is gray, so the old black table `t` is not recorded as touched.
5. In the first young collection `x` survives, because it is marked. It becomes SURVIVAL and white again.
6. In the second one nothing visits `t`, as it is old and not touched. Nothing else refers to `x`, so it is freed, and `t[1]` keeps pointing to it.

In short, the barrier assumes that a gray object needs no further barrier, but step 3 makes a gray object that is still new.

**The same without the debug library.** `reallymarkobject` also marks the metatable of a userdata without user values at once. With two C functions, `newud(mt)` (`lua_newuserdatauv(L, 0, 0)` plus `lua_setmetatable`) and `setmt(u, mt)` (`lua_setmetatable`):

```lua
collectgarbage("generational")
local t = {}
local get, set
do local u; get = function () return u end; set = function (x) u = x end end
collectgarbage()
local mt = {10}
set(newud(mt))       -- barrier: the userdata gets old, 'mt' is marked but new
t[1] = mt; mt = nil  -- no barrier
setmt(get(), nil)
collectgarbage("step"); collectgarbage("step")
print(t[1][1])       -- should print 10
```

It fails in the same way (tested on master).

**A possible fix**, only to show the problem; there may be a better one. In `luaC_barrier_`, do the barrier first for what `reallymarkobject` is about to mark at once:

```c
  if (keepinvariant(g)) {  /* must keep invariant? */
    if (isold(o)) {  /* what 'reallymarkobject' marks at once gets old too */
      GCObject *c = NULL;
      if (v->tt == LUA_VUPVAL && iscollectable(gco2upv(v)->v.p))
        c = gcvalue(gco2upv(v)->v.p);
      else if (v->tt == LUA_VUSERDATA && gco2u(v)->nuvalue == 0) {
        Table *mt = gco2u(v)->metatable;
        if (mt != NULL) c = obj2gco(mt);
      }
      if (c != NULL && iswhite(c))
        luaC_barrier_(L, o, c);
    }
    reallymarkobject(g, v);  /* restore invariant */
```

With this change both programs print 10 on master, also under AddressSanitizer, and `testes/all.lua` passes (portable mode, -O2 and AddressSanitizer).

## 2. Generational mode: an open upvalue older than its thread is closed over a young object, which is freed

**Versions:** 5.4.9, 5.5.0, 5.5.1 and master crash; 5.4.0 does not. By the history of the sources it came with a6da1472 (2020-07-27, "barriers cannot be active during sweep").

**Program:**

```lua
collectgarbage("generational")
local d
local f = function () return d end
collectgarbage("step"); collectgarbage("step")    -- 'f' is old
local co = coroutine.wrap(function ()
  local x
  coroutine.yield(function () return x end)
  x = {}
  coroutine.yield()
end)
debug.upvaluejoin(f, 1, co(), 1)
collectgarbage("step")
co(); co = nil
collectgarbage("step"); collectgarbage("step")
print(rawlen(f()))      -- should print 0
```

**Result:** segmentation fault, with -O0 and with -O2. With `lua_assert` on: `lgc.c:418: remarkupvals: Assertion 'getage(uv) <= getage(thread)' failed`. This is not bug 1: it still happens with the fix given there.

**Cause:** `lua_upvaluejoin` makes the old closure `f` refer to an upvalue that is still open in a young thread. The barrier gives the upvalue age OLD0, so it becomes older than its thread. `remarkupvals` (lgc.c) relies on "upvalues cannot be older than their threads". When the thread dies, the upvalue is closed, old and black, over a young table. The next young collection does not visit the upvalue and frees the table.

**A possible fix**, in `remarkupvals`: remove that assertion, and make the value of an old upvalue old as well:

```c
          markvalue(g, uv->v.p);  /* mark its value */
          if (isold(uv) && iscollectable(uv->v.p) && !isold(gcvalue(uv->v.p)))
            setage(gcvalue(uv->v.p), G_OLD0);
```

## 3. A stopped collector still collects

**Versions:** 5.5.0, 5.5.1 and master; not 5.4.9. By the history of the sources it came with ddfa1fbc (2024-09-19).

**Program:**

```lua
collectgarbage("stop")
setmetatable({}, {__gc = function () print("collected") end})
local s = string.rep("x", 2000)
for i = 1, 100 do s:upper() end
print(collectgarbage("isrunning"))
os.exit(true, false)
```

**Result:** it prints `collected`, then `false`. The manual says about `collectgarbage("stop")` that the collector will run only when explicitly invoked. So finalizers can run where a program has excluded them.

**Cause:** `luaL_pushresult` (lauxlib.c) calls `lua_gc(L, LUA_GCSTEP, len)` for each result that does not fit in the initial buffer, and `LUA_GCSTEP` (lapi.c) lets the collector run even if it is stopped.

**A possible fix**, in `luaL_pushresult`:

```c
    if (lua_gc(L, LUA_GCISRUNNING))
      lua_gc(L, LUA_GCSTEP, len);
```

## 4. `debug.getlocal` shows a wrong value for a variable while `__close` runs, and `debug.setlocal` crashes

**Versions:** 5.5.0, 5.5.1 and master; not 5.4.0 or 5.4.9.

**Program:**

```lua
do
  local a <close> = setmetatable({}, {__close = function ()
    print(debug.getlocal(2, 2))
  end})
  local b = 1
end
```

**Result:** it prints `b` and a function, namely the running `__close` method, although `b` is 1. With `debug.setlocal(2, 2, 10)` there, followed by the call of any Lua function, the program crashes.

**Cause:** `prepcallclosemth` (lfunc.c) puts the call of the method at `level + 1`, over the variables declared after the one being closed. Their debug information is still active at that instruction, so `luaG_findlocal` (ldebug.c) finds the name `b` for a slot that now holds the called function. By the history of the sources, this came with 127a8e80 (2025-02-28).

**A possible fix**, in `luaG_findlocal`, after the call to `luaF_getlocalname`:

```c
      if (name != NULL && ci != L->ci && base + (n - 1) >= ci->next->func.p)
        return NULL;  /* slot used by the function called */
```

## 5. Perhaps not a bug: `debug.setlocal` on the variable of a numeric `for`

**Versions:** 5.5.0, 5.5.1 and master crash. In 5.4 the same action was harmless, because the loop kept its own copy of the counter.

```lua
for i = 1, 3 << 40, 1 << 40 do
  if i == 1 then debug.setlocal(1, 3, "hello") else print(i) end
end
```

**Result:** segmentation fault.

**Cause:** the visible variable is now the counter of the loop. `OP_FORLOOP` and `floatforloop` (lvm.c) use `chgivalue` and `chgfltvalue`, which keep the type tag, so they add the step to a string pointer. The manual warns that the debug library can crash a program, and the variable is read-only, so this may be intended. With `setivalue` and `setfltvalue` in those two places the program runs; the variable then has a meaningless number.

## 6. Perhaps not a bug: `debug.setlocal` on a named vararg table

**Versions:** 5.5.0, 5.5.1 and master.

```lua
local function f (...t) debug.setlocal(1, 1, 42); return ..., t end
f(1, 2)
```

**Result:** segmentation fault.

**Cause:** `luaT_getvarargs` (ltm.c) uses `hvalue` on the variable without checking that it still holds a table. A test with `ttistable` there, raising an error otherwise, avoids the crash.

## 7. ltests.c: `checkmemory` rejects a legal state (test library only)

**Version:** master, built with `ltests.h`. No effect on normal builds.

```lua
collectgarbage("generational")
local x = {}
local f = function () return x end
collectgarbage("step"); collectgarbage("step")
x = {}
T.checkmemory()
```

**Result:** `ltests.c:411: checkvalref: Assertion ... failed`.

**Cause:** `testobjref1` rejects any OLD1 object that refers to a NEW one. The comment above it says that open upvalues continue to be visited in all collections and therefore can point to new objects, but the test for OLD1 and TOUCHED2 does not make that exception (the test for OLD does, through `isblack`).

**A possible fix:** accept an open upvalue before that test:

```c
    if (f->tt == LUA_VUPVAL && upisopen(gco2upv(f)))
      return 1;  /* visited in all collections */
```

## 8. Speed: deep recursion in generational mode takes quadratic time

**Versions:** 5.5.1 (stock build and a distribution's `lua`), also with the default settings of the `lua` program, which uses the generational mode. Not in 5.4.9.

```lua
collectgarbage(arg[2] or "generational")
local function f (i)
  if i == 0 then return 0 end
  local s = string.sub("hello world", 1, i % 9)
  local r = f(i - 1)
  return r + 1, s
end
local t = os.clock()
f(tonumber(arg[1]))
print(string.format("%.3f s", os.clock() - t))
```

| calls | generational | incremental |
|---:|---:|---:|
| 40,000 | 0.15 s | 0.007 s |
| 80,000 | 0.90 s | 0.020 s |
| 160,000 | 5.2 s | 0.037 s |

**Cause (from reading, not proved with a patch):** every young collection traverses the whole stack. The next one comes after `GCmajorminor * 20%` new bytes, and `GCmajorminor` is the size after the last major collection, here a few KB. The memory of the recursion is the stack and the `CallInfo` list, which is no object and does not count as "old" bytes in `GCmarked`, so `checkminormajor` never shifts to a major collection and the step stays small while the stack grows. If the function creates tables instead (`local s = {i}`), old bytes accumulate, the collector shifts, and both modes take the same time.
