-- As t2_upv_alias_grow.lua, for the upvalues of the running function itself:
-- a number, an inlined callee, a builtin and a table, each joined in the
-- middle of the loop to a local that the loop writes, or assigned, before or
-- after the stack moves; also inside a coroutine.
-- From the review of jit-next (own.lua).
local src = [==[
local join, floor, abs = debug.upvaluejoin, math.floor, math.abs
local function rec(n) if n == 0 then return 0 end return 1 + rec(n - 1) end
local D, hook = 0
local function grow() D = D + 1; rec(311 * D % 9000) end
local mt = {__index = function(t, k) hook(k) return k + 0.0 end}
local function mk(n) local t = {}; for i = 1, n do t[i] = i + 0.0 end; t[n // 2] = nil; t[n // 2 + 7] = nil; return setmetatable(t, mt) end
local function up(f, name) for k = 1, 99 do local n = debug.getupvalue(f, k); if n == name then return k elseif not n then return end end end
local U, F, B, T = 3.0, function(y) return y + 1.0 end, floor, {}
local F2, Q = function(y) return y * 2.0 end, 0.25
local val, cal, bui, tab
-- the running function's own upvalue: a number, a callee, a builtin, a table; each joined to a written local mid-loop
val = function(n, w) local t, x, s = mk(n), 0.0, 0.0; local c = function() return x end; local k = up(val, "U")
  hook = function(i) if w == 1 then grow() join(val, k, c, 1) elseif w == 2 then join(val, k, c, 1) grow() elseif w == 3 then U = U + 1 grow() elseif w == 4 then grow() x = x + 9.0 end end
  for o = 1, 2 do for i = 1, n do x = x + 1.0; s = s + t[i]; s = s + U end end return s, x end
cal = function(n, w) local t, s, g, a, b = mk(n), 0.0, F, F, F2; local c = function() return g end; local k = up(cal, "F")
  hook = function(i) if w == 1 then grow() join(cal, k, c, 1) elseif w == 2 then join(cal, k, c, 1) grow() elseif w == 3 then F = F2 grow() elseif w == 4 then grow() g = b end end
  for o = 1, 2 do for i = 1, n do s = s + t[i]; s = s * 0.5 + F(s); if i % 2 == 0 then g = a else g = b end s = s + 0.5 end end return s, g == F, g == a end
bui = function(n, w) local t, s, g, a, b = mk(n), 0.0, B, B, abs; local c = function() return g end; local k = up(bui, "B")
  hook = function(i) if w == 1 then grow() join(bui, k, c, 1) elseif w == 2 then join(bui, k, c, 1) grow() elseif w == 3 then B = abs grow() elseif w == 4 then grow() g = b end end
  for o = 1, 2 do for i = 1, n do s = s + t[i]; s = B(s * 0.5) + 0.25; if i % 2 == 0 then g = a else g = b end s = s + 0.5 end end return s, g == a end
tab = function(n, w) local t, s, g = mk(n), 0.0; local a, b = {}, {}; for i = 1, n do a[i] = 1.0; b[i] = 100.0 end; g = a; T = a; local c = function() return g end; local k = up(tab, "T")
  hook = function(i) if w == 1 then grow() join(tab, k, c, 1) elseif w == 2 then join(tab, k, c, 1) grow() elseif w == 3 then T = b grow() elseif w == 4 then grow() g = b end end
  for o = 1, 2 do for i = 1, n do s = s + t[i]; s = s + T[i]; if i % 2 == 0 then g = a else g = b end s = s + 0.5 end end return s, g == a end
return val, cal, bui, tab
]==]
for k = 1, 4 do for w = 0, 4 do for warm = 0, 2 do
  local f = select(k, load(src)())
  for i = 1, warm do f(12, 0) end
  for r = 1, 3 do print(k, w, warm, f(40, w)) end
  f = select(k, load(src)()); f(9, 0)
  local co = coroutine.wrap(f); print("co", k, w, co(40, w))
end end end
