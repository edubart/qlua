-- 'table.sort' and 'table.concat' without the C API (ljit_table.h)
math.randomseed(5, 9)
local R = math.random
local function show(t) local r = {} for i = 1, #t do r[i] = tostring(t[i]) end return table.concat(r, " ") end
local make = {
  int = function (n) return R(-n, n) end,
  float = function (n) return R(-n, n) / 4 end,
  key = function (n) return "key" .. R(n) end,
  prefix = function (n) return "a long prefix that is equal " .. R(n) end,
  bytes = function () return string.char(R(0, 1) * R(0, 255), R(0, 3), R(254, 255)):sub(1, R(0, 3)) end,
  long = function (n) return ("x"):rep(R(38, 42)) .. R(n) end,
  mixed = function (n) return R(2) == 1 and R(n) or R(n) + 0.5 end,
}
local names = {} for k in pairs(make) do names[#names + 1] = k end
table.sort(names)
print(show(names))
for _, k in ipairs(names) do
  for _, n in ipairs{0, 1, 2, 3, 4, 5, 10, 60, 101, 300} do
    local t = {} for i = 1, n do t[i] = make[k](n) end
    print(k, n, select("#", table.sort(t)))
    if k == "bytes" then for i = 1, n do io.write(#t[i], ":", table.concat({t[i]:byte(1, -1)}, "."), " ") end print()
    else print(show(t)) end
    table.sort(t) print(show(t) == show(t))
    table.sort(t, function (a, b) return a > b end) print(#t, tostring(t[1]))
  end
end
-- bad partitions, from which the pivot becomes random
local t = {} for i = 1, 3000 do t[i] = i % 2 == 0 and i or 3000 - i end
for i = 1, 3 do table.sort(t) end
local ok = true for i = 2, #t do ok = ok and t[i - 1] <= t[i] end print(ok)
local function organ(n) local t = {} for i = 1, n do t[i] = i <= n // 2 and i or n - i end return t end
t = organ(5000) table.sort(t) for i = 2, #t do ok = ok and t[i - 1] <= t[i] end print(ok, t[1], t[5000])
-- items without an order
for _, n in ipairs{2, 3, 4, 7, 20, 150} do
  local t = {} for i = 1, n do t[i] = i % 3 == 0 and 0/0 or R(9) + 0.0 end
  print(n, pcall(table.sort, t))
  local s = 0 for i = 1, n do if t[i] == t[i] then s = s + t[i] end end print(s)
end
print(pcall(table.sort, {1, "2", 3})) print(pcall(table.sort, {{}, {}})) print(pcall(table.sort, {true, false}))
print(pcall(table.sort, {1, 2, nil, 4})) print(pcall(table.sort, {3, 2, 1}, 7)) print(pcall(table.sort, 5)) print(pcall(table.sort))
print(pcall(table.sort, {"a", 1, "b"})) print(pcall(table.sort, {"a", "c", {}, "b"}))
-- short and long strings stay what they are
local seen, mix = {}, {}
for i = 1, 60 do mix[i] = ("z"):rep(i * 37 % 80) .. i seen[mix[i]] = i end
table.sort(mix) for i = 1, 60 do io.write(tostring(seen[mix[i]]), " ") end print()
-- items outside the array, metatables
t = {9, 8, 7, [4] = 6, [5] = 1} table.sort(t) print(show(t))
t = {} for i = 20, 1, -1 do t[i] = i * 7 % 20 end table.sort(t) print(show(t))
t = setmetatable({}, {__len = function () return 5 end, __index = function (_, i) return 9 - i end, __newindex = function (t, i, v) rawset(t, i, v) end})
table.sort(t) print(show(t)) print(table.concat(t, "-"))
t = setmetatable({5, 4, 3, 2}, {__len = function () return 3 end}) table.sort(t) print(t[1], t[2], t[3], t[4], table.concat(t, ","))
print(table.concat({}), table.concat({}, "x"), table.concat({"a"}, "x"), table.concat({"a", 1, 2.5, "b"}, ", "))
print(table.concat({"a", "b", "c", "d"}, "", 2, 3), table.concat({"a", "b"}, "", 3), table.concat({[-1] = "x", [0] = "y", "z"}, ".", -1, 1))
print(pcall(table.concat, {"a", {}, "b"})) print(pcall(table.concat, {"a"}, ",", 1, 2)) print(pcall(table.concat, 5)) print(pcall(table.concat, {}, {}))
print(pcall(table.concat, {"a"}, ",", math.maxinteger, math.maxinteger), table.concat({"a"}, ",", math.maxinteger, math.mininteger))
t = {} for i = 1, 3000 do t[i] = ("ab"):rep(i % 40) end t[1500] = ("q"):rep(5000)
local s = table.concat(t, ";") print(#s, s:sub(1, 90), s:sub(-50))
-- a finalizer that empties the table while its items are joined
collectgarbage("incremental")
for i = 1, 40 do
  local t = {} for k = 1, 300 do t[k] = "item number " .. k * i end
  setmetatable({}, {__gc = function () for k = 1, 300 do t[k] = "x" .. k end end})
  local ok, s = pcall(table.concat, t, " ")
  if not ok or not s:find("^[%w ]*$") then print("wrong") end
end
