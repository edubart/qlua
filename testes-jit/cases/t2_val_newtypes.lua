
-- Named fields that show one type after the other: each failure teaches the compiler
-- something ("learnown"), until the field may hold any value
local vals = {1, 2.5, "s", false, {n = 3}, print, 7, 0.5, true, "t"}
local C = {} C.__index = C C.v = "up" function C:m() return 1 end
local function kind(x) if x == nil then return 1 elseif not x then return 2 elseif x == true then return 3
  elseif type(x) == "number" then return x elseif type(x) == "table" then return x.n else return 5 end end
local function all(os, n) local s = 0
  for i = 1, n do local o = os[i % #os + 1] s = s + kind(o.v) for _, e in ipairs(o.l) do s = s + e.to.level end end
  return s, math.type(s) end
for _, meta in ipairs{false, C} do
  local os = {} for i = 1, 12 do os[i] = {v = 1, l = {{to = {level = i}}, {to = {level = 1}}}} if i % 3 == 0 then os[i].w = i end end
  for k = 0, #vals do
    os[k % 12 + 1].v = vals[k]
    if k % 4 == 3 then os[k].l[1].to.level = k + 0.5 end
    if meta then setmetatable(os[k % 12 + 1], meta) end
    print(k, all(os, 100)) print(all(os, 100))
  end
  os[3].l[2].to.level = nil print(pcall(all, os, 100)) os[3].l[2].to.level = "4" print(all(os, 100))
end
-- methods by name of several kinds
local function call(os, n) local s = 0 for i = 1, n do s = s + os[i % #os + 1]:m(i) end return s end
local ms = {function(_, x) return x end, setmetatable({}, {__call = function(_, _, x) return x * 2 end}), math.type}
local os = {} for i = 1, 6 do os[i] = setmetatable({}, C) end
for k = 1, 3 do os[k].m = ms[k] print(pcall(call, os, 90)) print(pcall(call, os, 2)) end
-- tables that are missing or too large for a layout when the loop is compiled
local big = {} for i = 1, 40 do big["f" .. i] = i end
local function late(ts, n) local s, t = 0
  for i = 1, n do if i > 1 then s = s + (t.x or 1) + (t.f7 or 2) t.y = i t.z = i / 2 end t = ts[i % #ts + 1] end
  return s, t.y, t.z end
print(late({{x = 1}, {x = 2.5}, big}, 90)) print(late({big}, 90)) big.x = 3 print(late({big, {}}, 90))
print(late({setmetatable({}, {__index = big, __newindex = function(t, k, v) rawset(t, k, v + 1) end}), big}, 90))
print(late({setmetatable(big, {__index = {x = 0.5}})}, 90)) big.x = nil print(late({big}, 90))
print(pcall(late, {big, 5}, 90)) print(pcall(late, {big, "s"}, 90)) print(late({big}, 5))
