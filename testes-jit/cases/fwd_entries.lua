-- result forwarding (ljit.c fwdselect): the consumer pc of a forwarded
-- pair reached other than from its producer (loop back-edge, the skip
-- after a test, goto), the slow paths of the producer (metamethods, a
-- yield inside one, then resume), a vararg function, OSR entry into a
-- loop holding a pair, and errors raised by the consumer (variable
-- names, traceback lines).  Loops call a function, so tier 1 runs them.
local function id (v) return v end
local function show (v)
  if type(v) == "number" then return math.type(v) .. ":" .. tostring(v) end
  return tostring(v)
end
local function line (name, ...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = show(t[i]) end
  print(name, table.concat(t, " ", 1, t.n))
end

-- back-edge (goto) into the consumer pc with t changed by another
-- instruction (not the producer)
local function backedge (x, y, n)
  local acc = {}
  local t = x * y
  ::top::
  local u = t + y
  acc[#acc + 1] = show(u)
  if n > 0 then n = n - 1; t = id(u) - 0.5; goto top end
  return table.concat(acc, ",")
end

-- the then-branch jumps over the producer to the consumer pc
local function skip (c, x, y)
  local t
  if c then t = id(x) else t = x * y end
  local u = t - y
  if u < 3 then return "lt", u end
  return "ge", u
end

-- while loop whose back-edge targets a compare consumer
local function whileloop (x, y)
  local t, k = x + y, 0
  while t < 100 do k = id(k) + 1; t = t * 2 + 1 end
  return t, k
end

-- vararg
local function va (...)
  local x, y = ...
  local t = x * y
  local u = t + select("#", ...)
  return u, t
end

-- errors in the consumer: wrong type of the other operand
local up = nil
local function errs (x, y, o)
  local t = x + y
  if o == 1 then return t + up end
  if o == 2 then local z = {} local t2 = x - y return t2 * z end
  local t3 = x * y
  return t3 < o
end
local function tb (x, y, o)
  local t = x / y
  return t + o
end

for it = 1, 3 do
  for _, v in ipairs{ {2, 3}, {2.5, 3}, {math.maxinteger, 2}, {-0.0, 1.5},
                      {1/0, 2}, {0/0, 1} } do
    local x, y = v[1], v[2]
    line("backedge", backedge(x, y, 5))
    line("skip", skip(true, x, y), skip(false, x, y))
    line("while", whileloop(x, 1))
    line("va", va(x, y), va(x, y, 7))
  end
  for o = 1, 4 do
    line("errs", pcall(errs, 3, 4, o == 4 and "s" or o == 3 and {} or o))
  end
  line("tb", xpcall(tb, debug.traceback, 1, 2, nil))
  line("tb", xpcall(tb, debug.traceback, 1, 2, "x"))
end

-- metamethod producer slow path that yields; resumed right before the
-- consumer (the interpreter finishes the producer, the consumer runs
-- from its slot)
local mt = { __add = function (a, b)
  local r = coroutine.yield("add")
  return r
end }
local function mmpair (a, b)
  local t = a + b
  local u = t * 2
  return t, u
end
for it = 1, 70 do
  local co = coroutine.wrap(function () return mmpair(setmetatable({}, mt), 1) end)
  local y = co()
  local t, u = co(it % 2 == 0 and it or it + 0.5)
  if it % 10 == 0 or it < 3 then line("co", y, t, u) end
  line("plain", mmpair(it, 0.25))
end

-- OSR: one call, a long loop holding pairs (a call keeps it in tier 1)
local function osr (n)
  local s, f = 0, 0.0
  for i = 1, n do
    local t = i * 3
    local u = t + i
    local g = f + 0.5
    f = g * 1.5
    if f > 1e6 then f = f - 1e6 end
    s = id(s) + u
  end
  return s, f
end
line("osr", osr(300))
line("osr", osr(5))
