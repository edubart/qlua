-- testes-jit/fuzzgen_virt.lua SEED > prog.lua
-- Tables that live shortly in loops: constructors (with fields by name and by
-- number, nested, with a metatable, of functions that make objects), fields read,
-- written, added and set to nil, operators and methods written in Lua that
-- return new objects, 'type' and 'setmetatable' in all places, functions in
-- fields, closures over the locals that have the tables, tables that
-- escape on some way only (upvalue, field, call, return, yield, error, exit
-- of the loop), and the debug library looking at them.
-- Run: testes-jit/fuzz.sh --gen virt --stock --seeds 1..2000
local seed = tonumber(arg[1]) or 1; math.randomseed(seed)
local R = math.random
local function pick (t) return t[R(#t)] end
local function chance (p) return R(100) <= p end
local out = {}
local function w (s) out[#out + 1] = s end
w("-- fuzzgen_virt.lua seed " .. seed)
w[[
local C, D = {}, {}; C.__index = C; D.__index = D; C.k = 5; D.k = 2.5
local keep, up, log, sw, cnt = {}, nil, {}, true, 0
local gcs = 0
local function num (v)
  if type(v) == "number" then return v end
  if type(v) == "table" then return num(rawget(v, "x")) end
  return v and 1 or 2
end
local function show (v, d)
  d = d or 0
  if type(v) == "table" then
    if d > 3 then return "..." end
    local t = {}
    for _, k in ipairs{"x", "y", "z", "a", "b", 1, 2, 3, 4} do
      local f = rawget(v, k)
      if f ~= nil then t[#t + 1] = k .. "=" .. show(f, d + 1) end
    end
    local n = 0; for _ in next, v do n = n + 1 end
    local m = getmetatable(v)
    return "{" .. table.concat(t, ",") .. "|" .. n .. (m == C and "C" or m == D and "D" or m and "?" or "") .. "}"
  end
  if math.type(v) == "float" then return v ~= v and "nan" or ("%.10g"):format(v) .. "f" end
  return type(v) == "function" and "F" or type(v) == "userdata" and "U" or tostring(v)
end
local function put (v) keep[#keep % 40 + 1] = v; return v end
local function pass (v) cnt = cnt + 1; return v end
local function inc (v) return num(v) + 1 end
local function two (v) return num(v) * 2 end
]]
local V = {"p", "q", "r"}           -- locals with tables (or numbers)
local F = {"x", "y", "z", "x", "y"}
local function numb (d)
  local r = R(9)
  if r <= 2 then return tostring(R(-3, 9)) elseif r == 3 then return pick{"0.5", "2.25", "-1.5"}
  elseif r == 4 then return "i" elseif r == 5 then return "s"
  elseif r <= 7 or d > 2 then return ("num(%s)"):format(pick(V))
  else return ("(%s %s %s)"):format(numb(d + 1), pick{"+", "-", "*"}, numb(d + 1)) end
end
local obj
local function vec (d)                -- a table with a metatable, mostly
  local r = R(12)
  local n = function () return numb(d + 1) end
  if r <= 4 then return ("new(%s, %s)"):format(n(), n())
  elseif r <= 6 then return ("setmetatable({x = %s, y = %s}, %s)"):format(n(), n(), pick{"C", "D"})
  elseif r <= 9 then return ("(%s %s %s)"):format(pick{"p", "q"}, pick{"+", "-", "*"}, d < 2 and pick{"p", "q", n(), vec(d + 1)} or n())
  elseif r == 10 then return ("(%s %s %s)"):format(n(), pick{"+", "-", "*"}, pick{"p", "q"})
  elseif r == 11 then return "-" .. pick{"p", "q"}
  else return pick{"p", "q"} end
end
local function val (d)                -- any value for a field
  local r = R(12)
  if r <= 7 then return numb(d) elseif r == 8 then return pick{"nil", "true", "'s'", "false"}
  elseif r <= 10 and d < 2 then return obj(d + 1)
  elseif r == 11 then return pick{"inc", "two", "io.stdout", "math.abs"} else return pick(V) end
end
local function ctor (d)
  local t, seen = {}, {}
  if chance(25) then for j = 1, R(4) do t[j] = val(d) end
  else for j = 1, R(4) do
    local f = pick{"x", "y", "z", "a", "b"}
    if not seen[f] or chance(5) then seen[f] = true; t[#t + 1] = f .. " = " .. val(d) end
  end end
  if chance(8) then t[#t + 1] = "x = " .. numb(d) .. ", 7" end
  return "{" .. table.concat(t, ", ") .. "}"
end
local mt = function () return pick{"C", "C", "C", "D", "sw and C or D", "nil"} end
function obj (d)
  local r = R(14)
  if r <= 4 then return ctor(d)
  elseif r <= 7 then return ("setmetatable(%s, %s)"):format(ctor(d), mt())
  elseif r <= 9 then return ("new(%s, %s)"):format(numb(d), numb(d))
  elseif r == 10 then return ("mk%d(%s, %s)"):format(R(3), val(d + 1), numb(d))
  elseif r <= 13 then return vec(d)
  else return pick(V) end
end
w("local new, mk1, mk2, mk3")
w("function new (x, y) return setmetatable({x = x, y = y}, C) end")
for j = 1, 3 do
  local names = {"p", "i"}
  w(("function mk%d (p, i) local q, r, s = p, i, 0 %s end"):format(j, pick{
    "return " .. ctor(1), "local o = " .. ctor(1) .. " return o", "local o = " .. ctor(1) .. " o.x = i return setmetatable(o, D)",
    "if num(i) > 5 then return " .. ctor(1) .. " end return " .. ctor(1),
    "local o = setmetatable(" .. ctor(1) .. ", C) if num(i) == 7 then put(o) end return o",
    "local self = setmetatable({}, C) self.x = i self.y = p return self",
    "return " .. ctor(1) .. ", " .. numb(1)}))
end
for _, m in ipairs{"C", "D"} do
  for _, e in ipairs{{"__add", "+"}, {"__sub", "-"}, {"__mul", "*"}} do
    w(("%s.%s = function (a, b) %s end"):format(m, e[1], pick{
      ("return new(num(a) %s num(b), 1)"):format(e[2]),
      ("return setmetatable({x = num(a) %s num(b), y = 2}, %s)"):format(e[2], m),
      ("if type(a) == 'number' then return new(a %s b.x, a) end if type(b) == 'number' then return new(a.x, b) end return new(num(a.x) %s num(b.x), num(b.y))"):format(e[2], e[2]),
      ("local o = {x = num(b)} o.y = num(a) return setmetatable(o, %s)"):format(m),
      chance(30) and ("return num(a) %s num(b)"):format(e[2]) or "local o = new(num(a), 3) o.z = num(b) return o",
      chance(30) and "return a" or "local x, y = num(a), num(b) return setmetatable({x = y, y = x}, D)",
      ("local t = type(b) if t == 'table' then return new(num(b), 0) end return a"),
      ("return put(new(num(a), num(b)))")}))
  end
  w(("%s.__unm = function (a) %s end"):format(m, pick{"return new(-num(a), 0)", "return a", "return -num(a)", "return {x = num(a)}"}))
  w(("function %s:len () %s end"):format(m, pick{"return num(self.x) * 2", "return num(self.y) + self.k", "return num(self)"}))
  w(("function %s:dup (v) %s end"):format(m, pick{"return new(num(self), num(v))", "return self", "self.x = num(v) return self",
    "return {x = self, y = v}", "local o = {x = v} o.y = self return o", "up = self return new(1, 2)"}))
end
local function stat (d)
  local a, b, f = pick(V), pick(V), pick(F)
  local r = R(34)
  if r <= 4 then return ("%s = %s"):format(pick{"p", "q"}, vec(0))
  elseif r <= 7 then return "r = " .. obj(0)
  elseif r <= 10 then return ("if type(%s) == 'table' then s = (s + num(%s.%s)) %% 65521 end"):format(a, a, f)
  elseif r <= 12 then return ("if type(%s) == 'table' then %s.%s = %s end"):format(a, a, f, val(1))
  elseif r == 13 then return ("if type(%s) == 'table' and getmetatable(%s) then s = (s + num(%s:len())) %% 65521 end"):format(a, a, a)
  elseif r == 14 then return ("if type(%s) == 'table' and getmetatable(%s) then r = %s:dup(%s) end"):format(a, a, a, val(1))
  elseif r == 15 then return ("local t = type(%s) if t == %s then s = s + 1 %send"):format(a, pick{"'table'", "'number'", "'nil'", "'userdata'", "'function'"}, chance(30) and "log[1] = t " or "")
  elseif r == 16 then return ("if i %% %d == %d then put(%s) end"):format(R(2, 50), R(0, 1), a)
  elseif r == 17 then return ("up = %s"):format(a)
  elseif r == 18 then return pick{"p = pass(q)", "q = pass(q)", "r = pass(p)", "r = pass(r)"}
  elseif r == 19 then return pick{"p, q = q, p", "p, q = q, " .. vec(1), "r, p = p, " .. vec(1), "q, r = " .. vec(1) .. ", " .. obj(1)}
  elseif r == 20 then return ("if type(%s) == 'table' then %s end"):format(a, pick{
      "setmetatable(" .. a .. ", " .. mt() .. ")", a .. " = setmetatable(" .. a .. ", D)",
      a .. ".x = " .. a .. ".y", a .. "[1] = " .. numb(1), "s = s + #" .. a .. " * 0", "s = s + (rawget(" .. a .. ", 'x') and 1 or 0)",
      a .. "." .. f .. " = " .. a})
  elseif r <= 23 and d < 2 then
    local t = {("if %s then"):format(pick{"i % 3 == 0", "s > 9000", "sw", "i > 40", "num(" .. a .. ") < 5", "type(" .. a .. ") == 'table'", "i % 64 == 9"})}
    for _ = 1, R(3) do t[#t + 1] = stat(d + 1) end
    if chance(50) then t[#t + 1] = "else" for _ = 1, R(2) do t[#t + 1] = stat(d + 1) end end
    return table.concat(t, " ") .. " end"
  elseif r == 24 and d < 2 then
    local t = {("for j = 1, %d do"):format(R(4))}
    for _ = 1, R(3) do t[#t + 1] = stat(d + 1) end
    return table.concat(t, " ") .. " end"
  elseif r == 25 then return ("do local o = %s s = (s + num(o)) %% 65521 %send"):format(obj(0), chance(20) and "put(o) " or "")
  elseif r == 26 then return ("s = (s + num((%s))) %% 65521"):format(obj(0))
  elseif r == 27 then return pick{"if i == 77 then sw = not sw end", "if i == 90 then collectgarbage() end",
      "if i % 40 == 1 then log[#log + 1] = show(select(2, debug.getlocal(1, 2))) end",
      "if i % 45 == 3 and co then coroutine.yield(" .. a .. ") end", "if i == 150 then error(" .. a .. ") end"}
  elseif r == 28 then return ("if %s == %s then s = s + 1 end"):format(a, b)
  elseif r == 29 and d < 2 then return ("for _ = 1, 3 do if type(r) == 'table' then r = r.%s end end"):format(pick{"x", "y"})
  elseif r <= 32 then
    local g = pick{"inc", "two"}
    return ("do local o = {a = %s, x = %s} s = (s + o.a(i)) %% 65521 %s if type(o.a) == 'function' then s = (s + o.a(%s)) %% 65521 end end"):format(
      g, numb(1), pick{"", "if i % 9 == 4 then o.a = 5 end", "o.a = two", "if i > 200 then o.a = 0.5 end", "if sw then o.a = o.x end"}, numb(1))
  elseif r == 33 then return pick{"s = (s + num(get())) % 65521", "set(" .. val(1) .. ")", "if i % 30 == 7 then return get, get end",
      "if i % 11 == 5 then set(r) end", "do local g = function () return " .. a .. " end s = (s + num(g())) % 65521 if i % 60 == 3 then up = g() end end"}
  else return ("s = (s + num(%s)) %% 65521"):format(a) end
end
for j = 1, 3 do
  w(("local function f%d (n, p, q, co)"):format(j))
  w("local r, s = " .. pick{"nil", "p", "{x = 1}", "3"} .. ", 0")
  local c = pick(V)
  w(("local get, set = function () return %s end, function (v) %s end"):format(c, chance(50) and c ~= "r" and "" or c .. " = v"))
  w("for i = 1, n do")
  for _ = 1, R(3, 8) do
    local t = stat(0)
    w("  " .. (t:sub(1, 6) == "local " and "do " .. t .. " end" or t))
  end
  w(" s = (s == s and s < 1e9 and s > -1e9) and s or 1 end")
  w(pick{"return s, p, q, r", "return s, r", "return s, q, p"})
  w("end")
end
w[[
local function run (name, f, ...)
  local t = table.pack(pcall(f, ...))
  for i = 1, t.n do if type(t[i]) == "function" then t[i] = t[i]() end t[i] = i > 1 and type(t[i]) == "string" and (t[i]:gsub("0x%x+", "ADDR")) or show(t[i]) end
  print(name, table.concat(t, " ", 1, t.n))
end
for j, f in ipairs{f1, f2, f3} do
  sw = true
  run("a" .. j, f, 30, new(1, 2), new(3, 4))
  run("b" .. j, f, 300, new(1, 2), new(2.5, 1))
  run("c" .. j, f, 300, setmetatable({y = 1, x = 2}, D), new(3, new(1, 1)))
  local c = coroutine.wrap(function (...) local r = table.pack(pcall(f, ...)); return "end", show(r[1]), show(r[3]) end)
  for _ = 1, 20 do local a, b, d = c(300, new(4, 5), new(1, nil), true); print(show(a), b, d); if a == "end" then break end end
end
for i = 1, #keep do io.write(show(keep[i]), " ") end print()
print(show(up), #log, table.concat(log, " "), cnt)
]]
print(table.concat(out, "\n"))
