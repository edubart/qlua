-- Items, by an integer in a table's array or among its nodes, that are of one type or nil,
-- or of several types: which they are after failed checks ("vitem", "vobjin").
local function mk(n, f, far)
  local t = {}
  for i = 1, n do local k = far and i * 1000 or i; local v = f(i); if v ~= nil then t[k] = v end end
  return t
end
local function cells(t, n, far)
  local s = 0
  for i = 0, n + 1 do
    local c = t[far and i * 1000 or i]
    if c then
      for _, o in ipairs(c) do s = s + o.x end
      s = s + #c * 0.5
    end
  end
  return s
end
local function numbers(t, n, far)
  local s, none = 0.0, 0
  for i = 0, n + 1 do
    local c = t[far and i * 1000 or i]
    if c == nil then none = none + 1 else s = s * 0.5 + c end
  end
  return s, none
end
local function any(t, n, far)
  local s = 0
  for i = 0, n + 1 do
    local c = t[far and i * 1000 or i]
    if type(c) == "string" then s = s + #c elseif c and c ~= true then s = s + c elseif c then s = s + 1 end
  end
  return s
end
local function first(t) local c = t[3]; if c then return c[1].x end return 0 end
local function cell(i) if i % 3 ~= 1 then return {{x = i}, i % 2 == 0 and {x = i, y = 1} or nil} end end
for _, far in ipairs {false, true} do
  for _ = 1, 15 do
    print(cells(mk(20, cell, far), 20, far), cells(mk(5, cell, far), 20, far))
    print(numbers(mk(20, function(i) if i % 4 > 0 then return i end end, far), 20, far))
    print(numbers(mk(20, function(i) if i % 4 > 0 then return i + 0.5 end end, far), 20, far))
  end
  print(numbers(mk(20, function(i) if i % 4 > 0 then return i % 2 == 0 and i or i + 0.5 end end, far), 20, far))
  print(pcall(cells, mk(20, function(i) return i % 5 == 0 and 7 or cell(i) end, far), 20, far))
  print(pcall(cells, mk(20, function(i) return i % 5 == 0 and "a" or cell(i) end, far), 20, far))
  print(pcall(numbers, mk(20, function(i) return i % 5 == 0 and "a" or i end, far), 20, far))
  for _ = 1, 15 do
    print(any(mk(20, function(i) if i % 4 > 0 then return "s" .. i end end, far), 20, far),
          any(mk(20, function(i) if i % 4 > 0 then return i % 4 == 1 and "s" .. i or i end end, far), 20, far),
          any(mk(20, function(i) if i % 4 > 0 then return i % 4 == 1 and i % 8 == 1 or i * 0.5 end end, far), 20, far))
  end
end
local inherit = setmetatable({}, {__index = function(_, k) return {{x = k}} end})
for i = 1, 40 do
  io.write(first(i % 3 == 0 and {1, 2} or {1, 2, {{x = i}}}), " ", first(i < 30 and {} or inherit), " ")
end
print(cells(setmetatable({}, {__index = function(_, k) return k % 2 == 0 and {{x = k}} or nil end}), 20, false))
