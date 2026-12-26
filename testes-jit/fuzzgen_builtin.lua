-- random programs that call small library functions (ljit_r_lib.c) in loops and
-- small functions: by name, by another name, through tables, as arguments and
-- in tail calls, with arguments whose types change late, and with the functions
-- or metatables replaced; for fuzz.sh --gen builtin.  usage: lua fuzzgen_builtin.lua SEED
local _, R, pick, w, finish = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
w [[
local mt, big = {}, {}
local t = {3, 1, 2, x = 1, y = 2.5, [2.5] = "f", s = "7"}
local u = setmetatable({4, 5.5, 6, x = "q", len = 3}, mt)
local e, p = {}, setmetatable({}, {__metatable = "lock", __index = function (_, k) return k end})
local name = {[t] = "t", [u] = "u", [e] = "e", [mt] = "mt", [getmetatable("")] = "smt"}
local function sh (v) return math.type(v) == "float" and string.format("%.14g", v) or name[v] or tostring(v):gsub("%f[%w]0[x0]%x%x%x%x+", "PTR") end
local S = 0
local function use (v, w)
  v = sh(v)
  for i = 1, #v do S = (S * 31 + v:byte(i)) % 1000000007 end
  return w
end
local function id (...) return ... end
local function at (n, ...) local v = select(n, ...) return v end
local function count (...) local n = select("#", ...) return n end
local a, b, c, d, f, g = 1, 2.5, "10", t, u, "x"
local rnd = math.random; math.randomseed(42)]]
local F1 = {"tonumber", "getmetatable", "type", "math.type", "math.tointeger", "rawlen", "string.len", "string.byte",
  "math.deg", "math.floor", "math.abs", "math.rad", "next", "tostring", "#", "table.unpack"}
local F2 = {"rawequal", "rawget", "math.ult", "math.fmod", "select", "math.max", "math.min", "rawset3", "string.byte"}
local alias, na = {}, 0
for _, list in ipairs{F1, F2} do
  for _, f in ipairs(list) do
    if f ~= "#" and f ~= "rawset3" and R(2) == 1 then
      na = na + 1; alias[f] = "l" .. na
      w("local l" .. na .. " = " .. f)
    end
  end
end
local function fn (f)
  return alias[f] and R(3) > 1 and alias[f] or f
end
local V = {"a", "b", "c", "d", "f", "g", "i", "i % 4", "i * 0.5", "3", "2.0", "'x'", "nil", "t", "u", "e", "p", "-1", "'abc'", "true"}
local function val (k)
  if k > 0 and R(4) == 1 then
    if R(4) == 1 then
      local f = pick(F2)
      if f == "rawset3" then return ("rawset(e, %s or 1, %s)"):format(pick{"i % 5", "'k'", "a"}, val(k - 1)) end
      return ("%s(%s, %s)"):format(fn(f), val(k - 1), val(k - 1))
    end
    local f = pick(F1)
    if f == "next" then return fn(f) .. "(t)" end  -- (others: the order of keys)
    return f == "#" and "#(" .. pick{"t", "u", "e", "'abc'"} .. ")" or ("%s(%s)"):format(fn(f), val(k - 1))
  elseif k > 0 and R(9) == 1 then return pick{"rnd()", "math.random(9)", "rnd(-3, 3)", "math.random(0) % 7"} end
  return pick(V)
end
local good = {  -- calls that mostly succeed, and what a program does with them
  "rawget(t, i % 4)", "rawget(d, 'x')", "rawget(d, g)", "rawequal(d, f)", "rawequal(a, b)", "getmetatable(f)", "getmetatable(c)",
  "getmetatable(p)", "tonumber(c)", "tonumber(a)", "tonumber(b)", "rawlen(d)", "string.len(c)", "('abc'):len()", "('abc'):byte()",
  "next({})", "next({z = i})", "next(t)", "type(a)", "type(d)", "math.ult(i, 20)", "math.fmod(i, 7)", "math.tointeger(i * 0.5)", "math.type(a)",
  "rnd()", "math.random(10)", "rnd(2, 5)", "select('#', a, b)", "select(2, a, b, c)", "rawset(e, i % 5, i)", "rawset(e, 'k', b)",
  "rawset(u, 'x', a)", "rawset(u, i % 6 + 1, b)", "rawset(mt, '__index', i % 3 == 0 and t or nil)", "tostring(u.y)", "rawset(e, c, {i})",
  "table.unpack(t)", "table.unpack(d)", "table.unpack(t, 1, 2)", "('abcdef'):sub(i % 9 - 3)", "('abcdef'):sub(i % 9 - 3, i % 5)",
  "string.sub(c, 2)", "select(i % 3 + 1, a, b, c, d)", "select(-1, a, b, i)", "at(i % 3 + 1, a, b, c)", "count(a, b, i)", "at(-1, a, i)",
  "('abcabc'):find('ca')", "string.find(c, 'e', i % 3)", "('a.b'):find('.', 1, true)", "('abc'):find('b', -2)", "string.char(65 + i % 9)",
  "string.char(i % 256, 66, 67)", "('ab'):rep(i % 5)", "string.rep(c, 3)", "('abc'):reverse()", "('abcdef'):byte(i % 4, 4)", "string.byte(c, 1, 2)",
  "pcall(id, a)", "select(2, pcall(id, i))", "select(2, pcall(string.sub, c, i))", "pcall(error, i)"}
local names = {}
for f in pairs(alias) do names[#names + 1] = f end
table.sort(names)  -- (the same program for a seed in every run)
for k = 1, #good do
  for _, f in ipairs(names) do
    local l = alias[f]
    if R(2) == 1 then
      local s, e = good[k]:find(f .. "(", 1, true)
      if s == 1 then good[#good + 1] = l .. good[k]:sub(e) end
    end
  end
end
table.sort(good)
local nf = R(1, 3)
for k = 1, nf do
  w(("local function h%d (a, b) %s end"):format(k, pick{
    "return " .. pick(good):gsub("%f[%w]i%f[%W]", "a"), "local r = " .. pick(good):gsub("%f[%w]i%f[%W]", "a") .. " return r",
    "return " .. val(1):gsub("%f[%w]i%f[%W]", "a"), "if " .. pick(good):gsub("%f[%w]i%f[%W]", "a") .. " then return b end return a"}))
end
local function stat (ind)
  local g = R(5) > 1 and pick(good) or val(2)
  local s = pick{
    "use(" .. g .. ")", "local v = " .. g .. " use(v)", "local v, w = " .. g .. " use(v) use(w)",
    "if " .. g .. " then S = S + 1 end", "if " .. g .. " == " .. pick(V) .. " then S = S + i end",
    "use(h" .. R(nf) .. "(" .. val(1) .. ", " .. val(1) .. "))", "use(id(" .. g .. "))", g:find("^[%w.]+%(") and g or "S = S + 1",
    "local v = " .. g .. " if type(v) == 'number' then x = x + v % 5 end", "x = x + (tonumber(" .. g .. ") or 0.5) % 3",
    "local k = type(" .. val(1) .. ") if k == 'number' then S = S + 2 elseif k == 'table' then S = S + 3 end use(k)"}
  if R(4) == 1 then s = "if i % " .. R(2, 9) .. " == 1 then " .. s .. " end" end
  w(ind .. s)
end
for k = 1, R(2, 3) do
  w(("local function loop%d (n)\n  local x, y = 0.5, 3"):format(k))
  w("  for i = 1, n do")
  for _ = 1, R(2, 5) do stat("    ") end
  if R(3) == 1 then w("    for i = 1, 3 do") stat("      ") w("    end") end
  w("    y = y + i\n  end\n  return x, y\nend")
  w(("local function run%d (n) local ok, x, y = pcall(loop%d, n) use(x) use(y) print(%d, S, ok) end"):format(k, k, k))
  w(("run%d(%d)"):format(k, pick{10, 60, 150}))
  for _ = 1, R(2, 6) do
    w(pick{"a = " .. pick{"7", "1.5", "'8'", "nil", "t"}, "b = " .. pick{"3", "false", "'z'", "0/0", "2.0"}, "c = " .. pick{"'y'", "12", "''", "u", "nil"},
      "d = " .. pick{"u", "p", "e", "5", "setmetatable({1}, {__index = t})"}, "f = " .. pick{"t", "p", "'s'", "nil", "u"}, "g = " .. pick{"'y'", "'nokey'", "2.5", "1", "2"},
      "mt.__metatable = " .. pick{"nil", "false", "9", "'m'"}, "t.x = " .. pick{"nil", "'v'", "u"}, "e.z = 1", "e = {}", "t[#t + 1] = " .. R(9), "t[#t] = nil",
      "getmetatable('').__metatable = " .. pick{"nil", "'str'"}, "collectgarbage()", "collectgarbage('step', 0)", "table.insert(u, 'n')",
      "do local old = " .. pick{"rawget", "tonumber", "type", "getmetatable", "next"} .. " end",
      "do local o = tonumber tonumber = function (v) return o(v) and 1 end run" .. k .. "(20) tonumber = o end",
      "do local o = rawget rawget = function (t, k) return k end run" .. k .. "(20) rawget = o end",
      "do local n = 0 debug.sethook(function () n = n + 1 end, 'c') run" .. k .. "(9) debug.sethook() print(n) end"})
    if R(3) > 1 then w(("run%d(%d)"):format(k, pick{10, 60, 150})) end
  end
  w(("run%d(100)"):format(k))
end
finish()
