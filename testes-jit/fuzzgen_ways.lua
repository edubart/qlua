-- fuzzgen_ways.lua SEED: loops that call one of several functions, whose checked operations
-- (divisions, bytes, items, fields) the loop repeats itself, with rare operands for which
-- the checks fail: a check of one way must not do for what is moved before the loop
local seed, R, pick, w, finish, chance = dofile((arg[0]:match(".*/") or "") .. "_gen.lua")
local function wf(...) w(string.format(...)) end
-- i, d, u: integers; s: a string; t: a list; o: an object
local ops = {
  "(i // d)", "(i % d)", "u // d", "u % d", "(i // o.d)", "(i % o.d)", "math.floor(i / d)",
  "(i | d)", "(d << 1)", "math.max(i, d)", "(d == 0 and 3 or i // d)", "(s:byte(d) or 0)",
  "(s:byte(o.d) or 0)", "#s:sub(d, i)", "#s", "(t[d] or 0)", "t[d]", "(t[d + 1] or 2)",
  "(t[o.d] or 0)", "(d > 0 and t[d] or 1)", "#t", "o.x", "o.p.x", "o.p.p.x", "(o and o.x or 1)",
  "(o.p and o.p.x or 0)", "(o.q and o.q.x or 0)", "(type(o.v) == 'number' and o.v or 0)",
  "(o.v or 0)", "o.v", "o:get()", "o:get(d)", "(math.type(d) == 'integer' and 1 or 0)",
}
local function expr(n)
  local e = pick(ops)
  for _ = 2, n do e = e .. " + " .. pick(ops) end
  return e
end
local function stat(v, ind)
  local k = R(8)
  if k <= 4 then wf("%s%s = %s + %s", ind, v, v, expr(R(2)))
  elseif k == 5 then
    wf("%sif d %s %d then %s = %s + %s end", ind, pick{"<", "~=", ">", "=="}, R(0, 3), v, v, expr(1))
  elseif k == 6 then wf("%sif o then %s = %s + %s end", ind, v, v, expr(1))
  elseif k == 7 then wf("%so.x = %s", ind, pick{"i", "d", "o.x + 1", "i // d"})
  else wf("%st[%s] = %s", ind, pick{"1", "d", "2"}, pick{"i", "d", "i % 5"}) end
end
wf("local u = %d", R(5, 90))
w "local C = {}; C.__index = C"
wf("function C:get(k) return %s end",
   pick{"self.x", "self.x // (k or 1)", "self.d", "self.p.x", "self.x % (k or 3)"})
local nf = R(2, 3)
for f = 1, nf do
  wf("local function f%d(o, i, d, s, t)", f)
  if f == nf and chance(2) then  -- one that always fails, or nearly
    if chance(2) then w "  if d == 1 then return 1 end" end
    w("  " .. pick{"error('no', 0)", "return error({}, 0)", "do return (nil)() end", "return nil + d"})
  else
    w "  local a = 0"
    for _ = 1, R(2) do stat("a", "  ") end
    if chance(3) then
      wf("  if %s then return a end", pick{"d == 0", "i > 50", "not o", "o.v"})
      stat("a", "  ")
    end
    w "  return a"
  end
  w "end"
end
wf([[local function mk(k, f)
  local p = setmetatable({x = k, d = k %% 3 + 1}, C)
  p.p = p
  return setmetatable({x = k + 1, d = k %% 4 + 1, p = p, v = %s, f = f}, C)
end]], pick{"k", "k % 2 == 0 and k or nil", "k % 3 == 0 and k + 0.5 or k", "k > 3 and 's' or 1"})
w "local function run(os, n, d, s, t, o)"
wf("  local a, b = 0, %s", pick{"0", "1", "0.5"})
local nest = chance(3)
if nest then w "  for j = 1, 2 do" end
w "  for i = 1, n do"
w "    local q = os[i]"
if chance(3) then stat("b", "    ") end
w("    a = a + " .. pick{"q.f(o, i, d, s, t)", "q.f(q, i, d, s, t)", "(q.f(o, i, d, s, t) or 0)"})
for _ = 1, R(3) do stat("b", "    ") end
w "  end"
if nest then w "  end" end
w "  return a, b"
w "end"
wf([[local ls = {{}, {}, {}}
for i = 1, 30 do
  ls[1][i] = mk(i, f1); ls[2][i] = mk(i, f2); ls[3][i] = mk(i, i %% %d == 0 and f%d or f1)
end
local function T() return {1, 2, 3, 4, 5, 6} end
local function show(ok, a, b) print(ok, type(a) == "table" and "table" or a, b) end
local ds = {1, 2, 3, 1, 2, 3, 4}
for r = 1, %d do
  local l = ls[r %% %d + 1]
  local ok, a, b = pcall(run, l, 30, ds[r %% 7 + 1], "hello", T(), l[1])
  if r %% 16 == 0 then show(ok, a, b) end
end]], R(2, 9), nf, R(60, 200), R(2, 3))
w [[
local odd = {0, -1, 7, 100, 2.0, 1.5, math.mininteger, 1 << 40, -(1 << 40), 0.0, "1"}
for _ = 1, 2 do
  for _, l in ipairs(ls) do
    for _, d in ipairs(odd) do
      show(pcall(run, l, 30, d, "hello", T(), l[1]))
      show(pcall(run, l, 0, d, "hello", T(), l[2]))
    end
    show(pcall(run, l, 30, 1, "", {}, l[1]))
    show(pcall(run, l, 30, 2, "x", T(), nil))
    show(pcall(run, l, 30, 2, "xyz", T(), {}))
    show(pcall(run, l, 30, 2, 5, T(), l[3]))
    show(pcall(run, l, 30, 2, "xyz", nil, l[3]))
    show(pcall(run, l, 30, 2, "xyz", {1.5, 2.5, "x"}, mk(3)))
  end
end]]
finish()
