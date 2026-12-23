-- Library functions that compiled code replaces, in hot loops where the
-- function, the arguments or the metatable of strings change late.
local late = dofile "../_late.lua"
local function R(...) local t = {} for _, e in ipairs{...} do t[#t + 1] = "r[#r + 1] = " .. e end return t end

-- numbers
local names = {"abs", "asin", "atan", "ceil", "cos", "exp", "floor", "log", "sin", "sqrt", "tointeger", "type", "ult", "fmod", "max", "min", "rad", "modf"}
local setup = "local math = {} for k, v in pairs(_G.math) do math[k] = v end local x, y, z = 0.25, 0.75, 2 local type, tostring = type, tostring "
for _, n in ipairs(names) do
  local two = n == "ult" or n == "fmod" or n == "max" or n == "min" or n == "atan" or n == "log"
  local args = n == "ult" and {"i, z", "z, i"} or two and {"x, y", "x, i", "z, i, x", "x"} or {"x", "x * i / 64", "i"}
  if n == "fmod" then args[4] = nil end
  local bodies = {} for i, a in ipairs(args) do bodies[i] = "r[#r + 1] = math." .. n .. "(" .. a .. ")" end
  if n ~= "type" and n ~= "ult" then bodies[#bodies + 1] = "x = x + (math." .. n .. "(" .. (two and "x, y" or "x") .. ") or 0) * 0.125 @ r[#r + 1] = x" end
  late(bodies, {
    replaced = "math." .. n .. " = function(...) return select('#', ...) + 0.5 end", other = "math." .. n .. " = _G.math.abs", gone = "math." .. n .. " = nil",
    string = "x, z = '0.5', '3'", word = "x = 'word'", none = "x, y = nil, nil", table = "x = {}", integer = "x, y = 3, 5", float = "z = 2.5", nan = "x = 0/0", nan2 = "y = 0/0", inf = "x = math.huge or 1e999", big = "x = 2^70",
    minint = "x = _G.math.mininteger", zero = "x, y = -0.0, 0.0", hook = "debug.sethook(function(e) r[#r + 1] = e end, 'cr')", unhook = "debug.sethook(function(e, l) r[#r + 1] = e; debug.sethook() end, 'crl')",
  }, setup)
end

-- strings
setup = "local s, a, b, n = 'hello world', 2, 5, 0 local string = {} for k, v in pairs(_G.string) do string[k] = v end local meta = {__index = string} debug.setmetatable('', meta) local long = ('x'):rep(100) "
local events = {
  replaced = "string.byte = function(...) return select('#', ...) end; string.sub = string.byte; string.char = string.byte; string.len = string.byte; string.upper = string.byte; string.rep = string.byte; string.format = string.byte",
  gone = "string.byte, string.sub, string.char, string.len, string.upper, string.rep, string.format = nil", swapped = "string.byte, string.sub, string.len = string.sub, string.byte, string.upper", notafunction = "string.byte = 5; string.sub = 'x'; string.len = {}; string.upper = 1.5",
  metatable = "debug.setmetatable('', {__index = function(s, k) return function(...) return k .. select('#', ...) end end})", nometa = "debug.setmetatable('', nil)", noindex = "meta.__index = nil", numindex = "meta.__index = 5", tableindex = "meta.__index = setmetatable({}, {__index = _G.string})", newindex = "string = _G.string; meta.__index = _G.string",
  number = "s = 12345", float = "s = 2.5", none = "s = nil", table = "s = {byte = function() return 'tb' end, sub = function(self, i) return i end}", empty = "s = ''", long = "s = long", negative = "a, b = -3, -2", outside = "a, b = 0, 50", crossed = "a, b = 9, 3", floats = "a, b = 2.0, 4.0", fraction = "a = 2.5", strings = "a, b = '2', '4'",
  nils = "a, b = nil, nil", huge = "a, b = math.mininteger, math.maxinteger", word = "a = 'x'", many = "a, b = 1, -1", bytes = "a, b = 255, 256", hook = "debug.sethook(function(e) r[#r + 1] = e end, 'cr')", grown = "string.x1 = 1; string.x2 = 2; for q = 1, 60 do string['y' .. q] = q end",
}
late(R("s:byte(a)", "s:byte()", "s:byte(a, b)", "string.byte(s, i % 7 + 1)", "s:sub(a)", "s:sub(a, b)", "s:sub(i % 4 + 1, -i % 5 - 6)", "s:sub(b, b)", "string.char(a + 70, b + 70)", "string.char(a)", "string.char()", "s:len()", "#s", "s:upper()", "s:rep(a)", "s:rep(a, s)", "string.format('%d %s', a, s)", "string.format('%5.1f|%x', a, b)", "s .. a", "a .. s .. b", "select('#', s:byte(1, -1))", "s < 'i' or s == 'x'"), events, setup)
late({"n = n + s:byte(i % 5 + 1) * 0.5 @ r[#r + 1] = n", "n = n + (s:sub(a, a) == 'e' and 1 or 0.5) @ r[#r + 1] = n", "for k = 1, #s do n = n * 3 % 1009 + s:byte(k) end r[#r + 1] = n"}, events, setup)

-- basic functions and tables
setup = [[local select, type, tostring, tonumber, ipairs, pairs, next, rawget, rawset, rawequal, rawlen, setmetatable, getmetatable = select, type, tostring, tonumber, ipairs, pairs, next, rawget, rawset, rawequal, rawlen, setmetatable, getmetatable
  local table = {} for k, v in pairs(_G.table) do table[k] = v end local t, x, k, s = {5, 6, 7, 8, a = 1}, 1.5, 2, 0 local mt = {__index = function(_, q) return type(q) == "number" and q < 9 and q or nil end} local function va(...) return select(k, ...) end local count = _G.select local function ct(...) return count("#", ...) end
  local function same(q) return q end local log = function(q) return q end ]]
events = {
  replaced = "select = ct; type = ct; tostring = ct; ipairs = function() return function(_, q) if (q or 0) < 2 then return (q or 0) + 1, 'it' end end end; pairs = ipairs; next = function(q, w) if not w then return 1, 2 end end; rawget = ct; setmetatable = same; table.insert = ct; table.remove = ct; table.concat = ct; table.unpack = ct; rawequal = ct; rawlen = ct; tonumber = ct; getmetatable = ct",
  swapped = "type, tostring, ipairs, pairs = tostring, type, pairs, ipairs; table.insert, table.remove = table.remove, table.insert; rawget, rawequal = rawequal, rawget", gone = "select, type, tostring, ipairs, next, rawget, setmetatable = nil; table.insert, table.concat, table.unpack = nil",
  shorter = "t = {}", holes = "t[2] = nil", strings = "t[2] = 'str'; x = 'str'", nested = "t[3] = {}; x = {}", floats = "t[1] = 0.5; x = 2.0; k = 1.0", index = "setmetatable(t, mt)", len = "setmetatable(t, {__len = function() return 2 end})", both = "setmetatable(t, {__index = mt.__index, __newindex = function(q, w, v) rawset(q, 'log', w) end})", locked = "setmetatable(t, {__metatable = 5})",
  tostr = "x = setmetatable({}, {__tostring = function() return 'T' end, __name = 'N'}); t[1] = x", pairs = "setmetatable(t, {__pairs = function() return next, {1}, nil end})", none = "x = nil; t[1] = nil", number = "t = 5", string = "t = 'str'", kneg = "k = -1", kzero = "k = 0", kbig = "k = 50", kstr = "k = '2'", kbad = "k = 'x'", knil = "k = nil", kfrac = "k = 1.5",
  longer = "for q = #t + 1, 200 do t[q] = q end", hash = "for q = 1, 50 do t['h' .. q] = q end", hook = "debug.sethook(function(e) r[#r + 1] = e end, 'cr')", grow = "local w = {} for q = 1, 4 do w[q] = t[q] end w.x = 1; t = w",
}
late({"r[#r + 1] = va(1, x, 'c', i)", "r[#r + 1] = select('#', va(1, x, 'c'))", "r[#r + 1] = ct(x, nil)", "r[#r + 1] = type(x)", "r[#r + 1] = type(t[k])", "if type(x) == 'number' then s = s + x end r[#r + 1] = s", "r[#r + 1] = tostring(x)", "r[#r + 1] = tostring(i) .. tostring(x)", "r[#r + 1] = tonumber(x)", "s = 0 for q, v in ipairs(t) do s = s + v end r[#r + 1] = s", "for q, v in ipairs(t) do r[#r + 1] = v @ end", "s = 0 for q, v in pairs(t) do s = s + (tonumber(v) or 1) end r[#r + 1] = s", "s = 0 for q, v in next, t do s = s + 1 end r[#r + 1] = s", "r[#r + 1] = next(t) ~= nil",
  "r[#r + 1] = rawget(t, k)", "r[#r + 1] = rawequal(t[1], x)", "r[#r + 1] = rawlen(t)", "local o = setmetatable({}, mt); r[#r + 1] = o[k]", "r[#r + 1] = getmetatable(t) == mt", "table.insert(t, i); r[#r + 1] = #t", "table.insert(t, k, i); r[#r + 1] = t[k]", "table.insert(t, x) @ r[#r + 1] = table.remove(t)", "r[#r + 1] = table.remove(t); if #t < 2 then t = {1, 2, 3, 4} end", "r[#r + 1] = table.remove(t, 1); t[#t + 1] = i", "r[#r + 1] = table.remove(t, k); t[#t + 1] = i", "r[#r + 1] = table.concat(t)", "r[#r + 1] = table.concat(t, ',', 1, k)", "r[#r + 1] = table.concat({i, x, 'z'}, k)", "r[#r + 1] = table.unpack(t)", "r[#r + 1] = ct(table.unpack(t))", "local a, b, c = table.unpack(t, k); r[#r + 1] = c", "r[#r + 1] = select(-1, table.unpack(t, 1, k))"}, events, setup)

-- too few and too many arguments, and results that are cut or padded
late(R("select('#', pcall(type))", "select(2, pcall(type))", "type(x, x)", "tostring(x, 1, 2)", "select(2, pcall(tostring))", "select(2, pcall(ipairs))", "select(2, pcall(setmetatable, t))", "select(2, pcall(select))", "select(2, pcall(table.insert, t))", "select(2, pcall(table.insert, t, 1, 2, 3))", "select(2, pcall(string.byte))", "select(2, pcall(string.sub, 'x'))", "select(2, pcall(math.max))", "math.max(x, i, 3, 4, 5, 1.5)", "math.min(i)", "select(2, pcall(math.floor))", "math.floor(2.5, x)", "select(2, pcall(rawget, t))",
  "({table.remove(t), t[1], table.insert(t, i)})[1]", "ct(('abc'):byte(1, 3))", "ct(('abc'):byte(3, 1))", "ct(table.insert(t, 1))", "ct(math.modf(2.5))", "ct((math.modf(2.5)))", "ct(next(t))", "('%d'):format(i, x)", "select(2, pcall(string.format, '%d'))", "select(2, pcall(string.format))", "string.format('%s%s', x, t[1])", "#string.format('%s', ('x'):rep(300))", "string.format('%5s|%-3d|%.2f', x, i, i / 3)", "table.concat({})", "table.concat({1}, ('sep'):rep(20))", "table.concat({('l'):rep(100), i, 'z'}, ', ')"), {none = "", hook = events.hook, tostr = events.tostr, strings = events.strings, none2 = events.none, number = events.number, both = events.both}, setup)
for _, f in ipairs{function() type() end, function() local s = ("x"):sub() end, function() select() end, function() math.max() end, function() math.abs() end, function() ("x"):byte({}) end, function() ipairs() end, function() setmetatable({}) end, function() tostring() end, function() table.insert({}) end, function() string.char("x") end, function() table.concat({{}}) end, function() ("%d"):format("x") end, function() table.unpack() end, function() rawget({}) end} do
  for _ = 1, 3 do pcall(f) end
  print((select(2, pcall(f))))
end
