-- Builtins with one result that need no memory (ljit_s_intr.c, from
-- CALL__tonumber on): every result with its subtype for every class of
-- arguments, called by its name, by another one (in regions 'cst' in
-- ljit_r_tr.c), as a method, as the last argument of another call and in a tail
-- call; what a call leaves in dead slots; other functions under the names.
local mi, ma = math.mininteger, math.maxinteger
local proxy = setmetatable({}, {__metatable = "locked", __len = function () return 9 end,
  __index = function () return "index" end, __eq = function () return true end})
local proxy2 = setmetatable({}, getmetatable(proxy) and {__eq = function () return true end})
local list, rec, mixed = {1, 2, 3}, {len = 1, x = 2, [2.5] = 3}, {nil, 2, a = false}
local long = ("x"):rep(50)
local V = {0, -0.0, 1, -1, 7, -7, 2.5, -3.0, 2^53, 2^63, -2^63, 1e300, 0/0, 1/0, -1/0, ma, mi,
  "", "10", "0x10", " 3 ", "1e1", "1e", "x", "len", "10\0", long, "\0", "\255", false, true,
  {}, list, rec, mixed, proxy, proxy2, print, io.stdout, coroutine.create(print), nil}
local NV = #V + 1  -- (nil is the last one)
local names = {}
for i = 1, NV do if V[i] ~= nil then names[V[i] ~= V[i] and "nan" or V[i]] = "v" .. i end end
for k, v in pairs{list = list, rec = rec, mixed = mixed} do names[v] = k end
names[getmetatable(proxy2)] = "mt2"; names[getmetatable("")] = "smt"
names[getmetatable(io.stdout)] = "fmt"
local function show (...)
  local t = {}
  for i = 1, select("#", ...) do
    local x = select(i, ...)
    t[i] = math.type(x) == "float" and string.format("%a", x) or
      math.type(x) and "i" .. x or type(x) == "string" and string.format("%q", x) or
      type(x) == "boolean" and tostring(x) or x == nil and "nil" or names[x] or "?"
  end
  return table.concat(t, ",")
end
local function err (e) return (tostring(e):gsub("0x%x+", "ADDR"):gsub("^.-:%d+: ", "")) end

local ONE = {"tonumber", "getmetatable", "rawlen", "next", "type", "math.tointeger",
  "math.type", "math.deg", "math.rad", "math.tan", "math.acos", "string.len", "string.byte"}
local TWO = {"rawequal", "rawget", "math.ult", "math.fmod"}
local KINDS = {
  "local r = F(ARGS) return r",
  "return F(ARGS)",
  "return id(F(ARGS))",
  "if F(ARGS) then return 'yes' end return 'no'",
  "local r = G(ARGS) return r",
  "return G(ARGS)",
  "local a, b = 1.5, 7 for i = 1, 2 do a = a + 1 b = b + 3 end local r = F(ARGS) return r, a, b",
}
for _, fname in ipairs(ONE) do
  local out = {}
  for k = 1, #KINDS do
    local f = load("local G = " .. fname .. " local function id(...) return ... end return function (x, y) " ..
      KINDS[k]:gsub("[FA]%u*", {F = fname, ARGS = "x"}) .. " end")()
    local n, s = 0, {}
    -- one function for all arguments, and warm with each of them in a loop
    for i = 1, NV do
      local x, r1, r2 = V[i]
      if not (fname == "next" and i > NV - 10) then
        local function loop (n) local r for _ = 1, n do r = show(f(x)) end return r end
        for q = 1, 3 do
          local ok, r = pcall(loop, 20)
          s[#s + 1] = q == 1 and (ok and r or err(r)) or nil
          if q == 1 then r1 = r elseif r ~= r1 then n = n + 1 end
        end
      end
    end
    out[k] = table.concat(s, " ") .. " / " .. n
  end
  for k = 1, #KINDS do print(fname, k, out[k]) end
end
for _, fname in ipairs(TWO) do
  for k = 1, #KINDS do
    local f = load("local G = " .. fname .. " local function id(...) return ... end return function (x, y) " ..
      KINDS[k]:gsub("[FA]%u*", {F = fname, ARGS = "x, y"}) .. " end")()
    local h = 0
    for i = 1, NV do
      for j = 1, NV do
        local x, y = V[i], V[j]
        for q = 1, 2 do
          local ok, r = pcall(f, x, y)
          r = ok and show(r) or err(r)
          for c = 1, #r do h = (h * 31 + r:byte(c)) % 1000000007 end
        end
      end
    end
    print(fname, k, h, show(pcall(f, 7, 3)), show(pcall(f, list, 2)), show(pcall(f, rec, "x")),
      show(pcall(f, rec, "nokey")), show(pcall(f, rec, 2.5)), show(pcall(f, mixed, "a")))
  end
end

-- in loops, with numbers in registers around the calls
do
  local t, mt = {10, 20, 30, x = 5}, {}
  local o, s = setmetatable({}, mt), "hello"
  local getmt, rget, req, tonum, ty = getmetatable, rawget, rawequal, tonumber, type
  local function classof (v)
    local k = type(v)
    if k == "number" then return math.type(v) == "integer" and 1 or 2
    elseif k == "string" then return 3 elseif k == "table" then return getmt(v) == mt and 4 or 5 end
    return 6
  end
  local function get (t, k) return rawget(t, k) end
  local function num (v) return tonum(v) end
  local kinds = {1, 2.5, "7", t, o, false, print}
  local function run (n, t, o, s)
    local a, b, c, x = 0, 0.5, 1, 1.25
    for i = 1, n do
      a = a + rawget(t, i % 3 + 1) + rget(t, "x") + get(t, 2)
      if rawequal(t, o) or not req(o, o) then a = a + 1000 end
      x = x * 1.0625 % 7
      c = c + classof(kinds[i % 7 + 1]) * i
      b = b + num("2.5") + num(i) + tonumber(x) + string.len(s) + #s + s:len() + rawlen(t)
      if math.ult(i, -i) then a = a + s:byte() end
      if next(o) ~= nil then a = a + 1 elseif next(t) == 1 then a = a + 2 end
      a = a + math.fmod(-i, 7) + math.tointeger(3.0)
      local k = ty(x) if k == "number" then c = c + 1 end
      if k == s then c = c + 100 end
    end
    return a, b, c, x
  end
  for r = 1, 4 do print(run(300, t, o, s)) end
  t.x = nil; print(pcall(run, 300, t, o, s)); t.x = 5.5; print(run(300, t, o, s))
  o.y = 1; print(pcall(run, 300, t, o, "")) mt.__metatable = 3 print(run(300, t, o, s)) mt.__metatable = nil
  print(pcall(run, 30, t, 4, s)) print(pcall(run, 30, t, o, 12)) print(pcall(run, 30, o, o, s))
  local old = rawget
  rawget = function (_, k) return 3 end print(run(300, t, o, s)) rawget = old print(run(300, t, o, s))
end

-- math.random: the same numbers and the same state after them
do
  local rnd = math.random
  local function draw (n, m)
    local a, b, c, d, e = 0, 0, 0, 0, 0.0
    for i = 1, n do
      a = a + math.random(); b = b + math.random(m); c = c + rnd(-5, m)
      d = d ~ math.random(0); e = e + rnd() * math.random(mi, ma)
      if i % 10 == 0 then a = a + rnd(1) + rnd(7, 7) end
    end
    return a, b, c, d, e
  end
  for r = 1, 4 do
    math.randomseed(r)
    print(draw(200, 10)) print(draw(200, 1 << 40)) print(draw(200, ma)) print(draw(50, 64))
    -- (errors come after the state changed)
    print(pcall(draw, 5, -9), pcall(draw, 5, 2.5), pcall(draw, 5, "8"), math.random(0))
    print(pcall(rnd, 1, 2, 3), pcall(rnd, 3, 2), pcall(rnd, 0.5), draw(20, 3.0), math.random(0))
  end
end

-- other functions in the place of the first one
do
  local function sum (f, x)
    local n = 0
    for i = 1, 200 do local tonumber = f; local v = tonumber(x); n = n + (v and 1 or 0) end
    return n
  end
  print(sum(tonumber, "5"), sum(rawlen, "5"), sum(type, "5"), sum(tonumber, "x"),
        sum(function (v) return v == "5" end, "5"), pcall(sum, math.abs, "x"), pcall(sum, nil, 1))
  local function via (f, x) for i = 1, 100 do x = f(x) end return x end
  for r = 1, 3 do print(via(tonumber, "12"), via(math.deg, 0.0), via(getmetatable, 5), via(tonumber, 1.5)) end
end

-- what the calls leave above them, and hooks
do
  local function temps ()
    local r = {}
    for i = 1, 20 do local n, v = debug.getlocal(2, i) if not n then break end r[#r + 1] = n .. "=" .. show(v) end
    return table.concat(r, " ")
  end
  local function f (x, y)
    local a = getmetatable(x); local b = rawget(rec, y); local c = next(list); local d = rawlen(list)
    local e = tonumber("12"); local g = math.ult(1, 2); local h = rawequal(x, y)
    return a, b, c, d, e, g, h, temps()
  end
  for i = 1, 200 do f("s", "x") end
  print(show(f("s", "x")))
  local n = 0
  debug.sethook(function () n = n + 1 end, "c")
  for i = 1, 50 do local a = rawget(rec, "x") local b = tonumber(a) local c = getmetatable("") end
  debug.sethook()
  print(n)
end

-- rawset: old and new keys, no metamethod, the cache of absent metamethods
do
  local mt = {__newindex = function () error("called") end}
  local t = setmetatable({1, 2, 3, x = 1}, mt)
  local rset = rawset
  local function set (t, k, v) return rawset(t, k, v) end
  local function f (n, t, k)
    local same = 0
    for i = 1, n do
      rawset(t, k, i)
      if rset(t, i % 5 + 1, i * 0.5) == t then same = same + 1 end
      if set(t, "y", k) == t then same = same + 1 end
      rset(t, "n" .. i % 7, {i})
    end
    return same
  end
  print(f(10, t, "x"), f(300, t, "x"), t.x, #t, t.y, t.n3[1])
  print(f(300, t, 2.0), t[2], f(300, t, 2.5), t[2.5])
  collectgarbage()
  for _, k in ipairs{"x", 1, 2, 3, 4, 5, "n0", "n6"} do
    local v = rawget(t, k) io.write(type(v) == "table" and v[1] or tostring(v), " ")
  end
  print()
  print(pcall(f, 3, t, nil)) print(pcall(f, 3, t, 0/0)) print(pcall(f, 3, "s", 1)) print(pcall(f, 3, 7, 1))
  print(pcall(set, "s", "x", 1)) print(pcall(set, nil, 1, 1)) print(pcall(set, t, nil, 1))
  print(rawset(t, "x", 1, 2) == t, t.x, pcall(function (...) rawset(t, 1, 1) rawset(t, ...) end, 1))
  -- '__index' comes and goes, after it was found absent
  local m, o, hits = {}, {}, 0
  setmetatable(o, m)
  local function g (n)
    for i = 1, n do
      if o.zz then hits = hits + 1 end
      rawset(m, "__index", i % 3 == 0 and {zz = 1} or nil)
      if o.zz then hits = hits + 100 end
    end
  end
  g(10) g(300) print(hits)
  -- new objects in a table that the collector has done with
  local keep = {}
  for i = 1, 200 do keep[i] = 0 end
  collectgarbage() collectgarbage()
  for round = 1, 30 do
    for i = 1, 200 do rawset(keep, i, {round + i}) end
    collectgarbage("step", 0)
  end
  collectgarbage()
  local s = 0
  for i = 1, 200 do s = s + keep[i][1] end
  print(s)
end

-- another C function takes the place of each, after the loop is compiled
for _, c in ipairs{"tonumber(x)", "getmetatable(x)", "rawlen(x)", "next(x)", "type(x)", "math.tointeger(x)", "math.type(x)",
    "math.deg(3)", "math.rad(3)", "math.tan(3)", "math.acos(1)", "math.random()", "math.random(3)", "math.random(3, 4)",
    "string.len('a')", "string.byte('a')", "rawequal(x, x)", "rawget(x, 1)", "math.ult(1, 2)", "math.fmod(5, 3)", "rawset(x, 1, 2)", "table.unpack(x)"} do
  local lib, f = c:match("^(%a-)%.?(%a+)%(")
  local t = lib == "" and _G or _G[lib]
  local run = load("return function (n, x) local r for i = 1, n do r = " .. c .. " end return type(r) end")()
  run(100, {5}) pcall(run, 100, {5})  -- (the second: frames as deep as below)
  local old = t[f]
  t[f] = coroutine.isyieldable
  local a, b = pcall(run, 3, {5})
  t[f] = old
  print(c, a, b)
end
-- wrong arguments, right after calls that were fine (an error frees the frame
-- that the fast ways need)
do
  local function deep (n) return n == 0 and 0 or 1 + deep(n - 1) end
  local function f (a, b, c, d) deep(5) rawset(a, 1, b) return math.random(c, d) end
  for i = 1, 100 do f({1}, i, 1, 2) end
  local g = {1}
  for _, v in ipairs{{7, 1, 1, 2}, {"s", 1, 1, 2}, {true, 1, 1, 2}, {g, 1, 1, 1.5}, {g, 1, 1, "x"}, {g, 1, 1.5, 2},
                     {g, 1, 2, 1}, {g, 1, 3.0, 3.0}, {g, 1, "4", "4"}} do
    f({1}, 1, 1, 2) print(pcall(f, v[1], v[2], v[3], v[4]))
  end
end

-- getmetatable collects garbage: it is the only place in this loop that can
do
  local function f (n)
    local t, w = {}, setmetatable({{}}, {__mode = "v"})
    for i = 1, n do t[i] = i getmetatable(t) local m = getmetatable(w) end
    return w[1]
  end
  for i = 1, 100 do f(5) end
  print(f(1000000))
end
