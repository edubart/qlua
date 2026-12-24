-- items copied from table to table (swaps, rotations, fields): numbers go
-- through registers (W_ITM in ljit_r_tr.c), all else through the stack.

local function reverse (t, n)
  local i, j = 1, n
  while i < j do t[i], t[j] = t[j], t[i]; i = i + 1; j = j - 1 end
  return t
end
local function rotate (t, n)
  local x = t[1]
  for i = 1, n - 1 do t[i] = t[i + 1] end
  t[n] = x
  return t
end
local function copy (a, b, n)
  for i = 1, n do b[i] = a[i] end
  return b
end
local function fields (a, b, n)
  for i = 1, n do a.x, a.y, b.x = a.y, b.x, a.x; b[i] = a.x end
  return a, b
end
local function str (t, n)
  local r = {}
  for i = 1, n do
    local v = t[i]
    r[i] = (math.type(v) or type(v)) .. ":" .. (type(v) == "table" and "t" or tostring(v))
  end
  return table.concat(r, " ")
end

local new = {
  ints = function (i) return i end,
  floats = function (i) return i * 0.5 end,
  mixed = function (i) if i % 5 == 0 then return i * 0.5 end return i end,
  strings = function (i) return "s" .. i end,
  odd = function (i) if i == 7 then return "x" elseif i == 9 then return nil end return i end,
  tables = function (i) return {i} end,
  bools = function (i) return i % 2 == 0 end,
  edge = function (i) return i % 2 == 0 and -0.0 or i % 3 == 0 and 0/0 * -1 or 1 / 0 end,
}
local names = {}
for k in pairs(new) do names[#names + 1] = k end
table.sort(names)
for _, k in ipairs(names) do
  local t = {}
  for i = 1, 24 do t[i] = new[k](i) end
  if k ~= "edge" then
    for r = 1, 60 do reverse(t, 24 - r % 3); rotate(t, 20 + r % 4) end
    print(k, str(t, 24))
  end
  for r = 1, 40 do t = copy(t, r % 2 == 0 and {} or t, 24) end
  if k ~= "edge" then print(k, str(t, 24)) end
  local a, b = {x = t[1], y = t[2]}, {x = t[3]}
  for r = 1, 20 do fields(a, b, 20) end
  if k ~= "edge" then print(k, str({a.x, a.y, b.x}, 3), str(b, 20)) end
end

-- metamethods and tables that shrink on the way
local log = {}
local p = setmetatable({}, { __index = function (_, i) return i * 2 end,
  __newindex = function (_, i, v) log[#log + 1] = i .. "=" .. tostring(v) end })
for _ = 1, 20 do reverse(p, 9); rotate(p, 5) end
print(#log, table.concat(log, " ", 1, 30))
local s = {}
for i = 1, 40 do s[i] = i end
for r = 1, 30 do reverse(s, 40); s[#s] = nil; copy(s, s, 40) end
print(#s, str(s, 40))
