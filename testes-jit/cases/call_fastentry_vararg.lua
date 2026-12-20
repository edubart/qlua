-- M6 calls: the CALL fast entry (skips the prologue when the call passes
-- at least numparams arguments; savedpc of the callee is set by compiled
-- code only), the inline VARARGPREP for hidden varargs (trap clear, room
-- on the stack) and the inline VARARG without a vararg table; run by
-- diff.sh
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function cat(...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = tostring(t[i]) end
  return t.n .. ":" .. table.concat(t, ",")
end

case("call.fastentry_args", function(it)
  local function f2(a, b) return cat(a, b) end
  local function f0() return "z" end
  -- fewer (prologue fills nil), exact and more (fast entry) arguments
  return f2(it), f2(it, 1), f2(it, 1, 2, 3), f0(), f0(1, 2)
end)

case("call.fastentry_errors", function(it)
  -- errors and tracebacks raised at the first instruction of a callee
  -- entered past the prologue: line information comes from savedpc
  local function bad(a, b) return a + b end
  local function badnil(a) return a.x end
  local ok1, e1 = pcall(bad, it, {})
  local ok2, e2 = pcall(function() return bad(it, "x" .. it) end)
  local ok3, e3 = pcall(function() return badnil(nil) end)
  local function tb(a) return debug.traceback("tb", 1) end
  local t = tb(it):gsub("\n%s*%[C%]: in %?", "")
  return ok1, e1, ok2, e2, ok3, e3, select(2, t:gsub("\n", "\n"))
end)

case("call.fastentry_getinfo", function(it)
  local function where(a) return debug.getinfo(1, "l").currentline end
  local function lvl2(a) return debug.getinfo(2, "l").currentline end
  local function caller(a) return lvl2(a) end
  return where(it), caller(it)
end)

case("call.fastentry_hook_in_callee", function(it)
  -- a callee entered past the prologue sets a hook: the rest of it and
  -- its callers run with hooks
  local n = 0
  local function sethook(a)
    debug.sethook(function() n = n + 1 end, "c")
    return a
  end
  local function inner(a, b) return a + b end
  local function outer(a)
    local x = sethook(a)
    local y = inner(x, 1)
    debug.sethook()
    return y
  end
  local r = outer(it)
  return r, n > 0
end)

case("call.vararg_prep", function(it)
  local function v0(...) return select("#", ...), ... end
  local function v2(a, b, ...) return cat(a, b, select("#", ...), ...) end
  return cat(v0()), cat(v0(it)), cat(v0(nil, nil, it)),
         v2(), v2(it), v2(it, 2), v2(it, 2, 3), v2(it, 2, 3, nil, 5)
end)

case("call.vararg_get", function(it)
  local function g1(...) local a = ... return a end           -- C=2
  local function g3(...) local a, b, c = ... return cat(a, b, c) end
  local function gall(...) return cat(...) end                -- C=0
  local function gtab(...) local t = {...} return #t end      -- SETLIST
  local function gmid(x, ...) return cat(x, ..., x) end       -- C=2 mid
  return g1(), g1(it, 2), g3(it), g3(1, 2, 3, 4), gall(), gall(it, nil),
         gtab(1, 2, it), gmid(it), gmid(it, 7, 8)
end)

case("call.vararg_stack_growth", function(it)
  -- many extra arguments: VARARGPREP and VARARG(C=0) must grow the stack
  local function count(...) return select("#", ...) end
  local function pass(...) return count(...) end
  local function passmore(...) return count(it, ..., ...) end
  local t = {}
  for i = 1, 300 + it do t[i] = i end
  return pass(table.unpack(t)), passmore(table.unpack(t, 1, 200))
end)

case("call.vararg_deep", function(it)
  -- recursion through vararg functions moves 'func' every frame
  local function rec(n, ...)
    if n == 0 then return select("#", ...), ... end
    return (rec(n - 1, n, ...))
  end
  local function rec2(n, ...)
    if n == 0 then return cat(...) end
    local r = rec2(n - 1, ..., n)
    return r
  end
  return rec(30 + it % 3), rec2(12)
end)

case("call.vararg_table", function(it)
  -- vararg table functions keep the helper path
  local function vt(...) local t = ... return t end
  local function vtab(...)
    local a = {...}
    return #a, ...
  end
  return vt(it), cat(vtab(1, it, 3))
end)

case("call.vararg_hook", function(it)
  -- VARARGPREP with a call hook set (trap on): helper path runs the hook
  local n = 0
  local function v(...) return select("#", ...) end
  debug.sethook(function(e) n = n + 1 end, "c")
  local r = v(1, 2, it)
  debug.sethook()
  return r, n > 0
end)
