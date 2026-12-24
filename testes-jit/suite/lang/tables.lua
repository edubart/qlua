-- Tables: constructors, keys of every type, borders, growth and shrinking,
-- traversal with changes, sharing.
local L = dofile "../_lib.lua"
local case, p, try = L.case, L.p, L.try
local function f3() return 1, 2, 3 end
local function sorted(t)
  local ks = {}
  for k in pairs(t) do ks[#ks + 1] = k end
  table.sort(ks, function(a, b) local x, y = type(a), type(b); if x ~= y then return x < y end if x == "boolean" then return a and not b end return a < b end)
  for i, k in ipairs(ks) do ks[i] = L.show(k) .. "=" .. L.show(t[k]) end
  return table.concat(ks, ",")
end
case("constructors", function(i)
  local a = {f3(), f3()}; local b = {f3(), (f3())}; local c = {[1] = "x", "y", [2] = "z", "w"}; local d = {n = 1, 2, n = 3, [i] = "i", 4}
  local e = {f3(), nil}; local f = {nil, nil, 3}; local g = {{}, {{}}, [f3()] = f3()}
  return #a, #b, sorted(c), sorted(d), #e, f[3], #g, sorted({x = nil, y = false, [2.0] = "two", [-1] = 1, [1e300] = 2})
end)
case("order", function() local log = {} local function l(x) log[#log + 1] = x return x end
  local t = {[l "k1"] = l "v1", l "a", x = l "x", [l "k2"] = l "v2", l "b"}; t[l "i"], t[l "j"] = l "vi", l "vj"; return table.concat(log, " ") end)
case("multi", function() local a = {1, 2, 3}; local i = 1; i, a[i] = i + 1, 20; local x, y, z = (function() return 1, 2 end)(); a[1], a[2] = a[2], a[1]; return i, a[1], a[2], x, y, z end)
for _, n in ipairs{0, 1, 49, 50, 51, 99, 100, 101, 300, 1000} do   -- SETLIST in batches, many constants
  local s = {}
  for i = 1, n do s[i] = i % 3 == 0 and "'s" .. i .. "'" or i % 3 == 1 and tostring(i) or i .. ".5" end
  local f = load("return {" .. table.concat(s, ", ") .. "}")
  local t = f(); local h = 0
  for i = 1, #t do h = (h * 7 + #tostring(t[i]) * i) % 1000003 end
  p(n, #t, h, t[n], t[n // 2])
  local g = load("local function v(...) return ... end return {" .. table.concat(s, ", ") .. (n > 0 and ", " or "") .. "v(1, 2, 3)}")
  p(#g())
end
-- keys: floats that are integers, -0.0, NaN, nil, big integers, strings that look like numbers
case("keys", function(i)
  local t = {}
  t[1] = "a"; t[1.0] = "b"; t[2 ^ 53] = "c"; t["1"] = "d"; t[-0.0] = "e"; t[0] = "f"; t[1.5] = "g"; t[math.maxinteger] = "h"; t[math.mininteger] = "i"; t[2 ^ 63] = "j"; t[true] = "k"; t[print] = "l"
  return t[1], t[2 ^ 53 | 0], t["1"], t[0.0], t[1.5], t[math.maxinteger + 0.0], t[math.maxinteger], t[-2 ^ 63], t[2.0 ^ 63], t[not false], t[print], t[0 / 0], t[nil]
end)
case("badkeys", function(i) local t = {}; return pcall(function() t[nil] = 1 end), select(2, pcall(function() t[0 / 0] = 1 end)), select(2, pcall(rawset, t, nil, 1)), pcall(next, t, "nokey") end)
-- arrays that grow at the end, from the front, with holes, that shrink, that move between the parts
case("grow", function(i)
  local t, s = {}, 0
  for k = 1, 200 do t[k] = k end
  for k = 200, 101, -1 do t[k] = nil end
  s = #t
  for k = 0, -20, -1 do t[k] = k end
  for k = 101, 130 do t[#t + 1] = k end
  for k, v in pairs(t) do s = s + v end
  return s, #t, t[-20], t[130], t[131]
end)
case("backwards", function() local t = {} for k = 64, 1, -1 do t[k] = k end return #t, t[1], t[64] end)
case("queue", function(i)
  local q, h, n, s = {}, 1, 0, 0
  for k = 1, 300 do n = n + 1; q[n] = k; if k % 3 ~= 0 then s = s + q[h]; q[h] = nil; h = h + 1 end end
  local c = 0
  for _ in pairs(q) do c = c + 1 end
  return s, c, h, n
end)
case("mixed", function(i)
  local t = {}
  for k = 1, 60 do t[k % 2 == 0 and k or "k" .. k] = k; if k % 5 == 0 then t[k - 1] = nil end end
  local s, c = 0, 0
  for k, v in pairs(t) do s = s + v; c = c + 1 end
  return s, c, rawlen(t) % 2
end)
-- a traversal may clear and change fields
case("clear", function() local t = {} for k = 1, 50 do t[k] = k; t["x" .. k] = k end for k, v in pairs(t) do if v % 2 == 0 then t[k] = nil else t[k] = v + 1 end end local s = 0 for _, v in next, t do s = s + v end return s, t[2], t[1] end)
case("next", function(i) local t = {10, 20, 30}; return next(t), next(t, 1), next(t, 3), next({}), next({}, nil), rawequal(next, next) end)
-- a border of a table with holes is one of its borders
case("border", function(i) local ok = 0 for m = 0, 63 do local t = {} for b = 0, 5 do if m >> b & 1 == 1 then t[b + 1] = true end end local n = #t; if (n == 0 or t[n] ~= nil) and t[n + 1] == nil then ok = ok + 1 end end return ok end)
-- table.create
case("create", function(i)
  local t = table.create(100, 5); for k = 1, 100 do t[k] = k end t.x = 1
  return #t, t.x, #table.create(0), pcall(table.create, -1), select(2, pcall(table.create, 1 << 40)), select(2, pcall(table.create, "x"))
end)
-- arrays of arrays, strings as keys made at run time, long strings as keys
case("matrix", function(i) local m, s = {}, 0 for a = 1, 8 do m[a] = {} for b = 1, 8 do m[a][b] = a * b end end for a = 1, 8 do for b = a, 8 do m[a][b], m[b][a] = m[b][a] + 1, m[a][b] end end for a = 1, 8 do s = s * 3 % 1009 + m[a][9 - a] end return s end)
case("strkeys", function(i) local t = {} for k = 1, 60 do t["key" .. k % 7] = (t["key" .. k % 7] or 0) + k; t[("long"):rep(20) .. k % 5] = k end return t.key0, t.key6, t[("long"):rep(20) .. 3], t[("long"):rep(20)] end)
case("self", function() local t = {}; t.t = t; t[t] = t; return t.t.t[t] == t, t[t.t] == t end)
case("fields", function(i)   -- one field access that sees other layouts, types and metatables
  local ts = {{x = 1}, {y = 2, x = 2.5}, {z = 1, y = 2, x = "3"}, setmetatable({}, {__index = {x = 10}}), {x = 5, w = 0, v = 0, u = 0}, setmetatable({}, {__index = function() return 100 end})}
  local s = 0
  for k = 1, 60 do local t = ts[(k * i) % #ts + 1]; s = s + t.x; if k % 11 == 0 then rawset(t, "x", k) end end
  return s
end)
case("nilfield", function() local t = {a = {}}; t.a.b.c = 1 end); case("nilfield2", function() local t = {a = {}}; return t.a.b.c end); case("nilindex", function() local t = nil; return t[1] end)
case("numindex", function() local n = 1; n.x = 1 end); case("upindex", (function() local u; return function() u.x = 1 end end)()); case("boolindex", function() return (true).x end)
try(rawget, 1, 1); try(rawset, {}, 1); try(rawlen, 1); try(next); try(setmetatable, 1, {}); try(setmetatable, {}, 1); try(rawequal, 1); try(ipairs); try(pairs)
