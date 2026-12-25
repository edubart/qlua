-- tier 2: a constant string that is an argument of an inlined call is known in
-- the function: 't[k]' is a field, and 'k == "x"' is decided
local E = {}; E.__index = E
function E:get (k, d) local v = self.t[k]; if v == nil then return d end; return v end
function E:emit (k, ...)
  local l = self.h[k]
  if l then for i = 1, #l do l[i](...) end end
end
local sum = 0
local function new ()
  return setmetatable({t = {a = 1, b = 2.5, c = "x", d = {3}, e = false},
                       h = {add = {function (x) sum = sum + x end,
                                   function (x, y) sum = sum + (y or 1) end},
                            sub = {function (x) sum = sum - x end}}}, E)
end
local function run (e, n)
  local s, m = 0, 0
  for i = 1, n do
    s = s + e:get("a", i % 10) + e:get("b") + #e:get("c") + e:get("d")[1]
    if e:get("e") then m = m + 1 end
    if e:get("none") == nil then m = m + 2 end
    if e:get("none", "c") == "c" then m = m + 4 end
    e:emit("add", i % 10, 2); e:emit("sub", i % 3); e:emit("nothing", i)
  end
  return s, m, sum
end
local e = new()
for i = 1, 20 do run(e, 40) end
print(run(e, 100))
-- the values change their type, the table its layout, or it gets a metatable
e.t.a = 0.5; print(run(e, 100))
e.t.b = 7; print(run(e, 100))
for i = 1, 20 do e.t["k" .. i] = i end; print(run(e, 100))
e.t.a = nil; print(run(e, 100))
setmetatable(e.t, {__index = function (t, k) return k == "a" and 11 or nil end})
print(run(e, 100))
e.t = {d = {4}, c = "yy", b = 1, a = 2}; print(run(e, 100))
for i = 1, 12 do e = new(); if i % 3 == 0 then e.t.z = i end; e.t.a = i; print(run(e, 50)) end

-- the parameter gets another value, on some ways only
local function other (t, k, i)
  if i % 7 == 0 then k = "b" end
  local v = t[k]
  if k == "b" then v = v + 100 elseif k == "a" then v = v + 1000 end
  k = k .. "x"
  if k == "a" then v = -1 end
  return v + (t[k] or 0)
end
local function calc (op, a, b)
  if op == "+" then return a + b
  elseif op == "-" then return a - b
  elseif op ~= "*" then return 0
  else return a * b end
end
local function ops (n)
  local t, s = {a = 1, b = 2, ax = 3, bx = 4}, 0
  for i = 1, n do
    s = s + other(t, "a", i) + other(t, "b", i)
    s = s + calc("+", s, i) % 100 + calc("-", s, i) % 100 + calc("*", i, 3)
          + calc("/", i, 3)
    if calc == nil or i == 90 then t.a = t.a + 1; t.q = 1 end
  end
  return s
end
for i = 1, 10 do ops(50) end
print(ops(100), ops(200))

-- known functions as keys, and compared with strings
local seen = {}
local fs = {function () return 1 end, function () return 2 end}
seen[fs[1]] = 10; seen[fs[2]] = 20
local function count (t, f)
  if f == "x" then return 0 end
  return (t[f] or 0) + f()
end
local function funcs (n)
  local s, f1 = 0, fs[1]
  for i = 1, n do
    s = s + count(seen, f1)
    local g = fs[2]; s = s + g() + (seen[g] or 0)
  end
  return s
end
for i = 1, 10 do funcs(50) end
print(funcs(100))
seen[fs[2]] = nil; print(funcs(100))

-- the field is looked up in every turn, and its check moved before the loop
local function sum (v) if type(v) == "number" then return v end return v[1] end
local function first (o, k) return sum(o.t[k .. ""]) end
local function field (o, k) return sum(o[k]) end
local function loop (o, n)
  local s = 0
  for i = 1, n do s = (s + first(o, "c")) % 1000003; s = (s + field(o, "b")) % 1000003 end
  return s
end
local o = {t = {c = 1}, a = {90}, b = {7}, c = {80}}
for i = 1, 20 do loop(o, 90) end
print(loop(o, 90))
for _, k in ipairs{"b", "a", "c"} do o[k] = {5, 6}; print(loop(o, 90)) end
o = {b = {70}, a = {8}, t = {c = 2}, c = {9}}; print(loop(o, 90))
o = {c = {70}, b = {8}, t = {c = 2}, a = {9}}; print(loop(o, 90))
-- the key of a parameter's field, constant only after inlining; an inner loop behind it
do local function get (t, k) return t[k] end
local function num (t, k) return t[k] * 2 end
local function run (o, n)
  local r = 0
  for i = 1, n do r = r + num(o, "b") + num(o, "c") + get(o, "t").hp for j = 1, 3 do r = r + j end end
  return r
end
local t = {hp = 3}
for r = 1, 20 do run({b = 2, c = 1.5, t = t}, 60) end
print(run({b = 2, c = 1.5, t = t}, 61), run({c = 2, b = 1.5, t = t}, 61))
end
