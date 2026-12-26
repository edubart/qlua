
-- Stores by keys that are not in the table yet, by names, objects and integers: new ones,
-- ones whose value is gone, and with '__newindex' ("luaJ_setkey", "luaJ_setitem")
local function count(t) local n, s = 0, 0 for k, v in next, t do n = n + 1 s = s + (type(v) == "number" and v or #v) end return n, s end
local function put(t, ks, n, v) for i = 1, n do t[ks[i % #ks + 1]] = v and i end return t end
local names, objs, ints, mixed = {}, {}, {}, {}
for i = 1, 37 do names[i] = "n" .. i objs[i] = i % 2 == 0 and {} or print ints[i] = i * 1000003 - 5 mixed[i] = ({names, objs, ints})[i % 3 + 1][i] end
objs = {} for i = 1, 37 do objs[i] = {} end
local long = {} for i = 1, 9 do long[i] = ("x"):rep(50) .. i end
for _, ks in ipairs{names, objs, ints, mixed, long} do
  for r = 1, 4 do local t = {} for _, n in ipairs{1, 3, 20, 100} do print(count(put(t, ks, n, true))) end
    put(t, ks, 5, nil) print(count(t)) put(t, ks, 9, true) print(count(t)) put(t, ks, 100, nil) print(count(t)) put(t, ks, 40, true) print(count(t)) end
  local log = {} local mt = {__newindex = function(t, k, v) log[#log + 1] = v rawset(t, k, v) end}
  for r = 1, 6 do local t = setmetatable({}, mt) put(t, ks, 20, true) put(t, ks, 10, nil) put(t, ks, 20, true) print(count(t), #log) end
  for r = 1, 6 do local t = setmetatable({}, {}) put(t, ks, 20, true) print(count(t)) end
end
-- into old tables, new objects as keys and values, while the collector runs
local old = {} collectgarbage()
local function fill(n) for i = 1, n do local k = {i} old[k] = {k} old["k" .. i % 50] = {i} old[i * 77] = "s" .. i end end
fill(400) collectgarbage("step") fill(200) collectgarbage()
local n, bad = 0, 0 for k, v in next, old do n = n + 1 if type(k) == "table" and v[1] ~= k then bad = bad + 1 end end print(n, bad)
