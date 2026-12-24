-- native TAILCALL fast path and the CALL/RETURN1 return
-- protocol: argument adjustment, vararg callers, upvalue closing, C and
-- __call callees, stack growth, tracebacks, wanted results, hooks set by
-- a callee; run by run.sh
collectgarbage("incremental")  -- (a collection makes the stack small again)
local case = dofile((arg[0]:match(".*/") or "") .. "_harness.lua")

local function three(a, b, c) return tostring(a) .. tostring(b) .. tostring(c) end
local function vfun(...) return select("#", ...), ... end

case("call.tail_args", function(it)
  local function fewer(x) return three(x) end           -- nil fill
  local function more(x) return three(x, 1, 2, 3, 4) end  -- extra dropped
  local function none() return three() end
  return fewer(it), more(it), none()
end)

case("call.tail_vararg_caller", function(it)
  local function va(...) return three(...) end          -- B=0, C>0
  local function va2(a, ...) return three(a, it, ...) end
  local function vv(...) return vfun(it, ...) end       -- vararg callee
  return va(1), va(1, 2, 3, 4), va2(5), va2(5, 6, 7), vv(), vv(nil, nil)
end)

case("call.tail_upvalues", function(it)
  local fs = {}
  local function mk(n)
    local x = n * it
    fs[#fs + 1] = function() return x end
    return three(x, n)                                  -- k: close x
  end
  local r = mk(1) .. mk(2)
  return r, fs[1](), fs[2]()
end)

case("call.tail_c_and_call", function(it)
  local obj = setmetatable({}, {__call = function(self, a, b) return a + b end})
  local function tc(s) return string.rep(s, 2) end      -- C callee
  local function tm(a) return obj(a, it) end            -- __call
  local function tsel(...) return select(2, ...) end    -- C, multret
  return tc("ab"), tm(3), tsel(it, 8, 9)
end)

case("call.tail_stack_growth", function(it)
  local function big(n)
    local a1, a2, a3, a4, a5, a6, a7, a8, a9, a10 = n, n, n, n, n, n, n, n, n, n
    local b1, b2, b3, b4, b5, b6, b7, b8, b9, b10 = n, n, n, n, n, n, n, n, n, n
    return a1 + a10 + b1 + b10
  end
  local function rec(n, acc)
    if n == 0 then return big(acc) end
    local t = {n}
    return t[1] + rec(n - 1, acc + 1) - n               -- deep non-tail
  end
  return rec(150 + it, 0)
end)

case("call.tail_traceback", function(it)
  local function inner() return (debug.traceback("tb", 1):gsub("\n%s*%[C%].*", "")) end
  local function mid(x) return inner() end
  local s = mid(it)
  return s:find("tail calls", 1, true) ~= nil
end)

case("call.return1_wanted", function(it)
  local function one(x) return x end
  local function zero() return end
  local a = one(it)
  local b, c = one(it + 1)
  local t = {one(it + 2)}
  one(it)
  local d, e = zero()
  return a, b, c, #t, t[1], d, e, select("#", one(1)), select("#", zero())
end)

case("call.callee_sets_hook", function(it)
  local lines = {}
  local function f()
    debug.sethook(function(e, l) lines[#lines + 1] = l end, "l")
    return 1
  end
  local x = f()
  local y = x + it
  debug.sethook()
  return #lines > 0, y
end)
