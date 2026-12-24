-- table.unpack(t) and table.unpack(t, i, j) without a C call (CALL__unpack1 and CALL__unpack3,
-- ljit_s_intr.c): any number of results wanted, holes, the hash part, metatables, long tables
local unpack = table.unpack
local function show (...)
  local t = table.pack(...)
  for i = 1, t.n do t[i] = math.type(t[i]) == "float" and t[i] .. "f" or type(t[i]) == "table" and "T" or tostring(t[i]) end
  return t.n .. ":" .. table.concat(t, ",")
end
local function sum (...) local s = 0 for i = 1, select("#", ...) do s = s + (tonumber((select(i, ...))) or 0) end return s end
local function f1 (t) unpack(t) local a = unpack(t) return a end
local function f3 (t) local a, b, c = unpack(t) return a, b, c end
local function f9 (t) local a, b, c, d, e, f, g, h, i = table.unpack(t) return a, b, c, d, e, f, g, h, i end
local function fa (t) return show(unpack(t)) end
local function ft (t) return unpack(t) end
local function fc (t) return #{1, unpack(t)} .. "/" .. sum(7, unpack(t)) end
local function g1 (t, i, j) unpack(t, i, j) local a = unpack(t, i, j) return a end
local function g3 (t, i, j) local a, b, c = table.unpack(t, i, j) return a, b, c end
local function ga (t, i, j) return show(unpack(t, i, j)) end
local function gt (t, i, j) return unpack(t, i, j) end
local function deep (n) return n == 0 and 0 or 1 + deep(n - 1) end
local many = {} for i = 1, 230 do many[i] = i end
local s200 = {} for i = 1, 200 do s200[i] = i end
local hole = {1, nil, 3.5, nil, "5"}
local hash = {} for i = 6, 1, -1 do hash[i] = i end
local mt = setmetatable({1, 2}, {__index = function (_, k) return k * 10 end, __len = function () return 4 end})
local mi = setmetatable({1, nil, 3}, {__index = function (_, k) return k * 10 end})
local shrunk = {1, 2, 3, 4, 5, 6, 7, 8} for i = 8, 4, -1 do shrunk[i] = nil end
local T = {{}, {1}, {1, 2}, {1, 2.5, "x"}, {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11}, hole, hash, mt, mi, shrunk, s200, many, {{}, {}}, {nil, nil, 3}, {n = 1}}
local function all (warm)
  for k, t in ipairs(T) do
    for _, f in ipairs{f1, f3, f9, fa, ft, fc} do
      local r for i = 1, warm do deep(4) r = show(f(t)) end
      print(k, r)
    end
    for _, p in ipairs{{1, 2}, {2, 4}, {1, #t}, {3, 1}, {0, 2}, {-1, 1}, {1.0, 2.0}, {"1", 2}, {nil, 2}, {2, nil}, {5, 12},
        {math.mininteger, math.mininteger + 1}, {math.maxinteger, math.maxinteger}, {math.maxinteger - 1, math.mininteger}, {1, 230}} do
      local out = {}
      for _, g in ipairs{g1, g3, ga, gt} do
        local r for i = 1, warm do deep(4) r = show(g(t, p[1], p[2])) end
        out[#out + 1] = r
      end
      print(k, p[1], p[2], table.concat(out, " | "))
    end
  end
end
all(3) all(70)
for _, a in ipairs{{}, {7}, {"abc"}, {{}, 1, "x"}, {{}, 1, 1e8}, {{}, math.mininteger, math.maxinteger}, {{1, 2}, 1, 1.5}, {{1, 2}, {}, 1}} do
  deep(9) f3({1}) g3({1}, 1, 1)
  print(pcall(f3, a[1])) deep(9) print(pcall(g3, a[1], a[2], a[3])) deep(9)
  f3({1}) print(pcall(ga, a[1], a[2], a[3]))
end
-- a long table where the stack has little room
local big = {} for i = 1, 5000 do big[i] = i end
local function room (n, t) if n == 0 then return select("#", unpack(t)) end return (room(n - 1, t)) end
for i = 0, 60 do io.write(room(i, i % 3 == 0 and many or s200), " ") end print()
for _, n in ipairs{5000, 201, 200} do print(coroutine.wrap(function () local s = 0 for i = 1, 20 do s = s + select("#", unpack(big, 1, n)) end return s end)()) end
for d = 1, 40 do
  io.write(coroutine.wrap(function () deep(d) f3({1}) return (room(d, s200)) end)(), " ")
end
print()
-- another function under the name, and in a loop that is compiled
local function loop (n, t) local s = 0 for i = 1, n do local a, b = table.unpack(t) s = s + a * b + sum(table.unpack(t, 1, 2)) end return s end
print(loop(1000, {3, 4, 5}), loop(1000, {3, 4.5}))
local old = table.unpack
table.unpack = math.max print(pcall(loop, 3, 5)) table.unpack = function () return 1, 2 end print(loop(5, {})) table.unpack = old
print(loop(1000, {3, 4, 5}))
