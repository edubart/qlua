-- regions: what 'tr_room' and 'tr_chkfn' check before an inlined callee
-- runs after a bridge.  1. The region is still valid: the bridge replaced the callee
-- and collected it, and another Proto got its address.  2. The real call
-- would allocate no CallInfo and not grow the stack (the bridge collected,
-- which frees CallInfos and shrinks the stack): shown by the memory count.
-- Run by stockdiff.sh (and diff.sh); not with the harness: memory counts
local function make(k)
  return load("local k = ... return function(x) return x * 3 + " .. k .. " end")(k)
end
-- replacements; the main function of a chunk is a Proto too, and the first
-- one allocated
local function news()
  local t = {}
  for k = 1, 40, 2 do
    t[k] = load("local x = ... return x * 3 + " .. k + 1)
    t[k + 1] = make(k + 2)
  end
  return t
end
-- every trial has its own loop function: a region that lost an inlined
-- Proto is not compiled again
local loop = [[
  local make, bridge, cur = ...
  local function get() return cur end
  local function set(f) cur = f end
  local function f(n)
    local s, t = 0, 1
    for i = 1, n do
      s = s + cur(i); s = s ~ i; s = s & 0xffff; t = t * 5; t = t + s
      t = t & 0xffff
      if i % 16 == 3 then bridge(i, set) end
      s = s + cur(t); s = s & 0xffff; t = t + s
    end
    return s, t
  end
  return f, set]]
local loopl = [[               -- the function in a local (debug.setlocal)
  local make, bridge = ...
  return function(n, cur)
    local s, t = 0, 1
    for i = 1, n do
      s = s + cur(i); s = s ~ i; s = s & 0xffff; t = t * 5; t = t + s
      t = t & 0xffff
      if i % 16 == 3 then bridge(i) end
      s = s + cur(t); s = s & 0xffff; t = t + s
    end
    return s, t
  end]]
local loope = loop:gsub("if i %% 16 == 3 then bridge%(i, set%) end", "")
                  :gsub("t = t %+ s\n    end", "t = t + s\n if i %% 16 == 3 then bridge(i, set) end end")
-- 'pick': the replacement that the region sees first, while it still runs
local function trial(src, pick, islocal)
  local new
  local function bridge(i, set)
    if i < 400 then return end
    set = set or function(v) debug.setlocal(3, 2, v) end
    if not new then
      set(nil)
      collectgarbage() collectgarbage()
      new = news()
    end
    set(new[(i // 16 - 25 + pick) % 40 + 1])
  end
  local f, set = load(src)(make, bridge)
  collectgarbage() collectgarbage()  -- (then little else is freed later)
  if islocal then return f(800, make(1)) end
  set(make(1))
  return f(800)
end
for k = 0, 39 do print("upvalue", k, trial(loop, k)) end
for k = 0, 39 do print("at the end", k, trial(loope, k)) end
for k = 0, 39 do print("local", k, trial(loopl, k, true)) end

-- depth: the inlined frame is the first of its depth in a new coroutine (no
-- CallInfo yet, little stack); a callee that fails shows its real frame
local function big(x)      -- (needs more stack than the loop's function)
  local a, b, c, d, e, h, i, j, k, l = x, x, x, x, x, x, x, x, x, x
  local a2, b2, c2, d2, e2, h2, i2, j2, k2, l2 = x, x, x, x, x, x, x, x, x, x
  return a + b + c + d + e + h + i + j + k + l + a2 + l2 + x
end
local function h(n, x, bad)
  local s, t = 0, 1
  for i = 1, n do
    s = s * 3; s = s + big(i); s = s & 0xffff; t = t + s; t = t ~ i
    t = t & 0xffff; s = s + t
  end
  return s, t, bad and big(bad)
end
for r = 1, 4 do print(h(300, 1)) end
local function deep(d, ...) if d == 0 then return h(...) end return (select(1, deep(d - 1, ...))) end
for d = 0, 40, 3 do
  print(d, coroutine.wrap(function() return h(50, 1) end)(),
        coroutine.wrap(function() return deep(d, 50, 1) end)(),
        (select(2, coroutine.wrap(function() return xpcall(deep, debug.traceback, d % 5, 9, 1, {}) end)())))
end

-- after a bridge that collects (it shrinks the stack of the coroutine and
-- frees CallInfos), a callee with a frame of over 170 slots, and one two
-- calls deep, which leave the region from inside
local names = {} for i = 1, 170 do names[i] = "v" .. i end
local wide = load("local names = ... return function(x) local " .. table.concat(names, ", ") ..
  "; v1 = x; v170 = x; return v1 + v170 end")()
local function in1(x) return x + 1 end
local function in2(x) return in1(x) * 2 end
local function w(n, at, v, gc)
  local s, t = 0, 1
  for i = 1, n do
    s = s * 3; s = s + i; s = s & 0xffff; t = t + s; t = t ~ i; t = t & 0xffff
    local x = i
    if i == at then x = v end
    if i % 10 == 0 then gc() end
    s = s + wide(x); s = s + in2(x); s = s + t
  end
  return s, t
end
for r = 1, 4 do print(w(300, 0, 0, collectgarbage)) end
local obj = setmetatable({}, {__add = function(a, b)
  local n = 0
  for lv = 2, 4 do
    local inf = debug.getinfo(lv, "l")
    n = n * 1000 + (inf and inf.currentline or 0)
    for k = 1, inf and 200 or 0 do if not debug.getlocal(lv, k) then n = n + k break end end
  end
  print("add", n, string.rep("x", 10, ","))
  return 5
end})
for at = 10, 60, 10 do
  print(at, coroutine.wrap(function() return w(100, at, obj, collectgarbage) end)())
  print(at, coroutine.wrap(function() return pcall(w, 100, at, "x", collectgarbage) end)())
end

-- the memory of the frames shows whether the real calls would have grown
-- the stack or allocated a CallInfo after such a bridge
local function in3(x) return in2(x) + 3 end
local cg = collectgarbage      -- called directly: its frame is the only one
local base, sum                -- between the loop's and the free CallInfos
local function m(n, call, at)
  local s, t = 0, 1
  for i = 1, n do
    s = s * 3; s = s + i; s = s & 0xffff; t = t + s; t = t ~ i; t = t & 0xffff
    s = s ~ t; t = t * 5; t = t & 0xffff; s = s + t; s = s & 0xfffff
    if i % at == 0 then cg() base = cg("count") end
    s = s + call(i); s = s & 0xffff
    if i % at == 0 then sum = sum + (cg("count") - base) * 1024 end
    do  -- (a wide frame: else the callee of a callee is not inlined)
      local a, b, c, d, e, f, g, h, j, k, l, o, p, q, r, u, v, w
    end
  end
  return s, t
end
local m1, m3 = m, load(string.dump(m))
for i = 1, 10 do
  local n = debug.getupvalue(m, i)
  if n then debug.upvaluejoin(m3, i, m, i) end
end
for r = 1, 3 do
  sum = 0
  print("wide", coroutine.wrap(m1)(400, wide, 10)); print(sum // 1)
  sum = 0
  print("deep", coroutine.wrap(m3)(400, in3, 10)); print(sum // 1)
end
