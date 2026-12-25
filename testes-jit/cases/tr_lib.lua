-- tier 2: 'M.f(x)' of a C function, looked up at once and only once per path
-- ('fuselib' in ljit_r_tr.c, tm_blib and tm_blibc in ljit_s_tm.c; points t2.lib.*)
-- (Tables have two keys or more: one with one node is in no inline cache.)
local floor, ceil = math.floor, math.ceil

-- of the function that runs, or of an inlined callee
-- (each a chunk, of which only the loop is a region)
local MAIN = "local s = 0 for q = 1, 3 do s = s + KEY.FUN(0.5) end return s // 3"
local LEAF = [[
local g = ... or function () return KEY.FUN(0.5) end
if not ... then return g end
local s = 0 for q = 1, 3 do s = s + g() end return s // 3]]
local function make (src, key, fun)
  local f = load((src:gsub("KEY", key):gsub("FUN", fun)), "=f")
  local g = src == LEAF and f()
  return function (e) debug.setupvalue(f, 1, e) end,
         function () return f(g) end
end

-- sizes (t2.bk.size), as in t2_bk_size.lua: the place learned from a big
-- table must not be used on a small one, behind which others like it lie
local N = 64
local fl, ce = {f = floor, x = 1}, {f = ceil, x = 1}
local big, bigf = {}, {}
for i = 1, N do big["k" .. i] = fl; bigf["k" .. i] = floor end
local keys = {}      -- keys[i]: the key at node i - 1
for k in pairs(big) do keys[#keys + 1] = k end
local bigenv = {M = bigf, x = 1}
local wrong = 0
for _, src in ipairs{MAIN, LEAF} do
  for i = 4, N - 1, 4 do
    local key = keys[i + 1]
    local new = load("local v = ... return {" .. key .. " = v}")
    local env, lib = {}, {}
    for j = 1, 200 do env[j] = new(j % 2 == 0 and fl or ce) end
    for j = 1, 200 do lib[j] = {M = new(j % 2 == 0 and floor or ceil), x = 1} end
    for j = 1, 150, 11 do
      local set, run = make(src, key, "f")
      local set2, run2 = make(src, "M", key)
      for _ = 1, 3 do
        set(big); if run() ~= 0 then wrong = wrong + 1 end
        set2(bigenv); if run2() ~= 0 then wrong = wrong + 1 end
      end
      for q = j, j + 5 do
        set(env[q]); if run() ~= q % 2 then wrong = wrong + 1 end
        set2(lib[q]); if run2() ~= q % 2 then wrong = wrong + 1 end
      end
    end
  end
end
print("wrong sizes", wrong)

-- keys (t2.lib.key, fkey): another key where the one looked for was
wrong = 0
for _, src in ipairs{MAIN, LEAF} do
  for i = 1, 60 do
    local a, b = "a" .. i, "c" .. i  -- (of one hash, modulo 2)
    local set, run = make(src, a, "f")
    local set2, run2 = make(src, "M", a)
    for _ = 1, 3 do
      set({[a] = fl, x = 1}); if run() ~= 0 then wrong = wrong + 1 end
      set2({M = {[a] = floor, x = 1}, x = 1}); if run2() ~= 0 then wrong = wrong + 1 end
    end
    set({[b] = fl, [a] = ce}); if run() ~= 1 then wrong = wrong + 1 end
    set2({M = {[b] = floor, [a] = ceil}, x = 1}); if run2() ~= 1 then wrong = wrong + 1 end
  end
end
print("wrong keys", wrong)

-- values: another function, no function, no table, no value; also between two
-- calls on one path, by several names (t2.lib.fn, ftag, tag, table, t2.fact.set)
local function mine (x) return x * 4 end
local same = tonumber(("%p"):format(floor))  -- an integer with the bits of 'floor'
for n, src in ipairs{MAIN, LEAF} do
  for k, f in ipairs{ceil, mine, same, 7, false, setmetatable({}, {__call = function (_, x) return x end})} do
    local set, run = make(src, "M", "f")
    local E = {M = {f = floor, x = 1}, x = 1}
    set(E)
    for _ = 1, 3 do run() end
    E.M.f = f; print(n, k, pcall(run))
    E.M.f = nil; print(n, k, pcall(run))
    E.M = setmetatable({}, {__index = {f = f}}); print(n, k, pcall(run))
    for _, v in ipairs{7, "str", 0.5, true} do
      E.M = v; print(n, k, pcall(run))
    end
    E.M = nil; print(n, k, pcall(run))
    for _, v in ipairs{7, 2.5, "str", true} do
      set, run = make(src, "M", "f")
      set({M = {f = floor, x = 1}, x = 1})
      for _ = 1, 3 do run() end
      set(v); print(n, k, pcall(run))
    end
  end
end

local PATH = [[
local M, floor = ...; local E = M
local function g (x) return M.f(x) end
return function (what, at, how, n, ...)
  local s, t = 0, {}
  for i = 1, n do
    s = s + M.f(i + 0.5)
    if i == at then
      if how == 1 then M.f = what elseif how == 2 then E.f = what
      elseif how == 3 then local k = "f"; E[k] = what elseif how == 4 then M = what
      elseif how == 5 then rawset(E, "f", what) elseif how == 6 then t.f = what
      elseif how == 7 then E.f = E.num end
    end
    if i % 2 == 0 then s = s + M.f(i + 0.25) end
    s = s * 2 + M.f(i + 0.5) - g(i + 0.75)
  end
  return s
end]]
for how = 1, 7 do
  for _, what in ipairs{ceil, mine, {f = ceil}} do
    local M = {f = floor, num = 3}
    local run = load(PATH, "=p")(M, floor)
    for _ = 1, 3 do run(what, 0, how, 9) end
    print(how, pcall(run, what, 5, how, 9))
  end
end

-- the upvalue is a slot of the function that runs (t2.upv.alias)
local JOIN = [[
local floor, ceil = ...
local A, B = {M = {f = floor, x = 1}, x = 1}, {M = {f = ceil, x = 1}, x = 1}
local function leafof (e) local _ENV = e; return function (x) return (M.f(x)) end end
local function loopof (e) local _ENV = e; return function (x, ...) local s = 0; for i = 1, 3 do s = s + M.f(x) end return s end end
return function (...)
  local n, join = ...
  local f, g = leafof(A), loopof(A)
  local A, B = A, B
  local E = A
  if join then debug.upvaluejoin(f, 1, function () return E end, 1)
    debug.upvaluejoin(g, 1, function () return E end, 1) end
  local s = 0.0
  for i = 1, n do
    s = s * 0.5 + f(i + 0.5); s = s + i * 0.25
    E = B; s = s + f(i + 0.5); E = A
    if n > 8 then s = s + g(0.5) end
  end
  return s
end]]
for r = 1, 3 do
  local run = load(JOIN, "=j")(floor, ceil)
  for _ = 1, 5 do print(r, run(7)) end
  for n = 1, 9 do print(r, n, run(n, true)) end
end

-- something jumps between the two lookups
local function jump (a, x) return (a or math).floor(x) + (a and math or math).ceil(x) end
local own = {floor = function (x) return -x end}
for i = 1, 40 do local a = i % 5 == 0 and own or nil; out = jump(a, i + 0.5); if i > 30 then print(out) end end
