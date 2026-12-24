-- The table library, on plain tables and through metamethods.
local L = dofile "../_lib.lua"
local case, p, try = L.case, L.p, L.try
local function proxy(t, log)   -- a table seen through metamethods only
  return setmetatable({}, {__index = function(_, k) log[#log + 1] = "r" .. tostring(k); return t[k] end, __newindex = function(_, k, v) log[#log + 1] = "w" .. tostring(k); t[k] = v end, __len = function() return #t end})
end
local function cat(t) local r = {} for i = 1, #t do r[i] = tostring(t[i]) end return table.concat(r, ",") end
case("insert", function(i) local t = {} for k = 1, 5 do table.insert(t, k) end table.insert(t, 1, "a"); table.insert(t, 4, "b"); table.insert(t, #t + 1, "z"); return cat(t), select("#", table.insert(t, 1)) end)
case("remove", function(i) local t = {1, 2, 3, 4, 5}; local a, b, c = table.remove(t), table.remove(t, 1), table.remove(t, 2); return a, b, c, cat(t), table.remove({}), table.remove({}, 0), table.remove(t, #t + 1), select("#", table.remove({})) end)
for _, f in ipairs{function() table.insert({}, 2, 1) end, function() table.insert({}) end, function() table.insert({}, 1, 2, 3) end, function() table.insert({}, "x", 1) end, function() table.insert(1, 2) end, function() table.remove({1, 2}, 5) end, function() table.insert({1}, 0, 1) end, function() table.remove({}, 1.5) end} do try(f) end
case("proxy", function(i) local log, t = {}, {1, 2, 3}; local q = proxy(t, log); table.insert(q, 1, 0); table.remove(q, 2); table.insert(q, 9); local s = table.concat(q, "-"); table.move(q, 1, 2, 3); local u = select("#", table.unpack(q)); return s, u, cat(t), table.concat(log, " ") end)
case("concat", function(i) return table.concat({}), table.concat({1, 2.5, "x"}), table.concat({1, 2, 3}, ", "), table.concat({1, 2, 3}, "-", 2), table.concat({1, 2, 3}, "-", 2, 2), table.concat({1, 2, 3}, "-", 3, 2), table.concat({[0] = "z", "a"}, "+", 0, 1) end)
try(table.concat, {1, {}, 3}); try(table.concat, {1, nil, 3}, "", 1, 3); try(table.concat, 1); try(table.concat, {}, {}); try(table.concat, {}, "", 1, 1); try(table.concat, {true}); try(table.concat, {"x"}, "", math.maxinteger - 1, math.maxinteger)
case("unpack", function(i) return select("#", table.unpack({}, 1, 3)), table.unpack({1, 2, 3}, 2), table.unpack({1, 2, 3}, -1, 1), (table.unpack({7})), table.unpack({1, 2}, 2, 1) end)
try(table.unpack, {}, 1, 1 << 40); try(table.unpack, {}, math.mininteger, math.maxinteger); p(table.unpack({[math.maxinteger] = "m"}, math.maxinteger, math.maxinteger)); try(table.unpack); try(table.unpack, {}, "a")
case("pack", function(i) local t = table.pack(); local u = table.pack(nil, nil); return t.n, u.n, #t, table.pack(1, 2, 3)[3] end)
case("move", function(i) local t = {1, 2, 3, 4, 5}; table.move(t, 2, 5, 1); local a = cat(t); table.move(t, 1, 4, 2); local b = cat(t); local u = table.move({1, 2, 3}, 1, 3, 3, {9}); return a, b, u[1], u[2], u[3], u[5], #table.move({}, 1, 0, 5), table.move({1}, 1, 0, 1)[1] end)
try(table.move, {}, 1, math.maxinteger, 2); try(table.move, {}, -1, math.maxinteger, 2); try(table.move, {}, 1, 2); try(table.move, 1, 1, 2, 3); try(table.move, {}, 1, 2, 3, 4); p(#table.move({}, math.mininteger, math.mininteger, 1))
-- sort: orders, comparators, stability is not promised, bad comparators
local r = L.random(7)
local function issorted(t, f) for k = 2, #t do if f(t[k], t[k - 1]) then return false end end return true end
local function lt(a, b) return a < b end
for _, n in ipairs{0, 1, 2, 3, 4, 5, 10, 60, 100, 101, 500, 2000} do
  local a, b, c, d = {}, {}, {}, {}
  for k = 1, n do a[k] = r(n); b[k] = r(1000) / 8; c[k] = "s" .. r(n); d[k] = {k = r(10), i = k} end
  table.sort(a); table.sort(b, function(x, y) return x > y end); table.sort(c)
  table.sort(d, function(x, y) if x.k ~= y.k then return x.k < y.k end return x.i < y.i end)
  p(n, issorted(a, lt), issorted(b, function(x, y) return x > y end), issorted(c, lt), a[n // 2], b[n], c[1], d[1] and d[1].i, d[n] and d[n].i)
end
for _, kind in ipairs{"up", "down", "same", "saw", "organ"} do
  local t = {}
  for k = 1, 300 do t[k] = kind == "up" and k or kind == "down" and -k or kind == "same" and 5 or kind == "saw" and k % 7 or (k < 150 and k or 300 - k) end
  table.sort(t, function(a, b) return a < b end); p(kind, issorted(t, lt))   -- (the number of calls is random over 100 elements)
end
case("mixed", function(i) local t = {3, 1.5, -2, 2 ^ 53, 0, -0.5, 1e300, math.mininteger}; table.sort(t); return table.unpack(t) end)
try(table.sort, {1, "x", 2}); try(table.sort, {{}, {}}); try(table.sort, {3, 2, 1}, 1); try(table.sort, 5); try(table.sort, {3, 1, 2, 5, 4}, function() error("cmp", 0) end)
do local ok, e = pcall(table.sort, {1, 2, 3, 4, 5, 6, 7, 8, 9, 10}, function() return true end); p(ok, e) end
case("sortproxy", function(i) local t = {5, 3, 4, 1, 2}; table.sort(proxy(t, {})); return cat(t) end)
case("sortmt", function(i) local mt = {__lt = function(a, b) return a[1] < b[1] end}; local t = {} for k = 1, 9 do t[k] = setmetatable({k * 4 % 9}, mt) end table.sort(t); local s = "" for _, v in ipairs(t) do s = s .. v[1] end return s end)
case("next", function(i) local t = {a = 1}; local k, v = next(t); t.a = nil; return k, v, next(t), next(t, "a") end)
case("pairs", function(i) local n, s = 0, 0 for k, v in pairs{1, 2, 3, x = 4, y = 5, [2.5] = 6} do n = n + 1; s = s + v end for i, v in ipairs{1, 2, nil, 4} do s = s * 10 + v end return n, s end)
